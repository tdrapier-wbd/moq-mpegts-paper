#!/usr/bin/env bash
# T94: SRT passthrough import and export (moq#11905) beside the chains they would replace.
#
# Primary (the source, two SRT callers reading the live group):
#   t94-srt.sh source up | down
#   t94-srt.sh source start-srt TAG | stop-srt TAG | port-srt TAG
# Tertiary (everything else):
#   t94-srt.sh ingest       relay, the control's SRT listener and group, both importers
#   t94-srt.sh arms         the five export arms and the follower
#   t94-srt.sh steady       foreground, STEADY s: source and import captures, the arrival meter
#   t94-srt.sh event NAME   note TEXT | a3-drop PORT | a3-undrop PORT | a4 | a5 | b2-x1 | b2-x2 | b3
#   t94-srt.sh grade        identity and continuity of every capture, into grade.txt
#   t94-srt.sh down         stop everything, remove the iptables rule and the passphrases
#
# Env: BIN (bin dir, tertiary), OUT (~/t94), PRIV_T (10.0.3.247), PRIV_P (10.0.13.13),
#      STEADY (1200), GROUP (the primary's live group), TGROUP (the tertiary's group).
# Every step is stamped into $OUT/events.txt.
set -uo pipefail

OUT=${OUT:-$HOME/t94}
PRIV_T=${PRIV_T:-10.0.3.247}
PRIV_P=${PRIV_P:-10.0.13.13}
STEADY=${STEADY:-1200}
GROUP=${GROUP:-239.255.0.1:5000}
TGROUP=${TGROUP:-239.255.94.1:5000}
PORT=4740
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"
cd "$OUT" || exit 1
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
stamp() { echo "$(now) $*" | tee -a events.txt; }

# bg NAME CMD...: start CMD in its own session, logging to NAME.log; its session id goes to NAME.sid.
bg() {
	local name=$1
	shift
	setsid bash -c "$*" >"$name.log" 2>&1 </dev/null &
	echo $! >"$name.sid"
}
stop() {
	local sid
	sid=$(cat "$1.sid" 2>/dev/null) || return 0
	pkill -INT -s "$sid" 2>/dev/null
	sleep 1
	pkill -KILL -s "$sid" 2>/dev/null
	rm -f "$1.sid"
}

units() {
	for u in $(systemctl list-units --no-legend --plain 'moq-*' 'srt-*' 'seg-*' 'ma-*' | awk '{print $1}'); do
		echo "$u $(systemctl show "$u" -p NRestarts --value)"
	done
}

caller() { # caller DEST [tsp SRT options...]: the live group into an SRT caller
	local dest=$1
	shift
	echo "tsp --buffer-size-mb 1 -I ip $GROUP --local-address 127.0.0.1 --buffer-size 16777216 -O srt --caller $dest --transtype live --latency 2000 $*"
}

if [ "${1:-}" = source ]; then
	case ${2:-} in
	up)
		units >units-before.txt
		bg grp "while :; do $(caller "$PRIV_T:9400"); sleep 1; done"
		bg srt-a "$(caller "$PRIV_T:9401")"
		stamp "source up"
		;;
	start-srt)
		bg "srt-${3:?tag}" "$(caller "$PRIV_T:9401")"
		stamp "source start-srt $3"
		;;
	stop-srt)
		stop "srt-${3:?tag}"
		stamp "source stop-srt $3"
		;;
	port-srt)
		sid=$(cat "srt-${3:?tag}.sid")
		for pid in $(pgrep -s "$sid" tsp); do
			ss -uanp | grep "pid=$pid," | awk '{print $4}' | sed 's/.*://' | grep -vx 5000 | head -1
		done
		;;
	down)
		for f in *.sid; do [ -e "$f" ] && stop "${f%.sid}"; done
		units >units-after.txt
		stamp "source down"
		diff units-before.txt units-after.txt && echo "units unchanged"
		;;
	*) exit 2 ;;
	esac
	exit 0
fi

: "${BIN:?bin dir}"
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
CLIENT="$BIN/moq --connect-tls-insecure ${MOQ_GSO[*]} --connect https://127.0.0.1:$PORT/anon"
TIN="tsp --buffer-size-mb 1 -I ip $TGROUP --local-address 127.0.0.1 --buffer-size 16777216"
RX="tsp --buffer-size-mb 1 -I srt --transtype live --latency 1000"
PASS=$OUT/pass

