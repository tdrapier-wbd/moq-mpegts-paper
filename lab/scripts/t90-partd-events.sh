#!/usr/bin/env bash
# T90 Part D events: on chain A (the primary), then chain B (the secondary), GAP_S apart, each element
# held down HOLD_S before it returns, on the coupled rig (t90-partd.sh, D) and the uncoupled control
# (t90-partb.sh's S1, C) at once. Each event is stamped with the host's clock into D/events.txt.
#
#   input   the importer's input stopped: D's forwarder and C's importer `tsp`, SIGSTOP
#   import  the importer killed, its supervisor stopped so it stays down
#   relay   the relay killed, likewise
#   hang    the relay stopped with SIGSTOP, its sessions open
#   chain   import and relay together, standing in for a lost site
#   stall   the importer's reader (`tsp`) stopped with SIGSTOP: the importer stays up and sends nothing
#
# Usage, from the laptop: t90-partd-events.sh run [REST_S]   (waits REST_S, default 0, then runs EVENTS)
#        on a host:       t90-partd-events.sh event NAME HOLD_S
# Env: PRIMARY, SECONDARY (moq-primary, moq-secondary), D (t90d), C (t90b), GAP_S (600), HOLD_S (300),
#      EVENTS (input import relay hang chain), HOST_SCRIPT (the hosts' copy, t90d-scripts/t90-partd-events.sh)
set -euo pipefail

MODE=${1:?run|event}
D=${D:-t90d} C=${C:-t90b} # relative to the remote home

stamp() { echo "$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ) event $*" >>"$D/events.txt"; }
child() { pgrep -P "$(cat "$1")" -f "$2"; }

if [ "$MODE" = event ]; then
	name=${2:?NAME} hold=${3:?HOLD_S}
	importer() { # $1 STOP|CONT, $2 kill|""
		kill "-$1" "$(cat "$D/import.sup")" "$(cat "$C/import-s1.sup")"
		if [ "${2:-}" = kill ]; then
			pkill -9 -P "$(cat "$D/import.pid")" -f 'import ts' || true
			pkill -9 -P "$(cat "$C/import-s1.pid")" -f 'import ts' || true
		fi
	}
	relay() { # $1 STOP|CONT, $2 kill|""
		kill "-$1" "$(cat "$D/relay.sup")" "$(cat "$C/relay.sup")"
		[ "${2:-}" = kill ] && kill -9 "$(cat "$D/relay.pid")" "$(cat "$C/relay.pid")"
		return 0
	}
	stamp "$name start"
	case $name in
	input) kill -STOP "$(cat "$D/fwd.pid")" "$(child "$C/import-s1.pid" '^tsp')" ;;
	import) importer STOP kill ;;
	relay) relay STOP kill ;;
	hang) kill -STOP "$(cat "$D/relay.pid")" "$(cat "$C/relay.pid")" ;;
	chain) importer STOP kill; relay STOP kill ;;
	stall) kill -STOP "$(child "$D/import.pid" '^tsp')" "$(child "$C/import-s1.pid" '^tsp')" ;;
	*) echo "unknown event $name" >&2; exit 2 ;;
	esac
	sleep "$hold"
	case $name in
	input) kill -CONT "$(cat "$D/fwd.pid")" "$(child "$C/import-s1.pid" '^tsp')" ;;
	import) importer CONT ;;
	relay) relay CONT ;;
	hang) kill -CONT "$(cat "$D/relay.pid")" "$(cat "$C/relay.pid")" ;;
	chain) importer CONT; relay CONT ;;
	stall) kill -CONT "$(child "$D/import.pid" '^tsp')" "$(child "$C/import-s1.pid" '^tsp')" ;;
	esac
	stamp "$name end"
	exit 0
fi

[ "$MODE" = run ] || { echo "usage: $0 run [REST_S] | event NAME HOLD_S" >&2; exit 2; }
PRIMARY=${PRIMARY:-moq-primary} SECONDARY=${SECONDARY:-moq-secondary}
GAP_S=${GAP_S:-600} HOLD_S=${HOLD_S:-300} EVENTS=${EVENTS:-input import relay hang chain}
HOST_SCRIPT=${HOST_SCRIPT:-t90d-scripts/t90-partd-events.sh}
sleep "${2:-0}"
for host in "$PRIMARY" "$SECONDARY"; do
	for ev in $EVENTS; do
		echo "$(date -u +%H:%M:%SZ) $host $ev"
		# shellcheck disable=SC2029
		ssh "$host" "setsid bash $HOST_SCRIPT event $ev $HOLD_S >>$D/events.log 2>&1 </dev/null &" </dev/null
		sleep "$GAP_S"
	done
done
echo "done $(date -u +%Y-%m-%dT%H:%M:%SZ)"
