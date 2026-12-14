#!/usr/bin/env bash
# SRT sends of the live feed for an IRD or a TS analyser: as this host received it, or as it arrives
# here over one of the three lanes from the other host. Every process is a transient systemd unit, so
# a send starts and stops without touching the standing units, the HLS edges or a soak's origin.
#
#   srt-send.sh start LANE listener PORT [LATENCY_MS]       the receiver calls this host (a /32 UDP rule)
#   srt-send.sh start LANE caller HOST:PORT [LATENCY_MS]    this host calls the receiver's listener
#   srt-send.sh stop LANE|all
#   srt-send.sh status
#   srt-send.sh origin start|stop                           on the source host, for the pt lane
#   srt-send.sh install LANE MODE ADDR [LATENCY_MS] | origin install | uninstall LANE|all|origin
#
# start makes transient units, which a reboot ends; install makes the same units as enabled unit
# files that start at boot and retry forever. They run copies of this script and b8-hls-recv.py in
# /usr/local/lib/srt-send (re-run install to update them), and the seg lane logs to the journal.
# stop pauses an installed unit until the next boot; uninstall removes it.
#
# LANE, with SRC the source host's private address:
#   rx   the contribution as this host received it (stage 1's loopback group), untouched;
#   rx-NAME  rx again, to another receiver (its own unit, srt-send-rx-NAME);
#   ma   media-aware MoQ: `export ts` from SRC's standing relay (broadcast BCAST, the subscribe
#        token in MA_JWT_FILE), groomed by `mpegts-pacer --stream-clock` at RATE;
#   pt   passthrough MoQ: `export ts --passthrough` from the lane relay `origin start` runs on SRC:
#        the source's bytes, released on its PCR, not groomed;
#   seg  segmented HTTP: b8-hls-recv.py (beside this script) on SRC's HLS edge (the tokened playlist
#        URL in SEG_URL_FILE), held to each segment's program date-time, groomed as ma.
#
# A lane other than rx is a producer unit (srt-lane-LANE) sending UDP to 127.0.0.1:519N and a sender
# unit (srt-send-LANE) reading it, so a receiver's disconnect restarts only the sender. Lanes run in
# parallel, one SRT port each. Tokens are read from their files inside the unit and reach no command
# line; the SRT passphrase reaches tsp's, because tsp takes it only as an argument.
#
# Env: SRC, BCAST, MA_JWT_FILE (~/.moq-live/probe.jwt), SEG_URL_FILE (~/.srt-send/seg.url),
#   PASSPHRASE_FILE (AES-256), STREAMID (the receiver's stream ID, if it asks one; it reaches the
#   unit's command line, so not a secret), GROUP (239.255.0.1:5000), RATE (26000000), DELAY (2s,
#   both exports), FOLLOW (empty; set, the ma export follows a republish as a program switch,
#   `--follow FOLLOW --stitch`; a passthrough export takes none), MA_LAT_MS (1000), SEG_LAT_MS (8000),
#   SEG_RELEASE_MS (1500), SEG_LOG (~/.srt-send/seg-b8.jsonl; empty: the unit's journal), LANE_PORT (4490),
#   LANE_PORT2 (empty: one lane relay; set, a second relay `srt-lane-relay2` on it, the publisher on
#   both, and the pt export reading both under `--cluster-standby`, LANE_PORT preferred, with
#   `--follow 30s --stitch` and a 2 s QUIC idle timeout on the relays and pt clients, as T91 measured),
#   MOQ_MA (~/bin-3c0daa21/moq, the standing relay's build), MOQ_PT (~/bin-a843d23b), LANE_PUBLIC (empty: the
#   lane relay's anonymous grant, a prefix; `**` for builds before prefix grants, as 66af7231), PACER
#   (~/pacer-97f3a38/mpegts-pacer), PT_RCVBUF (4194304: the pt sender's UDP receive buffer; the
#   passthrough export writes one PCR interval at once, moq#9173, which overflows the default's
#   ~39 ms at 25 Mb/s; the kernel caps it at net.core.rmem_max).
#
# A sender reads its input before the receiver connects, so each connection starts with up to a
# socket buffer of stale packets and one continuity gap.

