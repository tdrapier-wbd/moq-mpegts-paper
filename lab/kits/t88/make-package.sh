#!/usr/bin/env bash
# Builds the T88 package, moq-receiver-VERSION.tar.gz: this kit's scripts, a MANIFEST and PACKAGES,
# which pins by SHA-256 every upstream file `receiver.sh` may install. Each `moq` file is upstream's
# release asset, checked against the release's SHA256SUMS and its build-provenance attestation
# before it is pinned; TSDuck's packages are pinned by the digest GitHub reports, since TSDuck
# publishes no checksum, signature or attestation. Needs `gh` and network; runs on any host.
#
# Usage: make-package.sh VERSION MOQ_VERSION OUT_DIR [PLATFORM...]
#   PLATFORM  bundles that platform's files for a host without access to GitHub, e.g. ubuntu24-x86_64,
#             el9-aarch64 (TSDuck's targets: ubuntu24 ubuntu26 debian13 el9 el10)

set -euo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
VERSION=${1:?VERSION} MV=${2:?MOQ_VERSION} OUT=${3:?OUT_DIR}
shift 3
TSDUCK=${TSDUCK:-3.46-5001}
# TSDuck's last release with EL9 packages.
TSDUCK_EL9=${TSDUCK_EL9:-3.44-4676}
D=$OUT/moq-receiver-$VERSION
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
sha() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

TAG=moq-cli-v$MV
BASE=https://github.com/moq-dev/moq/releases/download/$TAG
declare -A MOQ=(
	[moq-tar x86_64]=$TAG-x86_64-unknown-linux-gnu.tar.gz [moq-tar aarch64]=$TAG-aarch64-unknown-linux-gnu.tar.gz
	[moq-deb x86_64]=moq_${MV}_amd64.deb [moq-deb aarch64]=moq_${MV}_arm64.deb
	[moq-rpm x86_64]=moq-$MV-1.x86_64.rpm [moq-rpm aarch64]=moq-$MV-1.aarch64.rpm
)
gh release download "$TAG" -R moq-dev/moq -D "$WORK" -p SHA256SUMS "${MOQ[@]/#/-p}" >/dev/null
(cd "$WORK" && sha -c --quiet --ignore-missing SHA256SUMS)
lines=()
for k in "${!MOQ[@]}"; do
	f=${MOQ[$k]}
	gh attestation verify "$WORK/$f" -R moq-dev/moq \
		--signer-workflow moq-dev/moq/.github/workflows/release-binary.yml >/dev/null
	lines+=("$k $(sha "$WORK/$f" | cut -d' ' -f1) $BASE/$f")
done

for t in ubuntu24 ubuntu26 debian13 el10 el9; do
	v=$TSDUCK
	[ $t = el9 ] && v=$TSDUCK_EL9
	for a in x86_64 aarch64; do
		case $t in
		el*) f=tsduck-$v.$t.$a.rpm ;;
		*) f=tsduck_$v.${t}_$([ $a = x86_64 ] && echo amd64 || echo arm64).deb ;;
		esac
		d=$(gh api "repos/tsduck/tsduck/releases/tags/v$v" --jq ".assets[]|select(.name==\"$f\")|.digest")
		[ -n "$d" ] || { echo "make-package: no $f in TSDuck v$v" >&2; exit 1; }
		lines+=("tsduck $t-$a ${d#sha256:} https://github.com/tsduck/tsduck/releases/download/v$v/$f")
	done
done

rm -rf "$D" && mkdir -p "$D"
install -m 0755 "$KIT/receiver.sh" "$KIT/run.sh" "$D/"
install -m 0644 "$KIT/receiver.env.example" "$KIT/README.md" "$D/"
printf '%s\n' "${lines[@]}" | sort >"$D/PACKAGES"
cat >"$D/MANIFEST" <<EOF
version=$VERSION
moq_version=$MV
tsduck_version=$TSDUCK
EOF
for p in "$@"; do
	a=${p##*-} t=${p%-*}
	mkdir -p "$D/packages"
	awk -v a="$a" -v tp="$t-$a" '($2==a && $1 ~ /^moq-/) || ($1=="tsduck" && $2==tp) {print $4}' "$D/PACKAGES" |
		while read -r u; do
			if [ -e "$WORK/${u##*/}" ]; then cp "$WORK/${u##*/}" "$D/packages/"; else curl -fsSL "$u" -o "$D/packages/${u##*/}"; fi
		done
done
(cd "$D" && find . -type f ! -name SHA256SUMS | sort | while read -r f; do sha "$f"; done >SHA256SUMS)
# bsdtar, as on macOS, would carry extended attributes that GNU tar warns of on every file.
x=()
[[ $(tar --version) == *bsdtar* ]] && x=(--no-xattrs --no-mac-metadata)
tar "${x[@]}" -C "$OUT" -czf "$D.tar.gz" "moq-receiver-$VERSION"
cat "$D/MANIFEST"
ls -l "$D.tar.gz"
