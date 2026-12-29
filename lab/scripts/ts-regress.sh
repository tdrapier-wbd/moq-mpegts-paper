#!/usr/bin/env bash
# The TS path's regression battery: the checks the paper's lane results rest on, re-run on one build
# in one sitting (about 25 min) on a Linux host holding the clips (INSTRUCTIONS §4). Written for the
# landing of upstream's kodecs-mpegts extraction, which moves moq-mux's TS engine into another crate:
# run it on the landing build and on its parent, and compare the two summaries line by line.
#
#   BIN=<bin dir> ts-regress.sh   (under setsid; foreground)
#
# Env: OUT (~/regress-<basename of BIN>), ONLY (a subset of "pt ma si seam srt"), CLIP
#      (~/contrib-10m.ts), EIT (~/contrib-10m_eit_full.ts), CAP_S (60).
#
#   pt    T48's checks: the passthrough export of CLIP, leg A from the start and leg B 8 s late, each
#         against the clip byte for byte, B against A, and the T-STD on A against the source's span
#   ma    the media-aware export of CLIP at a 2 s delay: continuity and PCR accuracy by tsp, the
#         13818-1 buffer model by ts-tstd.py
#   si    the EIT fixture through the media-aware lane: packets per SI PID at source and egress
#   seam  T92's switch-back on one relay, four switches, the export metered and graded
#   srt   T94 run 3's six key-length cells
#
# Each check keeps its rig's own output under OUT/<check>/ and appends one block to OUT/summary.txt.
# Memory (T67 W3) takes 72 h and is not here.
set -uo pipefail
: "${BIN:?bin dir}"
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$HOME/regress-$(basename "$BIN")}
ONLY=${ONLY:-pt ma si seam srt}
CLIP=${CLIP:-$HOME/contrib-10m.ts}
EIT=${EIT:-$HOME/contrib-10m_eit_full.ts}
CAP_S=${CAP_S:-60}
PORT=4751
GROUP=239.255.0.1:5000
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
CLIENT=("$BIN/moq" --connect-tls-insecure "${MOQ_GSO[@]}" --connect "https://127.0.0.1:$PORT/anon")
CLIENT_SH=$(printf '%q ' "${CLIENT[@]}")

