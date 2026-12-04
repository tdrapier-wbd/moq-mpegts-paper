#!/usr/bin/env bash
# moq-receiver: install, check, report on, upgrade and remove the receive stage. See README.md.
#
#   receiver.sh check receiver.env      every precondition, changing nothing
#   sudo receiver.sh install receiver.env
#   receiver.sh status
#   sudo receiver.sh upgrade            from a newer package's directory; keeps the settings
#   sudo receiver.sh uninstall          removes everything install made, and says what is left

set -uo pipefail
umask 022
PKG=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
NAME=moq-receiver
OPT=/opt/$NAME ETC=/etc/$NAME UNIT=/etc/systemd/system/$NAME.service LINK=/usr/local/sbin/$NAME
NR=/etc/needrestart/conf.d/$NAME.conf
SC=/etc/sysctl.d/90-$NAME.conf BUF=8388608
REQUIRED=(RELAY_URL RELAY_FINGERPRINT TOKEN BROADCAST OUTPUT)

ok() { printf '  ok    %s\n' "$*"; }
fail() {
	printf '  FAIL  %s\n' "$*"
	exit 1
}
manifest() { sed -n "s/^$1=//p" "$PKG/MANIFEST"; }
need_root() { [ "$(id -u)" = 0 ] || fail "run this with sudo"; }

load() {
	[ -r "${1:-}" ] || fail "settings file '${1:-}' not found or not readable"
	set -a
	# shellcheck disable=SC1090
	. "$1"
	set +a
	local v
	for v in "${REQUIRED[@]}"; do
		[ -n "${!v:-}" ] && [[ ${!v} != *"<"* ]] || fail "$v is not filled in, in $1"
	done
	RELAY_FINGERPRINT=$(tr -d ':' <<<"$RELAY_FINGERPRINT" | tr 'A-F' 'a-f')
	[[ $RELAY_FINGERPRINT =~ ^[0-9a-f]{64}$ ]] ||
		fail "RELAY_FINGERPRINT must be 64 hexadecimal characters (a SHA-256), colons allowed"
	ok "settings: all five values filled in"
}

