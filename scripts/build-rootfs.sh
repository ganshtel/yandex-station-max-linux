#!/usr/bin/env bash
# Build a blank Debian 13 ARM64 ext4 using only normal user privileges.
# Usage: bash scripts/build-rootfs.sh IMAGE TRIXIE_TAR NEW_DIR [--password]
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/sbin:/sbin"
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# == 3 || ( $# == 4 && $4 == --password ) ]] || die 'usage: build-rootfs.sh IMAGE TRIXIE_TAR NEW_DIR [--password]'
(( EUID != 0 )) || die 'Run as an ordinary user, not as root.'
kernel=$(realpath -e "$1")
archive=$(realpath -e "$2")
out=$(realpath -m "$3")
[[ -f $kernel && -f $archive && $out =~ ^/[a-zA-Z0-9._/-]+$ ]] || die 'Supply two files and a new simple output path (no spaces).'
qemu=${QEMU:-qemu-system-aarch64}
command -v "$qemu" >/dev/null || die 'Missing qemu-system-aarch64'
printf '%s  %s\n' 48fb00926fe468d83ca04ee6775f36350d17e0f328dfcb03aadb5de0c52ae3f6 "$archive" | sha256sum -c -
mkdir -m 700 -- "$out"
cd "$out"
mkdir -p tmp etc/apt/{empty,preferences.d} var/lib/apt/lists/partial var/cache/apt/archives/partial var/log/apt
export TMPDIR="$out/tmp"
# Initialise a separate arm64 package cache from the verified OCI layer.
tar xzf "$archive" usr/share/keyrings/debian-archive-keyring.pgp var/lib/dpkg/status
cp usr/share/keyrings/debian-archive-keyring.pgp archive.gpg
cat >apt.conf <<EOF
Dir "$out/";
Dir::Etc "$out/etc/apt/";
Dir::Etc::parts "empty";
Dir::Etc::main "-";
Dir::Etc::sourcelist "sources.list";
Dir::Etc::sourceparts "empty";
Dir::State "$out/var/lib/apt/";
Dir::State::status "$out/var/lib/dpkg/status";
Dir::Cache "$out/var/cache/apt/";
Dir::Log "$out/var/log/apt/";
Dir::Bin::methods "/usr/lib/apt/methods";
Dir::Bin::dpkg "/usr/bin/dpkg";
Dir::Bin::solvers "/usr/lib/apt/solvers";
APT::Architecture "arm64";
APT::Architectures { "arm64"; };
Acquire::Languages "none";
Acquire::Retries "2";
EOF
echo "deb [arch=arm64 signed-by=$out/archive.gpg] https://deb.debian.org/debian trixie main" >etc/apt/sources.list
echo "deb [arch=arm64 signed-by=$out/archive.gpg] https://deb.debian.org/debian-security trixie-security main" >>etc/apt/sources.list
packages=(busybox-static systemd systemd-sysv systemd-resolved udev dbus chrony
          iproute2 procps kmod ca-certificates login passwd util-linux e2fsprogs)
