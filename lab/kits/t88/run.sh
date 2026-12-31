#!/usr/bin/env bash
# The receive stage the `moq-receiver` service runs: the broadcast from the relay, released as the
# source's own bytes on its own PCR (the passthrough export), sent as UDP by TSDuck, seven packets a
# datagram. Exits when either stage does; systemd restarts it.
# Reads its settings from the environment the unit loads (receiver.env).

set -euo pipefail

: "${RELAY_URL:?}" "${RELAY_FINGERPRINT:?}" "${BROADCAST:?}" "${OUTPUT:?}" "${TOKEN:?}"
DELAY=${DELAY:-2s} PROTOCOL=${PROTOCOL:-moq-lite-07}
# 0.1's settings name moq-lite-07's draft, which `moq` 0.22.11 and later call moq-lite-07.
[ "$PROTOCOL" = moq-lite-07-wip ] && PROTOCOL=moq-lite-07
RELAY_FINGERPRINT=$(tr -d ':' <<<"$RELAY_FINGERPRINT" | tr 'A-F' 'a-f')
# In the environment, out of the process list; on moq-lite-07 the token rides the session's setup,
# not the URL.
export MOQ_CONNECT=$RELAY_URL MOQ_CONNECT_TOKEN=$TOKEN
# Otherwise tsp checks GitHub for a newer TSDuck at each start, an outbound call the receiver has no
# use for, and under the unit's ProtectHome the check aborts with "Internal error" in the journal.
export TSDUCK_NO_VERSION_CHECK=1

moq --connect-version "$PROTOCOL" --connect-tls-fingerprint "$RELAY_FINGERPRINT" \
	--broadcast "$BROADCAST" export ts --passthrough --delay "$DELAY" |
	tsp --realtime --buffer-size-mb 1 --max-input-packets 7 -I file - \
		-P continuity -P bitrate_monitor --periodic-bitrate 10 -O ip "$OUTPUT"