mkdir -p "$OUT"
SUM=$OUT/summary.txt
: >"$SUM"
note() { echo "$*" | tee -a "$SUM"; }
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
stop_every() {
	local d
	for d in "$OUT"/*/; do (cd "$d" && stop_all); done
}
trap stop_every EXIT
want() { [[ " $ONLY " == *" $1 "* ]]; }

relay_up() {
	moq_relay_public "127.0.0.1:$PORT" localhost --log-level warn
	bg relay "$(printf '%q ' "$BIN/moq-relay" "${RELAY_ARGV[@]}")"
	sleep 2
}

{
	moq_record_build "$BIN/moq" "$BIN/moq-relay" || true
	cat "$BIN.sha" 2>/dev/null
} | tee "$OUT/build.txt" >>"$SUM"

if want pt; then
	note "== pt"
	mkdir -p "$OUT/pt" && cd "$OUT/pt" || exit 1
	relay_up
	exp_pt() { # <leg> <seconds>
		timeout $(($2 + 15)) "${CLIENT[@]}" --broadcast rg.pt export ts --passthrough "${MOQ_LAT[@]}" 1s 2>"$1.log" |
			tsp -P until --seconds "$2" -O file "$1.ts" 2>"$1-cap.log"
	}
	exp_pt a "$CAP_S" &
	A=$!
	sleep 2
	bg import "tsp -I file $CLIP -P regulate --pcr-synchronous -O file - | $CLIENT_SH --broadcast rg.pt import ts --passthrough"
	sleep 8
	exp_pt b $((CAP_S - 10)) &
	wait "$A" $!
	stop_all
	for leg in a b; do
		span=()
		[ "$leg" = a ] && span=(--span-out a-span.ts)
		echo "leg $leg: $(python3 "$HERE/ts-passthrough-identity.py" "$CLIP" "$leg.ts" --json "$leg-id.json" "${span[@]}" 2>&1 | tail -1 | cut -c1-140)" >>"$SUM"
	done
	python3 - >>"$SUM" <<'PY'
import json
a, b = (json.load(open(f"{x}-id.json")) for x in "ab")
lo, hi = max(a["first_source_packet"], b["first_source_packet"]), min(a["end_source_packet"], b["end_source_packet"])
A, B = open("a.ts", "rb").read(), open("b.ts", "rb").read()
ra = A[(lo - a["first_source_packet"]) * 188 : (hi - a["first_source_packet"]) * 188]
rb = B[(lo - b["first_source_packet"]) * 188 : (hi - b["first_source_packet"]) * 188]
same = ra == rb and len(ra) == (hi - lo) * 188
print(f"leg B against leg A over {(hi - lo) * 188 / 1e6:.1f} MB: {'identical' if same else 'DIFFERENT'}")
PY
	for f in a a-span; do
		python3 "$HERE/ts-tstd.py" "$f.ts" >"$f-tstd.txt" 2>&1
		echo "T-STD $f: $(grep -cE 'overflow pkts +[1-9]|underflows +[1-9]' "$f-tstd.txt") buffers in breach" >>"$SUM"
	done
	cd "$OUT" || exit 1
fi

if want ma || want si; then
	mkdir -p "$OUT/ma" && cd "$OUT/ma" || exit 1
	relay_up
	if want ma; then
		note "== ma"
		bg import "tsp -I file $CLIP -P regulate -O file - | $CLIENT_SH --broadcast rg.ma import ts"
		sleep 5
		timeout $((CAP_S + 15)) "${CLIENT[@]}" --broadcast rg.ma export ts "${MOQ_LAT[@]}" 2s 2>export.log |
			tsp -P until --seconds "$CAP_S" -O file cap.ts 2>cap.log
		stop import
		echo "captured $(wc -c <cap.ts) bytes" >>"$SUM"
		tsp -I file cap.ts -P continuity -P pcrverify --absolute --jitter-max 13 -O drop 2>&1 |
			grep -E "continuity|pcrverify" | cut -c1-160 >>"$SUM"
		python3 "$HERE/ts-tstd.py" cap.ts --json tstd.json >tstd.txt 2>&1
		grep -E "overflow pkts|underflows|REFUSED" tstd.txt | cut -c1-120 | cut -c1-160 >>"$SUM"
	fi
	if want si; then
		note "== si"
		bg import-si "tsp -I file $EIT -P regulate -O file - | $CLIENT_SH --broadcast rg.si import ts"
		sleep 5
		timeout $((CAP_S + 15)) "${CLIENT[@]}" --broadcast rg.si export ts "${MOQ_LAT[@]}" 2s 2>export-si.log |
			tsp -P until --seconds "$CAP_S" -O file si.ts 2>si-cap.log
		stop import-si
		echo "per 100,000 packets (both constant-rate):" >>"$SUM"
		for spec in NIT:0x0010 SDT:0x0011 EIT:0x0012 TDT/TOT:0x0014; do
			pid=${spec#*:}
			s=$(tsp -I file "$EIT" -P count --pid "$pid" --total -O drop 2>&1 | grep -oE "counted [0-9,]+" | head -1 | tr -dc 0-9)
			e=$(tsp -I file si.ts -P count --pid "$pid" --total -O drop 2>&1 | grep -oE "counted [0-9,]+" | head -1 | tr -dc 0-9)
			printf '%-8s %s  source %.1f  egress %.1f\n' "${spec%%:*}" "$pid" \
				"$(echo "${s:-0} * 18800000 / $(wc -c <"$EIT")" | bc -l)" "$(echo "${e:-0} * 18800000 / $(wc -c <si.ts)" | bc -l)" >>"$SUM"
		done
	fi
	stop_all
	cd "$OUT" || exit 1
fi

if want seam; then
	note "== seam"
	mkdir -p "$OUT/seam-src" && cd "$OUT/seam-src" || exit 1
	bg src "tsp -I file $CLIP --infinite -P regulate -O ip $GROUP --local-address 127.0.0.1"
	sleep 2
	OUT=$OUT/seam PRIV=127.0.0.1 GROUP=$GROUP DWELLS="1 2 5 10" GAP_S=15 BASE_S=20 \
		bash "$HERE/t92-switchback.sh" >"$OUT/seam.log" 2>&1
	stop src
	cd "$OUT" || exit 1
	python3 "$HERE/t92-switchback-grade.py" "$OUT/seam" 2>&1 | tail -12 | cut -c1-160 >>"$SUM"
	printf 'declared seams (meter disc events): %s\n' "$(grep -c '"ev": *"disc"' "$OUT/seam/x.jsonl" 2>/dev/null)" >>"$SUM"
fi

if want srt; then
	note "== srt"
	OUT=$OUT/srt CLIP=$CLIP bash "$HERE/t94-b3k.sh" >"$OUT/srt.log" 2>&1
	grep -E " K[1-6]: " "$OUT/srt/events.txt" | cut -c26-170 >>"$SUM"
	grep -l "UNSECURE\|1011" "$OUT"/srt/K5-*.log >/dev/null 2>&1 && echo "K5 refused (UNSECURE)" >>"$SUM"
fi

note "== done $(date -u +%FT%TZ)"
