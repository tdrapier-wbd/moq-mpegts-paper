#!/usr/bin/env bash
# Counts `media skipped upstream` from both TS exports on a clean replay: the clip, paced by its PCR
# (p2o-feed.py), into one loopback relay, out through `export ts --passthrough --delay 2s` and
# `export ts --delay 2s`, each output discarded. Nothing is missing from the input, so every
# warning is the export's own inference. Prints the count per arm and per track.
#
# Usage: skip-replay.sh OUT    env: MOQ (bin dir), CLIP, SECS (600)
#                              RATE (9944000, the clip's b/s by its PCR), MA_IMPORT (extra `import ts`
#                              arguments for the media-aware arm, e.g. `--program 1` as lane 2)

set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?OUT}
MOQ=${MOQ:-$HOME/bin-85af222e-thin} CLIP=${CLIP:-$HOME/contrib-10m.ts} SECS=${SECS:-600}
RATE=${RATE:-9944000} MA_IMPORT=${MA_IMPORT:-}
M=$MOQ/moq R=$MOQ/moq-relay
# shellcheck source=moq-cli-flags.sh
. "$HERE/moq-cli-flags.sh"
moq_cli_detect "$M" "$R"
mkdir -p "$OUT" && cd "$OUT" || exit 1
head -c $((188 * (RATE * SECS / 8 / 188))) "$CLIP" >input.ts
echo "build=$(head -1 "$MOQ.sha" 2>/dev/null || echo unknown) secs=$SECS ma_import=$MA_IMPORT" | tee meta.txt

P=$((20000 + RANDOM % 20000))
URL="https://localhost:$P/anon"
moq_relay_public "[::]:$P" localhost --log-level info
"$R" "${RELAY_ARGV[@]}" >relay.log 2>&1 &
RP=$!
sleep 1
LIMIT=$((SECS + 30))
RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast skip-pt \
	export ts --passthrough --delay 2s >/dev/null 2>pt.export.log &
EP=$!
RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast skip-ma \
	export ts --delay 2s >/dev/null 2>ma.export.log &
MP=$!
sleep 1
python3 "$HERE/p2o-feed.py" input.ts |
	RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast skip-pt \
		import ts --passthrough 2>pt.import.log &
IP=$!
# shellcheck disable=SC2086 # MA_IMPORT is a word list
python3 "$HERE/p2o-feed.py" input.ts |
	RUST_LOG=info timeout $LIMIT "$M" "${MOQ_DIAL[@]}" "$URL" --broadcast skip-ma \
		import ts $MA_IMPORT 2>ma.import.log
wait "$IP"
sleep 8
kill "$EP" "$MP" "$RP" 2>/dev/null
wait 2>/dev/null
rm -f input.ts
for arm in pt ma; do
	printf '%s skips=%s\n' "$arm" "$(grep -c 'skipped upstream' "$arm.export.log")"
	sed -E 's/\x1b\[[0-9;]*m//g' "$arm.export.log" | grep 'skipped upstream' |
		grep -o 'track="[^"]*"' | sort | uniq -c
done | tee counts.txt
