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
WORK=$(mktemp -d)
chmod 0755 "$WORK"
trap 'rm -rf "$WORK"' EXIT

ok() { printf '  ok    %s\n' "$*"; }
fail() {
	printf '  FAIL  %s\n' "$*"
	exit 1
}
manifest() { sed -n "s/^$1=//p" "${2:-$PKG}/MANIFEST"; }
need_root() { [ "$(id -u)" = 0 ] || fail "run this with sudo"; }
moq_version() { moq --version 2>/dev/null | awk '{print $2}'; }

# ARCH, the package family, and TSDuck's name for this distribution (TS), from os-release.
platform() {
	ARCH=$(uname -m)
	[[ $ARCH == x86_64 || $ARCH == aarch64 ]] || fail "this package is for x86-64 or arm64; this host is $ARCH"
	if command -v apt-get >/dev/null; then
		FAMILY=deb
	elif command -v dnf >/dev/null; then
		FAMILY=rpm
	else
		fail "needs apt (Debian, Ubuntu) or dnf (RHEL 9 or later and its rebuilds)"
	fi
	local id ver like
	read -r id ver like < <(. /etc/os-release && echo "$ID ${VERSION_ID%%.*} ${ID_LIKE:-}")
	OS=$(. /etc/os-release && echo "$PRETTY_NAME")
	case " $id $like " in
	*" ubuntu "*) TS=ubuntu$ver ;;
	" debian "*) TS=debian$ver ;;
	*" rhel "*) TS=el$ver ;;
	*) TS=none ;;
	esac
}

