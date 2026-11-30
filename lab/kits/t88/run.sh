#!/usr/bin/env bash
# The receive stage the `moq-receiver` service runs: the broadcast from the relay, re-timed by the
# export (MODE=media-aware) or released as the source's own bytes (MODE=passthrough), paced to a
# constant rate and sent as RTP. Exits when either stage does; systemd restarts it.
# Reads its settings from the environment the unit loads (receiver.env).

set -euo pipefail
LIB=$(cd "$(dirname "$0")" && pwd)

: "${RELAY_URL:?}" "${RELAY_FINGERPRINT:?}" "${BROADCAST:?}" "${OUTPUT:?}" "${TOKEN:?}"
RATE=${RATE:-26000000} DELAY=${DELAY:-2s} LATENCY_MS=${LATENCY_MS:-1000} FOLLOW=${FOLLOW:-10s}
MODE=${MODE:-media-aware} SSRC=${SSRC:-538968071} PROTOCOL=${PROTOCOL:-moq-lite-07-wip}
RELAY_FINGERPRINT=$(tr -d ':' <<<"$RELAY_FINGERPRINT" | tr 'A-F' 'a-f')
# The token rides the URL in the environment, out of the process list.
sep='?'
[[ $RELAY_URL == *\?* ]] && sep='&'
export MOQ_CONNECT="$RELAY_URL${sep}jwt=$TOKEN"
case $MODE in
media-aware)
	# Follow a republished source as one programme; builds without --follow take --stitch alone.
	export_args=(--stitch)
	"$LIB/moq" --broadcast x export ts --help 2>&1 | grep -q -- '--follow' &&
		export_args=(--follow "$FOLLOW" --stitch)
	;;
passthrough) export_args=(--passthrough) ;;
*)
	echo "MODE must be media-aware or passthrough, not $MODE" >&2
	exit 2
	;;
esac

"$LIB/moq" --connect-version "$PROTOCOL" --connect-tls-fingerprint "$RELAY_FINGERPRINT" \
	--broadcast "$BROADCAST" export ts --delay "$DELAY" "${export_args[@]}" |
	"$LIB/mpegts-pacer" "$OUTPUT" "$RATE" --rtp --ssrc "$SSRC" --stream-clock --sequence-seed 0 \
		--stall-ms 1000 --on-stall fail --latency-ms "$LATENCY_MS" --max-latency-ms 8000 \
		--stats-interval-ms 10000
