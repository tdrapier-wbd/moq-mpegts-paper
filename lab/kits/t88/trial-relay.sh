#!/usr/bin/env bash
# The sender's side of T88: a relay whose certificate persists across restarts, with its own token
# key, fed by two imports of this host's contribution group at the package's build: `ma`
# (media-aware, programme 1) and `pt` (passthrough). Units moq-trial-{auth,relay,pub-ma,pub-pt}.
#
#   trial-relay.sh install --bin DIR --public IP [--port 4480]   as root; keeps an existing cert and key
#   trial-relay.sh token --id NAME [--broadcast pt|ma] [--days 30]  a subscribe token on stdout
#   trial-relay.sh revoke --id NAME                               end NAME's tokens and live sessions
#   trial-relay.sh fingerprint                                    the certificate's SHA-256
#   trial-relay.sh status | uninstall
#
# The relay listens on the host's private address; receivers dial https://<public IP>:<port>/t88
# and pin the fingerprint. Tokens from this relay's keys admit nothing on any other relay. Each NAME
# gets its own signing key, so revoking one site leaves the others and the publishers connected; a
# token issued after a revoke comes from a new key, and the revoked tokens stay refused.

set -euo pipefail
ETC=/etc/moq-trial UNITS=/etc/systemd/system USR=ubuntu ROOT=t88 AUTH_PORT=4441 INTERNAL_PORT=4442
# moq-lite-06 has no SUBSCRIBE_SKIP or GROUP_END, so its exports log false skips (moq#10014).
PROTOCOL=moq-lite-07
GROUP=239.255.0.1:5000
NAMES=(moq-trial-pub-ma moq-trial-pub-pt moq-trial-relay moq-trial-auth)

die() {
	echo "trial-relay: $*" >&2
	exit 2
}
need_root() { [ "$(id -u)" = 0 ] || die "run as root"; }
conf() { sed -nE "s/^$1=//p" "$ETC/trial.conf"; }
fingerprint() { openssl x509 -in "$ETC/cert.pem" -outform DER | sha256sum | cut -d' ' -f1; }

install_trial() {
	local bin="" public="" port=4480 addr fp
	while [ $# -gt 0 ]; do
		case $1 in
		--bin) bin=$2; shift 2 ;;
		--public) public=$2; shift 2 ;;
		--port) port=$2; shift 2 ;;
		*) die "install: unknown option $1" ;;
		esac
	done
	[ -x "$bin/moq" ] && [ -x "$bin/moq-relay" ] || die "install: no moq and moq-relay in '$bin'"
	[ -n "$public" ] || die "install: --public IP is required"
	addr=$(ip -4 route get 1.1.1.1 | sed -nE 's/.* src ([0-9.]+).*/\1/p')
	[ -n "$addr" ] || die "install: no private address found"

	mkdir -p "$ETC/pub" "$ETC/sites"
	if [ ! -s "$ETC/cert.pem" ]; then
		(umask 077 && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 365 \
			-subj "/CN=$public" -addext "subjectAltName=IP:$public,IP:$addr" \
			-keyout "$ETC/key.pem" -out "$ETC/cert.pem" 2>/dev/null)
	fi
	if [ ! -s "$ETC/t88.jwk" ]; then
		(umask 077 && "$bin/moq" auth generate --algorithm ES256 --id t88 \
			--out "$ETC/t88.jwk" --public "$ETC/pub/t88.jwk")
	fi
	chown "$USR:$USR" "$ETC/key.pem"
	chmod 0600 "$ETC/key.pem" "$ETC/t88.jwk"
	chmod 0644 "$ETC/cert.pem" "$ETC/pub/t88.jwk"
	fp=$(fingerprint)
	printf 'BIN=%s\nPUBLIC=%s\nADDR=%s\nPORT=%s\n' "$bin" "$public" "$addr" "$port" >"$ETC/trial.conf"
	# The publishers' token lasts as long as the certificate.
	(umask 077 && printf 'MOQ_CONNECT=https://%s:%s/%s?jwt=%s\n' "$addr" "$port" "$ROOT" \
		"$("$bin/moq" auth sign --key "$ETC/t88.jwk" --root "$ROOT" --publish "" --ttl 400d --id publisher)" \
		>"$ETC/publisher.env")
	chown "$USR:$USR" "$ETC/publisher.env"

	unit moq-trial-auth "Token check for the T88 trial relay (loopback only)" "" \
		"$bin/moq auth serve --listen 127.0.0.1:$AUTH_PORT --key-dir $ETC/pub"
	unit moq-trial-relay "T88 trial relay, certificate in $ETC" moq-trial-auth.service \
		"$bin/moq-relay --listen $addr:$port --listen-tls-cert $ETC/cert.pem --listen-tls-key $ETC/key.pem --auth-url http://127.0.0.1:$AUTH_PORT --listen-version $PROTOCOL --quic-congestion-control bbr --quic-gso=false --log-level warn"
	unit moq-trial-pub-ma "T88 trial import, media-aware (ma)" moq-trial-relay.service \
		"/bin/bash -o pipefail -c 'tsp -I ip $GROUP --local-address 127.0.0.1 --buffer-size 16777216 -O file - | $bin/moq --connect-version $PROTOCOL --connect-tls-fingerprint $fp --broadcast ma import ts --program 1'"
	unit moq-trial-pub-pt "T88 trial import, passthrough (pt)" moq-trial-relay.service \
		"/bin/bash -o pipefail -c 'tsp -I ip $GROUP --local-address 127.0.0.1 --buffer-size 16777216 -O file - | $bin/moq --connect-version $PROTOCOL --connect-tls-fingerprint $fp --broadcast pt import ts --passthrough'"
	# `revoke` re-checks live sessions through this listener; a drop-in sorting after it may move it.
	mkdir -p "$UNITS/moq-trial-relay.service.d"
	printf '[Service]\nEnvironment=MOQ_INTERNAL_LISTEN=127.0.0.1:%s\n' "$INTERNAL_PORT" \
		>"$UNITS/moq-trial-relay.service.d/internal.conf"
	systemctl daemon-reload
	for n in moq-trial-auth moq-trial-relay moq-trial-pub-ma moq-trial-pub-pt; do
		systemctl reset-failed "$n" 2>/dev/null || true
		{ systemctl enable "$n" && systemctl restart "$n"; } >/dev/null 2>&1 || die "install: $n did not start"
	done
	echo "relay https://$public:$port/$ROOT  fingerprint $fp"
}