# Sets FETCHED to a local copy of the pinned file KIND for PLATFORM, verified against its SHA-256:
# from the package's packages/ directory, PACKAGE_MIRROR, or upstream.
fetch() {
	local sha url f
	read -r sha url < <(awk -v k="$1" -v p="$2" '$1==k && $2==p {print $3, $4}' "$PKG/PACKAGES")
	[ -n "${sha:-}" ] || fail "this package pins no $1 for $2"
	f=$WORK/${url##*/}
	if [ -e "$PKG/packages/${url##*/}" ]; then
		cp "$PKG/packages/${url##*/}" "$f"
	else
		[ -z "${PACKAGE_MIRROR:-}" ] || url=${PACKAGE_MIRROR%/}/${url##*/}
		curl -fsSL --retry 2 -o "$f" "$url" || fail "could not download $url"
	fi
	chmod 0644 "$f"
	[ "$(sha256sum "$f" | cut -d' ' -f1)" = "$sha" ] ||
		fail "${url##*/} does not match the SHA-256 this package pins; nothing installed"
	FETCHED=$f
}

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
	PROTOCOL=${PROTOCOL:-moq-lite-07}
	[ "$PROTOCOL" = moq-lite-07-wip ] && PROTOCOL=moq-lite-07
	ok "settings: all five values filled in"
}

check() {
	echo "Checking (nothing is changed):"
	platform
	ok "$OS, $ARCH"
	command -v systemctl >/dev/null || fail "systemd not found"
	ok "systemd"
	[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] ||
		fail "the clock is not synchronised (timedatectl: NTPSynchronized=no); enable NTP or PTP first"
	ok "clock synchronised"
	(cd "$PKG" && sha256sum --quiet -c SHA256SUMS) || fail "package files do not match SHA256SUMS; download it again"
	ok "package checksums"
	if command -v tsp >/dev/null; then
		ok "TSDuck $(tsp --version 2>&1 | grep -oE '[0-9]+\.[0-9]+-[0-9]+' | head -1), the host's own"
	elif grep -q "^tsduck $TS-$ARCH " "$PKG/PACKAGES"; then
		[ $FAMILY = deb ] || grep -qw epel < <(dnf -q repolist --enabled 2>/dev/null) ||
			fail "TSDuck's $TS package needs libraries from EPEL, which is not enabled: enable it (Rocky, Alma: sudo dnf install epel-release; RHEL: https://docs.fedoraproject.org/en-US/epel/), then run this again"
		ok "TSDuck: install adds TSDuck's $TS package"
	else
		fail "TSDuck is not installed, and TSDuck publishes no package for $OS: build it from source (https://tsduck.io/docs/tsduck-dev.html), then run this again"
	fi
	load "$1"
	ip route get "${OUTPUT%:*}" >/dev/null 2>&1 || fail "no route to the output address ${OUTPUT%:*}"
	ok "route to the output ${OUTPUT%:*}"
	local want bin err bytes
	want=$(manifest moq_version)
	if [ "$(moq_version)" = "$want" ]; then
		bin=$(command -v moq)
		ok "moq $want, installed"
	else
		fetch moq-tar "$ARCH"
		tar -C "$WORK" -xzf "$FETCHED"
		bin=$(find "$WORK" -path '*/bin/moq' -type f | head -1)
		err=$("$bin" --version 2>&1) || fail "moq $want does not run on this host: ${err%%$'\n'*}"
		ok "moq $want: pinned file verified, runs here; install adds its package"
	fi
	err=$WORK/pull.log
	bytes=$(MOQ_CONNECT="$RELAY_URL" MOQ_CONNECT_TOKEN="$TOKEN" timeout 20 "$bin" \
		--connect-version "$PROTOCOL" --connect-tls-fingerprint "$RELAY_FINGERPRINT" --broadcast "$BROADCAST" \
		export ts --passthrough --delay 2s 2>"$err" | head -c 1880000 | wc -c)
	if [ "$bytes" -lt 1880000 ]; then
		local why="the relay did not answer within 20 s (network or firewall: outbound UDP to its port)"
		sed -i -E 's/\x1b\[[0-9;]*m//g' "$err"
		grep -q 'connected version=' "$err" && why="connected, but the relay sent nothing of $BROADCAST in 20 s: check the name, and that it is on air"
		grep -qiE 'fingerprint|certificate' "$err" && why="the relay's certificate does not match RELAY_FINGERPRINT"
		grep -qiE 'unauthori|forbidden|auth token' "$err" && why="the relay refused the token"
		grep -qiE "invalid value .*connect-version" "$err" && why="PROTOCOL=$PROTOCOL is not a version this client speaks"
		echo "  last lines from the client:"
		grep -v 'possible values\|^ *$' | tail -4 | cut -c1-200 | sed 's/^/        /'
		fail "$why"
	fi
	ok "relay reached, certificate matched, token accepted, $BROADCAST received"
	echo "All checks passed."
}

installed() { if [ $FAMILY = deb ]; then dpkg-query -W -f '${Package}\n'; else rpm -qa --qf '%{NAME}\n'; fi | sort -u; }

# Installs the pinned moq, and TSDuck if the host has none, through the host's package manager.
# Records every package that appeared in $OPT/packages, the ones asked for marked with a *.
packages() {
	local want files=() top=() before log=$WORK/pkg.log
	want=$(manifest moq_version)
	if [ "$(moq_version)" != "$want" ]; then
		fetch "moq-$FAMILY" "$ARCH" && files+=("$FETCHED") && top+=(moq)
	fi
	if ! command -v tsp >/dev/null; then
		fetch tsduck "$TS-$ARCH" && files+=("$FETCHED") && top+=(tsduck)
	fi
	[ ${#files[@]} = 0 ] && { ok "moq $want and TSDuck already installed"; return 0; }
	before=$(installed)
	if [ $FAMILY = deb ]; then
		{ apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${files[@]}"; } >"$log" 2>&1
	else
		dnf install -y -q "${files[@]}" >"$log" 2>&1
	fi || {
		tail -5 "$log" | sed 's/^/        /'
		fail "the package manager could not install ${top[*]}"
	}
	install -d -m 0755 "$OPT"
	{
		printf '*%s\n' "${top[@]}"
		comm -13 <(echo "$before") <(installed) | grep -vxE "$(
			IFS='|'
			echo "${top[*]}"
		)"
		cat "$OPT/packages" 2>/dev/null || true
	} | sort -u >"$WORK/rec" && install -m 0644 "$WORK/rec" "$OPT/packages"
	ok "installed ${top[*]} with $([ $FAMILY = deb ] && echo apt || echo dnf), from files matching their pins"
}

unpackage() {
	[ -s "$OPT/packages" ] || return 0
	local top=() deps=() p
	mapfile -t top < <(sed -n 's/^\*//p' "$OPT/packages")
	if [ $FAMILY = deb ]; then
		apt-get purge -y -q "${top[@]}" >/dev/null 2>&1
		# Only dependencies it brought that nothing else now needs.
		mapfile -t deps < <(comm -12 <(grep -v '^\*' "$OPT/packages") \
			<(apt-get -s autoremove 2>/dev/null | awk '/^Remv/{print $2}' | sort))
		[ ${#deps[@]} = 0 ] || apt-get purge -y -q "${deps[@]}" >/dev/null 2>&1
	else
		dnf remove -y -q "${top[@]}" >/dev/null 2>&1
	fi
	for p in "${top[@]}"; do grep -qx "$p" < <(installed) && echo "  FAIL  package $p is still installed"; done
	ok "removed the packages install added: ${top[*]}${deps:+ and ${#deps[@]} of their dependencies}"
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
	install -m 0755 "$PKG/run.sh" "$PKG/receiver.sh" "$OPT/$v/"
	install -m 0644 "$PKG/MANIFEST" "$PKG/PACKAGES" "$PKG/README.md" "$OPT/$v/"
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
	[ -d "${SC%/*}" ] || lines+=("# made: ${SC%/*}")
	install -d -m 0755 "${SC%/*}"
	{
		echo "# $NAME: room for the 8 MB UDP buffers its client asks for. uninstall restores the values below."
		printf '%s\n' "${lines[@]}"
	} >"$SC"
	sysctl -q -p "$SC" >/dev/null 2>&1
	for k in net.core.rmem_max net.core.wmem_max; do
		[ "$(sysctl -n "$k")" -ge "$BUF" ] && continue
		restore_buffers
		printf '  warn  %s\n' "the kernel refused to raise $k (in a container?); the service runs on the host's limits, and its journal warns of them"
		return 0
	done
	ok "UDP buffers allowed up to 8 MB ($SC)"
}

restore_buffers() {
	[ -e "$SC" ] || return 0
	local k v
	while read -r k v; do
		[ "$(sysctl -n "$k")" = "$BUF" ] && sysctl -q -w "$k=$v" >/dev/null
	done < <(sed -n 's/^# was: \([a-z_.]*\) = \([0-9]*\)$/\1 \2/p' "$SC")
	k=$(sed -n 's/^# made: //p' "$SC")
	rm -f "$SC"
	[ -z "$k" ] || rmdir "$k" 2>/dev/null
}

# A process still mapping a library, or running a binary, an update has replaced.
stale() {
	local cg p
	cg=$(systemctl show "$NAME" -p ControlGroup --value 2>/dev/null)
	[ -n "$cg" ] && [ -r "/sys/fs/cgroup$cg/cgroup.procs" ] || return 1
	while read -r p; do
		grep -qsE '(\.so[^ ]*|/bin/[^ /]+) \(deleted\)$' "/proc/$p/maps" && return 0
	done <"/sys/fs/cgroup$cg/cgroup.procs"
	return 1
}

install_() {
	need_root
	[ -e "$UNIT" ] && fail "already installed; use upgrade, or uninstall first"
	check "${1:-}" || exit 1
	echo "Installing:"
	packages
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
	sleep 20
	status
}

status() {
	local v
	v=$(manifest version "$OPT/current" 2>/dev/null)
	echo "$NAME ${v:-not installed}, moq $(moq_version)"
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
	[ "$(manifest version)" != "$(manifest version "$OPT/current")" ] ||
		fail "version $(manifest version) is already installed"
	check "$ETC/receiver.env" || exit 1
	echo "Upgrading:"
	packages
	place
	hold_restarts
	raise_buffers
	unit >"$UNIT"
	systemctl daemon-reload && systemctl restart "$NAME" || fail "the service did not restart"
	ok "service restarted on $(manifest version), moq $(moq_version)"
	sleep 20
	status
}

uninstall() {
	need_root
	platform
	systemctl disable --now "$NAME" >/dev/null 2>&1
	unpackage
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
