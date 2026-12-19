"""Offline protocol tests: no access to any real accounts or installed binaries."""

import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import gemini_profiles as gp
from test_quota import report


class Protocol(unittest.TestCase):
    def test_no_tool_unknown_schema_bad_paths(self):
        with (
            tempfile.TemporaryDirectory() as d,
            patch.object(gp, "BIN", Path(d)),
            patch("gemini_profiles.subprocess.run") as call,
        ):
            self.assertIsNone(gp.discover())
            call.assert_not_called()
            (Path(d) / "agys").touch()
            for schema, name in ((2, "ok"), (1, "../bad"), (True, "x"), (1, "--help")):
                call.return_value = Mock(
                    returncode=0,
                    stdout=json.dumps(
                        {
                            "schemaVersion": schema,
                            "profiles": [{"name": name, "credentialState": "saved"}],
                        }
                    ).encode(),
                )
                self.assertIsNone(gp.discover())
            call.return_value = Mock(
                returncode=0,
                stdout=b'{"schemaVersion":1,"profiles":[{"name":"ok","credentialState":"saved"}]}',
            )
            self.assertEqual(gp.discover(), {"agys:ok": "saved"})
            self.assertEqual(call.call_args.args[0][1:], ["ls", "--json"])
            self.assertTrue(call.call_args.kwargs["env"]["PATH"].startswith(d + ":"))

    def test_cli(self):
        doc = report([{"id": "w", "window": "weekly", "remaining_fraction": 0.3}])
        with patch(
            "gemini_profiles.subprocess.run",
            side_effect=[
                Mock(returncode=0, stdout=b"signed in as Test <one@example.org>"),
                Mock(returncode=0, stdout=json.dumps(doc).encode()),
            ],
        ) as run:
            self.assertEqual(gp.identity("agys:work", None), "one@example.org")
            self.assertEqual(gp.usage("agys:work", None)["7d"]["used"], 70)
            self.assertEqual(
                run.call_args_list[0].args[0][1:], ["--profile", "work", "login", "--status"]
            )
            self.assertEqual(
                run.call_args_list[1].args[0][1:], ["--profile", "work", "usage", "--json"]
            )

    def test_account_switch_inside_usage_discards_measurement(self):
        config = {"geminiCaps": {"5h": None, "7d": None}}
        rules = {"deadline": None, "staleMinutes": 30}
        with (
            patch.object(gp, "identity", side_effect=["first@example.org", "other@example.org"]),
            patch.object(gp, "usage", return_value={"7d": {"used": 50}}) as usage,
        ):
            record = gp.collect_profiles(config, {}, {}, rules, False)
            self.assertFalse(record["accounts"])
            self.assertEqual(gp.choices(config, record, "pro")[0]["state"], "changed")
            gp.collect_profiles(config, record, {}, rules, True)
            usage.assert_called_once()

    def test_legacy_reading_without_a_known_binding_must_not_survive_a_new_identity(self):
        previous = {
            "accounts": [
                {"id": "gemini-primary", "read": 1, "plan": "pro", "windows": {"7d": {"used": 99}}}
            ]
        }
        with (
            patch.object(gp, "identity", return_value="test@example.org"),
            patch.object(gp, "usage", side_effect=ValueError()),
        ):
            record = gp.collect_profiles(
                {"geminiCaps": {"5h": None, "7d": None}},
                previous,
                {},
                {"deadline": None, "staleMinutes": 30},
                True,
            )
        self.assertFalse(record["accounts"])