# unit NAME DESCRIPTION AFTER EXEC
unit() {
	local env=""
	[[ $1 == moq-trial-pub-* ]] && env="EnvironmentFile=$ETC/publisher.env"
	cat >"$UNITS/$1.service" <<EOF
[Unit]
Description=$2
After=network-online.target ${3}
Wants=${3}

[Service]
User=$USR
$env
ExecStart=$4
Restart=always
RestartSec=2
MemoryMax=4G
LogRateLimitIntervalSec=30s
LogRateLimitBurst=200

[Install]
WantedBy=multi-user.target
EOF
}

token() {
	local id="" bcast=pt days=30
	while [ $# -gt 0 ]; do
		case $1 in
		--id) id=$2; shift 2 ;;
		--broadcast) bcast=$2; shift 2 ;;
		--days) days=$2; shift 2 ;;
		*) die "token: unknown option $1" ;;
		esac
	done
	site_id token "$id"
	if [ ! -s "$ETC/sites/$id.jwk" ]; then
		mkdir -p "$ETC/sites"
		(umask 077 && "$(conf BIN)/moq" auth generate --algorithm ES256 --id "site-$id" \
			--out "$ETC/sites/$id.jwk" --public "$ETC/pub/site-$id.jwk") >/dev/null
		chmod 0644 "$ETC/pub/site-$id.jwk"
	fi
	"$(conf BIN)/moq" auth sign --key "$ETC/sites/$id.jwk" --root "$ROOT" --subscribe "$bcast" \
		--ttl "${days}d" --id "$id"
}

site_id() {
	[[ $2 =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "$1: --id NAME takes lower-case letters, digits and '-'"
}

revoke() {
	local id="" listen
	[ "${1:-}" = --id ] && id=${2:-}
	site_id revoke "$id"
	[ -e "$ETC/pub/site-$id.jwk" ] || die "revoke: no key for '$id'"
	rm -f "$ETC/pub/site-$id.jwk" "$ETC/sites/$id.jwk"
	listen=$(systemctl show moq-trial-relay -p Environment | grep -oE 'MOQ_INTERNAL_LISTEN=[^ ]+' | tail -1 | cut -d= -f2)
	[ -n "$listen" ] || die "revoke: key removed, but the relay has no internal listener: live sessions last until they reconnect (re-run install)"
	"$(conf BIN)/moq" auth revalidate --internal-url "http://$listen" --prefix "$ROOT" >/dev/null ||
		die "revoke: key removed, but the relay did not re-check its sessions at $listen"
	echo "revoked $id: its tokens are refused and its sessions re-checked"
}

case ${1:-} in
install)
	need_root
	shift
	install_trial "$@"
	;;
token)
	need_root
	shift
	token "$@"
	;;
revoke)
	need_root
	shift
	revoke "$@"
	;;
fingerprint) fingerprint ;;
status)
	for n in "${NAMES[@]}"; do
		systemctl show "$n" -p Id -p ActiveState -p NRestarts -p ExecMainStartTimestamp | paste -sd' '
	done
	;;
uninstall)
	need_root
	for n in "${NAMES[@]}"; do
		systemctl disable --now "$n" >/dev/null 2>&1 || true
		rm -f "$UNITS/$n.service"
	done
	rm -f "$UNITS/moq-trial-relay.service.d/internal.conf"
	rmdir "$UNITS/moq-trial-relay.service.d" 2>/dev/null || true
	systemctl daemon-reload
	rm -rf "$ETC"
	;;
*) die "usage: trial-relay.sh install --bin DIR --public IP [--port P] | token --id NAME [--broadcast pt|ma] [--days N] | revoke --id NAME | fingerprint | status | uninstall" ;;
esac
