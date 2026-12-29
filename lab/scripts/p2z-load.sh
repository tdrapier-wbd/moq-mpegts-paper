#!/usr/bin/env bash
# P2-z, the load host: receivers of one fan-out shape added in steps, each step held for SETTLE_S
# and then MEASURE_S seconds, the windows marked in <out-dir>/marks.tsv for p2z-grade.py.
#
#   p2z-load.sh <srt|srt2|moq|http> <out-dir> <N>...
#
# srt:  srt-sink-many callers to TARGET (host:port), LAT ms (120), ramped 150 ms apart; with
#       P2Z_ENC=1 the passphrase from ~/.p2z-pass, never printed.
# srt2: the same split between TARGET and TARGET2, half each.
# moq:  one `moq ... export ts` per receiver to TARGET (the relay's URL), writing to nothing; MOQ
#       (~/bin-0696908f) is the build, DELAY (2s) the export's, PT (--passthrough or empty) its lane.
# http: t78-edge-load.py players on TARGET (the playlist URL), each polling it every second and
#       fetching every new segment once, over keep-alive HTTP/1.1 or TLS.
#
# A step adds receivers up to its N; nothing is removed until the end, when every receiver is
# stopped. A step is abandoned, and the ramp with it, when the load host has under 1 GB available.
# Env: SETTLE_S (45), MEASURE_S (45), SINK (~/srt-sink-many), EDGE (~/r1229/scripts/t78-edge-load.py).
set -uo pipefail
ARM=${1:?arm}
OUT=${2:?out dir}
shift 2
[ $# -gt 0 ] || {
	echo "no steps" >&2
	exit 2
}
TARGET=${TARGET:?TARGET}
SETTLE_S=${SETTLE_S:-45}
MEASURE_S=${MEASURE_S:-45}
LAT=${LAT:-120}
SINK=${SINK:-$HOME/srt-sink-many}
EDGE=${EDGE:-$HOME/r1229/scripts/t78-edge-load.py}
MOQ=${MOQ:-$HOME/bin-0696908f}
DELAY=${DELAY:-2s}
mkdir -p "$OUT"
cd "$OUT" || exit 1
SRT_PASSPHRASE=
[ -z "${P2Z_ENC:-}" ] || SRT_PASSPHRASE=$(cat ~/.p2z-pass)
export SRT_PASSPHRASE
# Each load runs in its own process group, stopped whole: the edge load's workers outlive its parent.
PIDS=()
stop_all() {
	[ ${#PIDS[@]} -eq 0 ] || kill -INT -- "${PIDS[@]/#/-}" 2>/dev/null
	sleep 3
	[ ${#PIDS[@]} -eq 0 ] || kill -KILL -- "${PIDS[@]/#/-}" 2>/dev/null
	wait 2>/dev/null
}
trap stop_all EXIT
trap 'exit 0' INT TERM

add() {
	local k=$1 n=$2 i
	[ "$n" -gt 0 ] || return 0
	case "$ARM" in
	srt)
		setsid "$SINK" -c "$TARGET" -n "$n" -l "$LAT" -r 150 -s 5 >"sink-$k.json" 2>"sink-$k.log" &
		PIDS+=($!)
		;;
	srt2)
		setsid "$SINK" -c "$TARGET" -n $((n / 2)) -l "$LAT" -r 300 -s 5 >"sink-$k-a.json" 2>"sink-$k-a.log" &
		PIDS+=($!)
		setsid "$SINK" -c "${TARGET2:?TARGET2}" -n $((n - n / 2)) -l "$LAT" -r 300 -s 5 >"sink-$k-b.json" 2>"sink-$k-b.log" &
		PIDS+=($!)
		;;
	moq)
		for ((i = 0; i < n; i++)); do
			setsid "$MOQ/moq" --connect-tls-insecure --connect "$TARGET" --broadcast p2z export ts ${PT:+"$PT"} --delay "$DELAY" \
				>/dev/null 2>"moq-$k-$i.log" &
			PIDS+=($!)
			sleep 0.15
		done
		;;
	http)
		setsid python3 "$EDGE" "$TARGET" --edges "$n" --seconds 7200 --procs 4 --poll 1.0 --json "edge-$k.json" \
			>"edge-$k.log" 2>&1 &
		PIDS+=($!)
		;;
	*)
		echo "unknown arm $ARM" >&2
		exit 2
		;;
	esac
}

printf 'epoch\tevent\tn\n' >marks.tsv
have=0
k=0
for n in "$@"; do
	k=$((k + 1))
	avail=$(awk '/^MemAvailable/{print int($2 / 1024)}' /proc/meminfo)
	if [ "$avail" -lt 1024 ]; then
		printf '%s\tabandon\t%d\n' "$(date +%s.%N | cut -c1-14)" "$n" >>marks.tsv
		break
	fi
	printf '%s\tadd\t%d\n' "$(date +%s.%N | cut -c1-14)" "$n" >>marks.tsv
	add "$k" $((n - have))
	have=$n
	sleep "$SETTLE_S"
	printf '%s\tmeasure\t%d\n' "$(date +%s.%N | cut -c1-14)" "$n" >>marks.tsv
	sleep "$MEASURE_S"
	printf '%s\tend\t%d\n' "$(date +%s.%N | cut -c1-14)" "$n" >>marks.tsv
done
