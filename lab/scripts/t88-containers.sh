#!/usr/bin/env bash
# T88 rehearsal 5: the receiver package's install route on fresh distributions, in systemd containers
# on one machine (Docker), against a relay and publisher on that machine.
#
#   t88-containers.sh relay  BIN_DIR RUN_DIR        start auth server, relay (0.0.0.0:4480) and a live
#                                                     3 Mb/s publisher of broadcast pt; tokens in RUN_DIR
#   t88-containers.sh host   NAME IMAGE PLATFORM     build and start a systemd container (curl, iproute)
#   t88-containers.sh run    NAME RUN_DIR PKG_OLD PKG_NEW [tsduck-first]
#                                                     criteria 1-3 and 5 on that container; prints a verdict
#   t88-containers.sh diag   NAME RUN_DIR PKG        criterion 4's four refusals and the 0.1 settings file
#   t88-containers.sh stop   RUN_DIR                 stop the relay side and remove the containers
#
# PKG_* are moq-receiver-VERSION.tar.gz files from make-package.sh. The relay side's commands are
# trial-relay.sh's, run as plain processes.

set -uo pipefail
PORT=4480 AUTH=4481 ROOT=demo
q() { docker exec "$1" bash -c "$2"; }

relay() {
	local bin=${1:?} run=${2:?} fp
	mkdir -p "$run/pub"
	"$bin/moq" auth generate --algorithm ES256 --id t88 --out "$run/t88.jwk" --public "$run/pub/t88.jwk" >/dev/null 2>&1
	"$bin/moq" auth generate --algorithm ES256 --id t88 --out "$run/other.jwk" --public "$run/other-pub.jwk" >/dev/null 2>&1
	openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$run/key.pem" \
		-out "$run/cert.pem" -days 30 -subj /CN=t88-trial 2>/dev/null
	fp=$(openssl x509 -in "$run/cert.pem" -outform DER | shasum -a 256 | cut -d' ' -f1)
	echo "$fp" >"$run/fp"
	(umask 077
	"$bin/moq" auth sign --key "$run/t88.jwk" --root $ROOT --publish "" --ttl 1d --id publisher >"$run/pub.tok"
	"$bin/moq" auth sign --key "$run/t88.jwk" --root $ROOT --subscribe pt --ttl 1d --id site >"$run/site.tok"
	"$bin/moq" auth sign --key "$run/other.jwk" --root $ROOT --subscribe pt --ttl 1d --id other >"$run/other.tok")
	nohup "$bin/moq" auth serve --listen 127.0.0.1:$AUTH --key-dir "$run/pub" >"$run/auth.log" 2>&1 &
	echo $! >"$run/pids"
	nohup "$bin/moq-relay" --listen 0.0.0.0:$PORT --listen-tls-cert "$run/cert.pem" --listen-tls-key "$run/key.pem" \
		--auth-url http://127.0.0.1:$AUTH --listen-version moq-lite-07 --quic-congestion-control bbr \
		--quic-gso=false --log-level warn >"$run/relay.log" 2>&1 &
	echo $! >>"$run/pids"
	sleep 2
	nohup bash -c "ffmpeg -loglevel error -re -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=f=440 \
		-c:v libx264 -preset veryfast -g 25 -b:v 2M -c:a aac -f mpegts -muxrate 3M pipe:1 |
		MOQ_CONNECT=https://127.0.0.1:$PORT/$ROOT MOQ_CONNECT_TOKEN=\$(cat '$run/pub.tok') '$bin/moq' \
		--connect-version moq-lite-07 --connect-tls-fingerprint $fp --broadcast pt import ts --passthrough" \
		>"$run/pub.log" 2>&1 &
	echo $! >>"$run/pids"
	sleep 3
	ps -p "$(paste -sd, "$run/pids")" -o pid= | wc -l | tr -d ' ' | sed 's/^/relay side processes up: /'
}

host() {
	local name=${1:?} image=${2:?} plat=${3:?} inst
	case $image in
	ubuntu* | debian*) inst="apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q systemd systemd-sysv curl ca-certificates iproute2 && apt-get clean" ;;
	*) inst="dnf install -y -q systemd iproute procps-ng && dnf clean all" ;;
	esac
	printf 'FROM %s\nRUN %s\nCMD ["/sbin/init"]\n' "$image" "$inst" |
		docker build -q --platform "$plat" -t "t88-$name" - >/dev/null || return 1
	docker rm -f "$name" >/dev/null 2>&1
	docker run -d --name "$name" --platform "$plat" --privileged --cgroupns=host \
		-v /sys/fs/cgroup:/sys/fs/cgroup:rw --add-host host.docker.internal:host-gateway "t88-$name" >/dev/null
	sleep 5
	q "$name" 'systemctl is-system-running 2>&1; . /etc/os-release; echo "$PRETTY_NAME $(uname -m)"'
}

# The settings file, filled in, at /root/receiver.env in the container.
settings() {
	local name=$1 run=$2 tok=${3:-site} fp=${4:-$(cat "$2/fp")} bc=${5:-pt} proto=${6:-moq-lite-07}
	docker exec -i "$name" bash -c 'umask 077; cat >/root/receiver.env' <<EOF
RELAY_URL=https://host.docker.internal:$PORT/$ROOT
RELAY_FINGERPRINT=$fp
TOKEN=$(cat "$run/$tok.tok")
BROADCAST=$bc
OUTPUT=127.0.0.1:5000
DELAY=2s
PROTOCOL=$proto
EOF
}

unpack() {
	local name=$1 f
	for f in "${@:2}"; do
		docker cp "$f" "$name:/root/" >/dev/null && q "$name" "cd /root && tar xzf ${f##*/}"
	done
}

