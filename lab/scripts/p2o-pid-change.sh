#!/usr/bin/env bash
# P2-o: a mid-stream PID and PCR-PID change on real coded video through both MoQ lanes. The clip's
# first SECS seconds; from half way, p2o-fixture.py raises the PMT a version naming NEWPID for the
# video PID (which carries the PCR), then moves the video to it at its next PES. The same span
# unchanged is the control. Each input, fed at its rate onto one loopback relay, reaches two arms,
# each from its own p2o-feed.py, which paces by the PCR on whichever PID carries it:
#   passthrough   import ts --passthrough -> export ts --passthrough --delay 2s       -> p.ts
#   media-aware   import ts -> export ts --delay 2s -> pacer --stream-clock PACE      -> m.ts
# Grade with p2o-grade.py OUT.
#
# Usage: p2o-pid-change.sh OUT    env: MOQ (bin dir), PACER, CLIP, RATE (9944000, the clip's b/s by its PCR),
#                                      SECS (120), PACE (11000000), VPID (0x006F), NEWPID (0x0091)

set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?OUT}
MOQ=${MOQ:-$HOME/bin-85af222e-thin} PACER=${PACER:-$HOME/mpegts-pacer/target/release/mpegts-pacer}
CLIP=${CLIP:-$HOME/contrib-10m.ts} RATE=${RATE:-9944000} SECS=${SECS:-120} PACE=${PACE:-11000000}
VPID=${VPID:-0x006F} NEWPID=${NEWPID:-0x0091}
M=$MOQ/moq R=$MOQ/moq-relay
# shellcheck source=moq-cli-flags.sh
. "$HERE/moq-cli-flags.sh"
moq_cli_detect "$M" "$R"
mkdir -p "$OUT" && cd "$OUT" || exit 1

TOTAL=$((RATE * SECS / 8 / 188)) SPLIT=$((RATE * SECS / 16 / 188))
head -c $((188 * TOTAL)) "$CLIP" >control.ts
python3 "$HERE/p2o-fixture.py" control.ts fixture.ts "$SPLIT" --vpid "$VPID" --newpid "$NEWPID" | tee fixture.txt
echo "build=$(head -1 "$MOQ.sha" 2>/dev/null || echo unknown) pacer=$("$PACER" --version 2>&1 | head -1) secs=$SECS split_packet=$SPLIT vpid=$VPID newpid=$NEWPID" | tee meta.txt

for input in control fixture; do
	mkdir -p "$input"
	P=$((20000 + RANDOM % 20000))
	URL="https://localhost:$P/anon"
	moq_relay_public "[::]:$P" localhost --log-level info
	"$R" "${RELAY_ARGV[@]}" >"$input/relay.log" 2>&1 &
	RP=$!
	sleep 1
	LIMIT=$((SECS + 30))
	RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast "p2o-pt-$input" \
		export ts --passthrough --delay 2s >"$input/p.ts" 2>"$input/p.export.log" &
	EP=$!
	RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast "p2o-ma-$input" \
		export ts --delay 2s 2>"$input/m.export.log" |
		timeout $LIMIT "$PACER" - "$PACE" --stream-clock --latency-ms 1000 >"$input/m.ts" 2>"$input/pacer.log" &
	MP=$!
	sleep 1
	python3 "$HERE/p2o-feed.py" "$input.ts" |
		RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast "p2o-pt-$input" \
			import ts --passthrough 2>"$input/p.import.log" &
	IP=$!
	python3 "$HERE/p2o-feed.py" "$input.ts" |
		RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast "p2o-ma-$input" \
			import ts 2>"$input/m.import.log"
	wait "$IP"
	sleep 8
	kill "$EP" "$MP" 2>/dev/null
	wait "$EP" "$MP" 2>/dev/null
	kill "$RP" 2>/dev/null
	wait 2>/dev/null
	ls -la "$input"/*.ts | awk '{print $5, $9}'
done
