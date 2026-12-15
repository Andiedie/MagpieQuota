import plistlib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class BundleTest(unittest.TestCase):
    def test_quota_pace_identity(self):
        info = plistlib.loads((ROOT / 'Resources/Info.plist').read_bytes())
        self.assertEqual(info['CFBundleIdentifier'], 'fun.ssoo.MagpieQuota')
        for key in ('CFBundleName', 'CFBundleDisplayName', 'CFBundleExecutable'):
            self.assertEqual(info[key], 'QuotaPace')
        self.assertEqual(info['CFBundleIconFile'], 'QuotaPace.icns')
        self.assertTrue((ROOT / 'Resources' / info['CFBundleIconFile']).is_file())
        for name in ('build.sh', 'scripts/package.sh', 'scripts/check.sh'):
            self.assertIn('QuotaPace.app', (ROOT / name).read_text())
        self.assertIn('QuotaPace.icns', (ROOT / 'assets.sh').read_text())


if __name__ == '__main__':
    unittest.main()
