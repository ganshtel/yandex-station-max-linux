#!/usr/bin/env bash
# Keep package cache, guest logs and filesystem private. Stage in a fresh directory.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
mkdir -p build out
if [[ -e out/rootfs.ext4 || -L out/rootfs.ext4 ]]; then
    echo "Refusing to overwrite out/rootfs.ext4" >&2
    exit 1
fi
stage=$(mktemp -d "$PWD/build/debian.XXXXXXXX")
echo "Build logs and package manifest: $stage/work"
bash scripts/build-rootfs.sh out/Image cache/trixie-arm64.tar.gz "$stage/work" "$@"
install -m 600 "$stage/work/packages.sha256" out/packages.sha256
chmod 600 "$stage/work/rootfs.ext4"
mv "$stage/work/rootfs.ext4" out/rootfs.ext4
(cd out && sha256sum rootfs.ext4 > rootfs.sha256)
