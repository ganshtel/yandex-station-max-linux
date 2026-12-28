#!/usr/bin/env python3
"""Отдать один файл в доверенной локальной сети. HTTP без шифрования."""

import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
from ipaddress import IPv4Address, IPv4Network
import os
import secrets
import signal
import stat

LAN = tuple(map(IPv4Network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))
CHUNK = 256 * 1024


def address(value):
    ip = IPv4Address(value)
    if not ip.is_loopback and not any(ip in net for net in LAN):
        raise argparse.ArgumentTypeError("Нужен IPv4-адрес LAN или loopback")
    return str(ip)


def port(value):
    n = int(value)
    if not 0 <= n <= 65535:
        raise argparse.ArgumentTypeError("Порт должен быть в диапазоне 0–65535")
    return n


class Download(BaseHTTPRequestHandler):
    timeout = 20

    def log_message(self, fmt, *args):
        pass  # Не оставлять одноразовый путь в журнале.

    def do_GET(self):
        srv = self.server
        if self.path != srv.route:
            self.send_error(404)
            return
        f = srv.archive
        if os.fstat(f.fileno()).st_mtime_ns != srv.info.st_mtime_ns:
            raise SystemExit("Архив изменился после вычисления SHA-256")
        f.seek(0)
        remaining = srv.info.st_size
        try:
            self.send_response(200)
            self.send_header("Content-Type", "application/gzip")
            self.send_header("Content-Length", str(remaining))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            while remaining:
                chunk = f.read(min(CHUNK, remaining))
                if not chunk:
                    raise SystemExit("Архив усечён")
                self.wfile.write(chunk)
                remaining -= len(chunk)
            self.wfile.flush()
        except (ConnectionError, TimeoutError):
            return
        srv.sent = True


def expired(*_):
    raise SystemExit("Истекли 10 минут ожидания или передачи")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive")
    parser.add_argument("--bind", type=address, required=True)
    parser.add_argument("--port", type=port, default=8080)
    args = parser.parse_args()
    flags = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW
    try:
        fd = os.open(args.archive, flags)
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            os.close(fd)
            parser.error("Нужен обычный файл")
        with os.fdopen(fd, "rb") as f, HTTPServer((args.bind, args.port), Download) as srv:
            digest = hashlib.sha256()
            for chunk in iter(lambda: f.read(CHUNK), b""):
                digest.update(chunk)
            srv.archive, srv.info, srv.sent = f, info, False
            srv.route = "/" + secrets.token_hex(24) + ".tar.gz"
            signal.signal(signal.SIGALRM, expired)
            signal.alarm(600)
            print(f"URL=http://{args.bind}:{srv.server_port}{srv.route}", flush=True)
            print(f"SHA256={digest.hexdigest()}", flush=True)
            while not srv.sent:
                srv.handle_request()
            signal.alarm(0)
    except OSError as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