snapshot() {
	q "$1" 'if command -v dpkg-query >/dev/null; then dpkg-query -W -f "\${Package}\n"; else rpm -qa --qf "%{NAME}\n"; fi | sort
		getent passwd | cut -d: -f1 | sort | sed "s/^/user /"
		find /etc /opt /usr/local /var/lib/moq* -xdev 2>/dev/null | grep -vE "^/etc/(ld.so.cache|machine-id|resolv.conf|hosts|hostname|mtab)$" | sort | sed "s/^/file /"
		ss -lnup 2>/dev/null | awk "NR>1{print \"sock \" \$5}" | sort'
}

run() {
	local name=${1:?} run=${2:?} old=${3:?} new=${4:?} first=${5:-} a b
	local vo vn tok
	vo=$(basename "$old" .tar.gz) vn=$(basename "$new" .tar.gz)
	tok=$(cat "$run/site.tok")
	unpack "$name" "$old" "$new"
	settings "$name" "$run"
	if [ "$first" = tsduck-first ]; then
		echo "== TSDuck installed before the package"
		q "$name" "cd /root && t=\$(awk '\$1==\"tsduck\" && \$2 ~ /^el9-'\$(uname -m)'\$/ {print \$4}' $vo/PACKAGES) && curl -fsSL -o ts.rpm \$t && dnf install -y -q ./ts.rpm >/dev/null && rm ts.rpm && tsp --version 2>&1 | head -1"
	fi
	q "$name" 'id op >/dev/null 2>&1 || useradd -m op'
	snapshot "$name" >"$run/$name.before"
	echo "== check, as an unprivileged user"
	q "$name" "install -m 0644 /root/receiver.env /home/op/receiver.env && chown op /home/op/receiver.env && cp -r /root/$vo /home/op/ && chown -R op /home/op/$vo"
	a=$(date +%s)
	q "$name" "su op -c '/home/op/$vo/receiver.sh check /home/op/receiver.env'"
	echo "   check took $(($(date +%s) - a)) s"
	q "$name" "rm -rf /home/op/$vo /home/op/receiver.env"
	snapshot "$name" | grep -v '^file /home\|^user op$' >"$run/$name.after-check"
	grep -v '^user op$' "$run/$name.before" | diff - "$run/$name.after-check" >/dev/null &&
		echo "   criterion 1a: check changed nothing" || {
		echo "   criterion 1a: check CHANGED:"
		grep -v '^user op$' "$run/$name.before" | diff - "$run/$name.after-check" | head
	}
	echo "== install"
	a=$(date +%s)
	q "$name" "/root/$vo/receiver.sh install /root/receiver.env"
	b=$(date +%s)
	echo "   install took $((b - a)) s"
	echo "== listener, 70 s"
	q "$name" "TSDUCK_NO_VERSION_CHECK=1 timeout 72 tsp -I ip --buffer-size 8388608 --local-address 127.0.0.1 5000 -P continuity -P bitrate_monitor --periodic-bitrate 10 -O drop 2>&1 | tail -n +1" >"$run/$name.listen"
	grep -c 'continuity:' "$run/$name.listen" | sed 's/^/   continuity reports: /'
	grep 'bitrate_monitor' "$run/$name.listen" | sed 's/.*TS bitrate: /   TS bitrate: /' | cut -c1-60 | head -8
	echo "== criterion 3: the token"
	echo "   in a process's arguments: $(q "$name" "ps -eo args" | grep -cF "$tok")"
	echo "   in the unit: $(q "$name" "cat /etc/systemd/system/moq-receiver.service" | grep -cF "$tok")"
	echo "   in the journal: $(q "$name" "journalctl -o cat --no-pager" | grep -cF "$tok")"
	echo "== upgrade to $vn"
	q "$name" "sha256sum /etc/moq-receiver/receiver.env" >"$run/$name.env.sum"
	q "$name" "cd /root/$vn && ./receiver.sh upgrade"
	docker exec -i "$name" sha256sum -c --quiet - <"$run/$name.env.sum" && echo "   settings kept"
	echo "== uninstall"
	q "$name" "moq-receiver uninstall"
	snapshot "$name" | grep -v '^file /home\|^user op$' >"$run/$name.after"
	if grep -v '^user op$' "$run/$name.before" | diff - "$run/$name.after" >"$run/$name.diff"; then
		echo "   criterion 5b: the host is as it was before install"
	else
		echo "   criterion 5b: differences from before install:"
		sed 's/^/     /' "$run/$name.diff" | head -20
	fi
}

diag() {
	local name=${1:?} run=${2:?} pkg=${3:?} v fp
	v=$(basename "$pkg" .tar.gz)
	unpack "$name" "$pkg"
	fp=$(cat "$run/fp")
	for c in "wrong-fingerprint site $(printf 'ab%.0s' {1..32}) pt moq-lite-07" \
		"other-key other $fp pt moq-lite-07" "absent-broadcast site $fp nosuch moq-lite-07" \
		"unknown-protocol site $fp pt moq-lite-09" "0.1-settings site $fp pt moq-lite-07-wip"; do
		set -- $c
		settings "$name" "$run" "$2" "$3" "$4" "$5"
		echo "== $1"
		q "$name" "/root/$v/receiver.sh check /root/receiver.env 2>&1 | grep -E 'FAIL|All checks'"
	done
}

stop() {
	local run=${1:?}
	[ -e "$run/pids" ] && kill $(cat "$run/pids") 2>/dev/null
	pkill -f "testsrc2=size=640x360" 2>/dev/null
	docker ps -a --format '{{.Names}}' | grep -E '^t88-' | xargs -r docker rm -f >/dev/null
	true
}

cmd=${1:-}
shift
case $cmd in
relay | host | run | diag | stop) "$cmd" "$@" ;;
*) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//' && exit 2 ;;
esac
