#!/usr/bin/env bash
# T90 Part B: an ST 2022-7 pair of the live feed from the export's own RTP, handed off over SRT.
#
# Two scenarios run at once, each a pair of legs graded on the tertiary:
#   S1  each relay imports its own host's SRT copy of the feed (the chains share only the source)
#   S2  the primary's copy imported twice, once into each relay (the chains share one SRT session)
# Each leg is an export of a test relay's broadcast sending RTP to loopback, carried to the tertiary by
# `srt-live-transmit`, one RTP datagram per SRT packet, as the hand-off to the receiving site is.
#
#   primary    relay :4700, import of its copy as t90.s1 (own relay) and t90.s2 (the secondary's),
#              legs A1 (t90.s1 -> SRT 9311) and A2 (t90.s1 -> SRT 9313)
#   secondary  relay :4700, import of its copy as t90.s1, legs B1 (t90.s1 -> 9312), B2 (t90.s2 -> 9314)
#   tertiary   SRT listeners 9311-9314 to UDP 5311-5314; t88-pair-grade.py on 5311/5312 (S1) and
#              5313/5314 (S2), one JSON line a minute into OUT/s1.jsonl and OUT/s2.jsonl
#
# Usage: PRIV_P=<primary> PRIV_S=<secondary> PRIV_T=<tertiary> BIN=<bin dir> t90-partb.sh primary|secondary|tertiary|down
# Env: OUT (~/t90b), GROUP (239.255.0.1:5000), RATE (25000000), SSRC (538968071), DELAY (2s),
#      FOLLOW (30s), IDLE (2s, every client's and relay's QUIC idle timeout), SRT_LATENCY (500 ms),
#      RESTART_S (2). Each stage restarts RESTART_S after it exits; `down` stops this host's stages.
# Launch under `setsid` (`setsid nohup env … t90-partb.sh ROLE >OUT/launch.log 2>&1 </dev/null &`):
# `down` ends the launch's session.
set -euo pipefail

ROLE=${1:?primary|secondary|tertiary|down}
OUT=${OUT:-$HOME/t90b}
GROUP=${GROUP:-239.255.0.1:5000}
RATE=${RATE:-25000000}
SSRC=${SSRC:-538968071}
DELAY=${DELAY:-2s}
FOLLOW=${FOLLOW:-30s}
IDLE=${IDLE:-2s}
SRT_LATENCY=${SRT_LATENCY:-500}
RESTART_S=${RESTART_S:-2}
HERE=$(cd "$(dirname "$0")" && pwd)

if [ "$ROLE" = down ]; then # every stage runs in the session `setsid` gave the launch
	touch "$OUT/stop"
	sid=$(cat "$OUT/sid")
	pkill -TERM -s "$sid" || true
	sleep 2
	pkill -KILL -s "$sid" || true
	exit 0
fi

mkdir -p "$OUT"
rm -f "$OUT/stop"
ps -o sid= $$ | tr -d ' ' >"$OUT/sid"
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }

# supervise NAME CMD: run CMD until `down`, restarting it RESTART_S after each exit.
supervise() {
	local name=$1 cmd=$2
	(
		set +e
		while [ ! -e "$OUT/stop" ]; do
			bash -c "echo \$\$ > '$OUT/$name.pid'; $cmd" >>"$OUT/$name.log" 2>&1
			echo "exit $? $(now)" >>"$OUT/$name.exits"
			[ -e "$OUT/stop" ] || sleep "$RESTART_S"
		done
	) </dev/null &
	echo $! >"$OUT/$name.sup"
}

if [ "$ROLE" = tertiary ]; then
	for n in 9311 9312 9313 9314; do
		supervise "srt-$n" "exec srt-live-transmit -q 'srt://:$n?mode=listener&latency=$SRT_LATENCY' udp://127.0.0.1:$((n - 4000))"
	done
	supervise grade-s1 "exec python3 -u '$HERE/t88-pair-grade.py' --a 5311 --b 5312 --header --window-s 5 --interval-s 60 >>'$OUT/s1.jsonl'"
	supervise grade-s2 "exec python3 -u '$HERE/t88-pair-grade.py' --a 5313 --b 5314 --header --window-s 5 --interval-s 60 >>'$OUT/s2.jsonl'"
	echo "$(now) tertiary up" >>"$OUT/events.txt"
	exit 0
fi

: "${PRIV_P:?}" "${PRIV_S:?}" "${PRIV_T:?}" "${BIN:?}"
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
{ echo "$(now) $ROLE"; sha256sum "$BIN/moq" "$BIN/moq-relay"; } >>"$OUT/build.txt"
case $ROLE in primary) SELF=$PRIV_P ;; secondary) SELF=$PRIV_S ;; *) echo "unknown role $ROLE" >&2; exit 2 ;; esac

supervise relay "exec '$BIN/moq-relay' ${RELAY_BIND[*]} $SELF:4700 ${RELAY_TLS[*]} $SELF ${RELAY_AUTH[*]@Q} --quic-idle-timeout $IDLE --quic-congestion-control kbr --log-level warn"
sleep 2
importer() { # $1 name, $2 relay address, $3 broadcast
	supervise "import-$1" "tsp --initial-input-packets 7 -I ip -b 8000000 --local-address 127.0.0.1 $GROUP -O file - 2>>'$OUT/import-$1.tsp.log' | '$BIN/moq' ${MOQ_DIAL[*]} 'https://$2:4700/anon' --quic-idle-timeout $IDLE --broadcast '$3' import ts --passthrough"
}
leg() { # $1 name, $2 broadcast, $3 local RTP port, $4 tertiary SRT port
	supervise "leg-$1" "exec '$BIN/moq' ${MOQ_DIAL[*]} 'https://$SELF:4700/anon' --quic-idle-timeout $IDLE --broadcast '$2' export ts --passthrough ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} $FOLLOW --stitch --rtp udp://127.0.0.1:$3 --rtp-rate $RATE --ssrc $SSRC"
	supervise "srt-$1" "exec srt-live-transmit -q udp://:$3 'srt://$PRIV_T:$4?latency=$SRT_LATENCY'"
}
if [ "$ROLE" = primary ]; then
	importer s1 "$PRIV_P" t90.s1
	importer s2 "$PRIV_S" t90.s2
	sleep 5
	leg a1 t90.s1 5411 9311
	leg a2 t90.s1 5413 9313
else
	importer s1 "$PRIV_S" t90.s1
	sleep 5
	leg b1 t90.s1 5412 9312
	leg b2 t90.s2 5414 9314
fi
echo "$(now) $ROLE up" >>"$OUT/events.txt"
