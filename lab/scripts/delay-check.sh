#!/usr/bin/env bash
# The TS export's `--delay` on one build: a live source published twice (media-aware `ma`,
# passthrough `pt`), then exports joining it mid-stream, one at a time, each for SECS. Per export:
# time from start to its first byte, bytes, the rate over the last 10 s and TSDuck's continuity
# reports; for passthrough, the release clock's last margin. Run it on two builds and compare.
#
#   BIN=<bin dir> [CLIP=~/contrib-10m.ts] [SECS=30] [OUT=~/delay-<basename>] delay-check.sh

set -uo pipefail
: "${BIN:?bin dir}"
HERE=$(cd "$(dirname "$0")" && pwd)
CLIP=${CLIP:-$HOME/contrib-10m.ts} SECS=${SECS:-30}
OUT=${OUT:-$HOME/delay-$(basename "$BIN")}
PORT=4752
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
CLIENT=("$BIN/moq" --connect-tls-insecure "${MOQ_GSO[@]}" --connect "https://127.0.0.1:$PORT/anon")
mkdir -p "$OUT" && : >"$OUT/summary.txt"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null' EXIT

moq_relay_public "127.0.0.1:$PORT" localhost --log-level warn
"$BIN/moq-relay" "${RELAY_ARGV[@]}" >"$OUT/relay.log" 2>&1 &
pids+=($!)
sleep 2
for b in ma pt; do
	x=()
	[ $b = pt ] && x=(--passthrough)
	tsp -I file --infinite "$CLIP" -P regulate -O file - 2>/dev/null |
		"${CLIENT[@]}" --broadcast $b import ts "${x[@]}" >"$OUT/pub-$b.log" 2>&1 &
	pids+=($!)
done
sleep 8

cat >"$OUT/first-byte.py" <<'EOF'
import sys, time
t0 = float(sys.argv[1]); first = None; n = 0
inp, out = sys.stdin.buffer, sys.stdout.buffer
while True:
    b = inp.read1(65536)
    if not b:
        break
    if first is None:
        first = time.time() - t0
    n += len(b)
    out.write(b)
print(f"first_byte_s={first if first is None else round(first, 2)} bytes={n}", file=sys.stderr)
EOF

while read -r name bc args; do
	t0=$(date +%s.%N)
	# shellcheck disable=SC2086
	timeout "$SECS" "${CLIENT[@]}" --broadcast "$bc" export ts $args 2>"$OUT/$name.log" |
		python3 "$OUT/first-byte.py" "$t0" 2>"$OUT/$name.fb" |
		TSDUCK_NO_VERSION_CHECK=1 tsp -I file - -P continuity -P bitrate_monitor --periodic-bitrate 10 -O drop \
			>"$OUT/$name.tsp" 2>&1
	rate=$(grep -oE 'TS bitrate: [0-9,]+' "$OUT/$name.tsp" | tail -1 | grep -oE '[0-9,]+$')
	margin=$(sed -E 's/\x1b\[[0-9;]*m//g' "$OUT/$name.log" | grep -oE 'margin_ms=Some\([0-9]+\)' | tail -1 | grep -oE '[0-9]+')
	err=$(sed -E 's/\x1b\[[0-9;]*m//g' "$OUT/$name.log" | grep -E '^Error|ERROR' | head -1 | cut -c1-120)
	printf '%-10s %s rate=%s cc=%s margin_ms=%s %s\n' "$name" "$(cat "$OUT/$name.fb")" "${rate:-none}" \
		"$(grep -c 'continuity:' "$OUT/$name.tsp")" "${margin:--}" "$err" | tee -a "$OUT/summary.txt"
done <<'EOF'
pt-2s      pt --passthrough --delay 2s
pt-auto    pt --passthrough
ma-2s      ma --delay 2s
ma-500ms   ma --delay 500ms
ma-auto    ma
EOF
echo "DELAY_CHECK_DONE $(head -1 "$BIN.sha" 2>/dev/null)" | tee -a "$OUT/summary.txt"