set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GROUP=${GROUP:-239.255.0.1:5000}
RATE=${RATE:-26000000}
DELAY=${DELAY:-2s}
FOLLOW=${FOLLOW:-}
MA_LAT_MS=${MA_LAT_MS:-1000}
SEG_LAT_MS=${SEG_LAT_MS:-8000}
SEG_RELEASE_MS=${SEG_RELEASE_MS:-1500}
LANE_PORT=${LANE_PORT:-4490}
LANE_PORT2=${LANE_PORT2:-}
PT_IDLE=()
[ -z "$LANE_PORT2" ] || PT_IDLE=(--quic-idle-timeout 2s)
MA_JWT_FILE=${MA_JWT_FILE:-$HOME/.moq-live/probe.jwt}
SEG_URL_FILE=${SEG_URL_FILE:-$HOME/.srt-send/seg.url}
MOQ_MA=${MOQ_MA:-$HOME/bin-3c0daa21/moq}
MOQ_PT=${MOQ_PT:-$HOME/bin-a843d23b}
LANE_PUBLIC=${LANE_PUBLIC-}
PACER=${PACER:-$HOME/pacer-97f3a38/mpegts-pacer}
# A unit's Environment exports these, and moq refuses MOQ_ variables it does not know.
export -n MOQ_MA MOQ_PT
PT_RCVBUF=${PT_RCVBUF:-4194304}
LOGDIR=$HOME/.srt-send
SEG_LOG=${SEG_LOG-$LOGDIR/seg-b8.jsonl}
LIB=/usr/local/lib/srt-send
PT_BCAST=lane.pt.hang
LANES="rx ma pt seg"
UNITS="srt-send-rx srt-lane-ma srt-send-ma srt-lane-pt srt-send-pt srt-lane-seg srt-send-seg
	srt-lane-relay srt-lane-relay2 srt-lane-pt-pub"

# The playlist URL carries the token, so the receiver's arguments are set inside the interpreter.
B8_URL_FROM_FILE='import runpy, sys
url_file, b8 = sys.argv[1:3]
sys.argv = [b8, open(url_file).read().strip(), "-"] + sys.argv[3:]
runpy.run_path(b8, run_name="__main__")'

die() {
	echo "$*" >&2
	exit 2
}

redact() {
	sed -E 's/eyJ[A-Za-z0-9._-]+/<T>/g; s/jwt=[^ "&]+/jwt=<T>/g; s#/t/[^ "]+#/t/<T>#g; s/passphrase [^ ]+/passphrase <P>/g'
}

udp_port() {
	case $1 in
	ma) echo 5191 ;;
	pt) echo 5192 ;;
	seg) echo 5193 ;;
	esac
}

unit() {
	local name=$1
	shift
	if [ -n "${PERSIST:-}" ]; then
		persist "$name" "$@"
		return
	fi
	# tsp's SRT listener ignores SIGTERM while it waits for a caller.
	sudo systemd-run --quiet --unit="$name" --uid="$(id -u)" --property=Nice=5 \
		--property=Restart=always --property=RestartSec=2 --property=TimeoutStopSec=5 "$@"
}

# The same unit as a file: unit's --setenv options become Environment lines.
persist() {
	local name=$1 a cmd=()
	shift
	{
		printf '[Unit]\nDescription=srt-send.sh %s\nWants=network-online.target\n' "$name"
		printf 'After=network-online.target\nStartLimitIntervalSec=0\n\n[Service]\nUser=%s\n' "$(id -un)"
		printf 'Nice=5\nRestart=always\nRestartSec=2\nTimeoutStopSec=5\n'
		for a in "$@"; do
			case $a in
			--setenv=*)
				a=${a#--setenv=}
				printf 'Environment="%s"\n' "${a//%/%%}"
				;;
			"$HERE/srt-send.sh") cmd+=("$LIB/srt-send.sh") ;;
			"") cmd+=('""') ;;
			*) cmd+=("$a") ;;
			esac
		done
		printf 'ExecStart=%s\n\n[Install]\nWantedBy=multi-user.target\n' "${cmd[*]}"
	} | sudo tee "/etc/systemd/system/$name.service" >/dev/null
	sudo systemctl daemon-reload
	sudo systemctl enable --now --quiet "$name"
}

# Before install replaces UNITS, transient or installed.
install_prep() {
	PERSIST=1
	SEG_LOG=
	stop "$@"
	sudo install -D -m 755 -t "$LIB" "$HERE/srt-send.sh" "$HERE/b8-hls-recv.py"
}

uninstall() {
	local u
	for u in "$@"; do
		[ -f "/etc/systemd/system/$u.service" ] || continue
		sudo systemctl disable --now --quiet "$u"
		sudo rm "/etc/systemd/system/$u.service"
	done
	sudo systemctl daemon-reload
}

