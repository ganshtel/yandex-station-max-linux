#!/usr/bin/env python3
"""Download pinned inputs or validate an existing cache. No root required."""
import hashlib
from pathlib import Path
import sys
import subprocess
import tempfile

FILES = {
    'linux-6.18.67.tar.xz': (
        '5101aecb9198c8153f6915b5f5186333b8e5f01b7f19ae465f39c14dc3a0a54c',
        'https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.18.67.tar.xz',
        'https://mirrors.edge.kernel.org/pub/linux/kernel/v6.x/linux-6.18.67.tar.xz'),
    'trixie-arm64.tar.gz': (
        '48fb00926fe468d83ca04ee6775f36350d17e0f328dfcb03aadb5de0c52ae3f6',
        'https://raw.githubusercontent.com/debuerreotype/docker-debian-artifacts/'
        '657d5664bd8e7d6833fa48225b8110774cc17666/trixie/slim/oci/blobs/rootfs.tar.gz'),
    'busybox-static.deb': (
        'c833be48abfa16bc19c4966ec93e289ff1ce5d2f1476cad3a57bd105378cd15c',
        'https://deb.debian.org/debian/pool/main/b/busybox/busybox-static_1.37.0-6+b9_arm64.deb',
        'https://snapshot.debian.org/file/6d31276d7d9ae8fd1fd27b9b368bef89e7677d62')
}


def digest(path):
    with path.open('rb') as f:
        h = hashlib.sha256()
        for block in iter(lambda: f.read(1024 * 1024), b''):
            h.update(block)
        return h.hexdigest()


def fetch(cache):
    cache.mkdir(parents=True, exist_ok=True)
    for name, (expected, *urls) in FILES.items():
        path = cache / name
        if not path.exists():
            for url in urls:
                with tempfile.NamedTemporaryFile(dir=cache, delete=False) as tmp:
                    partial = Path(tmp.name)
                try:
                    res = subprocess.run(['curl', '--fail', '--location', '--retry', '2',
                                          '--connect-timeout', '15', '--proto', '=https',
                                          '--output', str(partial), url])
                    if not res.returncode and digest(partial) == expected:
                        partial.replace(path)
                        break
                finally:
                    partial.unlink(missing_ok=True)
        if not path.is_file() or digest(path) != expected:
            raise SystemExit(f'Missing or bad SHA-256: {path}. Remove only the bad cache file and retry.')
        print(f'{name}: SHA-256 OK', flush=True)


if __name__ == '__main__':
    fetch(Path(sys.argv[1]))
