#!/usr/bin/env bash
# T93 Part B1: a selection under lane 2's export options, in shadow. Lane 2's cross-host shape folded
# onto one host: two relays on loopback, each with an importer publishing to both, on lane 2's build;
# the export, on the candidate build, reads both under `--cluster-standby` (the first preferred) with
# `--delay 2s --follow 10s --stitch` and the selection. Importer a is killed KILL_AT seconds in and
# importer b KILL_B_AT seconds in, each restarted 10 s later: whichever copy the relays serve, one
# kill lands on it. Output OUT/b1.ts; events in OUT/events.log.
#
# Usage: LANE_BIN=<lane 2's bindir> BIN=<candidate bindir> t93-stitch.sh
# Env: OUT (~/t93b), GROUP (239.255.0.1:5000), PORTS (4723 4724), DUR (180), KILL_AT (60), KILL_B_AT (120),
#      SELECT (feed 2's trial selection), VERSION (moq-lite-07, lane 2's).
set -euo pipefail

: "${LANE_BIN:?}" "${BIN:?}"
OUT=${OUT:-$HOME/t93b}
GROUP=${GROUP:-239.255.0.1:5000}
read -r PA PB <<<"${PORTS:-4723 4724}"
DUR=${DUR:-180}
KILL_AT=${KILL_AT:-60}
KILL_B_AT=${KILL_B_AT:-120}
SELECT=${SELECT:---track video --track pid=0x79 --mux-rate 25060160}
VERSION=${VERSION:-moq-lite-07}
mkdir -p "$OUT"
cd "$OUT"
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
{
	cat "$LANE_BIN.sha"
	cat "$BIN.sha"
} >build.txt

C="--connect-tls-insecure --quic-gso=false --connect-version $VERSION --quic-idle-timeout 2s"
RA=https://127.0.0.1:$PA/anon
RB=https://127.0.0.1:$PB/anon
PIDS=()
cleanup() {
	set +e
	for s in "${PIDS[@]}" ${IMP_A:-} ${IMP_B:-}; do pkill -INT -s "$s"; done
	sleep 2
	for s in "${PIDS[@]}" ${IMP_A:-} ${IMP_B:-}; do pkill -KILL -s "$s"; done
	echo "$(now) down" >>events.log
}
trap cleanup EXIT

relay() {
	setsid "$LANE_BIN/moq-relay" --listen "127.0.0.1:$1" --listen-tls-generate localhost --auth-public '' \
		--quic-gso=false --listen-version "$VERSION" --quic-idle-timeout 2s >>"relay-$1.log" 2>&1 </dev/null &
	PIDS+=($!)
}
importer() {
	setsid bash -c "tsp -I ip $GROUP --local-address 127.0.0.1 --buffer-size 16777216 -O file - 2>>tsp-$1.log \
		| '$LANE_BIN/moq' $C --cluster-connect '$RA,$RB' --broadcast t93.b import ts --program 1" \
		>>"import-$1.log" 2>&1 </dev/null &
	echo $!
}

relay "$PA"
relay "$PB"
sleep 2
IMP_A=$(importer a)
IMP_B=$(importer b)
echo "$(now) up" >>events.log
sleep 5
# shellcheck disable=SC2086  # SELECT is a list of options.
setsid "$BIN/moq" $C --cluster-connect "$RA?cost=1,$RB?cost=100" --cluster-standby --broadcast t93.b \
	export ts --delay 2s --follow 10s --stitch $SELECT >b1.ts 2>export.log </dev/null &
EXP=$!
PIDS+=("$EXP")
echo "$(now) export $SELECT" >>events.log
sleep "$KILL_AT"
echo "$(now) kill importer a" >>events.log
pkill -KILL -s "$IMP_A" || true
sleep 10
IMP_A=$(importer a)
echo "$(now) importer a back" >>events.log
sleep $((KILL_B_AT - KILL_AT - 10))
echo "$(now) kill importer b" >>events.log
pkill -KILL -s "$IMP_B" || true
sleep 10
IMP_B=$(importer b)
echo "$(now) importer b back" >>events.log
sleep $((DUR - KILL_B_AT - 10))
if kill -0 "$EXP" 2>/dev/null; then
	echo "$(now) export alive at end" >>events.log
else
	echo "$(now) export exited early" >>events.log
fi
echo "$(now) RUN_DONE" >>events.log
