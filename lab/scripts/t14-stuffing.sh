#!/usr/bin/env bash
# T14 on a third source (Evidence §5 question 8): the wire cost of each MoQ lane against its source,
# for two sources on one host's loopback, T9's instrument through p1v-wire.sh. Each cell runs a relay
# (GSO off), an import of the source paced by tsp regulate, and one export writing to nothing, and
# captures the relay's port on lo for SECS after a WARM_S start.
#
#   BIN=<bin dir> t14-stuffing.sh <source.ts>...   (under setsid; foreground)
#
# Env: OUT (~/t14s), SECS (100), WARM_S (10), PORT (4761), KEEP (unset; 1 writes each export to
# <cell>.ts, for the payload it delivered), DELAY (2s; the export's, longer than the source's GOP).
# Prints, per cell, the source's rate and stuffing and p1v-wire.sh's sum; keeps every pcap.
set -uo pipefail
: "${BIN:?bin dir}"
[ $# -gt 0 ] || { echo "no sources" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$HOME/t14s}
SECS=${SECS:-100}
WARM_S=${WARM_S:-10}
PORT=${PORT:-4761}
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
CLIENT=("$BIN/moq" --connect-tls-insecure "${MOQ_GSO[@]}" --connect "https://127.0.0.1:$PORT/anon")
CLIENT_SH=$(printf '%q ' "${CLIENT[@]}")

mkdir -p "$OUT"
cd "$OUT" || exit 1
bg() {
	local name=$1
	shift
	setsid bash -c "$*" >"$name.log" 2>&1 </dev/null &
	echo $! >"$name.sid"
}
stop() {
	local sid
	sid=$(cat "$1.sid" 2>/dev/null) || return 0
	pkill -INT -s "$sid" 2>/dev/null
	sleep 1
	pkill -KILL -s "$sid" 2>/dev/null
	rm -f "$1.sid"
}
stop_all() { for s in *.sid; do [ -e "$s" ] && stop "${s%.sid}"; done; }
trap stop_all EXIT
moq_record_build "$BIN/moq" "$BIN/moq-relay" >build.txt 2>&1

for src in "$@"; do
	name=$(basename "$src" .ts)
	read -r rate nulls < <(tsp -I file "$src" -P analyze --normalized -O drop 2>/dev/null | awk -F: '
		/^ts:/ { for (i = 1; i <= NF; i++) if ($i ~ /^bitrate=/) { split($i, a, "="); r = a[2] } }
		/^pid:pid=8191:/ { for (i = 1; i <= NF; i++) if ($i ~ /^bitrate=/) { split($i, a, "="); n = a[2] } }
		END { print r, n + 0 }')
	for lane in ma pt; do
		cell=$name-$lane
		pt=()
		[ "$lane" = pt ] && pt=(--passthrough)
		moq_relay_public "127.0.0.1:$PORT" localhost --log-level warn
		bg "$cell-relay" "$(printf '%q ' "$BIN/moq-relay" "${RELAY_ARGV[@]}")"
		sleep 2
		dest=/dev/null
		[ -z "${KEEP:-}" ] || dest=$cell.ts
		bg "$cell-sub" "$CLIENT_SH --broadcast t14s.$cell export ts ${pt[*]} ${MOQ_LAT[*]} ${DELAY:-2s} >$dest"
		bg "$cell-import" "tsp -I file $src -P regulate -O file - | $CLIENT_SH --broadcast t14s.$cell import ts ${pt[*]}"
		sleep "$WARM_S"
		IFACE=lo bash "$HERE/p1v-wire.sh" cap "$cell.pcap" "$SECS" 127.0.0.1 "$PORT" 2>"$cell-cap.log"
		stop_all
		echo "== $cell: source $rate b/s, stuffing $nulls b/s ($(echo "scale=2; 100 * $nulls / $rate" | bc) %), non-null $((rate - nulls)) b/s"
		bash "$HERE/p1v-wire.sh" sum "$cell.pcap" "$PORT" "$rate"
		sleep 2
	done
done