case ${1:-} in
ingest)
	{
		moq_record_build "$BIN/moq" "$BIN/moq-relay" || true
		cat "$BIN.sha"
	} >build.txt
	if [ ! -s "$PASS" ]; then
		(umask 077 && head -c 64 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 24 >"$PASS")
		(umask 077 && head -c 64 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 24 >"$PASS.wrong")
	fi
	moq_relay_public "127.0.0.1:$PORT" localhost --log-level warn
	echo "relay: ${RELAY_ARGV[*]}" >>build.txt
	bg relay "$(printf '%q ' "$BIN/moq-relay" "${RELAY_ARGV[@]}")"
	sleep 2
	bg stage1 "tsp -I srt --listener $PRIV_T:9400 --multiple --transtype live --rcv-latency 2000 --udp-rcvbuf 16777216 -O ip $TGROUP --local-address 127.0.0.1"
	bg imp-grp "$TIN -O file - | $CLIENT --broadcast t94.grp import ts --passthrough"
	bg imp-srt "$CLIENT --broadcast t94.srt import srt --listen $PRIV_T:9401 --latency 2s --passthrough"
	stamp "ingest up"
	;;
arms)
	bg rx-s0 "$RX --listener 127.0.0.1:9410 -O ip 127.0.0.1:5410"
	bg rx-x0 "$RX --listener 127.0.0.1:9411 -O ip 127.0.0.1:5411"
	bg rx-x1 "$RX --listener 127.0.0.1:9412 -O ip 127.0.0.1:5412"
	bg x2 "$CLIENT --broadcast t94.grp export srt --passthrough --listen 127.0.0.1:9413 --latency 1s"
	sleep 2
	bg s0 "$TIN -O srt --caller 127.0.0.1:9410 --transtype live --latency 1000"
	bg x0 "$CLIENT --broadcast t94.grp export ts --passthrough --delay 1s | tsp --buffer-size-mb 1 -I file -O srt --caller 127.0.0.1:9411 --transtype live --latency 1000"
	bg x1 "$CLIENT --broadcast t94.grp export srt --passthrough --connect 'srt://127.0.0.1:9412?streamid=t94-x1' --latency 1s"
	bg rx-x2 "$RX --caller 127.0.0.1:9413 -O ip 127.0.0.1:5413"
	bg n0 "$TIN -O ip 127.0.0.1:5419"
	bg clump "python3 $HERE/t94-clump.py --listen 5419 --to 127.0.0.1:5414 --period-ms 100"
	bg follow "$CLIENT --broadcast t94.srt export ts --passthrough --delay 2s --follow 30s --stitch | python3 $HERE/t91-meter.py --name follow --out $OUT/follow.jsonl --gap-ms 100"
	stamp "arms up"
	;;
steady)
	mkdir -p arms
	stamp "steady start ${STEADY}s"
	# shellcheck disable=SC2086  # TIN and CLIENT are command lines, split on purpose.
	timeout -s INT $((STEADY + 20)) $TIN -O file src.ts 2>src.log &
	sleep 5
	timeout -s INT "$STEADY" bash -c "$CLIENT --broadcast t94.srt export ts --passthrough --delay 2s >a-srt.ts" 2>a-srt.log &
	timeout -s INT "$STEADY" bash -c "$CLIENT --broadcast t94.grp export ts --passthrough --delay 2s >a-grp.ts" 2>a-grp.log &
	LANE_ARRIVAL_SAVE=$OUT/arms python3 "$HERE/lane-arrival.py" "$STEADY" 5410 5411 5412 5413 5414 >arrival.txt 2>&1
	wait
	stamp "steady done"
	echo STEADY_DONE
	;;
