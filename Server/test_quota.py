import json
import math
import unittest

from quota import account_id, agy_windows, cards, iso, pool, timepoint, window

N = 1800000000


def report(buckets):
    return {
        "command": {
            "name": "usage",
            "data": {
                "groups": [
                    {
                        "name": "Claude and GPT models",
                        "buckets": [{"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0}],
                    },
                    {"name": "Gemini Models", "buckets": buckets},
                ]
            },
        },
        "status": "SUCCESS",
    }


class TestSources(unittest.TestCase):
    def test_usage(self):
        w = agy_windows(
            report(
                [
                    {
                        "id": "gemini-weekly",
                        "window": "weekly",
                        "remaining_fraction": 0.25,
                        "reset_time": iso(N),
                    },
                    {"id": "gemini-5h", "window": "5h", "remainingFraction": 1},
                    {"id": "other", "disabled": True, "window": "5h", "remaining_fraction": 0},
                ]
            )
        )
        self.assertEqual(w, {"7d": {"used": 75.0, "reset": N}, "5h": {"used": 0.0, "reset": None}})
        self.assertIsNone(timepoint("1970-01-01T00:00:00Z"))
        self.assertIsNone(timepoint("2026-01-01T09:10:00"))

    def test_usage_failures(self):
        b = {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.2}
        for v in (None, True, "1", -1, 1.1, math.nan):
            with self.assertRaises(ValueError):
                agy_windows(report([dict(b, remaining_fraction=v)]))
        for d in [
            report([b, b]),
            report([]),
            {"status": "FAILURE"},
            dict(report([b]), status="FAILED"),
        ]:
            with self.assertRaises(ValueError):
                agy_windows(d)

    def test_cards(self):
        who = "a@example.invalid"
        w = {"name": "7 days", "used": 20, "resetsAt": iso(N + 200)}
        r = {
            "provider": "claude",
            "user": who,
            "plan": "team",
            "readAt": iso(N),
            "windows": [w, dict(w, name="7 days · Fable"), dict(w, name="5 hours", text="unknown")],
        }
        uid = account_id("claude", who)
        rules = {"accounts": {uid: {"plan": "team-premium", "weights": {"fable/7d": 3.125}}}}
        limits = {uid: {"all": 80, "windows": {"7 days": 70}, "enabled": True}}
        rows = cards("claude", [r, r, dict(r, user="skip")], limits, rules)
        self.assertEqual(len(rows), 1)
        self.assertNotIn(who, json.dumps(rows))
        a = rows[0]["windows"]
        self.assertEqual(a["7d"]["cap"], 70)
        self.assertEqual(a["7d"]["weight"], 6.25)
        self.assertEqual(a["fable/7d"]["weight"], 3.125)
        self.assertEqual(a["fable/7d"]["cap"], 80)
        self.assertIsNone(a["5h"]["used"])
        limits[uid]["enabled"] = False
        self.assertEqual(cards("claude", [r], limits, rules), [])

    def test_rollover(self):
        w = window({"cap": 80, "weight": 5, "used": 30, "reset": N + 302400}, "7d", N)
        self.assertEqual(w["usedPct"], 37.5)
        self.assertEqual(w["expectedUsedPct"], 50)
        r = window({"cap": 100, "weight": 20, "used": 99, "reset": N}, "7d", N)
        self.assertEqual(r["usedPct"], 0)
        self.assertTrue(r["estimated"])
        self.assertEqual(r["resetAt"], iso(N + 604800))

    def test_forecast(self):
        items = [
            {"windows": {"7d": {"used": v, "cap": 100, "weight": 5, "reset": N + 60 * m}}}
            for v, m in [(94, 1232), (50, 7332)]
        ]
        p = pool(items, N)
        self.assertEqual(p["usedPct"], 72)
        self.assertEqual(round(p["paceUsedPp"]), 14)
        self.assertEqual(p["events"][0]["afterUsedPct"], 25)
        self.assertEqual(p["events"][0]["recoveryPp"], 47)
        self.assertAlmostEqual(p["events"][-1]["afterUsedPct"], 0)
        items[1]["windows"]["7d"].update(weight=10, cap=50, reset=N + 1232 * 60)
        p = pool(items, N)
        self.assertEqual(p["usedPct"], 97)
        self.assertEqual(len(p["events"]), 1)
        items[0]["windows"]["7d"]["weight"] = None
        self.assertIsNone(pool(items, N)["usedPct"])
        self.assertIsNone(pool(items + [{"windows": {}}], N)["usedPct"])
        self.assertIsNone(pool([], N)["usedPct"])
