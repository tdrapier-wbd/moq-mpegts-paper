#!/usr/bin/env bash
# T90 Part D: Part B's S1 chains cross-coupled, each the other's priced standby.
#
# Beside Part B's rig, which stays up as the uncoupled control (its S1). Each host runs a relay on
# :4710 and an importer that publishes the broadcast to its own relay (cost 1) and to the other's
# (cost COST); the host's export reads both relays, priced the same way, under `--cluster-standby
# --stitch`, so it reads its own chain's publisher and moves to the other's only when its own is
# lost. The importer reads the host's copy of the feed through a forwarder and exits after 1 s
# without packets, so a publisher whose input stops withdraws.
#
#   primary    relay :4710, forwarder (group -> 127.0.0.1:5521), importer t90.d, leg A (-> SRT 9315)
#   secondary  the same, leg B (-> SRT 9316)
#   tertiary   SRT listeners 9315, 9316 to UDP 5315, 5316; t88-pair-grade.py into OUT/d.jsonl
#
# Usage: PRIV_P=<primary> PRIV_S=<secondary> PRIV_T=<tertiary> BIN=<bin dir> t90-partd.sh primary|secondary|tertiary|down
# Env: OUT (~/t90d), GROUP (239.255.0.1:5000), RATE (25000000), SSRC (538968071), DELAY (2s),
#      FOLLOW (30s), IDLE (2s), COST (100), SRT_LATENCY (500), RESTART_S (2), RX_TIMEOUT_MS (1000).
# Launch under `setsid` as Part B's is; `down` ends the launch's session.
set -euo pipefail

ROLE=${1:?primary|secondary|tertiary|down}
OUT=${OUT:-$HOME/t90d}
GROUP=${GROUP:-239.255.0.1:5000}
RATE=${RATE:-25000000}
SSRC=${SSRC:-538968071}
DELAY=${DELAY:-2s}
FOLLOW=${FOLLOW:-30s}
IDLE=${IDLE:-2s}
COST=${COST:-100}
SRT_LATENCY=${SRT_LATENCY:-500}
RESTART_S=${RESTART_S:-2}
RX_TIMEOUT_MS=${RX_TIMEOUT_MS:-1000}
LINGER=${LINGER:-0s} # import's default, 30s, keeps an ended input's broadcast routed that long
HERE=$(cd "$(dirname "$0")" && pwd)

if [ "$ROLE" = down ]; then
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

# supervise NAME CMD: run CMD until `down`, restarting it RESTART_S after each exit. Stopping the
# supervisor (OUT/NAME.sup) with SIGSTOP holds NAME down once it exits.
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
	for n in 9315 9316; do
		supervise "srt-$n" "exec srt-live-transmit -q 'srt://:$n?mode=listener&latency=$SRT_LATENCY' udp://127.0.0.1:$((n - 4000))"
	done
	supervise grade-d "exec python3 -u '$HERE/t88-pair-grade.py' --a 5315 --b 5316 --header --window-s 5 --interval-s 60 >>'$OUT/d.jsonl'"
	echo "$(now) tertiary up" >>"$OUT/events.txt"
	exit 0
fi

: "${PRIV_P:?}" "${PRIV_S:?}" "${PRIV_T:?}" "${BIN:?}"
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
INSECURE=("${MOQ_DIAL[@]:0:${#MOQ_DIAL[@]}-1}")
{ echo "$(now) $ROLE"; sha256sum "$BIN/moq" "$BIN/moq-relay"; } >>"$OUT/build.txt"
case $ROLE in
primary) SELF=$PRIV_P OTHER=$PRIV_S LEG=a SRT_PORT=9315 RTP_PORT=5415 ;;
secondary) SELF=$PRIV_S OTHER=$PRIV_P LEG=b SRT_PORT=9316 RTP_PORT=5416 ;;
*) echo "unknown role $ROLE" >&2; exit 2 ;;
esac
PEERS="https://$SELF:4710/anon?cost=1,https://$OTHER:4710/anon?cost=$COST"

supervise relay "exec '$BIN/moq-relay' ${RELAY_BIND[*]} $SELF:4710 ${RELAY_TLS[*]} $SELF ${RELAY_AUTH[*]@Q} --quic-idle-timeout $IDLE --quic-congestion-control kbr --log-level warn"
supervise fwd "exec tsp --initial-input-packets 7 -I ip -b 8000000 --local-address 127.0.0.1 $GROUP -O ip 127.0.0.1:5521"
sleep 2
supervise import "tsp -I ip -b 8000000 --receive-timeout $RX_TIMEOUT_MS --local-address 127.0.0.1 5521 -O file - 2>>'$OUT/import.tsp.log' | '$BIN/moq' ${INSECURE[*]} --cluster-connect '$PEERS' --quic-idle-timeout $IDLE --broadcast t90.d import --linger $LINGER ts --passthrough"
sleep 5
supervise "leg-$LEG" "exec '$BIN/moq' ${INSECURE[*]} --cluster-connect '$PEERS' --cluster-standby --quic-idle-timeout $IDLE --broadcast t90.d export ts --passthrough ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} $FOLLOW --stitch --rtp udp://127.0.0.1:$RTP_PORT --rtp-rate $RATE --ssrc $SSRC"
supervise "srt-$LEG" "exec srt-live-transmit -q udp://:$RTP_PORT 'srt://$PRIV_T:$SRT_PORT?latency=$SRT_LATENCY'"
echo "$(now) $ROLE up" >>"$OUT/events.txt"
