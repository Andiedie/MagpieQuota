import json
import os
import secrets
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import service
from service import Store, digest


class TokenConfigTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.path = self.home / "token"
        self.secret = secrets.token_urlsafe(32)
        env = patch.dict(os.environ, {}, clear=True)
        env.start()
        self.addCleanup(env.stop)

    def test_file_and_env(self):
        self.assertIsNone(service.read_server_token(self.path))
        self.path.write_text(self.secret + "\n")
        self.assertEqual(service.read_server_token(self.path), digest(self.secret))
        other = secrets.token_urlsafe(32)
        os.environ["QUOTAPACE_TOKEN"] = other
        self.assertEqual(service.read_server_token(self.path), digest(other))
        for bad in ["", "  ", "a b", "one\ntwo", "x" * 257, "中文"]:
            os.environ["QUOTAPACE_TOKEN"] = bad
            with self.assertRaises(ValueError):
                service.read_server_token(self.path)

    def test_rotation(self):
        folder = self.home / "state"

        def start(value):
            store = Store(folder, server_token_hash=digest(value) if value else None)
            with service.server(store, 0):
                return store

        first = start(self.secret)
        legacy = first.pair(first.invite(["summary"]), "Existing")
        grant = first.connect(self.secret, "iPad")
        browser = first.connect(self.secret, "Web", browser=True)
        header = "Bearer " + grant["token"]
        cookie = service.WEB_COOKIE + "=" + browser["token"]
        again = start(self.secret)
        self.assertTrue(again.permissions(header))
        self.assertTrue(again.web_device(cookie))
        other = secrets.token_urlsafe(32)
        changed = start(other)
        self.assertFalse(changed.permissions(header))
        self.assertFalse(changed.web_device(cookie))
        self.assertIsNone(changed.connect(self.secret, "iPad"))
        self.assertEqual(changed.permissions("Bearer " + legacy["token"]), {"summary"})
        self.assertIsNotNone(changed.connect(other, "Android"))
        self.assertNotIn(other, json.dumps(changed.devices()))
        self.assertNotIn(digest(other), json.dumps(changed.devices()))
        disabled = start(None)
        self.assertEqual(len(disabled.devices()), 1)
        self.assertIsNone(disabled.connect("", "Mac"))
        self.assertFalse(start(self.secret).permissions(header))
