#!/usr/bin/env bash
# Build the same arm64 Image for the board and QEMU virt. No device writes.
set -euo pipefail
export LC_ALL=C TZ=UTC
umask 022
cd "$(dirname "$0")/.."
[[ $PWD =~ ^[a-zA-Z0-9_./-]+$ ]] || { echo 'Build under a simple path without spaces.' >&2; exit 1; }
export ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE-aarch64-linux-gnu-}
export KBUILD_BUILD_TIMESTAMP='2026-12-01T00:00:00Z' KBUILD_BUILD_USER=builder
export KBUILD_BUILD_HOST=station SOURCE_DATE_EPOCH=1796083200 KBUILD_BUILD_VERSION=1
jobs=${JOBS:-$(nproc)}
if [[ -z ${JOBS:-} && $jobs -gt 12 ]]; then jobs=12; fi
[[ $jobs =~ ^[1-9][0-9]*$ ]] || exit 2
out=$PWD/out
work=$PWD/build
obj=$work/obj
linux=$work/linux-6.18.67
mkdir -p "$obj" "$out"
python3 scripts/fetch.py cache
if [[ ! -f $linux/.stmax-source ]]; then
    [[ ! -e $linux ]] || { echo "Unverified source directory: $linux" >&2; exit 1; }
    mkdir -p "$work"
    tar -C "$work" --no-same-owner -xf cache/linux-6.18.67.tar.xz
    touch "$linux/.stmax-source"
fi
scratch=$(mktemp -d "$work/pack.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch"/{base,root}
tar -C "$scratch/base" --no-same-owner -xzf cache/trixie-arm64.tar.gz
dpkg-deb -x cache/busybox-static.deb "$scratch/bb"
python3 scripts/ramfs.py "$scratch/base" "$scratch/root" "$scratch/bb/usr/bin/busybox" initramfs
make_kernel() { make -s -C "$linux" O="$obj" -j"$jobs" "$@"; }
cp kernel/stmax_defconfig "$obj/.config"
"$linux/scripts/config" --file "$obj/.config" --set-str INITRAMFS_SOURCE "../ram.cpio.gz"
make_kernel olddefconfig
for key in ARCH_MESON SERIAL_MESON_CONSOLE SERIAL_AMBA_PL011_CONSOLE MMC_MESON_GX EXT4_FS \
    DEVTMPFS VIRTIO_BLK VIRTIO_NET BLK_DEV_LOOP TMPFS USB_STORAGE PCI_HOST_GENERIC USB_XHCI_PCI DWMAC_MESON \
    MDIO_BUS_MUX_MESON_G12A REALTEK_PHY BLK_DEV_INITRD RD_GZIP; do
    grep -qx "CONFIG_${key}=y" "$obj/.config" || { echo "Missing CONFIG_$key"; exit 1; }
done
make_kernel scripts_dtc
cc -O2 -o "$scratch/gen_init_cpio" "$linux/usr/gen_init_cpio.c"
printf 'nod /dev/console 0600 0 0 c 5 1\nnod /dev/null 0666 0 0 c 1 3\n' >"$scratch/nodes"
(
    cd "$scratch/root"
    find . -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
    find . -print0 | sort -z | cpio --null -o --quiet --reproducible -H newc --owner 0:0
    "$scratch/gen_init_cpio" -t "$SOURCE_DATE_EPOCH" "$scratch/nodes"
) | gzip -n -9 >"$scratch/ram.cpio.gz"
cmp -s "$scratch/ram.cpio.gz" "$work/ram.cpio.gz" || mv "$scratch/ram.cpio.gz" "$work/"
cpp -nostdinc -I "$linux/include" -I "$linux/arch/arm64/boot/dts/amlogic" \
    -undef -D__DTS__ -x assembler-with-cpp board/station-max-rev5.dts >"$scratch/board.pp"
"$obj/scripts/dtc/dtc" -I dts -O dtb -o "$scratch/board.dtb" "$scratch/board.pp"
printf '4b5712021d4a3f24252fd1ca14bf20c5b7ac2aeb4ea4c945f7c2b8bc51508267  %s\n' "$scratch/board.dtb" | sha256sum -c -
make_kernel Image
image=$obj/arch/arm64/boot/Image
python3 - "$image" "$work/ram.cpio.gz" <<'PY'
from pathlib import Path
import sys
img, cpio = (Path(arg).read_bytes() for arg in sys.argv[1:])
if img[56:60] != b'ARM\x64' or img.count(cpio) != 1 or len(img) > 18*1024*1024:
    sys.exit('Image, embedded initramfs or 18 MiB size check failed')
PY
install -m 644 "$image" "$out/Image"
install -m 644 "$scratch/board.dtb" "$out/board.dtb"
install -m 644 "$obj/.config" "$out/kernel.config"
install -m 644 "$work/ram.cpio.gz" "$out/ram.cpio.gz"
(cd "$out" && sha256sum Image board.dtb kernel.config ram.cpio.gz >SHA256SUMS && sha256sum -c SHA256SUMS && wc -c Image board.dtb)