APT_CONFIG=$out/apt.conf apt-get -o APT::Update::Error-Mode=any update
APT_CONFIG=$out/apt.conf apt-get --download-only --no-install-recommends -y install "${packages[@]}"
sha256sum var/cache/apt/archives/*.deb >packages.sha256
mkdir cpio
dpkg-deb -x var/cache/apt/archives/busybox-static_*_arm64.deb busybox
install -m 0755 busybox/usr/bin/busybox cpio/busybox
cat >cpio/init <<'INIT'
#!/busybox sh
set -eu
bb=/busybox
for d in dev proc sys run rootfs; do "$bb" mkdir -p "/$d"; done
"$bb" mount -t devtmpfs devtmpfs /dev
exec >/dev/ttyAMA0 2>&1
"$bb" mount -t proc proc /proc
"$bb" mount -t sysfs sysfs /sys
"$bb" mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs /run
n=0
while [ ! -b /dev/vda ]; do
    n=$((n+1)); [ "$n" -lt 20 ] || exit 1
    "$bb" sleep 1
done
"$bb" mount -t ext4 -o rw,errors=remount-ro /dev/vda /rootfs
[ -f /rootfs/opt/offline/stmax-provisioning ]
"$bb" cp /busybox /run/busybox
"$bb" cp /setup /run/setup
if [ -s /pw ]; then "$bb" cp /pw /run/pw; fi
for d in dev proc sys run; do "$bb" mount --move "/$d" "/rootfs/$d"; done
exec "$bb" switch_root /rootfs /bin/bash /run/setup
INIT
cat >cpio/setup <<'SETUP'
#!/bin/bash
set -eu
export LC_ALL=C DEBIAN_FRONTEND=noninteractive PATH=/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin
finish() {
    export code=$?
    exec /run/busybox sh -c '
      /run/busybox sync
      /run/busybox mount -o remount,ro / || code=81
      echo "PROVISION_RESULT=$code"
      /run/busybox poweroff -f
    '
}
trap finish EXIT
mkdir -p /dev/pts
mount -t devpts -o mode=620,gid=5 devpts /dev/pts
ln -sfn /dev/pts/ptmx /dev/ptmx
mkdir -p /dev/shm
mount -t tmpfs -o mode=1777,nosuid,nodev tmpfs /dev/shm
floor=$(stat -c %Y /opt/offline/stmax-provisioning)
if [ "$(date +%s)" -lt "$floor" ]; then date -u -s "@$floor"; fi
apt-get -y --no-install-recommends --no-remove install /opt/offline/*.deb
test -z "$(dpkg --audit)"
test -x /usr/lib/systemd/systemd
test -L /sbin/init
rm -f /usr/sbin/policy-rc.d
rm -rf /opt/offline
printf '# Root is mounted by initramfs.\n' >/etc/fstab
printf 'stmax\n' >/etc/hostname
printf '127.0.0.1 localhost\n127.0.1.1 stmax\n::1 localhost ip6-localhost\n' >/etc/hosts
mkdir -p /etc/systemd/network
printf '[Match]\nType=ether\nName=eth* en*\n[Network]\nDHCP=ipv4\n' >/etc/systemd/network/20-wired.network
ln -sfn /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
systemctl --root=/ enable systemd-networkd.service systemd-resolved.service chrony.service
systemctl --root=/ set-default multi-user.target
if [ -s /run/pw ]; then
    chpasswd -e </run/pw
    rm -f /run/pw
else
    passwd -l root
fi
printf 'stmax-debian-13-arm64-v1\n' > /etc/stmax-root
: > /etc/machine-id
rm -f /var/lib/dbus/machine-id /var/lib/systemd/random-seed /var/lib/systemd/credential.secret
mkdir -p /var/lib/dbus
ln -s /etc/machine-id /var/lib/dbus/machine-id
dpkg-query -W -f='${binary:Package}\t${Version}\n' | sort > /etc/stmax-packages.tsv
cat >/etc/systemd/system/stmax-qemu-check.service <<'UNIT'
[Unit]
Description=Station Debian boot test on QEMU virt
ConditionPathExists=/dev/ttyAMA0
After=basic.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/stmax-qemu-check
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
UNIT
cat >/usr/local/sbin/stmax-qemu-check <<'CHECK'
#!/bin/sh
set -eu
tr '\000' '\n' </proc/device-tree/compatible | grep -Fxq 'linux,dummy-virt' || exit 0
test "$(cat /proc/1/comm)" = systemd
test "$(findmnt -rn -o FSTYPE /)" = ext4
test "$(dpkg --print-architecture)" = arm64
test -e /sys/fs/cgroup/cgroup.controllers
test -x /usr/bin/apt
echo STMAX_SYSTEMD_OK >/dev/ttyAMA0
CHECK
chmod 0755 /usr/local/sbin/stmax-qemu-check
systemctl --root=/ enable stmax-qemu-check.service
SETUP
chmod 755 cpio/init cpio/setup
trap 'rm -f cpio/pw setup.cpio.gz' EXIT
if [[ ${4:-} == --password ]]; then
    command -v openssl >/dev/null || die 'Missing openssl'
    printf 'root:' >cpio/pw
    openssl passwd -6 >>cpio/pw
fi
(cd cpio && find . -print0 | cpio --null --quiet --owner=0:0 -o -H newc | gzip -n >../setup.cpio.gz)
fakeroot bash -euc '
    umask 022
    mkdir fs
    tar --same-owner --same-permissions -xzf "$1" -C fs
    mkdir -p fs/opt/offline
    cp var/cache/apt/archives/*.deb fs/opt/offline/
    touch fs/opt/offline/stmax-provisioning
    truncate -s 2048M staging.ext4
    mke2fs -q -t ext4 -b 4096 -m 1 -E lazy_itable_init=1,lazy_journal_init=1 -d fs -L stmaxroot -F staging.ext4
' prepare "$archive"
timeout 480 "$qemu" -machine virt,gic-version=2 -cpu cortex-a53 -smp 4 -m 1536 \
  -accel tcg -nodefaults -display none -monitor none -serial stdio -no-reboot \
  -nic none -kernel "$kernel" -initrd setup.cpio.gz \
  -drive if=none,file=staging.ext4,format=raw,id=debian \
  -device virtio-blk-device,drive=debian -device virtio-rng-device </dev/null >provision.log 2>&1 ||
  die 'QEMU provisioning failed; see provision.log'
grep -q '^PROVISION_RESULT=0' provision.log || die 'Offline installation failed; see provision.log'
e2fsck -pf staging.ext4 || [[ $? == 1 ]]
e2fsck -fn staging.ext4
mv staging.ext4 rootfs.ext4
echo "Ready: $out/rootfs.ext4"
