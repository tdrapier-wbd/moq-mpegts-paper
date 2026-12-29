#!/usr/bin/env bash
# P2-z's matrix, from the box under test: per arm, the source on CPUs 1-3, the server pinned to
# CPUS by p2z-serve.sh, and the receivers ramped on the load host by p2z-load.sh over ssh; then
# everything stopped and the load host's files copied back. One arm at a time; resumable (an arm
# whose grade exists is skipped).
#
#   LOAD=<ssh alias> SELF=<this host's private address> p2z-drive.sh <out-root> [arm...]
#
# Arms: srt120 srt120e srt1000 srt2 moq moqpt http https (default: all; moqpt is moq on the passthrough lane). Env: CLIP (~/contrib-10m.ts),
# BIN (~/bin-0696908f; the relay here, the exports there), STEPS ("50 100 150 200 250 300"),
# SETTLE_S (30), MEASURE_S (45), CPUS (0,4). The encrypted arm reads ~/.p2z-pass on both hosts.
set -uo pipefail
ROOT=${1:?out root}
shift
ARMS=("$@")
[ ${#ARMS[@]} -gt 0 ] || ARMS=(srt120 srt120e srt1000 srt2 moq moqpt http https)
LOAD=${LOAD:?LOAD}
SELF=${SELF:?SELF}
CLIP=${CLIP:-$HOME/contrib-10m.ts}
BIN=${BIN:-$HOME/bin-0696908f}
read -r -a STEPS <<<"${STEPS:-50 100 150 200 250 300}"
export SETTLE_S=${SETTLE_S:-30} MEASURE_S=${MEASURE_S:-45} CPUS=${CPUS:-0,4}
HERE=$(cd "$(dirname "$0")" && pwd)
SIDE=(taskset -c "1-3,5-7")
SECS=$((${#STEPS[@]} * (SETTLE_S + MEASURE_S) + 600))
# shellcheck source=moq-cli-flags.sh
. "$HERE/moq-cli-flags.sh"
moq_cli_detect "$BIN/moq" "$BIN/moq-relay"

SRCS=()
src() {
	setsid "${SIDE[@]}" "$@" >>"$D/source.log" 2>&1 </dev/null &
	SRCS+=($!)
}
stop_srcs() {
	local s
	for s in "${SRCS[@]}"; do pkill -INT -s "$s" 2>/dev/null; done
	sleep 1
	for s in "${SRCS[@]}"; do pkill -KILL -s "$s" 2>/dev/null; done
	SRCS=()
}
trap stop_srcs EXIT
paced() { echo "tsp -I file $CLIP -P regulate"; }

nginx_conf() {
	local tls=$1
	mkdir -p "$D/ngx/tmp"
	cat >"$D/ngx/nginx.conf" <<-EOF
		daemon off;
		master_process on;
		worker_processes 2;
		pid ngx.pid;
		error_log error.log warn;
		events { worker_connections 4096; }
		http {
			types { application/vnd.apple.mpegurl m3u8; video/mp2t ts; }
			access_log off;
			sendfile on; tcp_nopush on; keepalive_requests 100000; keepalive_timeout 60s;
			client_body_temp_path tmp; proxy_temp_path tmp; fastcgi_temp_path tmp; uwsgi_temp_path tmp; scgi_temp_path tmp;
			server {
				listen 18741 reuseport;
				$([ "$tls" = 1 ] && echo "listen 18742 ssl reuseport; ssl_certificate $HOME/p2z-cert.pem; ssl_certificate_key $HOME/p2z-key.pem; ssl_protocols TLSv1.3;")
				root $D/www;
				location ~ \.m3u8\$ { add_header Cache-Control "max-age=1"; }
			}
		}
	EOF
}

for arm in "${ARMS[@]}"; do
	D=$ROOT/$arm
	[ -s "$D/grade.json" ] && {
		echo "skip $arm"
		continue
	}
	mkdir -p "$D"
	echo "$(date -u +%T) $arm"
	lat=120 kind=srt target="$SELF:9801" target2="" passfile=0 pt=""
	case "$arm" in
	srt120 | srt120e | srt1000)
		[ "$arm" = srt1000 ] && lat=1000
		[ "$arm" = srt120e ] && passfile=1
		src bash -c "$(paced) -O ip 127.0.0.1:5101"
		server=("$HOME/srt-fanout" -p 9801 -u 127.0.0.1:5101 -l "$lat")
		;;
	srt2)
		kind=srt2 target2="$SELF:9802"
		src bash -c "$(paced) -O ip 127.0.0.1:5101"
		src bash -c "$(paced) -O ip 127.0.0.1:5102"
		server=(bash -c "$HOME/srt-fanout -p 9801 -u 127.0.0.1:5101 & $HOME/srt-fanout -p 9802 -u 127.0.0.1:5102 & wait")
		;;
	moq | moqpt)
		[ "$arm" = moqpt ] && pt=--passthrough
		kind=moq target="https://$SELF:4831/anon"
		moq_relay_public "0.0.0.0:4831" localhost --log-level warn
		argv=()
		for x in "${RELAY_ARGV[@]}"; do case "$x" in *quic-gso=false) ;; *) argv+=("$x") ;; esac done
		server=("$BIN/moq-relay" "${argv[@]}")
		;;
	http | https)
		kind=http
		mkdir -p "$D/www/hls"
		src bash -c "$(paced) -O ip 239.255.0.95:5195 --local-address 127.0.0.1 --enforce-burst"
		src python3 "$HERE/t61-epochseg.py" "$D/www/hls" --group 239.255.0.95:5195 --duration 2 --window 6 --extra 3
		nginx_conf "$([ "$arm" = https ] && echo 1 || echo 0)"
		server=(nginx -p "$D/ngx" -e "$D/ngx/error.log" -c "$D/ngx/nginx.conf")
		target="http://$SELF:18741/hls/index.m3u8"
		[ "$arm" = https ] && target="https://$SELF:18742/hls/index.m3u8"
		;;
	esac
	if [ "$passfile" = 1 ]; then SRT_PASSPHRASE=$(cat ~/.p2z-pass); else SRT_PASSPHRASE=; fi
	export SRT_PASSPHRASE
	setsid bash "$HERE/p2z-serve.sh" "$D" "$SECS" -- "${server[@]}" </dev/null >"$D/serve.out" 2>&1 &
	SP=$!
	unset SRT_PASSPHRASE
	sleep 3
	[ "$kind" = moq ] && src bash -c "$(paced) -O file - | $BIN/moq --connect-tls-insecure --connect https://127.0.0.1:4831/anon --broadcast p2z import ts $pt"
	[ "$kind" = http ] && sleep 10
	sleep 5
	ssh -o BatchMode=yes "$LOAD" "mkdir -p ~/p2z-run/$arm; vmstat -n 5 > ~/p2z-run/$arm-vmstat.txt 2>&1 & VP=\$!; \
		TARGET=$target TARGET2=$target2 LAT=$lat SETTLE_S=$SETTLE_S MEASURE_S=$MEASURE_S \
		$([ "$passfile" = 1 ] && echo 'P2Z_ENC=1') PT=$pt DELAY=2s bash ~/r1229/scripts/p2z-load.sh $kind ~/p2z-run/$arm ${STEPS[*]}; kill \$VP" \
		>"$D/load.out" 2>&1 </dev/null
	kill -TERM "$SP" 2>/dev/null
	wait "$SP" 2>/dev/null
	stop_srcs
	scp -q -r "$LOAD:p2z-run/$arm" "$D/load" && scp -q "$LOAD:p2z-run/$arm-vmstat.txt" "$D/load/vmstat.txt"
	python3 "$HERE/p2z-grade.py" "$D/serve.tsv" "$D/load/marks.tsv" --json "$D/grade.json" | tee "$D/grade.txt"
	rm -rf "$D/www"
done
echo DONE
