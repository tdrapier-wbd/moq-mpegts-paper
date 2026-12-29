#!/usr/bin/env bash
# T90 Part D's `stall` on one host (moq#12326): two relays, two importers of one source, each
# publishing to its own relay (cost 1) and the other's (cost COST), and leg A's export reading both
# under `--cluster-standby --stitch`, as Part D's chains A and B. After REST_S, importer A's reader
# (`tsp`) is held with SIGSTOP for STALL_S, a publisher connected and silent, then resumed.
# The export's RTP goes to a UDP logger that records each gap over GAP_MS in OUT/gaps.txt and the
# bytes of each second in OUT/rate.txt.
#
# Usage: BIN=<bin dir> t90-stall1.sh   (foreground; REST_S + STALL_S + AFTER_S + ~15 s)
# Env: OUT (~/t90s), CLIP (~/contrib-10m.ts), GROUP (239.255.90.1:5000), COST (100), DELAY (2s),
#      FOLLOW (30s), IDLE (2s), REST_S (60), STALL_S (60), AFTER_S (60), GAP_MS (200).
set -uo pipefail

: "${BIN:?bin dir}"
OUT=${OUT:-$HOME/t90s}
CLIP=${CLIP:-$HOME/contrib-10m.ts}
GROUP=${GROUP:-239.255.90.1:5000}
COST=${COST:-100}
DELAY=${DELAY:-2s}
FOLLOW=${FOLLOW:-30s}
IDLE=${IDLE:-2s}
REST_S=${REST_S:-60}
STALL_S=${STALL_S:-60}
AFTER_S=${AFTER_S:-60}
GAP_MS=${GAP_MS:-200}
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
INSECURE=("${MOQ_DIAL[@]:0:${#MOQ_DIAL[@]}-1}")

rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT" || exit 1
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
stamp() { echo "$(now) $*" | tee -a events.txt; }
bg() {
	local name=$1
	shift
	setsid bash -c "$*" >"$name.log" 2>&1 </dev/null &
	echo $! >"$name.sid"
}
cleanup() {
	[ -n "${READER:-}" ] && kill -CONT "$READER" 2>/dev/null
	for s in *.sid; do
		[ -e "$s" ] || continue
		pkill -INT -s "$(cat "$s")" 2>/dev/null
	done
	sleep 1
	for s in *.sid; do
		[ -e "$s" ] || continue
		pkill -KILL -s "$(cat "$s")" 2>/dev/null
		rm -f "$s"
	done
}
trap cleanup EXIT

{
	moq_record_build "$BIN/moq" "$BIN/moq-relay" || true
	cat "$BIN.sha"
} >build.txt

for p in 4710 4711; do
	moq_relay_public "127.0.0.1:$p" localhost --quic-idle-timeout "$IDLE" --log-level warn
	bg "relay-$p" "$(printf '%q ' "$BIN/moq-relay" "${RELAY_ARGV[@]}")"
done
bg source "tsp -I file $CLIP -P regulate -O ip $GROUP --local-address 127.0.0.1"
sleep 2
A="https://127.0.0.1:4710/anon?cost=1,https://127.0.0.1:4711/anon?cost=$COST"
B="https://127.0.0.1:4711/anon?cost=1,https://127.0.0.1:4710/anon?cost=$COST"
# importer NAME PEERS: the group through a reader of its own into an import publishing to PEERS.
importer() {
	bg "import-$1" "tsp -I ip -b 8000000 --local-address 127.0.0.1 $GROUP -O file - 2>>import-$1.tsp.log | $BIN/moq ${INSECURE[*]} --cluster-connect '$2' --quic-idle-timeout $IDLE --broadcast t90.s import --linger 0s ts --passthrough"
}
importer a "$A"
importer b "$B"
sleep 5
python3 -u -c '
import socket, sys, time
port, gap_ms = int(sys.argv[1]), float(sys.argv[2])
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16 << 20)
s.bind(("127.0.0.1", port))
gaps, rate = open("gaps.txt", "w", buffering=1), open("rate.txt", "w", buffering=1)
last, sec, nbytes = None, int(time.time()), 0
while True:
    n = len(s.recv(65536))
    t = time.time()
    if last is not None and (t - last) * 1000 > gap_ms:
        gaps.write("%.3f %.3f %.3f\n" % (last, t, t - last))
    last = t
    if int(t) != sec:
        rate.write("%d %d\n" % (sec, nbytes))
        sec, nbytes = int(t), 0
    nbytes += n
' 5415 "$GAP_MS" >logger.log 2>&1 &
echo $! >logger.pid
bg leg-a "$BIN/moq ${INSECURE[*]} --cluster-connect '$A' --cluster-standby --quic-idle-timeout $IDLE --broadcast t90.s export ts --passthrough ${MOQ_LAT[*]} $DELAY ${MOQ_FOLLOW[*]} $FOLLOW --stitch --rtp udp://127.0.0.1:5415 --rtp-rate 9945951 --ssrc 538968071"
stamp "up"
sleep "$REST_S"

READER=$(pgrep -s "$(cat import-a.sid)" -x tsp)
kill -STOP "$READER"
stamp "stall start: importer a's reader $READER stopped"
sleep "$STALL_S"
kill -CONT "$READER"
stamp "stall end"
sleep "$AFTER_S"
stamp "done"
kill "$(cat logger.pid)" 2>/dev/null
