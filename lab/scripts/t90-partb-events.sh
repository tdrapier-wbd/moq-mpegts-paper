#!/usr/bin/env bash
# T90 Part B events, run against t90-partb.sh's rig from the laptop: on each scenario's leg B, then on
# leg A, one at a time GAP_S apart, each stamped with the host's clock into that host's OUT/events.txt.
#
#   kill    the leg's export (SIGKILL; its supervisor restarts it)
#   srt     the leg's SRT sender's packets dropped for 3 s, then for 30 s (iptables on OUTPUT)
#   relay   the host's test relay (SIGKILL)
#   import  the importer feeding the leg (SIGKILL to its `moq`, which ends its `tsp`)
#
# Leg B's importers are the secondary's s1 (S1) and the primary's s2 (S2); the primary's s1 feeds both
# scenarios' leg A, as its relay does.
#
# Usage: t90-partb-events.sh [B|A|all] (default all)
# Env: PRIMARY, SECONDARY (ssh hosts; moq-primary, moq-secondary), OUT (t90b), GAP_S (600)
set -euo pipefail

WHICH=${1:-all}
PRIMARY=${PRIMARY:-moq-primary}
SECONDARY=${SECONDARY:-moq-secondary}
OUT=${OUT:-t90b} # relative to the remote home, so `sudo` never resolves it
GAP_S=${GAP_S:-600}

on() { # $1 host, $2 event label, $3 remote command
	# shellcheck disable=SC2029
	ssh "$1" "echo \"\$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ) event $2\" | tee -a $OUT/events.txt; $3" </dev/null
}
kill_leg() { on "$1" "kill leg-$2" "kill -9 \$(cat $OUT/leg-$2.pid)"; }
kill_relay() { on "$1" "relay" "kill -9 \$(cat $OUT/relay.pid)"; }
kill_import() { on "$1" "import import-$2" "pkill -9 -P \$(cat $OUT/import-$2.pid) -f 'import ts'"; }
block_srt() { # $1 host, $2 tertiary SRT port, $3 seconds; the unblock survives the ssh session
	local rule="OUTPUT -p udp --dport $2 -j DROP"
	on "$1" "srt $2 ${3}s" "setsid sh -c 'sudo iptables -I $rule; sleep $3; sudo iptables -D $rule; echo \"\$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ) event srt $2 end\" >>$OUT/events.txt' >/dev/null 2>&1 </dev/null &"
}

events_b=(
	"kill_leg $SECONDARY b1" "kill_leg $SECONDARY b2"
	"block_srt $SECONDARY 9312 3" "block_srt $SECONDARY 9312 30"
	"block_srt $SECONDARY 9314 3" "block_srt $SECONDARY 9314 30"
	"kill_relay $SECONDARY" "kill_import $SECONDARY s1" "kill_import $PRIMARY s2"
)
events_a=(
	"kill_leg $PRIMARY a1" "kill_leg $PRIMARY a2"
	"block_srt $PRIMARY 9311 3" "block_srt $PRIMARY 9311 30"
	"block_srt $PRIMARY 9313 3" "block_srt $PRIMARY 9313 30"
	"kill_relay $PRIMARY" "kill_import $PRIMARY s1"
)
case $WHICH in
B) events=("${events_b[@]}") ;;
A) events=("${events_a[@]}") ;;
all) events=("${events_b[@]}" "${events_a[@]}") ;;
*) echo "usage: $0 [B|A|all]" >&2; exit 2 ;;
esac

for ev in "${events[@]}"; do
	$ev
	sleep "$GAP_S"
done
echo "done $(date -u +%Y-%m-%dT%H:%M:%SZ)"
