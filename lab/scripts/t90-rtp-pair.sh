#!/usr/bin/env bash
# T90 Part A: an ST 2022-7 pair from two passthrough exports' own RTP (lab/test-90-export-rtp-pair.md).
#
# One play-out of CLIP, paced on its PCR, is fanned out over UDP to one importer (`costart`) or
# two (every other cell), each publishing to its own relay. Leg A's export reads relay A, leg B's
# reads relay B (relay A in `costart`) through t90-udp-proxy.py, which drops leg B's QUIC
# datagrams on demand. Each export sends `--rtp` itself; both legs are recorded from their sockets
# into one classic pcap. Importers, relay B and both exports run under a supervisor that restarts
# them RESTART_S after they exit, as a service manager would. Everything runs on this host, on
# loopback, without privilege.
#
# Cells (CELL=): costart split late kill stall blackout relay import loss loop ssrc rate skew
#   late      leg B starts LATE s after leg A
#   kill      leg B's export killed at KILL_AT
#   stall     leg B's export stopped (SIGSTOP) at KILL_AT for DARK_S
#   blackout  leg B's QUIC path dropped at KILL_AT for DARK_S
#   relay     relay B killed at KILL_AT
#   import    importer B killed at KILL_AT
#   loss      LOSS of leg B's QUIC datagrams dropped from KILL_AT for LOSS_S
#   loop      the play-out loops CLIP, stepping the PCR back at each pass
#   ssrc      leg B under SSRC+1
#   rate      leg B's --rtp-rate 1 % high
#   skew      leg B's --delay SKEW_MS longer than leg A's
#   builds    chain B (relay, importer, export) on BIN_B; leg B's export killed at KILL_AT
#
#   CELL=split BIN=<moq dir> CLIP=<ts> RATE=<b/s> t90-rtp-pair.sh <label>
#
# Env: SECS (120), KILL_AT (40), DARK_S (3), LATE (8), LOSS (0.01), LOSS_S (20), SKEW_MS (40),
#      DELAY (2s), FOLLOW (30s), RESTART_S (2), PORT (4690: relays PORT, PORT+1; proxy PORT+2),
#      SSRC (538968071), RATE (CLIP's exact rate, b/s; default 9945951, contrib-10m's), OUT (/tmp/t90),
#      LEG_OPTS (extra export options on both legs, e.g. "--stitch"; global flags are refused here),
#      RELAY_OPTS (extra relay options, e.g. "--quic-idle-timeout 2s"),
#      BIN_B (chain B's moq binary dir; default BIN; `builds` needs another).
set -uo pipefail

H=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=moq-cli-flags.sh
. "$H/moq-cli-flags.sh"

LABEL=${1:?label}
CELL=${CELL:-split}
BIN=${BIN:?set BIN to the moq binary dir}
BIN_B=${BIN_B:-$BIN}
SECS=${SECS:-120}
KILL_AT=${KILL_AT:-40}
DARK_S=${DARK_S:-3}
LATE=${LATE:-8}
LOSS=${LOSS:-0.01}
LOSS_S=${LOSS_S:-20}
SKEW_MS=${SKEW_MS:-40}
DELAY=${DELAY:-2s}
FOLLOW=${FOLLOW:-30s}
RESTART_S=${RESTART_S:-2}
PORT=${PORT:-4690}
SSRC=${SSRC:-538968071}
RATE=${RATE:-9945951}
OUT=${OUT:-/tmp/t90}/$LABEL-$CELL
LEG_OPTS=${LEG_OPTS:-}
RELAY_OPTS=${RELAY_OPTS:-}
BC=t90.$CELL.$$

case "$CELL" in
costart | split | late | kill | stall | blackout | relay | import | loss | loop | ssrc | rate | skew | builds) ;;
*)
	echo "unknown CELL $CELL" >&2
	exit 1
	;;
esac
[ -r "${CLIP:-}" ] || {
	echo "set CLIP to a readable TS file" >&2
	exit 1
}
[ "$CELL" = builds ] && [ "$(cd "$BIN_B" && pwd -P)" = "$(cd "$BIN" && pwd -P)" ] && {
	echo "CELL=builds needs BIN_B set to another build" >&2
	exit 1
}
for f in "$BIN/moq" "$BIN/moq-relay" "$BIN_B/moq" "$BIN_B/moq-relay"; do [ -x "$f" ] || {
	echo "missing $f" >&2
	exit 1
}; done
command -v tsp >/dev/null || {
	echo "tsp not found" >&2
	exit 1
}
for b in "$BIN" "$BIN_B"; do grep -q -- '--rtp-rate' <<<"$("$b/moq" export ts --help 2>&1)" || {
	echo "$b/moq has no export ts --rtp" >&2
	exit 1
}; done
# Both chains are launched with one set of flags, so the two builds must agree on them.
moq_cli_detect "$BIN_B/moq" "$BIN_B/moq-relay"
FLAGS_B=$(declare -p MOQ_DIAL MOQ_LAT MOQ_FOLLOW RELAY_BIND RELAY_TLS RELAY_GSO RELAY_AUTH)
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
[ "$FLAGS_B" = "$(declare -p MOQ_DIAL MOQ_LAT MOQ_FOLLOW RELAY_BIND RELAY_TLS RELAY_GSO RELAY_AUTH)" ] || {
	echo "$BIN and $BIN_B take different flags" >&2
	exit 1
}

