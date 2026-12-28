#!/usr/bin/env python3
"""Exercise the actual board Image on virt. QEMU provides its own device tree."""
import argparse
import os
from pathlib import Path
import selectors
import subprocess as sp
import sys
import time

base = Path(__file__).resolve().parents[1]
out = base / 'out'


def wait_for(proc, logfile, marker, seconds):
    deadline = time.monotonic() + seconds
    data = b''
    with selectors.DefaultSelector() as sel:
        sel.register(proc.stdout, selectors.EVENT_READ)
        while time.monotonic() < deadline:
            if not sel.select(timeout=1):
                continue
            chunk = os.read(proc.stdout.fileno(), 8192)
            if not chunk:
                break
            logfile.write(chunk)
            logfile.flush()
            data += chunk
            if any(k in data for k in (b'Kernel panic', b'STMAX_ERROR', b'STMAX_NET_FAILED')):
                break
            if marker in data:
                return data
    raise SystemExit(f'Expected {marker!r}. Check {logfile.name}. Last output:\n'
                     + data[-1200:].decode(errors='replace'))


def stop(proc):
    if proc is not None and proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=4)
        except sp.TimeoutExpired:
            proc.kill()
            proc.wait()


def send(proc, command):
    proc.stdin.write((command + '\n').encode())
    proc.stdin.flush()


def command(mode):
    cmd = [os.getenv('QEMU', 'qemu-system-aarch64'), '-machine', 'virt,gic-version=2',
           '-cpu', 'cortex-a53', '-smp', '4', '-m', '1792', '-accel', 'tcg',
           '-nodefaults', '-no-reboot', '-display', 'none', '-monitor', 'none',
           '-serial', 'stdio', '-device', 'virtio-rng-device', '-kernel', str(out / 'Image')]
    if mode == 'net':
        cmd += ['-netdev', 'user,id=eth', '-device', 'virtio-net-device,netdev=eth']
    else:
        cmd += ['-nic', 'none']
    if mode in ('system', 'usb'):
        disk = out / 'rootfs.ext4'
        if not disk.is_file():
            raise SystemExit('Build rootfs.ext4 using make rootfs first.')
        cmd += ['-drive', f'if=none,file={str(disk).replace(",", ",,")},format=raw,id=d,snapshot=on']
        if mode == 'usb':
            cmd += ['-device', 'qemu-xhci', '-device', 'usb-storage,drive=d']
        else:
            cmd += ['-device', 'virtio-blk-device,drive=d']
    return cmd


def test(mode):
    cmd = command(mode)
    server = proc = None
    with (out / f'qemu-{mode}.log').open('wb') as log:
        try:
            proc = sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.STDOUT)
            boot = wait_for(proc, log, b'stmax>', 70)
            for s in (b'STMAX_RAM_OK', b'Debian 13.', b'arm64', b'CPUs 0-3', b'6.18.67-stmax1'):
                if s not in boot:
                    raise SystemExit(f'Missing {s!r} in {log.name}')
            if mode == 'ram':
                send(proc, 'ram')
                send(proc, 'echo SHELL_$(cat /etc/debian_version)_$(dpkg --print-architecture)_OK')
                wait_for(proc, log, b'_arm64_OK', 15)
                print('PASS: Debian arm64 shell in RAM, 4 CPUs, no virtual disk or network')
                return
            if mode == 'net':
                server = sp.Popen([sys.executable, str(base / 'scripts/serve.py'),
                                   str(out / 'rootfs.tar.gz'), '--bind', '127.0.0.1', '--port', '0'],
                                  stdout=sp.PIPE, text=True)
                url = server.stdout.readline().strip().removeprefix('URL=')
                sha = server.stdout.readline().strip().removeprefix('SHA256=')
                if not url.startswith('http://127.0.0.1:') or len(sha) != 64:
                    raise SystemExit('Test server failed')
                send(proc, 'net')
                wait_for(proc, log, b'separated by one space:', 12)
                send(proc, url.replace('127.0.0.1', '10.0.2.2') + ' ' + sha)
            elif mode == 'usb':
                send(proc, 'usb')
                wait_for(proc, log, b'will be writable', 15)
                time.sleep(3)
                send(proc, 'sda')
                wait_for(proc, log, b'Type YES for read/write:', 45)
                send(proc, 'YES')
            else:
                send(proc, 'virtio')
            result = wait_for(proc, log, b'STMAX_SYSTEMD_OK', 240)
            if b'STMAX_SWITCH_ROOT' not in result:
                raise SystemExit('Did not see switch_root')
            if b'login:' not in result:
                wait_for(proc, log, b'login:', 90)
            print(f'PASS: {mode}, switch_root, PID 1 systemd, Debian arm64, ext4 and serial login')
        finally:
            stop(proc)
            stop(server)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['ram', 'system', 'net', 'usb', 'interactive', 'login'])
    mode = parser.parse_args().mode
    if mode in ('interactive', 'login'):
        cmd = command('system' if mode == 'login' else 'ram')
        cmd[cmd.index('stdio')] = 'mon:stdio'
        os.execvp(cmd[0], cmd)
    test(mode)
