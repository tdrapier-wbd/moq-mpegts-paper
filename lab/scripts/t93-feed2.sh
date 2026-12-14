#!/usr/bin/env bash
# T93 Part B2: a selection on feed 2, on the secondary. Captures the hand-off passively (tcpdump on
# loopback, destination port 5191: a second socket would take srt-send-ma's datagrams) and counts
# the bytes the primary's lane relay sends the secondary (nftables, source port 4495).
#
#   t93-feed2.sh change   capture BEFORE s, install the selection drop-in and restart ma-window,
#                         capture AFTER s more; counters at the start, at the restart, 60 s after it
#                         and at the end
#   t93-feed2.sh switch   capture DUR s and kill the secondary's lane importer at KILL_S s (its loop
#                         restarts it); the hosts share no key, so the operator kills the primary's
#                         importer (same pkill) from the laptop at about 40 s
#
# Env: OUT (~/t93c), BEFORE (120), AFTER (180), DUR (180), KILL_S (100), PRIMARY (10.0.13.13),
#      SELECT_BIN (~/bin-8029d7bb), SELECT (feed 2's selection). Back: remove
#      ma-window.service.d/selection.conf, daemon-reload, restart ma-window.
set -euo pipefail

ROLE=${1:?change|switch}
OUT=${OUT:-$HOME/t93c}
BEFORE=${BEFORE:-120}
AFTER=${AFTER:-180}
DUR=${DUR:-180}
KILL_S=${KILL_S:-100}
PRIMARY=${PRIMARY:-10.0.13.13}
SELECT_BIN=${SELECT_BIN:-$HOME/bin-8029d7bb}
SELECT=${SELECT:---track video --track pid=0x79 --mux-rate 25060160}
DROPIN=/etc/systemd/system/ma-window.service.d/selection.conf
mkdir -p "$OUT"
cd "$OUT"
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
ev() { echo "$(now) $*" >>events.log; }

units() {
	local u
	for u in $(systemctl list-units --type=service --state=running --no-legend | awk '{print $1}'); do
		echo "$u $(systemctl show "$u" -p NRestarts --value) $(systemctl show "$u" -p ActiveEnterTimestampMonotonic --value)"
	done
}
snap() {
	# shellcheck disable=SC2024  # the file is the rig's; only the read needs root.
	sudo nft -j list table inet t93c >"$1.nft"
	date +%s.%N >"$1.t"
}
cleanup() {
	set +e
	[ -n "${TCPD:-}" ] && sudo kill -INT "$TCPD"
	sleep 1
	sudo nft delete table inet t93c 2>/dev/null
	units >"units-end-$ROLE.txt"
	ev "down $ROLE"
}
trap cleanup EXIT

units >"units-start-$ROLE.txt"
sudo nft add table inet t93c
sudo nft add chain inet t93c in '{ type filter hook input priority 0; policy accept; }'
sudo nft add rule inet t93c in ip saddr "$PRIMARY" udp sport 4495 counter comment '"from-primary-relay"'
sudo tcpdump -i lo -B 65536 -w "$ROLE.pcap" 'udp dst port 5191' 2>"tcpdump-$ROLE.log" &
TCPD=$!
sleep 1

case $ROLE in
change)
	snap c0
	ev "capture start"
	sleep "$BEFORE"
	snap c1
	sudo cp -a /etc/systemd/system/ma-window.service.d "$OUT/ma-window.service.d.backup"
	printf '[Service]\nEnvironment=EXPORT_BIN=%s\nEnvironment="EXPORT_ARGS=%s"\n' "$SELECT_BIN" "$SELECT" |
		sudo tee "$DROPIN" >/dev/null
	sudo systemctl daemon-reload
	systemctl show ma-window -p Environment >env-after.txt
	ev "restart ma-window"
	sudo systemctl restart ma-window
	ev "restarted"
	sleep 60
	snap c2
	sleep $((AFTER - 60))
	snap c3
	;;
switch)
	snap s0
	ev "capture start"
	sleep "$KILL_S"
	ev "kill secondary importer"
	pkill -KILL -f '^/home/ubuntu/bin-0eb158ee/moq .*window\.hang import ts' || ev "secondary kill failed"
	sleep $((DUR - KILL_S))
	snap s1
	;;
*)
	echo "unknown role $ROLE" >&2
	exit 2
	;;
esac
ev "RUN_DONE $ROLE"