# Non-secret settings only: unit properties are readable by every local user.
config_env() {
	local v
	for v in HOME SRC BCAST MA_JWT_FILE SEG_URL_FILE GROUP RATE DELAY FOLLOW MA_LAT_MS SEG_LAT_MS \
		SEG_RELEASE_MS SEG_LOG LANE_PORT LANE_PORT2 MOQ_MA MOQ_PT PACER PT_RCVBUF ADDR SRT_MODE SRT_ADDR SRT_LATENCY \
		PASSPHRASE_FILE STREAMID; do
		printf -- '--setenv=%s=%s\n' "$v" "${!v:-}"
	done
}

# Runs inside srt-lane-LANE.
produce() {
	local lane=$1 to follow=()
	to=127.0.0.1:$(udp_port "$lane")
	[ -n "$FOLLOW" ] && follow=(--follow "$FOLLOW" --stitch)
	local groom=("$PACER" "$to" "$RATE" --stream-clock --sequence-seed 0 --stall-ms 1000
		--on-stall mute --stats-interval-ms 10000)
	case $lane in
	ma)
		MOQ_CONNECT="https://$SRC:443/anon?jwt=$(cat "$MA_JWT_FILE")" "$MOQ_MA" --connect-tls-insecure \
			--broadcast "$BCAST" export ts --delay "$DELAY" "${follow[@]}" |
			"${groom[@]}" --latency-ms "$MA_LAT_MS" --max-latency-ms 8000
		;;
	pt)
		local dial=(--connect "https://$SRC:$LANE_PORT/anon") pt_follow=()
		if [ -n "$LANE_PORT2" ]; then
			dial=(--cluster-connect "https://$SRC:$LANE_PORT/anon?cost=1,https://$SRC:$LANE_PORT2/anon?cost=100"
				--cluster-standby)
			pt_follow=(--follow 30s --stitch)
		fi
		"$MOQ_PT/moq" --connect-tls-insecure "${PT_IDLE[@]}" "${dial[@]}" \
			--broadcast "$PT_BCAST" export ts --passthrough --delay "$DELAY" "${pt_follow[@]}" |
			tsp --realtime --buffer-size-mb 1 --max-input-packets 7 -I file - -O ip "$to"
		;;
	seg)
		python3 -c "$B8_URL_FROM_FILE" "$SEG_URL_FILE" "$HERE/b8-hls-recv.py" --seconds 0 \
			--release-ms "$SEG_RELEASE_MS" ${SEG_LOG:+--log "$SEG_LOG"} |
			"${groom[@]}" --latency-ms "$SEG_LAT_MS" --max-latency-ms 14000
		;;
	esac
}

# Runs inside srt-lane-pt-pub, on the source host: the opaque lane's publisher beside the live one.
publish() {
	local dial=(--connect "https://$ADDR:$LANE_PORT/anon")
	[ -z "$LANE_PORT2" ] || dial=(--cluster-connect "https://$ADDR:$LANE_PORT/anon,https://$ADDR:$LANE_PORT2/anon")
	tsp -I ip "$GROUP" --local-address 127.0.0.1 --buffer-size 16777216 -O file - |
		"$MOQ_PT/moq" --connect-tls-insecure "${PT_IDLE[@]}" "${dial[@]}" \
			--broadcast "$PT_BCAST" import ts --passthrough
}

sender() {
	local lane=$1 envs
	SRT_MODE=$2 SRT_ADDR=$3 SRT_LATENCY=${4:-1000}
	case $SRT_MODE in listener | caller) ;; *) die "mode: listener or caller" ;; esac
	[ -z "${PASSPHRASE_FILE:-}" ] || [ -r "$PASSPHRASE_FILE" ] || die "cannot read $PASSPHRASE_FILE"
	mapfile -t envs < <(config_env)
	unit "srt-send-$lane" "${envs[@]}" /bin/bash "$HERE/srt-send.sh" _send "$lane"
}

# Runs inside srt-send-LANE.
send() {
	local lane=$1 in srt opt=() inopt=()
	case $SRT_MODE in
	listener) srt=(--listener "0.0.0.0:$SRT_ADDR") ;;
	caller) srt=(--caller "$SRT_ADDR") ;;
	esac
	case $lane in
	rx | rx-*) in=$GROUP ;;
	*) in=$(udp_port "$lane") ;;
	esac
	[ "$lane" != pt ] || inopt+=(--buffer-size "${PT_RCVBUF:-4194304}")
	[ -z "${PASSPHRASE_FILE:-}" ] || opt+=(--passphrase "$(cat "$PASSPHRASE_FILE")" --pbkeylen 32)
	[ -z "${STREAMID:-}" ] || opt+=(--streamid "$STREAMID")
	exec tsp --buffer-size-mb 1 -I ip "$in" --local-address 127.0.0.1 "${inopt[@]}" \
		-O srt "${srt[@]}" --transtype live --latency "$SRT_LATENCY" "${opt[@]}"
}

