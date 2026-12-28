#!/usr/bin/env bash
# Keep holes in the ext4 disk so that the nominal 2 GiB image fits in RAM.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../out"
[[ -f rootfs.ext4 && ! -L rootfs.ext4 ]] || { echo 'Need a regular rootfs.ext4'; exit 1; }
tmp=$(mktemp .netpack.XXXXXXXX)
trap 'rm -f -- "$tmp"' EXIT
tar --format=gnu --sparse --hole-detection=raw --numeric-owner --owner=0 --group=0 -cf - rootfs.ext4 | gzip -1n > "$tmp"
mv -f "$tmp" rootfs.tar.gz
sha256sum rootfs.tar.gz >netboot.sha256
cat netboot.sha256