TWO=1
[ "$CELL" = costart ] && TWO=0
DELAY_MS=$(python3 -c "import re,sys; m=re.fullmatch(r'([\d.]+)(ms|s)', sys.argv[1]); print(int(float(m[1])*(1 if m[2]=='ms' else 1000)))" "$DELAY")
B_DELAY="${DELAY_MS}ms"
B_SSRC=$SSRC
B_RATE=$RATE
case "$CELL" in
skew) B_DELAY="$((DELAY_MS + SKEW_MS))ms" ;;
ssrc) B_SSRC=$((SSRC + 1)) ;;
rate) B_RATE=$((RATE + RATE / 100)) ;;
esac
LOOP=()
[ "$CELL" = loop ] && LOOP=(--infinite)

rm -rf "$OUT"
mkdir -p "$OUT"
set -m
PIDS=()
now_ns() { python3 -c 'import time; print(time.time_ns())'; }
stamp() { echo "$1 $(now_ns)" >>"$OUT/events.txt"; }
cleanup() {
	touch "$OUT/stop"
	for p in ${PIDS+"${PIDS[@]}"}; do kill -TERM -- "-$p" 2>/dev/null || kill -TERM "$p" 2>/dev/null; done
	sleep 1
	for p in ${PIDS+"${PIDS[@]}"}; do kill -KILL -- "-$p" 2>/dev/null; done
	pkill -KILL -f "$BC" 2>/dev/null
	wait 2>/dev/null
}
trap cleanup EXIT

URL_A="https://127.0.0.1:$PORT/anon"
URL_B_RELAY="https://127.0.0.1:$((PORT + TWO))/anon"
URL_B_LEG="https://127.0.0.1:$((PORT + 2))/anon"

echo "=== $(date -u) t90-rtp-pair $LABEL cell $CELL ==="
{
	moq_record_build "$BIN/moq" "$BIN/moq-relay"
	cat "$BIN.sha" 2>/dev/null || echo "sha: no sidecar for $BIN"
	if [ "$BIN_B" != "$BIN" ]; then
		echo "chain B:"
		moq_record_build "$BIN_B/moq" "$BIN_B/moq-relay"
		cat "$BIN_B.sha" 2>/dev/null || echo "sha: no sidecar for $BIN_B"
	fi
	tsp --version 2>&1 | head -1
	echo "clip: $CLIP rate $RATE; ${SECS}s; importers $((TWO + 1)); delay A ${DELAY_MS}ms B $B_DELAY; ssrc A $SSRC B $B_SSRC; rtp-rate A $RATE B $B_RATE; follow $FOLLOW; restart ${RESTART_S}s; leg options '$LEG_OPTS'; relay options '$RELAY_OPTS'"
	echo "event at ${KILL_AT}s: dark ${DARK_S}s, late ${LATE}s, loss $LOSS for ${LOSS_S}s"
} | tee "$OUT/build.txt"

# The recorder: both legs' datagrams into one pcap (raw IPv4, synthesized headers carrying each
# leg's destination port), started first so no datagram is missed.
python3 - "$OUT/legs.pcap" 5100 5200 <<'PY' &
import selectors, socket, struct, sys, time
out, ports = sys.argv[1], [int(p) for p in sys.argv[2:]]
f = open(out, "wb")
f.write(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 101))
sel = selectors.DefaultSelector()
for port in ports:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 << 20)
    s.bind(("127.0.0.1", port))
    sel.register(s, selectors.EVENT_READ, port)
lo = socket.inet_aton("127.0.0.1")
try:
    while True:
        for key, _ in sel.select():
            data = key.fileobj.recv(65535)
            t = time.time()
            udp = struct.pack("!HHHH", 40000, key.data, 8 + len(data), 0)
            ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 28 + len(data), 0, 0, 64, 17, 0, lo, lo)
            frame = ip + udp + data
            f.write(struct.pack("<IIII", int(t), int((t % 1) * 1e6), len(frame), len(frame)) + frame)
except (KeyboardInterrupt, SystemExit):
    pass
finally:
    f.flush()
    f.close()
PY
PIDS+=("$!")

