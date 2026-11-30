#!/usr/bin/env bash
# The receive stage the `moq-receiver` service runs: the broadcast from the relay, re-timed by the
# export, paced to a constant rate and sent as RTP. Exits when either stage does; systemd restarts it.
# Reads its settings from the environment the unit loads (receiver.env).

set -euo pipefail
LIB=$(cd "$(dirname "$0")" && pwd)

: "${RELAY_URL:?}" "${RELAY_FINGERPRINT:?}" "${BROADCAST:?}" "${OUTPUT:?}" "${TOKEN:?}"
RATE=${RATE:-26000000} DELAY=${DELAY:-2s} LATENCY_MS=${LATENCY_MS:-1000} FOLLOW=${FOLLOW:-10s}
RELAY_FINGERPRINT=$(tr -d ':' <<<"$RELAY_FINGERPRINT" | tr 'A-F' 'a-f')
# The token rides the URL in the environment, out of the process list.
sep='?'
[[ $RELAY_URL == *\?* ]] && sep='&'
export MOQ_CONNECT="$RELAY_URL${sep}jwt=$TOKEN"
# Follow a republished source as one programme; builds without --follow take --stitch alone.
follow=(--stitch)
"$LIB/moq" --broadcast x export ts --help 2>&1 | grep -q -- '--follow' && follow=(--follow "$FOLLOW" --stitch)

"$LIB/moq" --connect-tls-fingerprint "$RELAY_FINGERPRINT" \
	--broadcast "$BROADCAST" export ts --delay "$DELAY" "${follow[@]}" |
	"$LIB/mpegts-pacer" "$OUTPUT" "$RATE" --rtp --stream-clock --sequence-seed 0 \
		--stall-ms 1000 --on-stall fail --latency-ms "$LATENCY_MS" --max-latency-ms 8000 \
		--stats-interval-ms 10000
