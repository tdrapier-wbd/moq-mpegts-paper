#!/usr/bin/env bash
# T88's revocation check: per-site token keys and `trial-relay.sh revoke`, its commands run as plain
# processes on one machine, against a live publisher of `pt`. Criteria in test-88, § Handover readiness.
#
#   t88-revoke-check.sh BIN_DIR RUN_DIR      BIN_DIR holds moq and moq-relay; verdicts in RUN_DIR/summary.txt

set -uo pipefail
BIN=${1:?BIN_DIR} RUN=${2:?RUN_DIR}
PORT=4490 AUTH=4491 INTERNAL=4492 ROOT=t88
TO=$(command -v timeout || command -v gtimeout) || {
	echo "needs timeout (coreutils)" >&2
	exit 2
}
mkdir -p "$RUN/pub" "$RUN/sites" && cd "$RUN" || exit 2
: >summary.txt
PIDS=()
trap 'kill "${PIDS[@]}" 2>/dev/null' EXIT

say() { echo "$*" | tee -a summary.txt; }
size() { stat -f %z "$1" 2>/dev/null || stat -c %s "$1"; }
alive() { kill -0 "$1" 2>/dev/null && echo yes || echo no; }
verdict() { if [ "$2" = 1 ]; then say "criterion $1: pass  $3"; else say "criterion $1: FAIL  $3"; fi; }
key() { "$BIN/moq" auth generate --algorithm ES256 --id "site-$1" --out "sites/$1.jwk" --public "pub/site-$1.jwk" >/dev/null 2>&1; }
tok() { (umask 077 && "$BIN/moq" auth sign --key "sites/$1.jwk" --root $ROOT --subscribe pt --ttl 1d --id "$1" >"$2"); }
recv() { # recv TOKEN_FILE OUT [SECS]: a receiver as the kit runs it, for SECS or in the background
	local cmd=("$BIN/moq" --connect-version moq-lite-07 --connect-tls-fingerprint "$FP" --broadcast pt export ts --passthrough --delay 2s)
	if [ -n "${3:-}" ]; then
		MOQ_CONNECT=https://127.0.0.1:$PORT/$ROOT MOQ_CONNECT_TOKEN=$(cat "$1") "$TO" "$3" "${cmd[@]}" >"$2.ts" 2>"$2.log"
		size "$2.ts"
	else
		MOQ_CONNECT=https://127.0.0.1:$PORT/$ROOT MOQ_CONNECT_TOKEN=$(cat "$1") "${cmd[@]}" >"$2.ts" 2>"$2.log" &
		PIDS+=($!)
	fi
}

"$BIN/moq" auth generate --algorithm ES256 --id t88 --out t88.jwk --public pub/t88.jwk >/dev/null 2>&1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout key.pem -out cert.pem \
	-days 2 -subj /CN=t88-revoke 2>/dev/null
FP=$(openssl x509 -in cert.pem -outform DER | shasum -a 256 | cut -d' ' -f1)
(umask 077 && "$BIN/moq" auth sign --key t88.jwk --root $ROOT --publish "" --ttl 1d --id publisher >pub.tok)
key a && key b && tok a a1.tok && tok b b.tok

"$BIN/moq" auth serve --listen 127.0.0.1:$AUTH --key-dir pub >auth.log 2>&1 &
PIDS+=($!)
MOQ_INTERNAL_LISTEN=127.0.0.1:$INTERNAL "$BIN/moq-relay" --listen 127.0.0.1:$PORT --listen-tls-cert cert.pem \
	--listen-tls-key key.pem --auth-url http://127.0.0.1:$AUTH --listen-version moq-lite-07 --log-level warn >relay.log 2>&1 &
PIDS+=($!)
sleep 2
ffmpeg -loglevel error -re -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=f=440 \
	-c:v libx264 -preset veryfast -g 25 -b:v 2M -c:a aac -f mpegts -muxrate 3M pipe:1 2>ffmpeg.log |
	MOQ_CONNECT=https://127.0.0.1:$PORT/$ROOT MOQ_CONNECT_TOKEN=$(cat pub.tok) "$BIN/moq" --connect-version moq-lite-07 \
		--connect-tls-fingerprint "$FP" --broadcast pt import ts --passthrough >pub.log 2>&1 &
PUB=$!
PIDS+=("$PUB")
sleep 4
say "build: $("$BIN/moq" --version), $("$BIN/moq-relay" --version)"

recv a1.tok a
A=${PIDS[-1]}
recv b.tok b
B=${PIDS[-1]}
sleep 6
a0=$(size a.ts) b0=$(size b.ts)
verdict 1 "$([ "$a0" -gt 0 ] && [ "$b0" -gt 0 ] && echo 1)" "a ${a0} B, b ${b0} B after 6 s"

rm -f pub/site-a.jwk sites/a.jwk
ra=$(recv a1.tok a-new 6) rb=$(recv b.tok b-new 6)
verdict 2 "$([ "$ra" = 0 ] && [ "$rb" -gt 0 ] && echo 1)" "a's new pull ${ra} B ($(grep -oiE 'unauthori[sz]ed|forbidden|denied|refused' a-new.log | head -1)), b's ${rb} B"

s1=$(size a.ts)
sleep 5
s2=$(size a.ts)
say "reported: with a's key deleted and no re-check, a's live session $([ "$s2" -gt "$s1" ] && echo "kept delivering (+$((s2 - s1)) B in 5 s)" || echo "stopped")"

t0=$(date +%s)
"$BIN/moq" auth revalidate --internal-url http://127.0.0.1:$INTERNAL --prefix $ROOT >revalidate.log 2>&1
rc=$?
sleep 5
aend=$(alive "$A") a5=$(size a.ts) b5=$(size b.ts)
sleep 2
a7=$(size a.ts)
sleep 8
b15=$(size b.ts)
verdict 3 "$([ $rc = 0 ] && [ "$aend" = no ] && [ "$a7" = "$a5" ] && [ "$b15" -gt "$b5" ] && [ "$(alive "$B")" = yes ] && [ "$(alive "$PUB")" = yes ] && echo 1)" \
	"revalidate rc $rc; 5 s on: a's receiver running $aend, a +$((a7 - a5)) B over 2 s more; b +$((b15 - b5)) B over 10 s, running $(alive "$B"); publisher running $(alive "$PUB"); ($(($(date +%s) - t0)) s)"
say "a's receiver, last line: $(tail -1 a.log | sed 's/\x1b\[[0-9;]*m//g' | cut -c1-160)"

key a && tok a a2.tok
r2=$(recv a2.tok a-reissued 6) r1=$(recv a1.tok a-old 6)
verdict 4 "$([ "$r2" -gt 0 ] && [ "$r1" = 0 ] && echo 1)" "a's reissued token ${r2} B, its first ${r1} B"
echo REVOKE_CHECK_DONE