event)
	case ${2:-} in
	note) stamp "${3:?text}" ;;
	a3-drop)
		sudo iptables -I INPUT -p udp -s "$PRIV_P" --sport "${3:?port}" --dport 9401 -j DROP -m comment --comment t94
		stamp "a3 drop sport $3"
		;;
	a3-undrop)
		while sudo iptables -D INPUT -p udp -s "$PRIV_P" --dport 9401 -m comment --comment t94 -j DROP --sport "${3:?port}" 2>/dev/null; do :; done
		stamp "a3 undrop"
		;;
	a4 | a5)
		if [ "$2" = a4 ]; then
			cases=("none|" "empty|--streamid ''" "bare|--streamid foo" "publish|--streamid '#!::m=publish'" "request|--streamid '#!::m=request'")
		else
			cases=("aes256|--passphrase $(cat "$PASS") --pbkeylen 32" "aes128|--passphrase $(cat "$PASS") --pbkeylen 16"
				"wrong|--passphrase $(cat "$PASS.wrong") --pbkeylen 32" "none|")
		fi
		i=0
		for c in "${cases[@]}"; do
			i=$((i + 1))
			name=${c%%|*} opts=${c#*|} port=$((9500 + i + 10 * (${2#a} - 4)))
			env=""
			[ "$2" = a5 ] && env="MOQ_SRT_PASSPHRASE=\$(cat $PASS)"
			bg "$2-l$i" "$env $CLIENT --broadcast t94.$2-$i import srt --listen 127.0.0.1:$port --passthrough"
			sleep 1
			bg "$2-c$i" "timeout 9 $TIN -O srt --caller 127.0.0.1:$port --transtype live --latency 1000 $opts"
			sleep 3
			bytes=$(timeout -s INT 5 bash -c "$CLIENT --broadcast t94.$2-$i export ts --passthrough --delay 1s" 2>/dev/null | wc -c)
			sleep 2
			alive=no
			pgrep -s "$(cat "$2-l$i.sid")" moq >/dev/null && alive=yes
			stamp "$2 case $name: export bytes $bytes, listener up $alive"
			stop "$2-c$i"
			stop "$2-l$i"
		done
		;;
	b2-x1 | b2-x2)
		arm=${2#b2-}
		[ "$arm" = x1 ] && port=5412 || port=5413
		stop "rx-$arm"
		stamp "b2 $arm receiver stopped"
		sleep 10
		if [ "$arm" = x1 ]; then
			bg rx-x1 "$RX --listener 127.0.0.1:9412 -O ip 127.0.0.1:5412"
		else
			bg rx-x2 "$RX --caller 127.0.0.1:9413 -O ip 127.0.0.1:5413"
		fi
		stamp "b2 $arm receiver restarted"
		for t in 5 15; do
			sleep 5
			alive=no
			pgrep -s "$(cat "$arm.sid")" moq >/dev/null && alive=yes
			stamp "b2 $arm +${t}s exporter up $alive: $(python3 "$HERE/lane-arrival.py" 5 "$port" 2>&1 | cut -c1-120)"
		done
		;;
	b3)
		slt="srt-live-transmit -loglevel:debug"
		# srt-live-transmit prints its URLs, passphrase included.
		redact="2>&1 | sed -uE 's/passphrase=[^&]*/passphrase=<redacted>/g'"
		bg b3-rx "$slt 'srt://:9415?mode=listener&passphrase=$(cat "$PASS")&pbkeylen=32&latency=1000' udp://127.0.0.1:5415 $redact"
		sleep 1
		bg b3-tx "MOQ_SRT_PASSPHRASE=\$(cat $PASS) $CLIENT --broadcast t94.grp export srt --passthrough --connect 'srt://127.0.0.1:9415?streamid=t94-enc' --latency 1s"
		sleep 8
		stamp "b3 caller-mode export: $(python3 "$HERE/lane-arrival.py" 5 5415 2>&1 | cut -c1-120)"
		stop b3-tx
		stop b3-rx
		bg b3l-tx "MOQ_SRT_PASSPHRASE=\$(cat $PASS) $CLIENT --broadcast t94.grp export srt --passthrough --listen 127.0.0.1:9416 --latency 1s"
		sleep 2
		bg b3l-rx "$slt 'srt://127.0.0.1:9416?passphrase=$(cat "$PASS")&pbkeylen=32&latency=1000' udp://127.0.0.1:5416 $redact"
		sleep 8
		stamp "b3 listener-mode export: $(python3 "$HERE/lane-arrival.py" 5 5416 2>&1 | cut -c1-120)"
		stop b3l-rx
		stop b3l-tx
		;;
	*) exit 2 ;;
	esac
	;;
grade)
	{
		for c in a-srt.ts a-grp.ts arms/5410.ts arms/5411.ts arms/5412.ts arms/5413.ts; do
			echo "== $c: $(stat -c %s "$c") B"
			python3 "$HERE/ts-passthrough-identity.py" src.ts "$c" --json "${c//\//-}.identity.json" | tail -4
			echo "continuity: $(tsp -I file "$c" -P continuity -O drop 2>&1 | grep -cE 'missing .* packets|discontinuity')"
		done
		echo "== src.ts: $(stat -c %s src.ts) B, continuity: $(tsp -I file src.ts -P continuity -O drop 2>&1 | grep -cE 'missing .* packets|discontinuity')"
	} >grade.txt 2>&1
	stamp "graded"
	;;
down)
	for f in *.sid; do [ -e "$f" ] && stop "${f%.sid}"; done
	while n=$(sudo iptables -L INPUT -n --line-numbers | awk '/t94/{print $1; exit}') && [ -n "$n" ]; do
		sudo iptables -D INPUT "$n"
	done
	rm -f "$PASS" "$PASS.wrong"
	stamp "down"
	;;
*) exit 2 ;;
esac
