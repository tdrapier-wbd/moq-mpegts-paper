#!/opt/homebrew/bin/bash
# T37 Part B (P1-ax): T37's arms on the redesigned relay (leases, in-band renewal, pushed re-check).
# Criteria B1-B9 are in lab/test-37-entitlement-revocation.md; lab/scripts/t37b-grade.py grades them.
#
# usage: MOQ=<bin dir> t37b-rig.sh <out dir> <arm>...
#   arms: PILOT E1 E2 D1 D2 D3 D5 D6 PUSH D7 SENT   (REPS=<n> scales D2 and PUSH, D3REPS D3; D7 is two runs)
# One relay (--auth-url), `moq auth serve` behind a state-file proxy (t37b-auth-proxy.py), two publishers
# (bcast/ch1, bcast/ch2). Every revocation run starts a subject (kid affa) and a kept affiliate (kid affb)
# on bcast/ch1; the decision is a write to the proxy's state file (or to the key directory), stamped with
# $EPOCHREALTIME, the same clock as the proxy's request log and the recorder's write profile.
# Writes runs.tsv, decisions.tsv, lastbyte.jsonl, proxy.jsonl, cc.tsv, logs/. Keys and tokens are deleted
# on exit; captures are deleted after each arm, once the kept affiliate's continuity is counted.
# Run as a background Shell command or in tmux: the relay, publishers and subscribers live inside one call.
set -u
OUT=${1:?out dir}
shift
MOQ=${MOQ:-$HOME/bin-a0c9b3d8-thin}
M=$MOQ/moq
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CLIP=${CLIP:-$HOME/contrib-10m.ts}
BASE=${BASE:-4970}
RP=$((BASE + 1)) IP=$((BASE + 2)) BP=$((BASE + 11)) PP=$((BASE + 12))
REPS=${REPS:-6}
LB=$HERE/t37-lastbyte.py
mkdir -p "$OUT"/{logs,out,kd,tok} && cd "$OUT" || exit 1
touch runs.tsv decisions.tsv lastbyte.jsonl proxy.jsonl cc.tsv
note() { echo "$(date +%T) $*" | tee -a arms.txt; }
now() { echo "$EPOCHREALTIME"; }
rnd() { python3 -c "import random,sys;print(round(random.uniform(0,float(sys.argv[1])),3))" "$1"; }
size() { if [ -f "$1" ]; then wc -c <"$1" | tr -d ' '; else echo 0; fi; }
stop_pids() {
	[ $# -gt 0 ] || return 0
	kill -INT "$@" 2>/dev/null
	for _ in $(seq 1 30); do kill -0 "$@" 2>/dev/null || break; sleep 0.1; done
	kill -KILL "$@" 2>/dev/null
	wait "$@" 2>/dev/null
}
wait_port() { for _ in $(seq 1 100); do (echo >"/dev/tcp/127.0.0.1/$1") 2>/dev/null && return 0; sleep 0.05; done; return 1; }

# ---- state file: the control-plane decision --------------------------------------------------------
ST() { # <deny ids, quoted csv> <unavailable> <revalidate json> <expires_in json> <strip_expires csv>
	printf '{"deny":[%s],"unavailable":%s,"revalidate":%s,"expires_in":%s,"strip_expires":[%s]}' "$1" "$2" "$3" "$4" "$5"
}
CADPUB='"pub":null' # publishers are never re-checked: they are not the subject
cad() { echo "{\"affa\":$1,\"affb\":$1,\"affk\":$1,\"affx\":$1,$CADPUB}"; }
setst() { # <mark> <json>: write by rename; the instant the rename returns is the decision
	printf '%s' "$2" >state.json.tmp && mv state.json.tmp state.json
	printf '%s\t%s\n' "$1" "$(now)" >>decisions.tsv
}
mark() { printf '%s\t%s\n' "$1" "$(now)" >>decisions.tsv; }
run() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" >>runs.tsv; } # label arm cadence kid note

# ---- keys and tokens (symmetric, loopback, deleted on exit) ----------------------------------------
for k in pub affa affb affk affx; do "$M" auth generate --id "$k" --out "kd/$k.jwk" 2>>logs/keys.log; done
cp kd/affa.jwk tok/affa.orig.jwk
tokexp=$(($(date +%s) + 7200))
sign() { # <kid> <root> <chan|""> <exp> -> tok/<name>.jwt
	"$M" auth sign --key "kd/$1.jwk" --root "$2" --subscribe "$3" --expires "$4"
}
"$M" auth sign --key kd/pub.jwk --root bcast --publish '' --expires "$tokexp" >tok/pub.jwt
for k in affa affb affk affx; do sign "$k" bcast "" "$tokexp" >"tok/$k.jwt"; done

# ---- processes -------------------------------------------------------------------------------------
cat >relay.toml <<EOF
[log]
level = "info"

[listen]
bind = "127.0.0.1:$RP"
tls.generate = ["localhost"]
EOF
setst init "$(ST '' false "$(cad 5)" '{}' '')"
"$M" auth serve --listen "127.0.0.1:$BP" --key-dir kd --revalidate 60s --expires 1d >>logs/backend.log 2>&1 &
backend=$!
wait_port "$BP" || { note "backend did not listen"; exit 1; }
python3 "$HERE/t37b-auth-proxy.py" --port "$PP" --backend "http://127.0.0.1:$BP/" --state state.json --log proxy.jsonl \
	>>logs/proxy.log 2>&1 &
proxy=$!
wait_port "$PP" || { note "proxy did not listen"; exit 1; }
"$MOQ/moq-relay" relay.toml --quic-gso=false --quic-congestion-control cubic \
	--listen-version moq-lite-06 --listen-version moq-lite-07-wip --internal-listen "127.0.0.1:$IP" \
	--auth-url "http://127.0.0.1:$PP/" >>logs/relay.log 2>&1 &
relay=$!
sleep 2
kill -0 "$relay" 2>/dev/null || { note "relay did not start: $(tail -2 logs/relay.log | cut -c1-200)"; exit 1; }

pubs=() pubstart=0
pubs_start() {
	pkill -P $$ tsp 2>/dev/null
	stop_pids ${pubs[@]+"${pubs[@]}"}
	pubs=()
	for c in ch1 ch2; do
		tsp -I file "$CLIP" -P regulate --pcr-synchronous -O file - 2>/dev/null |
			"$M" --connect-tls-insecure --quic-gso=false --connect-token "$(cat tok/pub.jwt)" \
				--connect "moqt://127.0.0.1:$RP/bcast" --broadcast "$c" import ts --passthrough >>"logs/pub-$c.log" 2>&1 &
		pubs+=($!)
	done
	pubstart=$SECONDS
	sleep 4
}
pubs_fresh() { if [ $((SECONDS - pubstart)) -gt 200 ] || [ "$pubstart" -eq 0 ]; then pubs_start; fi; }
subs=() SUBX=()
sub() { # <label> <chan> <seconds> <token file>...: one export, its egress through the recorder
	local label=$1 chan=$2 secs=$3 args=() f
	shift 3
	for f in "$@"; do args+=(--connect-token "$(cat "tok/$f")"); done
	timeout -s INT -k 3 "$secs" "$M" --connect-tls-insecure --quic-gso=false --connect-backoff-timeout 100ms \
		${SUBX[@]+"${SUBX[@]}"} "${args[@]}" --connect "moqt://127.0.0.1:$RP/bcast" --broadcast "$chan" export ts --passthrough \
		2>>"logs/$label.log" |
		python3 "$LB" --out "out/$label.ts" --record lastbyte.jsonl --mark "$label" >/dev/null &
	subs+=($!)
}
reap() { [ ${#subs[@]} -gt 0 ] && wait "${subs[@]}" 2>/dev/null; subs=(); }
cc() { tsp -I file "$1" -P continuity -O drop 2>&1 | grep -c 'missing [0-9]* packets'; }
ccgrade() { # <label>: continuity errors of that capture, then the capture goes
	[ -s "out/$1.ts" ] && printf '%s\t%s\t%s\n' "$1" "$(cc "out/$1.ts")" "$(size "out/$1.ts")" >>cc.tsv
	rm -f "out/$1.ts"
}
sid() { # <kid> <since>: the session id of that key's newest connect since a wall time
	jq -r --argjson t "$2" --arg k "$1" 'select(.event=="connect" and .kid==$k and .wall>=$t) | .session' proxy.jsonl | tail -n 1
}
push() { # <query> <mark>: the commanded re-check; both stamps
	mark "$2.push_sent"
	curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$IP/sessions/revalidate?$1" >>logs/push.codes
	echo >>logs/push.codes
	mark "$2.push_done"
}
cleanup() {
	reap
	pkill -P $$ tsp 2>/dev/null
	stop_pids ${pubs[@]+"${pubs[@]}"}
	for p in "$relay" "$proxy" "$backend"; do [ -n "$p" ] && stop_pids "$p"; done
	rm -rf kd tok out/*.ts state.json.tmp
	sed -E -i '' 's/eyJ[A-Za-z0-9._-]+/<T>/g; s/jwt=[^ "&]+/jwt=<T>/g' logs/* 2>/dev/null
}
trap cleanup EXIT
pubs_start

# one revocation run: subject A (kid affa), kept C (kid affb), a lever applied after SETTLE + OFFSET
revoke_run() { # <label> <arm> <cadence> <settle> <offset> <observe after decision> <lever: deny|key-withdraw|key-replace|outage>
	local label=$1 arm=$2 cd=$3 settle=$4 off=$5 obs=$6 lever=$7 total
	total=$(python3 -c "print(int($settle + $off + $obs + 3))")
	pubs_fresh
	setst "$label.reset" "$(ST '' false "$(cad "$cd")" '{}' '')"
	cp tok/affa.orig.jwk kd/affa.jwk 2>/dev/null
	sleep 1
	run "$label" "$arm" "$cd" affa "$lever"
	sub "$label-A" ch1 "$total" affa.jwt
	sub "$label-C" ch1 "$total" affb.jwt
	sleep "$settle"
	sleep "$off"
	case $lever in
	deny) setst "$label" "$(ST '"affa"' false "$(cad "$cd")" '{}' '')" ;;
	key-withdraw) rm -f kd/affa.jwk; mark "$label" ;;
	key-replace)
		"$M" auth generate --id affa --out kd/affa.new 2>>logs/keys.log && mv kd/affa.new kd/affa.jwk
		mark "$label"
		;;
	esac
	reap
	ccgrade "$label-C"
	rm -f "out/$label-A.ts"
	cp tok/affa.orig.jwk kd/affa.jwk 2>/dev/null
}

# ======================================== arms ========================================
arm_PILOT() { # one deny run at a 2 s cadence: does anything work, and what does the proxy log say
	revoke_run PILOT-1 PILOT 2 6 0.5 8 deny
}

arm_E1() { # grant, then connect: zero is the grant appearing; five repetitions
	local r label
	pubs_fresh
	for r in 1 2 3 4 5; do
		label=E1-r$r
		setst "$label.pre" "$(ST '"affa"' false "$(cad 5)" '{}' '')"
		sleep 6
		run "$label" E1 5 affa ""
		setst "$label" "$(ST '' false "$(cad 5)" '{}' '')"
		sub "$label-A" ch1 9 affa.jwt
		reap
		rm -f "out/$label-A.ts"
	done
}

arm_E2() { # a second channel to a live affiliate: ch1 continuity across the addition
	pubs_fresh
	setst E2.reset "$(ST '' false "$(cad 5)" '{}' '')"
	run E2 E2 5 affb ""
	sub E2-ch1 ch1 26 affb.jwt
	sleep 8
	mark E2.add
	sub E2-ch2 ch2 14 affb.jwt
	reap
	ccgrade E2-ch1
	ccgrade E2-ch2
}

arm_D1() { # token expiry: with a cadence, without, and with a second token in band
	local exp variant label
	for variant in D1a D1b; do
		label=$variant
		pubs_fresh
		exp=$(($(date +%s) + 15))
		sign affa bcast "" "$exp" >tok/affa-short.jwt
		if [ "$variant" = D1a ]; then
			setst "$label.reset" "$(ST '' false "$(cad 5)" '{}' '')"
		else
			setst "$label.reset" "$(ST '' false "$(cad null)" '{}' '')"
		fi
		sleep 1
		run "$label" D1 "$([ "$variant" = D1a ] && echo 5 || echo none)" affa "exp=$exp"
		sub "$label-A" ch1 40 affa-short.jwt
		reap
		rm -f "out/$label-A.ts"
	done
	# D1c: token A (affa, exp +15 s) first, token B (affk, long) attached in band; B denied at +25 s
	label=D1c
	pubs_fresh
	exp=$(($(date +%s) + 20))
	sign affa bcast "" "$exp" >tok/affa-short.jwt
	setst "$label.reset" "$(ST '' false "$(cad 5)" '{}' '')"
	sleep 1
	run "$label" D1 5 affk "exp=$exp"
	SUBX=(--connect-version moq-lite-07-wip) # in-band tokens need the opt-in draft, on both ends
	sub "$label-A" ch1 45 affa-short.jwt affk.jwt
	SUBX=()
	sleep 29
	setst "$label" "$(ST '"affk"' false "$(cad 5)" '{}' '')"
	reap
	rm -f "out/$label-A.ts"
}

arm_D2() { # the cadence sweep, randomised phase, window long enough that no row is censored
	local cd n r off
	for cd in 1 2 5 10 30; do
		n=$REPS
		[ "$cd" = 30 ] && n=$((REPS * 2 / 3 > 0 ? REPS * 2 / 3 : 1))
		for r in $(seq 1 "$n"); do
			off=$(rnd "$cd")
			revoke_run "D2-c$cd-r$r" D2 "$cd" 6 "$off" $((cd + 8)) deny
			note "D2-c$cd-r$r offset $off"
		done
	done
}

arm_D3() { # key withdrawn, key replaced under one kid, at 5 s
	local r off
	for r in $(seq 1 "${D3REPS:-4}"); do
		off=$(rnd 5)
		revoke_run "D3a-r$r" D3a 5 6 "$off" 13 key-withdraw
		off=$(rnd 5)
		revoke_run "D3b-r$r" D3b 5 6 "$off" 13 key-replace
	done
}

arm_D5() { # outage shorter than expires; outage past expires at two cadences
	local label cdv exp
	# short outage: expires 60 s, 503 for 20 s from +8 s; nothing revoked
	label=D5-short
	pubs_fresh
	setst "$label.reset" "$(ST '' false "$(cad 5)" '{"affa":60,"affb":60}' '')"
	sleep 1
	run "$label" D5 5 affa "outage 20 s of 60"
	sub "$label-A" ch1 50 affa.jwt
	sub "$label-C" ch1 50 affb.jwt
	sleep 8
	setst "$label" "$(ST '' true "$(cad 5)" '{"affa":60,"affb":60}' '')"
	sleep 20
	mark "$label.restore"
	setst "$label.restore" "$(ST '' false "$(cad 5)" '{"affa":60,"affb":60}' '')"
	reap
	ccgrade "$label-C"
	rm -f "out/$label-A.ts"
	# outage that outlasts expires (20 s), at 1 s and 5 s cadences, begun at +6 s
	for cdv in 1 5; do
		label=D5-long-c$cdv
		pubs_fresh
		setst "$label.reset" "$(ST '' false "$(cad "$cdv")" '{"affa":20,"affb":20}' '')"
		sleep 1
		run "$label" D5 "$cdv" affa "expires 20 s"
		sub "$label-A" ch1 34 affa.jwt
		sub "$label-C" ch1 34 affb.jwt
		sleep 6
		setst "$label" "$(ST '' true "$(cad "$cdv")" '{"affa":20,"affb":20}' '')"
		reap
		rm -f "out/$label-A.ts" "out/$label-C.ts"
	done
}

arm_D6() { # no cadence: withdraw (nothing expected), 20 s later push the session
	local label=D6 t s
	pubs_fresh
	setst "$label.reset" "$(ST '' false "$(cad null)" '{}' '')"
	sleep 1
	run "$label" D6 none affa "withdraw, hold 20 s, push"
	t=$(now)
	sub "$label-A" ch1 40 affa.jwt
	sub "$label-C" ch1 40 affb.jwt
	sleep 6
	setst "$label" "$(ST '"affa"' false "$(cad null)" '{}' '')"
	sleep 20
	s=$(sid affa "$t")
	push "id=$s" "$label"
	reap
	ccgrade "$label-C"
	rm -f "out/$label-A.ts"
}

arm_PUSH() { # a commanded re-check: per session at a 30 s cadence and at none, and by prefix
	local v cd r off label t s q
	for v in id30 idnone prefix30; do
		cd=30
		[ "$v" = idnone ] && cd=null
		for r in $(seq 1 "$REPS"); do
			label=PUSH-$v-r$r
			off=$(rnd 8)
			pubs_fresh
			setst "$label.reset" "$(ST '' false "$(cad "$cd")" '{}' '')"
			sleep 1
			run "$label" "PUSH-$v" "$([ "$cd" = null ] && echo none || echo "$cd")" affa "push"
			t=$(now)
			sub "$label-A" ch1 $((6 + ${off%.*} + 14)) affa.jwt
			sub "$label-C" ch1 $((6 + ${off%.*} + 14)) affb.jwt
			sleep 6
			sleep "$off"
			setst "$label" "$(ST '"affa"' false "$(cad "$cd")" '{}' '')"
			if [ "$v" = prefix30 ]; then q="prefix=bcast"; else q="id=$(sid affa "$t")"; fi
			push "$q" "$label"
			reap
			ccgrade "$label-C"
			rm -f "out/$label-A.ts"
		done
	done
}

arm_D7() { # six sessions on one affiliate, one second apart, revoked at one instant, 5 s cadence
	local rep i label off total
	for rep in 1 2; do
		label=D7-r$rep
		off=$(rnd 5)
		pubs_fresh
		setst "$label.reset" "$(ST '' false "$(cad 5)" '{}' '')"
		sleep 1
		run "$label" D7 5 affa "six sessions"
		total=$((6 + 3 + 5 + 14))
		sub "$label-C" ch1 "$total" affb.jwt
		for i in 1 2 3 4 5 6; do
			sub "$label-s$i" ch1 "$total" affa.jwt
			sleep 1
		done
		sleep 2
		sleep "$off"
		setst "$label" "$(ST '"affa"' false "$(cad 5)" '{}' '')"
		reap
		ccgrade "$label-C"
		rm -f out/"$label"-s*.ts
	done
}

arm_SENT() { # grants that T37 Part A found unrevocable: revalidate 0, 0.5, none with expires stripped, 1.5
	local v label json
	for v in zero half nostrip frac; do
		label=SENT-$v
		pubs_fresh
		case $v in
		zero) json=$(ST '' false '{"affx":0,"pub":null}' '{}' '') ;;
		half) json=$(ST '' false '{"affx":0.5,"pub":null}' '{}' '') ;;
		frac) json=$(ST '' false '{"affx":1.5,"pub":null}' '{}' '') ;;
		nostrip) json=$(ST '' false '{"affx":3,"pub":null}' '{}' '"affx"') ;;
		esac
		setst "$label.reset" "$json"
		sleep 1
		run "$label" SENT "$v" affx ""
		sub "$label-A" ch1 14 affx.jwt
		reap
		rm -f "out/$label-A.ts"
	done
}

for a in "$@"; do
	note "== arm $a"
	"arm_$a"
done
note "arms done: $*"
