import json
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

from quota import iso
from service import Store, collect
from views import detail, mac_snapshot, summary


class TestViews(unittest.TestCase):
    def setUp(self):
        self.now = 1800000000
        self.acc = {
            "read": self.now,
            "plan": "pro",
            "id": "a001",
            "quantity": 2,
            "credits": 10,
            "expiries": [self.now - 1, None],
            "windows": {"7d": {"used": 10, "cap": 50, "weight": 5, "reset": self.now + 1000}},
        }
        self.data = {"codex": {"accounts": [self.acc], "checked": self.now}}

    def test_mac_schema_and_wallet(self):
        out = mac_snapshot(self.data, self.now, ["detail"])
        a = out["groups"]["local|codex"]["accounts"][0]
        self.assertEqual(a["read"], self.now - 978307200)
        self.assertNotIn("quantity", a)
        self.assertEqual(a["expiries"], [])
        self.assertIsNone(detail("codex", self.data, self.now, ["detail"])["wallet"])
        self.assertEqual(detail("codex", self.data, self.now, ["wallet"])["wallet"]["expiries"], [None])
        s = summary(self.data, self.now)["pools"]
        self.assertEqual(s[1]["usedPct"], 20)
        self.assertNotIn("credits", json.dumps(s))
        self.assertEqual(s[1]["observedAt"], iso(self.now))
        self.assertEqual(s[2]["status"], "missing")
        self.assertEqual(summary(self.data, self.now + 1200)["pools"][1]["status"], "estimated")
        self.assertEqual(summary(self.data, self.now + 7200)["pools"][1]["status"], "stale")

    def test_shared_fable(self):
        self.acc["windows"]["fable/7d"] = {"used": 10, "cap": 100, "weight": 5, "reset": self.now + 1}
        self.assertEqual(
            detail("claude", {"claude": self.data["codex"]}, self.now, [])["usableFablePct"], 40
        )

    def test_invite_is_atomic_and_expires(self):
        with tempfile.TemporaryDirectory() as folder:
            s = Store(Path(folder))
            code = s.invite(["summary"])
            with ThreadPoolExecutor(4) as threads:
                results = list(threads.map(lambda _: s.pair(code, "Android"), range(4)))
            self.assertEqual(sum(bool(x) for x in results), 1)
            other = s.invite(["summary"])
            with patch("service.time.time", return_value=time.time() + 601):
                self.assertIsNone(s.pair(other, "Android"))

    def test_duplicate_sync(self):
        with tempfile.TemporaryDirectory() as folder:
            s = Store(Path(folder))
            with (
                patch("service.magpie", return_value={"claude": [], "codex": [self.acc]}) as mp,
                patch("service.gemini", return_value=[self.acc]) as gg,
            ):
                collect(s)
                collect(s)
                self.assertEqual((mp.call_count, gg.call_count), (1, 1))
                mp.return_value = {"claude": [], "codex": [dict(self.acc, read=self.now - 200)]}
                result = collect(s, True)
                self.assertEqual(result["codex"]["accounts"][0]["read"], self.now)
