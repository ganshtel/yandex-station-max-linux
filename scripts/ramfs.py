#!/usr/bin/env python3
"""Select a small Debian arm64 shell and its ELF dependencies, without chroot."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

base, dest, bb, sources = map(Path, sys.argv[1:])
dirs = ('dev proc sys run tmp root etc etc/alternatives usr/bin usr/sbin '
        'usr/lib/aarch64-linux-gnu var/lib/dpkg var/tmp newroot')
for directory in dirs.split():
    (dest / directory).mkdir(exist_ok=True, parents=True)
for path in ['tmp', 'var/tmp']:
    (dest / path).chmod(0o1777)

seen = set()


def include(path):
    if path in seen:
        return
    seen.add(path)
    src, dst = base / path, dest / path
    dst.parent.mkdir(parents=True, exist_ok=True)
    if src.is_symlink():
        link = os.readlink(src)
        dst.symlink_to(link)
        if path not in ('bin', 'lib', 'sbin'):
            target = os.path.normpath(os.path.join('/' + os.path.dirname(path), link)).lstrip('/')
            include(target)
        return
    if not src.is_file():
        raise SystemExit(f'Required Debian file is missing: {path}')
    shutil.copyfile(src, dst)
    dst.chmod(0o755 if src.stat().st_mode & 0o111 else 0o644)
    if src.read_bytes()[:4] == b'\x7fELF':
        deps = subprocess.check_output(['readelf', '-d', src], text=True)
        for lib in re.findall(r'\(NEEDED\).*?\[(.*?)\]', deps):
            include('usr/lib/aarch64-linux-gnu/' + lib)


for path in ('bin lib sbin usr/lib/ld-linux-aarch64.so.1 etc/debian_version '
             'etc/passwd etc/group etc/nsswitch.conf etc/os-release').split():
    include(path)
for prog in 'sh dash bash cat uname dpkg ls tr tar'.split():
    include('usr/bin/' + prog)
for frm, to in [(bb, 'usr/bin/busybox'), (sources / 'init', 'init'),
                (sources / 'dhcp', 'etc/udhcpc.script')]:
    shutil.copyfile(frm, dest / to)
    (dest / to).chmod(0o755)
for name in ('ip udhcpc mount umount lsmod blkid sha256sum grep df dmesg du touch chmod '
             'cp mv mkdir gzip gunzip head tail cut sed awk free date stty '
             'wget less wc rm ln sleep poweroff reboot sync vi ps ping readlink '
             'losetup setsid dirname sort find dd hexdump clear lsusb id printf').split():
    (dest / 'usr/bin' / name).symlink_to('busybox')
print('Debian runtime:', len(seen), 'files')
