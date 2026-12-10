#!/usr/bin/env bash
# T90 Part A: every cell RUNS times, a pass of all cells at a time, each run graded as it ends.
# A run's capture, reference and merge are deleted once graded, unless the merge lacks a slot,
# breaks continuity or leaves the reference's order, or the legs differ outside `ssrc` and `rate`.
#
#   BIN=<moq dir> CLIP=<ts> LOOP_CLIP=<short ts> t90-matrix.sh <root>
#
# Env: RUNS (3), CELLS (all; a space-separated subset of the names below), KEEP (1 keeps every capture),
#      BIN_B (another build for chain B; adds the `builds` cell, H9).
# The `-fast` cells run their legs with `--stitch` and their relays with a 2 s QUIC idle timeout, which
# every session to them takes (each end uses the smaller).
set -uo pipefail

H=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=${1:?root dir}
RUNS=${RUNS:-3}
KEEP=${KEEP:-0}
: "${BIN:?}" "${CLIP:?}" "${LOOP_CLIP:?}"

SPECS=(
	"costart costart"
	"split split"
	"late late"
	"kill kill"
	"stall1 stall DARK_S=1"
	"stall5 stall DARK_S=5"
	"blackout blackout DARK_S=3"
	"relay relay"
	"import import"
	"loss1 loss LOSS=0.01"
	"loss5 loss LOSS=0.05"
	"loop loop CLIP=$LOOP_CLIP"
	"ssrc ssrc"
	"rate rate"
	"skew40 skew SKEW_MS=40"
	"skew300 skew SKEW_MS=300"
	"relay-fast relay"
	"import-fast import"
)
[ -n "${BIN_B:-}" ] && SPECS+=("builds builds")
mkdir -p "$ROOT"
echo "=== $(date -u) t90-matrix: $RUNS passes into $ROOT ==="
for r in $(seq 1 "$RUNS"); do
	for spec in "${SPECS[@]}"; do
		read -r name cell envs <<<"$spec"
		[ -n "${CELLS:-}" ] && [[ " $CELLS " != *" $name "* ]] && continue
		label="r$r-$name"
		echo "--- $(date -u +%H:%M:%S) $label"
		fast=()
		case "$name" in *-fast) fast=(LEG_OPTS="--stitch" RELAY_OPTS="--quic-idle-timeout 2s") ;; esac
		# shellcheck disable=SC2086 # envs is a list of assignments
		env CELL="$cell" BIN="$BIN" CLIP="$CLIP" OUT="$ROOT" "${fast[@]}" $envs "$H/t90-rtp-pair.sh" "$label" >"$ROOT/$label.log" 2>&1
		dir="$ROOT/$label-$cell"
		python3 "$H/t90-grade.py" "$dir" --json "$dir/grade.json" >/dev/null 2>"$dir/grade.err"
		python3 - "$dir" "$name" "$r" "$KEEP" "$ROOT/summary.jsonl" <<'PY'
import json, os, sys
d, name, run, keep, summary = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4] == "1", sys.argv[5]
try:
    g = json.load(open(os.path.join(d, "grade.json")))
except (OSError, ValueError):
    g = {"verdict": "grader failed"}
s = g.get("slots", {})
bad = (
    s.get("neither", 1) > 0
    or g.get("gaps", {}).get("count", 1) > 0
    or (g.get("continuity_lines") or 0) > (g.get("ref_continuity_lines") or 0)
    or (s.get("different", 0) > 0 and name not in ("ssrc", "rate"))
)
keys = ("datagrams", "slots", "different_fields", "skew_ms", "protection", "exits", "continuity_lines", "ref_continuity_lines", "order", "gaps", "graded_s", "verdict")
row = {"name": name, "run": run, "dir": d, "flag": bad, **{k: g.get(k) for k in keys}}
open(summary, "a").write(json.dumps(row) + "\n")
if not bad and not keep:
    for f in ("legs.pcap", "ref.ts", "merged.ts"):
        try:
            os.remove(os.path.join(d, f))
        except OSError:
            pass
print(("FLAG " if bad else "ok   ") + f"{name} r{run}: {s} skew {g.get('skew_ms', {}).get('p99')} protection {g.get('protection')}")
PY
	done
done
echo "=== $(date -u) t90-matrix done ==="
