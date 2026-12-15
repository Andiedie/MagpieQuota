"""Offline coverage for converting partial Magpie responses into per-provider snapshots."""

import json
import unittest
from typing import Any
from unittest.mock import Mock, patch

from quota import account_id, iso
from sources import LocalOnly, forwarded, gemini, magpie
from test_quota import report


class SourcesTest(unittest.TestCase):
    def setUp(self):
        self.limits: dict[str, dict[str, Any]] = {
            account_id(p, "sample"): {"enabled": True} for p in ("codex", "claude")
        }
        self.rows: list[dict[str, Any]] = [
            {
                "provider": p,
                "user": "sample",
                "plan": "pro",
                "readAt": iso(1800000000),
                "windows": [{"name": "7 days", "used": 15}],
            }
            for p in ("codex", "claude")
        ]

    def test_gateway_declines_redirects_with_urllib_arguments(self):
        self.assertIsNone(
            LocalOnly().redirect_request(
                req=None, fp=None, code=302, msg="Found", headers={}, newurl="https://other.example.org"
            )
        )

    def test_refresh_respects_selected_provider_threshold_and_account(self):
        now = 1800000000
        for meta in self.limits.values():
            meta["user"] = "sample"
        self.limits[account_id("claude", "ignored")] = {"enabled": False, "user": "ignored"}
        rules = {
            "source": {"providers": ["claude"], "id": "local", "key": "fixture"},
            "staleMinutes": 5,
        }
        rows = [dict(r, readAt=iso(now - 301)) for r in self.rows]
        with (
            patch("sources.metadata", return_value=self.limits),
            patch("sources.time.time", return_value=now),
            patch("sources.gateway", return_value=rows) as gw,
        ):
            magpie(rules)
            self.assertEqual(gw.call_args_list[1].args[1], {"user": "sample", "provider": "claude"})
            self.assertEqual(gw.call_count, 3)
            self.assertTrue(all(c.kwargs.get("key") == "fixture" for c in gw.call_args_list))

    def test_forwarded_refresh_only_uses_stale_enabled_accounts_under_the_prefix(self):
        now = 1800000000
        src = {"id": "office", "prefix": "studio", "providers": ["claude"]}
        base = dict(
            self.rows[1], provider="studio/claude", user="old@example.org", readAt=iso(now - 301)
        )
        rows = [
            base,
            dict(base, user="equal@example.org", readAt=iso(now - 300)),
            dict(base, user="off@example.org", on=False),
            dict(base, provider="claude"),
            dict(base, user="fresh@example.org", readAt=iso(now - 1)),
        ]

        def respond(source, endpoint, query, method):
            if endpoint == "refresh":
                self.assertEqual(method, "POST")
                self.assertEqual(query, {"user": "old@example.org", "provider": "studio/claude"})
                rows[0] = dict(base, readAt=iso(now))
            return rows

        with (
            patch("sources.remote_gateway", side_effect=respond) as http,
            patch("sources.time.time", return_value=now),
        ):
            value = forwarded(src, "gateway", {"staleMinutes": 5})
            self.assertEqual(http.call_count, 3)
            self.assertEqual(
                {x["email"]: x["read"] for x in value["claude"]},
                {"old@example.org": now, "equal@example.org": now - 300, "fresh@example.org": now - 1},
            )
            forwarded(src, "gateway", {"staleMinutes": 5})
            self.assertEqual(http.call_count, 4)

    def test_gemini_mail_from_existing_login_status(self):
        b = {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.2}
        status = Mock(returncode=0, stdout=b"Signed in as Test <gemini+qa@example.org> (personal)")
        usage = Mock(returncode=0, stdout=json.dumps(report([b])).encode())
        with patch("sources.subprocess.run", side_effect=[status, usage]):
            row = gemini(
                {"gemini": {"plan": "ultra", "caps": {"7d": 10}, "weights": {"gemini/7d": 3}}}
            )[0]
        self.assertEqual(row["windows"]["7d"]["cap"], 100)
        self.assertEqual(row["windows"]["7d"]["weight"], 20)
        self.assertEqual(row.get("email"), "gemini+qa@example.org")
        self.assertNotIn("personal", json.dumps(row))

    def test_bad_card_does_not_suppress_healthy_provider(self):
        self.rows[0]["windows"] = None
        with (
            patch("sources.metadata", return_value=self.limits),
            patch("sources.gateway", return_value=self.rows),
        ):
            data = magpie({})
        self.assertNotIn("codex", data)
        self.assertEqual(data["claude"][0]["windows"]["7d"]["used"], 15)

    def test_recent_cache_date_is_not_a_measurement(self):
        now = 1800000000
        cached = dict(self.rows[0], readAt=None, asOf=iso(now))
        self.limits[account_id("codex", "sample")]["user"] = "sample"
        with (
            patch("sources.time.time", return_value=now),
            patch("sources.metadata", return_value=self.limits),
            patch("sources.gateway", side_effect=[[cached], OSError()]) as gw,
        ):
            entry = magpie({})["codex"][0]
        self.assertEqual(gw.call_count, 2)
        self.assertEqual(gw.call_args.args[0], "refresh")
        self.assertIsNone(entry["read"])
        self.assertEqual(entry["windows"]["7d"]["used"], 15)

    def test_refresh_enabled_account_without_a_cached_card(self):
        self.limits[account_id("codex", "sample")]["user"] = "sample"
        self.limits[account_id("codex", "off")] = {"enabled": False, "user": "off"}
        with (
            patch("sources.time.time", return_value=1800000000),
            patch("sources.metadata", return_value=self.limits),
            patch("sources.gateway", side_effect=[self.rows[1:], None, self.rows]) as http,
        ):
            data = magpie({})
        self.assertIn("codex", data)
        self.assertEqual(http.call_count, 3)
        self.assertEqual(
            http.call_args_list[1].args, ("refresh", {"provider": "codex", "user": "sample"}, "POST")
        )
        self.assertNotIn("sample", str(data))

    def test_broken_record_is_ignored_without_losing_sibling_cards(self):
        with (
            patch("sources.metadata", return_value=self.limits),
            patch("sources.gateway", return_value=[None, *self.rows]),
        ):
            data = magpie({})
        self.assertEqual(set(data), {"codex", "claude"})

    def test_missing_weekly_read_is_not_fresh_just_because_the_card_is_new(self):
        self.rows[0]["windows"][0]["used"] = None
        self.limits[account_id("codex", "sample")]["user"] = "sample"
        with (
            patch("sources.time.time", return_value=1800000000),
            patch("sources.metadata", return_value=self.limits),
            patch("sources.gateway", side_effect=[self.rows, None, self.rows]) as http,
        ):
            magpie({})
        self.assertEqual(http.call_count, 3)

    def test_all_overdue_accounts_are_served_in_one_pass_with_two_in_flight(self):
        import threading
        import time

        now = 1800000000
        fixture = [
            dict(self.rows[1], user=str(i), readAt=iso(now - age))
            for i, age in enumerate([2200, 2150, 2100, 2050, 2000, 1810, 1801, 1800, 30])
        ]
        limits = {
            account_id("claude", x["user"]): {"enabled": True, "user": x["user"]} for x in fixture
        }
        pending = []
        lock = threading.Lock()
        active = peak = 0

        def respond(endpoint, query, method="GET"):
            nonlocal active, peak
            if endpoint == "cards":
                return fixture
            with lock:
                active += 1
                peak = max(active, peak)
                pending.append(query["user"])
            time.sleep(0.01)
            with lock:
                active -= 1
            if query["user"] == "1":
                raise OSError()

        with (
            patch("sources.time.time", return_value=now),
            patch("sources.metadata", return_value=limits),
            patch("sources.gateway", side_effect=respond),
        ):
            magpie({})
        self.assertEqual(sorted(pending), list("0123456"))
        self.assertLessEqual(peak, 2)
