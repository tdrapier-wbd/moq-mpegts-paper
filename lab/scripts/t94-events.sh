#!/usr/bin/env bash
# T94's driver, from the laptop: set up both hosts, run the steady state on the tertiary
# (detached there, so a dropped session cannot end it), then the events: the import's caller
# restart (A2) and stale-session reconnect (A3), stream IDs (A4), import encryption (A5), the
# export's receiver restarts (B2) and export encryption (B3); then tear down and grade. Each step
# is stamped on the tertiary; the primary's source steps also on the primary.
#
# Usage: tmux new-session -d -s t94 'caffeinate -i bash lab/scripts/t94-events.sh > ~/t94-run.log 2>&1'
# Env: BIN (the tertiary's bin dir, default ~/bin-ee65af9d), STEADY (1200), EVENTS (1; 0 runs the
#      steady state alone)
set -uo pipefail

BIN=${BIN:-'$HOME/bin-ee65af9d'}
STEADY=${STEADY:-1200}
EVENTS=${EVENTS:-1}
rig() { ssh "moq-$1" "BIN=$BIN STEADY=$STEADY bash ~/t94-scripts/t94-srt.sh ${*:2}"; }
note() { rig tertiary event note "'$*'"; }

rig tertiary ingest || exit 1
rig primary source up || exit 1
sleep 8
rig tertiary arms || exit 1
sleep 20
ssh moq-tertiary "cd ~/t94 && BIN=$BIN STEADY=$STEADY setsid nohup bash ~/t94-scripts/t94-srt.sh steady >steady.log 2>&1 </dev/null &"
until ssh moq-tertiary "timeout $((STEADY + 300)) bash -c 'tail -n +1 -F ~/t94/steady.log | grep -qm1 STEADY_DONE'"; do
	sleep 5
done

if [ "$EVENTS" = 0 ]; then
	rig primary source down
	rig tertiary down
	rig tertiary grade
	echo T94_DONE
	exit 0
fi

rig primary source stop-srt a
note a2 caller stopped
sleep 10
rig primary source start-srt b
note a2 caller restarted
sleep 40

port=$(rig primary source port-srt b)
rig tertiary event a3-drop "$port"
rig primary source start-srt c
note a3 second caller started
sleep 30
rig tertiary event a3-undrop "$port"
rig primary source stop-srt b
sleep 20

rig tertiary event a4
rig tertiary event a5
rig tertiary event b2-x1
rig tertiary event b2-x2
rig tertiary event b3
note events done

rig primary source down
rig tertiary down
rig tertiary grade
echo T94_DONE
