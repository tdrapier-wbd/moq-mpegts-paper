#!/usr/bin/env bash
# T91 events, from the laptop: after BASE_S of baseline, ROUNDS rounds of EVENTS, GAP_S apart, on the
# shadow's relays (t91-shadow.sh). Before each event the route is sampled on the secondary
# (t91-route.py into OUT/route.jsonl); each event is stamped with the primary's clock into
# OUT/events.txt there.
#
#   restart N   relay N stopped with SIGTERM; its supervisor starts it RESTART_S later
#   kill N      relay N killed with SIGKILL; likewise
#
# Usage: t91-events.sh
# Env: PRIMARY, SECONDARY (moq-primary, moq-secondary), PRIV_P (the primary's private address),
#      OUT (t91, relative to the remote home), SCRIPTS (t91/scripts), BASE_S (900), GAP_S (300),
#      ROUNDS (3), EVENTS ("restart 1,kill 1,restart 2,kill 2").
# shellcheck disable=SC2029 # each remote command is built from local settings
set -euo pipefail

PRIMARY=${PRIMARY:-moq-primary} SECONDARY=${SECONDARY:-moq-secondary}
: "${PRIV_P:?}"
OUT=${OUT:-t91} SCRIPTS=${SCRIPTS:-t91/scripts}
BASE_S=${BASE_S:-900} GAP_S=${GAP_S:-300} ROUNDS=${ROUNDS:-3}
EVENTS=${EVENTS:-restart 1,kill 1,restart 2,kill 2}

log() { echo "$(date -u +%FT%TZ) $*"; }

log "baseline ${BASE_S}s"
sleep "$BASE_S"
for round in $(seq 1 "$ROUNDS"); do
	IFS=, read -ra evs <<<"$EVENTS"
	for ev in "${evs[@]}"; do
		read -r kind n <<<"$ev"
		case $kind in restart) sig=TERM ;; kill) sig=KILL ;; *) echo "event: $ev" >&2; exit 2 ;; esac
		ssh "$SECONDARY" "sudo python3 '$SCRIPTS/t91-route.py' $PRIV_P 4711 4712 >> '$OUT/route.jsonl'"
		ssh "$PRIMARY" "echo \"\$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ) event round=$round $kind relay$n\" >> '$OUT/events.txt'; kill -$sig \$(cat '$OUT/relay$n.pid')"
		log "round $round: $kind relay$n"
		sleep "$GAP_S"
	done
done
ssh "$SECONDARY" "sudo python3 '$SCRIPTS/t91-route.py' $PRIV_P 4711 4712 >> '$OUT/route.jsonl'"
log "events done"
