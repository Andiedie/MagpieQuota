import json
import secrets
import tempfile
import threading
import time
import unittest
from http.client import HTTPConnection
from pathlib import Path
from unittest.mock import patch

import service
from service import Store, collect, merge, server


class ServiceTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.store = Store(Path(self.directory.name))
        self.api = server(self.store, 0)
        t = threading.Thread(target=self.api.serve_forever, kwargs={"poll_interval": 0.03}, daemon=True)
        t.start()
        self.addCleanup(self.api.server_close)
        self.addCleanup(self.api.shutdown)

    def req(self, path="/v1/summary", token=None, data=None, status=200):
        conn = HTTPConnection(*self.api.server_address, timeout=4)
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        conn.request(
            "GET" if data is None else "POST", path, None if data is None else json.dumps(data), headers
        )
        res = conn.getresponse()
        body = res.read()
        conn.close()
        self.assertEqual(res.status, status, body[:120])
        self.assertIn("no-store", res.getheader("Cache-Control"))
        return json.loads(body)

    def test_token_connections(self):
        value = "aB-+_=" + secrets.token_urlsafe(32)
        self.store.server_token_hash = service.digest(value)
        post = {"token": value, "device": "Android"}
        self.req("/v1/pair", data={**post, "token": value.swapcase()}, status=401)
        self.req("/v1/pair", data={**post, "token": value.replace("-", "")}, status=401)
        self.req("/v1/pair", data={**post, "token": None}, status=401)
        first = self.req("/v1/pair", data=post)
        second = self.req("/v1/pair", data={"token": value})
        self.assertNotEqual(first["token"], second["token"])
        self.assertNotIn(value, self.store.auth.read_text())
        self.assertEqual(first["scopes"], ["summary", "detail", "wallet"])
        self.assertNotIn(value, json.dumps(first))
        self.req("/v1/mac", first["token"])
        self.req("/v1/pools/codex", second["token"])
        self.store.revoke(first["deviceId"])
        self.req(token=first["token"], status=401)
        self.req(token=second["token"])

    def test_auth(self):
        self.req(status=401)
        self.req(token="wrong", status=401)
        code = self.store.invite(["summary"])
        post = {"device": "Android", "code": code}
        d = self.req("/v1/pair", data=post)
        token = d["token"]
        self.assertTrue(d["serviceId"])
        self.assertEqual(d["scopes"], ["summary"])
        self.req("/v1/pair", data=post, status=401)
        self.req("/v1/pools/codex", token, status=403)
        with patch("service.collect", side_effect=AssertionError("client triggered collection")):
            self.assertEqual(len(self.req(token=token)["pools"]), 3)
        self.assertNotIn(token, self.store.auth.read_text())
        self.assertNotIn(code, self.store.auth.read_text())
        self.store.revoke(self.store.devices()[0]["id"])
        self.req(token=token, status=401)

    def test_new_card_with_no_weekly_sample_preserves_the_last_measured_value(self):
        earlier = {"id": "sample", "read": 120, "windows": {"7d": {"used": 26, "reset": 7200}}}
        empty = dict(earlier, read=180, windows={"7d": {"used": None, "reset": 7200}})
        result = merge([earlier], [empty])[0]
        self.assertEqual(result["read"], 120)
        self.assertEqual(result["windows"]["7d"]["used"], 26)
        self.assertTrue(result["failed"])
        rollover = dict(earlier, read=180, windows={"7d": {"used": None, "since": 179}})
        self.assertEqual(merge([earlier], [rollover])[0]["read"], 180)
        unlimited = dict(earlier, read=180, windows={}, excluded=["7d"])
        self.assertEqual(merge([earlier], [unlimited])[0]["windows"], {})

    def test_partial(self):
        token = self.req(
            "/v1/pair",
            data={"device": "iPad", "code": self.store.invite(["summary", "detail", "wallet"])},
        )["token"]
        ts = int(time.time())
        acc = {
            "id": "anon",
            "read": ts,
            "windows": {"7d": {"used": 50, "reset": ts + 3600, "cap": 100, "weight": 1}},
            "plan": "pro",
        }
        with (
            patch("service.magpie", return_value={"claude": [acc], "codex": [acc]}),
            patch("service.gemini", side_effect=PermissionError),
        ):
            collect(self.store, True)
        d = self.req(token=token)
        self.assertEqual([x["status"] for x in d["pools"]], ["ok", "ok", "auth"])
        self.assertEqual(self.req("/v1/pools/codex", token)["accounts"][0]["windows"][0]["usedPct"], 50)
        self.assertEqual(len(self.req("/v1/forecast", token)["events"]), 2)
        self.req("/v1/refresh", token, status=404)
        with patch("service.magpie", side_effect=OSError), patch("service.gemini", return_value=[acc]):
            collect(self.store, True)
        d = self.req(token=token)["pools"]
        self.assertEqual(d[0]["usedPct"], 50)
        self.assertEqual(d[0]["status"], "stale")
        self.assertEqual(d[2]["status"], "ok")
        self.assertEqual(d[0]["observedAt"], d[2]["observedAt"])
        self.assertIsNone(self.req("/v1/pools/claude", token)["wallet"])
