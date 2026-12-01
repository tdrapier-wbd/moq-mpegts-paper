#!/usr/bin/env bash
# Builds the T88 package, moq-receiver-VERSION.tar.gz, from built binaries: run on the Linux x86-64
# host that built them. The package carries this kit's scripts, `moq`, a MANIFEST (versions, and the
# oldest glibc `moq` accepts, which `receiver.sh check` enforces) and SHA256SUMS. TSDuck is the
# receiver host's own.
#
# Usage: make-package.sh VERSION MOQ_DIR OUT_DIR
#   MOQ_DIR   a directory holding `moq`, with MOQ_DIR.sha beside it (the commit) if there is one

set -euo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
VERSION=${1:?VERSION} MOQ_DIR=${2:?MOQ_DIR} OUT=${3:?OUT_DIR}
D=$OUT/moq-receiver-$VERSION
rm -rf "$D" && mkdir -p "$D/bin"
install -m 0755 "$MOQ_DIR/moq" "$D/bin/"
install -m 0755 "$KIT/receiver.sh" "$KIT/run.sh" "$D/"
install -m 0644 "$KIT/receiver.env.example" "$KIT/README.md" "$D/"
glibc=$(objdump -T "$D/bin/moq" | grep -oE 'GLIBC_[0-9]+\.[0-9]+' |
	sed 's/GLIBC_//' | sort -Vu | tail -1)
cat >"$D/MANIFEST" <<EOF
version=$VERSION
moq_commit=$(head -1 "$MOQ_DIR.sha" 2>/dev/null || echo unknown)
glibc_min=${glibc:-0}
EOF
(cd "$D" && find . -type f ! -name SHA256SUMS | sort | xargs sha256sum >SHA256SUMS)
tar -C "$OUT" -czf "$D.tar.gz" "moq-receiver-$VERSION"
cat "$D/MANIFEST"
ls -l "$D.tar.gz"
