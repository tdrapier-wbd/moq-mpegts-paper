#!/usr/bin/env bash
# T92's reproduction: a passthrough export switched to a second importer's copy and straight back to
# the first's, on one relay. Importer A publishes the group throughout; each round starts importer B
# (the newest announcement takes the release), stops it with SIGINT a dwell after its take-over, and
# waits GAP_S. The export (lane 3's options) goes to t91-meter.py; grade with
# t92-switchback-grade.py OUT.
#
# Usage: PRIV=<host private address> BIN=<bin dir> t92-switchback.sh   (under setsid; foreground)
# Env: OUT (~/t92r), GROUP (239.255.0.1:5000), PORT (4716), DWELLS ("0.5 0.5 1 1 2 2 5 5 10 10"),
#      GAP_S (25), BASE_S (20), CAPTURE (set: the export also to OUT/capture.ts).
set -euo pipefail

: "${PRIV:?}" "${BIN:?}"
OUT=${OUT:-$HOME/t92r}
GROUP=${GROUP:-239.255.0.1:5000}
PORT=${PORT:-4716}
DWELLS=${DWELLS:-0.5 0.5 1 1 2 2 5 5 10 10}
GAP_S=${GAP_S:-25}
BASE_S=${BASE_S:-20}
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
CLIENT=("$BIN/moq" "${MOQ_DIAL[@]}" "https://$PRIV:$PORT/anon" --quic-idle-timeout 2s)
TAKE="took over the release"
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }

rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"
sha256sum "$BIN/moq" "$BIN/moq-relay" >build.txt
cleanup() {
	pkill -f -- "--broadcast t92r.pt" 2>/dev/null || true
	[ -n "${RELAY:-}" ] && kill "$RELAY" 2>/dev/null || true
}
trap cleanup EXIT

"$BIN/moq-relay" "${RELAY_BIND[@]}" "$PRIV:$PORT" "${RELAY_TLS[@]}" "$PRIV" "${RELAY_AUTH[@]}" \
	--quic-idle-timeout 2s --log-level warn >relay.log 2>&1 &
RELAY=$!
sleep 2
# importer NAME: the group into an import of t92r.pt; $! is the import.
importer() {
	tsp -I ip "$GROUP" --local-address 127.0.0.1 --buffer-size 16777216 -O file - 2>>"$1.tsp.log" |
		"${CLIENT[@]}" --broadcast t92r.pt import ts --passthrough >>"$1.log" 2>&1 &
}
importer a
sleep 3
"${CLIENT[@]}" --broadcast t92r.pt export ts --passthrough "${MOQ_LAT[@]}" 2s "${MOQ_FOLLOW[@]}" 30s --stitch 2>export.log |
	{ if [ -n "${CAPTURE:-}" ]; then tee capture.ts; else cat; fi; } |
	python3 -u "$HERE/t91-meter.py" --name x --out x.jsonl &
sleep "$BASE_S"

round=0
for dwell in $DWELLS; do
	round=$((round + 1))
	n=$(grep -c "$TAKE" export.log || true)
	importer b
	b=$!
	echo "$(now) round=$round dwell=$dwell b-start" >>events.txt
	if ! timeout 15 bash -c "until [ \$(grep -c '$TAKE' export.log) -gt $n ]; do sleep 0.02; done"; then
		echo "$(now) round=$round no-takeover" >>events.txt
	fi
	sleep "$dwell"
	kill -INT "$b"
	echo "$(now) round=$round b-stop" >>events.txt
	sleep "$GAP_S"
done
echo "$(now) done" >>events.txt
