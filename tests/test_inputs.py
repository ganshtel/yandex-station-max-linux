"""Fast checks on a freshly unpacked source tree. No cross compiler required."""
from pathlib import Path
import unittest
import tempfile
import runpy

ROOT = Path(__file__).resolve().parents[1]
FETCH = runpy.run_path(str(ROOT / 'scripts/fetch.py'))


class Inputs(unittest.TestCase):
    def test_bad_cache_is_not_used(self):
        with tempfile.TemporaryDirectory() as d:
            cache = Path(d)
            f = cache / next(iter(FETCH['FILES']))
            f.write_bytes(b'wrong input')
            with self.assertRaises(SystemExit):
                FETCH['fetch'](cache)
            self.assertEqual(f.read_bytes(), b'wrong input')

    def test_reference_config(self):
        cfg = (ROOT / 'kernel/stmax_defconfig').read_text()
        self.assertIn('CONFIG_ARCH_MESON=y', cfg)
        self.assertIn('console=ttyAML0,115200', cfg)
        self.assertNotIn('blkdevparts=', cfg)
        self.assertNotIn('CONFIG_EXTRA_FIRMWARE=', cfg)
        self.assertNotIn('CONFIG_INITRAMFS_SOURCE=', cfg)
        self.assertNotIn('root=/dev/', cfg)

    def test_init_has_no_emmc_target(self):
        data = (ROOT / 'initramfs/init').read_text()
        self.assertNotIn('/dev/mmc', data)
        self.assertIn('ro,noload', data)
        self.assertIn('stmax-debian-13-arm64-v1', data)
        self.assertIn('stmax-debian-13-arm64-v1', (ROOT / 'scripts/build-rootfs.sh').read_text())

    def test_dts_uses_upstream_board(self):
        src = (ROOT / 'board/station-max-rev5.dts').read_text()
        self.assertIn('#include "meson-g12a-u200.dts"', src)
        self.assertIn('&ext_mdio', src)
        self.assertIn('0x7f800000', src)
        self.assertNotIn('mac-address', src)
