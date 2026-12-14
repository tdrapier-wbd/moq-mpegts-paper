#!/usr/bin/env bash
# T92 events, on a schedule both hosts share: round k's loss falls at T0 + BASE_S + (k-1)(HOLD_S +
# GAP_S), its return HOLD_S later.
#
#   drop     (the secondary) samples the route 10 s before each loss (t91-route.py into
#            OUT/route.jsonl), drops every UDP packet between the hosts on the shadow's ports
#            (4711-4714) in both directions until the return, and stamps each event in
#            OUT/events.txt with the drop rules' packet count
#   restart  (either host, optional) restarts that host's lane 3 import PRE_S before each loss;
#            stamped likewise. On the secondary it leaves the primary's copy the only one for a
#            moment, so the export moves to it and, as a later route of equal rank never displaces
#            the one in use, stays on it into the loss
#
# Usage: T0=<epoch s, the same on both> PRIV_P=<primary private address> t92-events.sh drop|restart
#        (run under tmux; drop needs sudo)
# Env: OUT (~/t92), BASE_S (180), HOLD_S (60), GAP_S (120), ROUNDS (3), PRE_S (40).
set -euo pipefail

ROLE=${1:-drop}
: "${T0:?}"
OUT=${OUT:-$HOME/t92}
BASE_S=${BASE_S:-180}
HOLD_S=${HOLD_S:-60}
GAP_S=${GAP_S:-120}
ROUNDS=${ROUNDS:-3}
PRE_S=${PRE_S:-40}
HERE=$(cd "$(dirname "$0")" && pwd)
PORTS=4711:4714
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
until_t() { sleep "$(python3 -c "import time; print(max(0, $1 - time.time()))")"; }
loss_t() { echo $((T0 + BASE_S + ($1 - 1) * (HOLD_S + GAP_S))); }
drops() { sudo iptables -nvxL T92 | awk 'NR > 2 { n += $1 } END { print n + 0 }'; }

if [ "$ROLE" = restart ]; then
	for round in $(seq 1 "$ROUNDS"); do
		until_t $(($(loss_t "$round") - PRE_S))
		pkill -INT -f -- "--broadcast t91.pt import" || true
		echo "$(now) event round=$round restart import-pt" >>"$OUT/events.txt"
	done
	exit 0
fi

: "${PRIV_P:?}"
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

for round in $(seq 1 "$ROUNDS"); do
	loss=$(loss_t "$round")
	until_t $((loss - 10))
	# shellcheck disable=SC2024 # the file is ours; only the capture needs root
	sudo python3 "$HERE/t91-route.py" "$PRIV_P" 4711 4713 >>"$OUT/route.jsonl"
	until_t "$loss"
	sudo iptables -A T92 -s "$PRIV_P" -p udp -m multiport --ports "$PORTS" -j DROP
	sudo iptables -A T92 -d "$PRIV_P" -p udp -m multiport --ports "$PORTS" -j DROP
	echo "$(now) event round=$round loss primary" >>"$OUT/events.txt"
	until_t $((loss + HOLD_S))
	n=$(drops)
	sudo iptables -F T92
	echo "$(now) event round=$round return primary drops=$n" >>"$OUT/events.txt"
done
until_t $(($(loss_t "$ROUNDS") + HOLD_S + 60))
echo "$(now) events done" >>"$OUT/events.txt"
