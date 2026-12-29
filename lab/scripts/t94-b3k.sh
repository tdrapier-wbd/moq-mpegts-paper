#!/usr/bin/env bash
# T94 run 3: the export's SRT key length (moq#12699, moq#12848), on one host with no live source.
# A relay and an import of CLIP as t94.grp, then six cells of CELL_S each, every one against an
# srt-live-transmit peer at debug logging; arrival on the peer's UDP output via lane-arrival.py.
#
#   K1  caller --pbkeylen 32           -> listener pbkeylen=32
#   K2  caller, no key length          -> listener pbkeylen=32
#   K3  caller ?pbkeylen=32 in the URL -> listener pbkeylen=32
#   K4  listener --pbkeylen 32         <- caller pbkeylen=32
#   K5  listener --pbkeylen 32         <- caller pbkeylen=16 (to be refused)
#   K6  listener, no key length        <- caller pbkeylen=32
#
# Usage: BIN=<bin dir> t94-b3k.sh   (foreground; ~2 min)
# Env: OUT (~/t94k), CLIP (~/contrib-10m.ts), CELL_S (10).
# The passphrase never reaches a log: srt-live-transmit's output is filtered, the export reads it
# from MOQ_SRT_PASSPHRASE.
set -uo pipefail

: "${BIN:?bin dir}"
OUT=${OUT:-$HOME/t94k}
CLIP=${CLIP:-$HOME/contrib-10m.ts}
CELL_S=${CELL_S:-10}
PORT=4741
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=moq-cli-flags.sh
source "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"
CLIENT="$BIN/moq --connect-tls-insecure ${MOQ_GSO[*]} --connect https://127.0.0.1:$PORT/anon"
SLT="srt-live-transmit -loglevel:debug"
REDACT="2>&1 | sed -uE 's/passphrase=[^&]*/passphrase=<redacted>/g'"

rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT" || exit 1
PASS=$OUT/pass
(umask 077 && head -c 64 /dev/urandom | base64 | tr -dc A-Za-z0-9 | head -c 24 >"$PASS")
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
stamp() { echo "$(now) $*" | tee -a events.txt; }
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
cleanup() {
	for s in *.sid; do [ -e "$s" ] && stop "${s%.sid}"; done
	rm -f "$PASS"
}
trap cleanup EXIT

{
	moq_record_build "$BIN/moq" "$BIN/moq-relay" || true
	cat "$BIN.sha"
} >build.txt
moq_relay_public "127.0.0.1:$PORT" localhost --log-level warn
bg relay "$(printf '%q ' "$BIN/moq-relay" "${RELAY_ARGV[@]}")"
sleep 2
bg import "tsp -I file $CLIP -P regulate -O file - | $CLIENT --broadcast t94.grp import ts --passthrough"
sleep 5
stamp "up"

# caller CELL TX_ARGS URL_QUERY: the export dials a libsrt listener at pbkeylen=32.
caller() {
	local cell=$1 args=$2 query=$3 udp=$((5420 + ${1#K}))
	bg "$cell-rx" "$SLT 'srt://:9420?mode=listener&passphrase=$(cat "$PASS")&pbkeylen=32&latency=1000' udp://127.0.0.1:$udp $REDACT"
	sleep 1
	bg "$cell-tx" "MOQ_SRT_PASSPHRASE=\$(cat $PASS) RUST_LOG=info,moq_srt=debug $CLIENT --broadcast t94.grp export srt --passthrough --connect 'srt://127.0.0.1:9420?streamid=t94-enc$query' $args --latency 1s"
	sleep 2
	stamp "$cell: $(python3 "$HERE/lane-arrival.py" "$CELL_S" "$udp" 2>&1 | cut -c1-120)"
	stop "$cell-tx"
	stop "$cell-rx"
}
# listener CELL TX_ARGS RX_KEYLEN: a libsrt caller at RX_KEYLEN dials the export.
listener() {
	local cell=$1 args=$2 keylen=$3 udp=$((5420 + ${1#K}))
	bg "$cell-tx" "MOQ_SRT_PASSPHRASE=\$(cat $PASS) RUST_LOG=info,moq_srt=debug $CLIENT --broadcast t94.grp export srt --passthrough --listen 127.0.0.1:9421 $args --latency 1s"
	sleep 2
	bg "$cell-rx" "$SLT 'srt://127.0.0.1:9421?passphrase=$(cat "$PASS")&pbkeylen=$keylen&latency=1000' udp://127.0.0.1:$udp $REDACT"
	sleep 2
	stamp "$cell: $(python3 "$HERE/lane-arrival.py" "$CELL_S" "$udp" 2>&1 | cut -c1-120)"
	stop "$cell-rx"
	stop "$cell-tx"
}

caller K1 "--pbkeylen 32" ""
caller K2 "" ""
caller K3 "" "&pbkeylen=32"
listener K4 "--pbkeylen 32" 32
listener K5 "--pbkeylen 32" 16
listener K6 "" 32
stamp "done"