start() {
	local lane=$1 envs
	shift
	case " $LANES " in *" $lane "*) ;; *)
		[[ $lane =~ ^rx-[a-z0-9]+$ ]] || die "LANE: one of $LANES, or rx-NAME" ;;
	esac
	if [ "${lane%%-*}" != rx ]; then
		[ -n "${SRC:-}" ] || die "SRC: the source host's private address"
		case $lane in
		ma) [ -n "${BCAST:-}" ] && [ -r "$MA_JWT_FILE" ] || die "ma needs BCAST and MA_JWT_FILE" ;;
		seg) [ -r "$SEG_URL_FILE" ] || die "seg needs SEG_URL_FILE" ;;
		esac
		mkdir -p "$LOGDIR"
		chmod 700 "$LOGDIR"
		mapfile -t envs < <(config_env)
		unit "srt-lane-$lane" "${envs[@]}" /bin/bash "$HERE/srt-send.sh" _lane "$lane"
	fi
	sender "$lane" "$@"
	sleep 3
	status
}

stop() {
	sudo systemctl stop "$@" 2>/dev/null || true
	sudo systemctl reset-failed "$@" 2>/dev/null || true
}

status() {
	local u
	for u in $UNITS $(systemctl list-units --all --plain --no-legend 'srt-send-rx-*' | awk '{print $1}' | sed 's/\.service$//'); do
		[ "$(systemctl show "$u" -p LoadState --value)" = loaded ] || continue
		printf '%-16s %s\n' "$u" "$(systemctl show "$u" -p ActiveState -p NRestarts -p ExecMainStartTimestamp |
			tr '\n' ' ')"
		journalctl -u "$u" -n 2 --no-pager -o cat 2>/dev/null | cut -c1-200 | redact | sed 's/^/    /'
	done
}

origin() {
	local envs
	ADDR=${ADDR:-$(ip -4 -o addr show ens5 | awk '{print $4}' | cut -d/ -f1)}
	case ${1:-} in
	start | install)
		[ "$1" = start ] || install_prep srt-lane-pt-pub srt-lane-relay srt-lane-relay2
		local relay=srt-lane-relay port
		for port in "$LANE_PORT" $LANE_PORT2; do
			unit "$relay" "$MOQ_PT/moq-relay" --listen "$ADDR:$port" --listen-tls-generate "$ADDR" \
				--auth-public "$LANE_PUBLIC" "${PT_IDLE[@]}" --quic-gso=false --log-level warn
			relay=srt-lane-relay2
		done
		sleep 2
		mapfile -t envs < <(config_env)
		unit srt-lane-pt-pub "${envs[@]}" /bin/bash "$HERE/srt-send.sh" _publish
		sleep 3
		status
		;;
	stop) stop srt-lane-pt-pub srt-lane-relay srt-lane-relay2 ;;
	*) die "origin start|install|stop" ;;
	esac
}

case "${1:-}" in
start) start "${2:?LANE}" "${3:?mode}" "${4:?PORT or HOST:PORT}" "${5:-}" ;;
install)
	install_prep "srt-send-${2:?LANE}" "srt-lane-$2"
	start "$2" "${3:?mode}" "${4:?PORT or HOST:PORT}" "${5:-}"
	;;
stop | uninstall)
	lanes=${2:?LANE, all or origin}
	[ "$lanes" = all ] && lanes=$LANES
	units=()
	for l in $lanes; do
		case $l in
		origin) units+=(srt-lane-pt-pub srt-lane-relay srt-lane-relay2) ;;
		*) units+=("srt-send-$l" "srt-lane-$l") ;;
		esac
	done
	if [ "$1" = stop ]; then stop "${units[@]}"; else uninstall "${units[@]}"; fi
	;;
status) status ;;
origin) origin "${2:-}" ;;
_lane) produce "${2:?}" ;;
_send) send "${2:?}" ;;
_publish) publish ;;
*) die "usage: srt-send.sh start|install LANE listener PORT|caller HOST:PORT [LATENCY_MS] | stop|uninstall LANE|all|origin | status | origin start|install|stop" ;;
esac
