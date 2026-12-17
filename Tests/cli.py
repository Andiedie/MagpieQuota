"""Black-box checks for the installed command route. Never start the GUI."""
import os
import tempfile
from pathlib import Path
import subprocess
import plistlib
import unittest


ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'build/QuotaPace.app/Contents/MacOS/QuotaPace'


class CommandTests(unittest.TestCase):
    def call(self, *args, code=0):
        self.assertIn('"--cli"', (ROOT / 'Sources/main.swift').read_text(), 'CLI entry point is missing')
        out = subprocess.run([APP, '--cli', *args], capture_output=True, text=True, timeout=10)
        self.assertEqual(out.returncode, code, out.stderr)
        self.assertEqual(bool(out.stderr), code != 0)
        return out.stdout

    def test_help(self):
        for word in ('claude', 'codex', 'gemini', 'calendar', '--all', '--json', '--hide-email', '--remaining'):
            self.assertIn(word, self.call('--help'))


    def test_launcher(self):
        with tempfile.TemporaryDirectory() as home:
            path = Path(home) / 'Applications'
            path.mkdir()
            (path / 'QuotaPace.app').symlink_to(APP.parents[2])
            script = ROOT / 'scripts/quotapace'
            self.assertTrue(script.is_file(), 'missing launcher')
            result = subprocess.run(['/bin/sh', script, '--version'], env=dict(os.environ, HOME=home),
                                    capture_output=True, text=True, check=True, timeout=10)
            self.assertEqual(result.stdout, self.call('--version'))

    def test_read_only(self):
        for args in [('login',), ('config',), ('--refresh',), ('--used', '--remaining'), ('codex', '--all'),
                     ('calendar', 'extra'), ('claude', 'user', 'more'), ('--server', 'url'), ('--json', '--bad')]:
            self.assertEqual(self.call(*args, code=2), '')
        version = plistlib.loads((ROOT / 'Resources/Info.plist').read_bytes())['CFBundleShortVersionString']
        self.assertEqual(self.call('--version').strip(), 'QuotaPace ' + version)

if __name__ == '__main__':
    unittest.main()
