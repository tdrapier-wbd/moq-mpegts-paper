#!/usr/bin/env bash
# T19 measurement 12 (P2-p): the pacer's buffer bound on a real encode. For each arm, the clip,
# paced by its PCR (p2o-feed.py), goes through `import ts --program 1`, one loopback relay and
# `export ts --delay 2s --follow 10s --stitch` as lane 2 runs them; the export's output is kept
# (export.ts) and fed to the pacer at lane 2's settings with the arm's pinned cushion and cap
# (wire.ts, pacer.log). Each arm is graded by t19-ladder-grade.py into grades.jsonl.
#
# Usage: t19-real-encode-ladder.sh OUT
#   env: MOQ (bin dir), PACER, CLIP, RATE (26000000), CLOCK (stream, as lane 2; or media),
#        ARMS ("name:cushion_ms:cap_ms[:clock] ..."; default the control then the ladder),
#        RECORD (1: ts-tap-recorder.py between the tee and the pacer)

set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?OUT}
MOQ=${MOQ:-$HOME/bin-cd560bde-thin} PACER=${PACER:-$HOME/bin-pacer-b1def85/mpegts-pacer}
CLIP=${CLIP:-$HOME/live300.ts} RATE=${RATE:-26000000} CLOCK=${CLOCK:-stream} RECORD=${RECORD:-0}
ARMS=${ARMS:-"control:1000:8000 r2.0:250:366 r2.5:250:457 r3.0:250:549 r3.6:250:658 r5.0:250:915"}
M=$MOQ/moq R=$MOQ/moq-relay
clock_args() {
	case $1 in
	stream) clock=(--stream-clock --sequence-seed 0 --track-clock) ;;
	media) clock=() ;;
	*) echo "clock must be stream or media, not $1" >&2; exit 2 ;;
	esac
}
clock_args "$CLOCK"
export MOQ_CONNECT_VERSION=moq-lite-07-wip MOQ_LISTEN_VERSION=moq-lite-07-wip
# shellcheck source=moq-cli-flags.sh
. "$HERE/moq-cli-flags.sh"
moq_cli_detect "$M" "$R"
mkdir -p "$OUT" || exit 1
echo "moq=$(head -1 "$MOQ.sha" 2>/dev/null) pacer=$(head -1 "$(dirname "$PACER").sha" 2>/dev/null)" \
	"clip=$(basename "$CLIP") rate=$RATE clock=$CLOCK record=$RECORD arms=$ARMS" | tee "$OUT/meta.txt"

for spec in $ARMS; do
	IFS=: read -r name cushion cap arm_clock <<<"$spec"
	clock_args "${arm_clock:-$CLOCK}"
	D=$OUT/$name
	rm -rf "$D" && mkdir -p "$D"
	P=$((20000 + RANDOM % 20000))
	URL="https://localhost:$P/anon"
	moq_relay_public "[::]:$P" localhost --log-level warn
	"$R" "${RELAY_ARGV[@]}" >"$D/relay.log" 2>&1 &
	RP=$!
	sleep 1
	mkfifo "$D/export.fifo"
	"$M" "${MOQ_DIAL[@]}" "$URL" --broadcast lane export ts --delay 2s --follow 10s --stitch \
		>"$D/export.fifo" 2>"$D/export.log" &
	XP=$!
	tee "$D/export.ts" <"$D/export.fifo" |
		if [ "$RECORD" = 1 ]; then python3 "$HERE/ts-tap-recorder.py" "$D" 2>"$D/recorder.log"; else cat; fi |
		"$PACER" - "$RATE" ${clock[@]+"${clock[@]}"} \
			--latency-ms "$cushion" --max-latency-ms "$cap" --stall-ms 5000 --on-stall continue \
			--stats-interval-ms 1000 >"$D/wire.ts" 2>"$D/pacer.log" &
	PP=$!
	sleep 1
	echo "$(date -u +%T) $name cushion=$cushion cap=$cap clock=${arm_clock:-$CLOCK}"
	python3 "$HERE/p2o-feed.py" "$CLIP" |
		"$M" "${MOQ_DIAL[@]}" "$URL" --broadcast lane import ts --program 1 2>"$D/import.log"
	sleep 3
	kill "$XP" 2>/dev/null
	wait "$XP" 2>/dev/null
	( sleep 30; kill "$PP" 2>/dev/null ) &
	KP=$!
	wait "$PP" 2>/dev/null
	kill "$KP" 2>/dev/null
	kill "$RP" 2>/dev/null
	wait "$RP" 2>/dev/null
	rm -f "$D/export.fifo"
	left=$(pgrep -f "localhost:$P" | wc -l | tr -d ' ')
	[ "$left" = 0 ] || { echo "$name: $left processes left on port $P; stopping" >&2; exit 1; }
	for f in export.ts wire.ts; do
		[ $(($(wc -c <"$D/$f") % 188)) = 0 ] || echo "$name: $f is not whole packets" >&2
	done
	python3 "$HERE/t19-ladder-grade.py" "$D" "$RATE" | tee -a "$OUT/grades.jsonl"
done
