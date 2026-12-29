#!/usr/bin/env bash
# P2-z, the box under test: one fan-out server pinned to CPUS, sampled once a second together with
# every process in its session (nginx's workers, libsrt's threads, the relay's).
#
#   [CPUS=0,4] [IF=ens5] p2z-serve.sh <out-dir> <seconds> -- <command...>
#
# Starts <command> in its own session under `taskset -c $CPUS` and appends one line a second to
# <out-dir>/serve.tsv: epoch, the session's CPU ticks (user + system, summed over its processes),
# RSS (kB, summed), threads, processes, the box's busy and total ticks, and the interface's tx
# packets, tx bytes and rx packets. The command's output goes to <out-dir>/serve.log. Stops the
# session after <seconds>, or on INT or TERM. Run it under setsid, in the foreground or in tmux.
set -uo pipefail
OUT=${1:?out dir}
SECS=${2:?seconds}
shift 2
[ "${1:-}" = -- ] && shift
[ $# -gt 0 ] || {
	echo "no command" >&2
	exit 2
}
CPUS=${CPUS:-0,4}
IF=${IF:-ens5}
mkdir -p "$OUT"
NET=/sys/class/net/$IF/statistics

setsid taskset -c "$CPUS" "$@" >"$OUT/serve.log" 2>&1 </dev/null &
SID=$!
stop() {
	pkill -INT -s "$SID" 2>/dev/null
	sleep 2
	pkill -KILL -s "$SID" 2>/dev/null
}
trap 'stop; exit 0' INT TERM
trap stop EXIT
sleep 0.5
kill -0 "$SID" 2>/dev/null || {
	echo "server exited at once; see $OUT/serve.log" >&2
	exit 1
}
{
	echo "# cpus=$CPUS if=$IF hz=$(getconf CLK_TCK) nproc=$(nproc) cmd=$*"
	printf 'epoch\tticks\trss_kb\tthreads\tprocs\tbox_busy\tbox_total\ttx_pkts\ttx_bytes\trx_pkts\n'
} >"$OUT/serve.tsv"

end=$(($(date +%s) + SECS))
while [ "$(date +%s)" -lt "$end" ] && kill -0 "$SID" 2>/dev/null; do
	ticks=0 rss=0 thr=0 np=0
	for p in $(ps -o pid= -s "$SID"); do
		read -r t r h < <(awk '{print $14 + $15}' "/proc/$p/stat" 2>/dev/null | tr '\n' ' '
			awk '/^VmRSS/{r=$2} /^Threads/{h=$2} END{print r + 0, h + 0}' "/proc/$p/status" 2>/dev/null)
		ticks=$((ticks + ${t:-0})) rss=$((rss + ${r:-0})) thr=$((thr + ${h:-0})) np=$((np + 1))
	done
	read -r busy total < <(awk '/^cpu /{i = $5 + $6; t = 0; for (j = 2; j <= NF; j++) t += $j; print t - i, t}' /proc/stat)
	printf '%s\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%s\t%s\n' "$(date +%s.%N | cut -c1-14)" "$ticks" "$rss" "$thr" "$np" \
		"$busy" "$total" "$(cat "$NET/tx_packets")" "$(cat "$NET/tx_bytes")" "$(cat "$NET/rx_packets")" >>"$OUT/serve.tsv"
	sleep 1
done
