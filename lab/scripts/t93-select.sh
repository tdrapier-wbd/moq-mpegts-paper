#!/usr/bin/env bash
# T93: selective TS export (moq#11923) in shadow beside lane 2. One relay on loopback, an importer
# from the live group with the AC-3 PID relabelled French in the PMT, and one export at a time: the
# full multiplex, then each selection, then a selection read from lane 2's own relay. Per cell: the
# export's output, the source over the same interval through the same relabelling, and the relay's
# /metrics and nftables counters on its port at the start, STEADY seconds in, and the end.
#
# Usage: BIN=<bin dir> t93-select.sh
# Env: OUT (~/t93), GROUP (239.255.0.1:5000), PORT (4721), METRICS (9721), DUR (120), DELAY (2s),
#      STEADY (20: seconds into a cell of the mid snapshot, where steady-state traffic starts),
#      LANE (lane 2's relay URL; empty skips the cell), LANE_BCAST (window.hang), LANE_DUR (60),
#      CELLS (the cells to run, in order; `cbr` is a selection padded to CBR_RATE, not run by default).
# Launch under `setsid` or tmux; it removes its nftables table and stops its processes on exit.
set -euo pipefail

: "${BIN:?bin dir}"
OUT=${OUT:-$HOME/t93}
GROUP=${GROUP:-239.255.0.1:5000}
PORT=${PORT:-4721}
METRICS=${METRICS:-9721}
DUR=${DUR:-120}
DELAY=${DELAY:-2s}
STEADY=${STEADY:-20}
LANE=${LANE-}
LANE_BCAST=${LANE_BCAST:-window.hang}
LANE_DUR=${LANE_DUR:-60}
CELLS=${CELLS:-full quest pr fra nomatch lane}
CBR_RATE=${CBR_RATE:-25060160}
HERE=$(cd "$(dirname "$0")" && pwd)

# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
mkdir -p "$OUT"
cd "$OUT"
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
{
	moq_record_build "$BIN/moq" "$BIN/moq-relay" || true
	cat "$BIN.sha"
} >build.txt

RELABEL=(-P pmt --audio-language fra:0:P0x7B)
INPUT=(tsp -I ip "$GROUP" --local-address 127.0.0.1 --buffer-size 16777216)
CLIENT=("$BIN/moq" --connect-tls-insecure "${MOQ_GSO[@]}")
URL=https://127.0.0.1:$PORT/anon

cleanup() {
	set +e
	[ -n "${IMPORT_SID:-}" ] && pkill -INT -s "$IMPORT_SID"
	[ -n "${RELAY_PID:-}" ] && kill "$RELAY_PID"
	sleep 2
	[ -n "${IMPORT_SID:-}" ] && pkill -KILL -s "$IMPORT_SID"
	sudo nft delete table inet t93 2>/dev/null
	echo "$(now) down" >>events.log
}
trap cleanup EXIT

sudo nft add table inet t93
sudo nft add chain inet t93 in '{ type filter hook input priority 0; policy accept; }'
sudo nft add rule inet t93 in iif lo udp sport "$PORT" counter comment '"egress"'
sudo nft add rule inet t93 in iif lo udp dport "$PORT" counter comment '"ingress"'

moq_relay_public "127.0.0.1:$PORT" localhost --internal-listen "127.0.0.1:$METRICS" --log-level warn
"$BIN/moq-relay" "${RELAY_ARGV[@]}" >relay.log 2>&1 &
RELAY_PID=$!
sleep 2
setsid bash -c "${INPUT[*]} ${RELABEL[*]} -O file - 2>>import.tsp.log \
	| ${CLIENT[*]} --connect $URL --broadcast t93.ml import ts --program 1" >import.log 2>&1 </dev/null &
IMPORT_SID=$!
echo "$(now) up relay=$RELAY_PID import_sid=$IMPORT_SID" >>events.log
sleep 15

snap() {
	curl -s "http://127.0.0.1:$METRICS/metrics" >"$1.metrics"
	# shellcheck disable=SC2024  # the file is the rig's; only the read needs root.
	sudo nft -j list table inet t93 >"$1.nft"
	date +%s.%N >"$1.t"
}

# cell NAME DURATION URL BROADCAST [selection...]
cell() {
	local name=$1 dur=$2 url=$3 bcast=$4 rc src exp
	shift 4
	echo "$(now) cell $name ${dur}s $bcast: $*" >>events.log
	if [ "$bcast" = t93.ml ]; then
		timeout $((dur + 5)) "${INPUT[@]}" "${RELABEL[@]}" -O file "src-$name.ts" 2>/dev/null &
	else
		timeout $((dur + 5)) "${INPUT[@]}" -O file "src-$name.ts" 2>/dev/null &
	fi
	src=$!
	snap "$name.0"
	"${CLIENT[@]}" --connect "$url" --broadcast "$bcast" \
		export ts "${MOQ_LAT[@]}" "$DELAY" "$@" >"$name.ts" 2>"$name.log" &
	exp=$!
	sleep "$STEADY"
	kill -0 "$exp" 2>/dev/null && snap "$name.m"
	sleep $((dur - STEADY))
	snap "$name.1"
	kill -INT "$exp" 2>/dev/null || true
	set +e
	timeout 15 tail --pid="$exp" -f /dev/null || kill -KILL "$exp"
	wait "$exp"
	rc=$?
	set -e
	echo "$(now) $name exit $rc" >>events.log
	wait "$src" || true
	sleep 15
}

for c in $CELLS; do
	case $c in
	full) cell full "$DUR" "$URL" t93.ml ;;
	quest) cell quest "$DUR" "$URL" t93.ml --track video --track audio:lang=eng ;;
	pr) cell pr "$DUR" "$URL" t93.ml --track video --track audio:lang=eng --track scte35 ;;
	fra) cell fra "$DUR" "$URL" t93.ml --track audio:lang=fra ;;
	nomatch) cell nomatch 30 "$URL" t93.ml --track lang=deu ;;
	cbr) cell cbr "$DUR" "$URL" t93.ml --track video --track audio:lang=eng --mux-rate "$CBR_RATE" ;;
	lane) [ -z "$LANE" ] || cell lane "$LANE_DUR" "$LANE" "$LANE_BCAST" --track video --track audio:lang=eng ;;
	*) echo "unknown cell $c" >&2 ;;
	esac
done
echo "$(now) RUN_DONE" >>events.log
