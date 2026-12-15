import json
import tempfile
import threading
import time
import unittest
from http.client import HTTPConnection
from pathlib import Path

from service import Store, load, save, server


class WebTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Store(Path(folder.name))
        self.api = server(self.store, 0)
        threading.Thread(target=self.api.serve_forever, args=(0.01,), daemon=True).start()
        self.addCleanup(self.api.server_close)
        self.addCleanup(self.api.shutdown)
        self.cookie = None

    def request(self, path, body=None, status=200, origin="https://quota.example"):
        h = {
            "Host": "quota.example",
            "X-QuotaPace": "web",
            "Origin": origin,
            "Content-Type": "application/json",
        }
        if self.cookie:
            h["Cookie"] = self.cookie
        c = HTTPConnection(*self.api.server_address, timeout=5)
        try:
            c.request(
                "POST" if body is not None else "GET",
                path,
                json.dumps(body) if body is not None else None,
                h,
            )
            res = c.getresponse()
            data = json.loads(res.read())
            self.assertEqual(res.status, status)
            self.assertIn("no-store", res.getheader("Cache-Control"))
            return data, res.getheader("Set-Cookie")
        finally:
            c.close()

    def pair(self, scopes):
        post = {"code": self.store.invite(scopes), "device": "Web iPad"}
        self.request("/web/pair", post, 403, "https://other.example")
        result, cookie = self.request("/web/pair", post)
        self.assertNotIn("token", result)
        for field in ("__Host-qp=", "HttpOnly", "Secure", "SameSite=Strict", "Path=/", "Max-Age="):
            self.assertIn(field, cookie)
        self.cookie = cookie.split(";", 1)[0]
        return result["deviceId"]

    def test_scopes_and_disconnection(self):
        now = int(time.time())
        account = {
            "id": "account-A001",
            "plan": "pro",
            "read": now,
            "credits": 42,
            "expiries": [None],
            "windows": {"7d": {"used": 20, "weight": 2, "cap": 80, "reset": now + 300}},
        }
        save(self.store.snapshot, {"codex": {"checked": now, "accounts": [account]}})
        for scopes in [["summary", "detail"], ["summary", "detail", "wallet"]]:
            uid = self.pair(scopes)
            body, _ = self.request("/web/data")
            self.assertEqual(body["summary"]["pools"][1]["usedPct"], 25)
            self.assertEqual(body["forecast"]["generatedAt"], body["summary"]["generatedAt"])
            self.assertNotIn("account-A001", json.dumps(body))
            item = body["details"]["codex"]
            self.assertEqual(item["accounts"][0]["windows"][0]["capPct"], 80)
            if "wallet" in scopes:
                self.assertEqual(item["wallet"]["credits"], 42)
            else:
                self.assertIsNone(item["wallet"])
            self.request("/web/logout", {"deviceId": "old-tab"}, 409)
            self.request("/web/logout", {"deviceId": uid}, 403, "https://elsewhere.example")
            self.request("/web/data")
            _, cleared = self.request("/web/logout", {"deviceId": uid})
            self.assertIn("Max-Age=0", cleared)
            self.assertEqual(self.store.devices(), [])
            self.request("/web/data", status=401)

    def test_browser_expiry_and_native_device_independence(self):
        self.pair(["summary", "detail"])
        native = self.store.pair(self.store.invite(["summary"]), "Mac")
        auth = load(self.store.auth)
        for device in auth["devices"].values():
            if "webUntil" in device:
                device["webUntil"] = int(time.time()) - 1
        save(self.store.auth, auth)
        self.request("/web/data", status=401)
        self.assertEqual(self.store.permissions("Bearer " + native["token"]), {"summary"})
        self.assertEqual(self.store.devices()[0]["id"], native["deviceId"])
        self.assertEqual(len(self.store.devices()), 1)

    def test_browser_session(self):
        self.request("/web/data", status=401)
        uid = self.pair(["summary"])
        result, _ = self.request("/web/data")
        self.assertEqual(result["deviceId"], uid)
        self.assertNotIn("token", result)
        self.assertEqual(len(result["summary"]["pools"]), 3)
        self.assertEqual(result["forecast"]["events"], [])
        self.assertEqual(result["details"], {})
        self.request("/v1/summary", status=401)
        self.assertTrue(self.store.revoke(uid))
        self.request("/web/data", status=401)