check() {
	echo "Checking (nothing is changed):"
	[ "$(uname -m)" = x86_64 ] || fail "this package is for x86-64; this host is $(uname -m)"
	ok "architecture x86-64"
	command -v systemctl >/dev/null || fail "systemd not found"
	ok "systemd"
	command -v tsp >/dev/null ||
		fail "TSDuck not found (tsp): install TSDuck's package for this system from https://github.com/tsduck/tsduck/releases first"
	ok "TSDuck $(tsp --version 2>&1 | grep -oE '[0-9]+\.[0-9]+-[0-9]+' | head -1)"
	local have want
	have=$(ldd --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+$')
	want=$(manifest glibc_min)
	[ -n "$have" ] && [ "$(printf '%s\n%s\n' "$want" "$have" | sort -V | head -1)" = "$want" ] ||
		fail "needs glibc $want or later; this host has ${have:-none found}"
	ok "glibc $have (needs $want)"
	[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] ||
		fail "the clock is not synchronised (timedatectl: NTPSynchronized=no); enable NTP or PTP first"
	ok "clock synchronised"
	(cd "$PKG" && sha256sum --quiet -c SHA256SUMS) || fail "package files do not match SHA256SUMS; download it again"
	ok "package checksums"
	load "$1"
	ip route get "${OUTPUT%:*}" >/dev/null 2>&1 || fail "no route to the output address ${OUTPUT%:*}"
	ok "route to the output ${OUTPUT%:*}"
	local err bytes
	err=$(mktemp)
	local sep='?'
	[[ $RELAY_URL == *\?* ]] && sep='&'
	bytes=$(MOQ_CONNECT="$RELAY_URL${sep}jwt=$TOKEN" timeout 20 "$PKG/bin/moq" \
		--connect-version "${PROTOCOL:-moq-lite-07-wip}" --connect-tls-fingerprint "$RELAY_FINGERPRINT" --broadcast "$BROADCAST" export ts --passthrough --delay 2s \
		2>"$err" | head -c 1880000 | wc -c)
	if [ "$bytes" -lt 1880000 ]; then
		local why="the relay did not answer within 20 s (network or firewall: outbound UDP to its port)"
		grep -qiE 'fingerprint|certificate' "$err" && why="the relay's certificate does not match RELAY_FINGERPRINT"
		grep -qiE 'unauthori|forbidden|denied|401|403|token' "$err" && why="the relay refused the token"
		grep -qiE 'not found|unannounced|no such broadcast' "$err" && why="the relay has no broadcast named $BROADCAST"
		echo "  last lines from the client:"
		sed -E 's/\x1b\[[0-9;]*m//g' "$err" | tail -5 | sed 's/^/        /'
		rm -f "$err"
		fail "$why"
	fi
	rm -f "$err"
	ok "relay reached, certificate matched, token accepted, $BROADCAST received"
	echo "All checks passed."
}

unit() {
	cat <<EOF
[Unit]
Description=MoQ receive stage ($NAME)
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
User=$NAME
EnvironmentFile=$ETC/receiver.env
ExecStart=$OPT/current/run.sh
Restart=always
RestartSec=2
MemoryMax=8G
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
EOF
}

place() {
	local v
	v=$(manifest version)
	install -d -m 0755 "$OPT/$v"
	install -m 0755 "$PKG/bin/moq" "$PKG/run.sh" "$PKG/receiver.sh" "$OPT/$v/"
	install -m 0644 "$PKG/MANIFEST" "$PKG/README.md" "$OPT/$v/"
	ln -sfn "$OPT/$v" "$OPT/current"
	ln -sfn "$OPT/current/receiver.sh" "$LINK"
	ok "version $v in $OPT/$v"
}

# Ubuntu's and Debian's needrestart restarts services after the host's automatic updates, by default.
hold_restarts() {
	[ -d /etc/needrestart ] || return 0
	install -d -m 0755 "${NR%/*}"
	cat >"$NR" <<EOF
# $NAME: a restart costs seconds of output, so its operator restarts it, in a maintenance window.
\$nrconf{override_rc}{qr(^$NAME\\.service\$)} = 0;
EOF
	ok "host updates leave the service running ($NR)"
}

# The client asks for 8 MB UDP buffers; a stock kernel caps them far lower. Limits already higher are left alone.
raise_buffers() {
	[ -e "$SC" ] && { ok "UDP buffers allowed up to 8 MB ($SC)"; return 0; }
	local k v lines=()
	for k in net.core.rmem_max net.core.wmem_max; do
		v=$(sysctl -n "$k") || fail "cannot read $k"
		[ "$v" -lt "$BUF" ] && lines+=("# was: $k = $v" "$k = $BUF")
	done
	[ ${#lines[@]} = 0 ] && { ok "UDP buffers already allowed 8 MB or more"; return 0; }
	{
		echo "# $NAME: room for the 8 MB UDP buffers its client asks for. uninstall restores the values below."
		printf '%s\n' "${lines[@]}"
	} >"$SC"
	sysctl -q -p "$SC" >/dev/null || fail "could not raise the UDP buffer limits ($SC)"
	ok "UDP buffers allowed up to 8 MB ($SC)"
}

restore_buffers() {
	[ -e "$SC" ] || return 0
	local k v
	while read -r k v; do
		[ "$(sysctl -n "$k")" = "$BUF" ] && sysctl -q -w "$k=$v" >/dev/null
	done < <(sed -n 's/^# was: \([a-z_.]*\) = \([0-9]*\)$/\1 \2/p' "$SC")
	rm -f "$SC"
}

# A process still mapping a library an update has replaced.
stale() {
	local cg p
	cg=$(systemctl show "$NAME" -p ControlGroup --value 2>/dev/null)
	[ -n "$cg" ] && [ -r "/sys/fs/cgroup$cg/cgroup.procs" ] || return 1
	while read -r p; do
		grep -qsE '\.so[^ ]* \(deleted\)$' "/proc/$p/maps" && return 0
	done <"/sys/fs/cgroup$cg/cgroup.procs"
	return 1
}

install_() {
	need_root
	[ -e "$UNIT" ] && fail "already installed; use upgrade, or uninstall first"
	check "${1:-}" || exit 1
	echo "Installing:"
	id "$NAME" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$NAME"
	ok "service user $NAME"
	place
	install -d -m 0700 "$ETC"
	install -m 0600 "$1" "$ETC/receiver.env"
	ok "settings in $ETC/receiver.env, readable by root only"
	hold_restarts
	raise_buffers
	unit >"$UNIT"
	systemctl daemon-reload && systemctl enable --now "$NAME" >/dev/null 2>&1 || fail "the service did not start"
	ok "service $NAME enabled and started"
	sleep 15
	status
}

status() {
	local v
	v=$(sed -n 's/^version=//p' "$OPT/current/MANIFEST" 2>/dev/null)
	echo "$NAME ${v:-not installed}"
	systemctl show "$NAME" -p ActiveState -p SubState -p NRestarts -p ActiveEnterTimestamp 2>/dev/null |
		sed 's/^/  /'
	local s since run=()
	since=$(stat -c %Y "$UNIT" 2>/dev/null || echo 0)
	s=$(systemctl show "$NAME" -p InvocationID --value 2>/dev/null)
	[ -z "$s" ] || run=("_SYSTEMD_INVOCATION_ID=$s")
	s=$(journalctl -u "$NAME" "${run[@]}" --since "@$since" -o cat -r 2>/dev/null | grep -m1 'bitrate_monitor:')
	if [ -n "$s" ]; then
		echo "  output, latest sample: ${s#*bitrate_monitor: }"
	else
		echo "  output: no sample yet (one every 10 s once media flows)"
	fi
	stale && echo "  libraries updated since it started: restart it in a maintenance window (sudo systemctl restart $NAME)"
	echo "  warnings since installed or upgraded: $(warnings --since "@$since" | wc -l | tr -d ' '); latest of the running service:"
	warnings "${run[@]}" --since "@$since" | tail -3 | cut -c1-200 | sed 's/^/    /'
}

warnings() {
	journalctl -u "$NAME" "$@" -o cat 2>/dev/null | sed -E 's/\x1b\[[0-9;]*m//g' |
		{ grep -E 'WARN|ERROR|Error|FAIL|continuity:' || true; }
}

upgrade() {
	need_root
	[ -e "$UNIT" ] || fail "not installed; use install"
	[ "$PKG" != "$(readlink -f "$OPT/current")" ] || fail "run upgrade from the new package's directory"
	[ "$(manifest version)" != "$(sed -n 's/^version=//p' "$OPT/current/MANIFEST")" ] ||
		fail "version $(manifest version) is already installed"
	check "$ETC/receiver.env" || exit 1
	echo "Upgrading:"
	place
	hold_restarts
	raise_buffers
	unit >"$UNIT"
	systemctl daemon-reload && systemctl restart "$NAME" || fail "the service did not restart"
	ok "service restarted on $(manifest version)"
	sleep 15
	status
}

uninstall() {
	need_root
	systemctl disable --now "$NAME" >/dev/null 2>&1
	rm -f "$UNIT" "$LINK" "$NR"
	restore_buffers
	systemctl daemon-reload
	rm -rf "$OPT" "$ETC"
	id "$NAME" >/dev/null 2>&1 && userdel "$NAME"
	local left=()
	for p in "$UNIT" "$LINK" "$NR" "$SC" "$OPT" "$ETC"; do [ -e "$p" ] && left+=("$p"); done
	id "$NAME" >/dev/null 2>&1 && left+=("user $NAME")
	pgrep -f "$OPT/" >/dev/null && left+=("a running process from $OPT")
	[ ${#left[@]} = 0 ] || fail "left behind: ${left[*]}"
	ok "removed; nothing of $NAME remains"
}

case ${1:-} in
check) check "${2:-}" ;;
install) install_ "${2:-}" ;;
status) status ;;
upgrade) upgrade ;;
uninstall) uninstall ;;
*)
	sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
