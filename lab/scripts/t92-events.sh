#!/usr/bin/env bash
# T92 events, on the secondary: after BASE_S of baseline, ROUNDS rounds of the primary's loss. Each
# round samples the route (t91-route.py into OUT/route.jsonl), drops every UDP packet between the
# hosts on the shadow's ports (4711-4714) in both directions for HOLD_S, removes the rules, and waits
# GAP_S. Each event goes to OUT/events.txt with the drop rules' packet count so far in the round.
#
# Usage: PRIV_P=<primary private address> t92-events.sh   (run under tmux; needs sudo)
# Env: OUT (~/t92), BASE_S (180), HOLD_S (60), GAP_S (120), ROUNDS (3).
set -euo pipefail

: "${PRIV_P:?}"
OUT=${OUT:-$HOME/t92}
BASE_S=${BASE_S:-180}
HOLD_S=${HOLD_S:-60}
GAP_S=${GAP_S:-120}
ROUNDS=${ROUNDS:-3}
HERE=$(cd "$(dirname "$0")" && pwd)
PORTS=4711:4714
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
drops() { sudo iptables -nvxL T92 | awk 'NR > 2 { n += $1 } END { print n + 0 }'; }

cleanup() {
	sudo iptables -D INPUT -j T92 2>/dev/null || true
	sudo iptables -D OUTPUT -j T92 2>/dev/null || true
	sudo iptables -F T92 2>/dev/null || true
	sudo iptables -X T92 2>/dev/null || true
}
trap cleanup EXIT
cleanup
sudo iptables -N T92
sudo iptables -I INPUT -j T92
sudo iptables -I OUTPUT -j T92

sleep "$BASE_S"
for round in $(seq 1 "$ROUNDS"); do
	# shellcheck disable=SC2024 # the file is ours; only the capture needs root
	sudo python3 "$HERE/t91-route.py" "$PRIV_P" 4711 4713 >>"$OUT/route.jsonl"
	sleep 7
	sudo iptables -A T92 -s "$PRIV_P" -p udp -m multiport --ports "$PORTS" -j DROP
	sudo iptables -A T92 -d "$PRIV_P" -p udp -m multiport --ports "$PORTS" -j DROP
	echo "$(now) event round=$round loss primary" >>"$OUT/events.txt"
	sleep "$HOLD_S"
	n=$(drops)
	sudo iptables -F T92
	echo "$(now) event round=$round return primary drops=$n" >>"$OUT/events.txt"
	sleep "$GAP_S"
done
echo "$(now) events done" >>"$OUT/events.txt"
