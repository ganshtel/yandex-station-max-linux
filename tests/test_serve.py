"""Проверка одноразовой раздачи на loopback без подключения к Станции."""

import argparse
import hashlib
from http.client import HTTPConnection
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from urllib.parse import urlsplit

SERVE = [sys.executable, "-B", str(Path(__file__).resolve().parents[1] / "scripts/serve.py")]
LOCAL = ["--bind", "127.0.0.1", "--port", "0"]


class ServeTest(unittest.TestCase):
    def test_address_filter(self):
        validate = runpy.run_path(SERVE[-1])["address"]
        for invalid in ("0.0.0.0", "192.0.2.1", "224.0.0.1", "::1", "example.invalid"):
            with self.assertRaises((argparse.ArgumentTypeError, ValueError)):
                validate(invalid)

    def test_once(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "rootfs.tar.gz"
            data = bytes(range(256)) * 1200
            path.write_bytes(data)
            with subprocess.Popen(SERVE + [str(path)] + LOCAL, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True) as proc:
                try:
                    first = proc.stdout.readline().strip()
                    self.assertRegex(first, r"^URL=http://127\.0\.0\.1:[0-9]+/[0-9a-f]{48}\.tar\.gz$")
                    url = urlsplit(first[4:])
                    self.assertEqual(proc.stdout.readline().strip(),
                                     "SHA256=" + hashlib.sha256(data).hexdigest())
                    for route in ["/", "/rootfs.tar.gz", "/../file", url.path + "?", url.path]:
                        conn = HTTPConnection("127.0.0.1", url.port, timeout=3)
                        try:
                            conn.request("GET", route)
                            res = conn.getresponse()
                            if route == url.path:
                                self.assertEqual(res.status, 200)
                                self.assertEqual(int(res.getheader("Content-Length")), len(data))
                                self.assertEqual(res.read(), data)
                            else:
                                self.assertEqual(res.status, 404)
                        finally:
                            conn.close()
                    self.assertEqual(proc.wait(timeout=4), 0)
                finally:
                    if proc.poll() is None:
                        proc.kill()

    def test_refuse_nonregular(self):
        with tempfile.TemporaryDirectory() as work:
            target = Path(work) / "file"
            target.write_bytes(b"test")
            link = Path(work) / "link"
            link.symlink_to(target)
            for path in (work, str(link)):
                run = subprocess.run(SERVE + [path] + LOCAL, capture_output=True, timeout=4)
                self.assertEqual(run.returncode, 2)
                self.assertFalse(run.stdout)


if __name__ == "__main__":
    unittest.main()