# supervise NAME CMD: run CMD (a bash command line; its pid, or the pid of the shell running a
# pipeline, in NAME.pid) until the run stops, restarting it RESTART_S after each exit.
supervise() {
	local name=$1 cmd=$2
	(
		while [ ! -e "$OUT/stop" ]; do
			bash -c "echo \$\$ > '$OUT/$name.pid'; $cmd" >>"$OUT/$name.log" 2>&1
			echo "exit $? $(now_ns)" >>"$OUT/$name.exits"
			[ -e "$OUT/stop" ] || sleep "$RESTART_S"
		done
	) &
	PIDS+=("$!")
}
bin() { if [ "$1" = b ]; then echo "$BIN_B"; else echo "$BIN"; fi; }
relay() { # $1 name, $2 port
	supervise "relay-$1" "exec '$(bin "$1")/moq-relay' ${RELAY_BIND[*]} 127.0.0.1:$2 ${RELAY_TLS[*]} localhost ${RELAY_AUTH[*]@Q} ${RELAY_GSO[*]} $RELAY_OPTS --log-level warn"
}
importer() { # $1 name, $2 UDP port, $3 relay URL
	supervise "import-$1" "tsp --initial-input-packets 7 -I ip -b 4000000 $2 -O file - 2>>'$OUT/import-$1.tsp.log' | '$(bin "$1")/moq' ${MOQ_DIAL[*]} '$3' --broadcast '$BC' import ts --passthrough"
}
leg() { # $1 name, $2 relay URL, $3 RTP port, $4 delay, $5 ssrc, $6 rate
	supervise "leg-$1" "exec '$(bin "$1")/moq' ${MOQ_DIAL[*]} '$2' --broadcast '$BC' export ts --passthrough ${MOQ_LAT[*]} $4 ${MOQ_FOLLOW[*]} $FOLLOW --rtp udp://127.0.0.1:$3 --rtp-rate $6 --ssrc $5 $LEG_OPTS"
	stamp "${1}_start"
}
child() { cat "$OUT/$1.pid" 2>/dev/null; }

relay a "$PORT"
[ "$TWO" = 1 ] && relay b "$((PORT + 1))"
echo 0 >"$OUT/b.drop"
python3 "$H/t90-udp-proxy.py" --listen "$((PORT + 2))" --to "127.0.0.1:$((PORT + TWO))" --control "$OUT/b.drop" >"$OUT/proxy.log" 2>&1 &
PIDS+=("$!")
sleep 2

PORTS="6001"
[ "$TWO" = 1 ] && PORTS="6001 6002"
importer a 6001 "$URL_A"
[ "$TWO" = 1 ] && importer b 6002 "$URL_B_RELAY"
sleep 1
# The play-out: paced on its PCR, written to the reference and sent to each importer.
# shellcheck disable=SC2086
(tsp --realtime -I file "${LOOP[@]}" "$CLIP" -P regulate --pcr-synchronous -O file - 2>"$OUT/tsp-src.log" |
	python3 -c '
import socket, sys
ref = open(sys.argv[1], "wb")
ports = [int(p) for p in sys.argv[2:]]
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 << 20)
src = sys.stdin.buffer
while chunk := src.read(7 * 188):
    ref.write(chunk)
    for p in ports:
        try:
            s.sendto(chunk, ("127.0.0.1", p))
        except OSError:
            pass
' "$OUT/ref.ts" $PORTS) &
PIDS+=("$!")
stamp source_start
sleep 6

leg a "$URL_A" 5100 "${DELAY_MS}ms" "$SSRC" "$RATE"
T=6
if [ "$CELL" = late ]; then
	sleep "$LATE"
	T=$((T + LATE))
fi
leg b "$URL_B_LEG" 5200 "$B_DELAY" "$B_SSRC" "$B_RATE"
echo "   legs up"

sleep $((KILL_AT - T > 0 ? KILL_AT - T : 0))
case "$CELL" in
kill | builds)
	kill -KILL "$(child leg-b)"
	stamp b_kill
	;;
stall)
	P=$(child leg-b)
	kill -STOP "$P"
	stamp b_stop
	sleep "$DARK_S"
	kill -CONT "$P"
	stamp b_cont
	;;
blackout)
	echo 1 >"$OUT/b.drop"
	stamp b_dark
	sleep "$DARK_S"
	echo 0 >"$OUT/b.drop"
	stamp b_light
	;;
relay)
	kill -KILL "$(child relay-b)"
	stamp b_relay_kill
	;;
import)
	pkill -KILL -P "$(child import-b)"
	stamp b_import_kill
	;;
loss)
	echo "$LOSS" >"$OUT/b.drop"
	stamp b_loss
	sleep "$LOSS_S"
	echo 0 >"$OUT/b.drop"
	stamp b_clear
	;;
esac
ELAPSED=$((KILL_AT > T ? KILL_AT : T))
case "$CELL" in stall | blackout) ELAPSED=$((ELAPSED + DARK_S)) ;; loss) ELAPSED=$((ELAPSED + LOSS_S)) ;; esac
sleep $((SECS - ELAPSED > 0 ? SECS - ELAPSED : 0))
stamp end

cleanup
trap - EXIT
for f in "$OUT"/*.exits; do [ -e "$f" ] && echo "   $(basename "$f" .exits): $(wc -l <"$f" | tr -d ' ') exits"; done
cat <<EOF
=== $(date -u) done: $OUT ===
grade:
  python3 $H/t90-grade.py $OUT
EOF
