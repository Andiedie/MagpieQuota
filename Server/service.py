#!/usr/bin/env python3
"""QuotaPace: a loopback-only API and an independent scheduled collector."""

import argparse
import fcntl
import json
import os
import re
import secrets
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from quota import LABELS, digest, iso
from sources import CONFIG, gemini, magpie
from views import detail, forecast, mac_snapshot, summary

BASE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "quotapace"
RULES = CONFIG / "quotapace/rules.json"
MAX_BODY = 2048
WEB_COOKIE = "__Host-qp"
WEB_LIFETIME = 180 * 86400


def read_server_token(path):
    value = os.environ.get("QUOTAPACE_TOKEN")
    if value is None:
        try:
            value = path.read_text(encoding="utf-8").removesuffix("\n")
        except FileNotFoundError:
            return None
    if not re.fullmatch(r"[!-~]{1,256}", value):
        raise ValueError("Invalid QuotaPace token configuration")
    return digest(value)


def encoded(obj):
    return json.dumps(obj, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode()


def save(path, obj):
    # Write once and publish atomically, so concurrent widget requests never see half a snapshot.
    fd, temp = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as out:
            out.write(encoded(obj))
            out.flush()
            os.fsync(out.fileno())
        os.replace(temp, path)
    finally:
        Path(temp).unlink(missing_ok=True)


def load(path):
    try:
        return json.loads(path.read_bytes())
    except FileNotFoundError:
        return {}


class Store:
    def __init__(self, folder, *, server_token_hash=None):
        self.server_token_hash = server_token_hash
        self.path = folder
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.auth = folder / "access.json"
        self.snapshot = folder / "snapshot.json"
        with self.lock("devices"):
            if not self.auth.exists():
                save(self.auth, {"serviceId": secrets.token_hex(12), "devices": {}, "invites": {}})

    @contextmanager
    def lock(self, name):
        with (self.path / (name + ".lock")).open("a") as fp:
            fcntl.flock(fp, fcntl.LOCK_EX)
            yield

    def apply_token(self):
        # Only the HTTP service owns rotation. Collectors and CLI commands also open this store.
        with self.lock("devices"):
            data = load(self.auth)
            if data.get("serverTokenHash") == self.server_token_hash:
                return
            data["devices"] = {k: v for k, v in data["devices"].items() if not v.get("shared")}
            data["serverTokenHash"] = self.server_token_hash
            save(self.auth, data)

    def invite(self, scopes):
        code = "".join(secrets.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(16))
        now = int(time.time())
        with self.lock("devices"):
            data = load(self.auth)
            data["invites"] = {k: v for k, v in data["invites"].items() if v["until"] > now}
            data["invites"][digest(code)] = {"until": now + 600, "scopes": scopes}
            save(self.auth, data)
        return "-".join(code[i : i + 4] for i in range(0, 16, 4))

    def connect(self, value, device, *, browser=False):
        if not isinstance(value, str) or not self.server_token_hash:
            return None
        if not re.fullmatch(r"[!-~]{1,256}", value) or not secrets.compare_digest(
            self.server_token_hash, digest(value)
        ):
            return None
        if not isinstance(device, str) or not re.fullmatch(r"[\w .-]{1,48}", device):
            return None
        with self.lock("devices"):
            return self.issue(
                load(self.auth), device, ["summary", "detail", "wallet"], browser, shared=True
            )

    def pair(self, code, device, *, browser=False):
        if not isinstance(code, str) or not isinstance(device, str):
            return None
        code = code.upper().replace("-", "").strip()
        if not re.fullmatch("[A-Z2-9]{16}", code) or not re.fullmatch(r"[\w .-]{1,48}", device):
            return None
        with self.lock("devices"):
            data = load(self.auth)
            invite = data["invites"].pop(digest(code), None)
            if not invite or invite["until"] <= time.time():
                return None
            return self.issue(data, device, invite["scopes"], browser)

    def issue(self, data, device, scopes, browser, *, shared=False):
        now = int(time.time())
        data["devices"] = {
            key: d for key, d in data["devices"].items() if "webUntil" not in d or d["webUntil"] > now
        }
        token = secrets.token_urlsafe(32)
        record = {
            "id": secrets.token_hex(6),
            "label": device,
            "created": iso(now),
            "scopes": scopes,
        }
        if shared:
            record["shared"] = True
        if browser:
            record["webUntil"] = now + WEB_LIFETIME
        data["devices"][digest(token)] = record
        save(self.auth, data)
        return {
            "serviceId": data["serviceId"],
            "token": token,
            "scopes": record["scopes"],
            "deviceId": record["id"],
        }

    def devices(self):
        now = time.time()
        return [
            r for r in load(self.auth)["devices"].values() if "webUntil" not in r or r["webUntil"] > now
        ]

    def revoke(self, uid):
        with self.lock("devices"):
            data = load(self.auth)
            for key, record in data["devices"].items():
                if record["id"] == uid:
                    del data["devices"][key]
                    save(self.auth, data)
                    return True
        return False

    def web_device(self, cookie):
        try:
            value = SimpleCookie(cookie).get(WEB_COOKIE)
        except CookieError:
            return None
        if not value:
            return None
        record = load(self.auth)["devices"].get(digest(value.value))
        return record if record and record.get("webUntil", 0) > time.time() else None

    def permissions(self, header):
        if not header.startswith("Bearer ") or len(header) > 120:
            return set()
        record = load(self.auth)["devices"].get(digest(header[7:]))
        return set(record["scopes"]) if record and "webUntil" not in record else set()


def merge(old, items):
    prior = {a["id"]: a for a in old}
    for a in items:
        prev = prior.get(a["id"])
        if not prev:
            continue
        week = a.get("windows", {}).get("7d", {})
        missing_week = (
            week.get("used") is None
            and not week.get("since")
            and "7d" not in a.get("excluded", [])
            and prev.get("windows", {}).get("7d", {}).get("used") is not None
        )
        if missing_week or a.get("failed") or (a.get("read") or 0) < (prev.get("read") or 0):
            a.update(prev, failed=True)
    return items


def collect(store, force=False):
    with store.lock("collect"):
        data = load(store.snapshot)
        rules = load(RULES)
        now = int(time.time())
        with ThreadPoolExecutor(max_workers=2) as jobs:
            work = []
            for names, fetch, interval in [
                (("claude", "codex"), magpie, 600),
                (("gemini",), gemini, 1800),
            ]:
                if force or any(now >= data.get(p, {}).get("next", 0) for p in names):
                    work.append((names, jobs.submit(fetch, rules), interval))
            for names, future, interval in work:
                error = "unavailable"
                try:
                    result = future.result()
                    if names == ("gemini",):
                        result = {"gemini": result}
                except Exception as exc:  # noqa: BLE001 - isolate each provider at its worker boundary
                    result = {}
                    if isinstance(exc, PermissionError) and names == ("gemini",):
                        error = "auth"
                    # Provider errors can contain private data. Never log their contents.
                    print("collect", names[0], type(exc).__name__, flush=True)
                checked = int(time.time())
                for p in names:
                    previous = data.get(p, {})
                    if p in result:
                        accounts = merge(previous.get("accounts", []), result[p])
                        data[p] = {"checked": checked, "accounts": accounts, "next": checked + interval}
                    else:
                        failures = min(6, previous.get("failures", 0) + 1)
                        delay = min(3600, 300 * (2 ** (failures - 1)))
                        data[p] = dict(
                            previous,
                            error=error,
                            failures=failures,
                            checked=checked,
                            next=checked + delay,
                        )
                save(store.snapshot, data)
    return data


class Handler(BaseHTTPRequestHandler):
    server: "LocalServer"
    server_version = "QuotaPace"
    sys_version = ""

    def log_message(self, *args):
        # Omit raw URLs, device IDs and headers from logs.
        pass

    def send_json(self, code, body, *, cookie=None):
        payload = encoded(body)
        self.send_response(code)
        self.send_header("Cache-Control", "private, no-store")
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("X-Content-Type-Options", "nosniff")
        if cookie is not None:
            age = WEB_LIFETIME if cookie else 0
            self.send_header(
                "Set-Cookie",
                f"{WEB_COOKIE}={cookie}; Path=/; Max-Age={age}; Secure; HttpOnly; SameSite=Strict",
            )
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def web_request(self):
        # Only the first-party UI sends this header. No cross-origin preflight is allowed.
        origin = self.headers.get("Origin")
        return (
            self.headers.get("X-QuotaPace") == "web"
            and self.headers.get("Sec-Fetch-Site", "same-origin") == "same-origin"
            and (
                (not origin and self.command == "GET")
                or origin == "https://" + self.headers.get("Host", "")
            )
        )

    def do_POST(self):
        browser = self.path in {"/web/pair", "/web/logout"}
        if browser and not self.web_request():
            return self.send_json(403, {"error": "same_origin_required"})
        if not browser and self.path != "/v1/pair":
            return self.send_json(404, {"error": "not_found"})
        if self.headers.get_content_type() != "application/json":
            return self.send_json(415, {"error": "json_required"})
        try:
            size = int(self.headers.get("Content-Length", "-1"))
            if not 0 < size <= MAX_BODY or self.headers.get("Transfer-Encoding"):
                raise ValueError
            payload = json.loads(self.rfile.read(size))
            if not isinstance(payload, dict):
                return self.send_json(400, {"error": "invalid_request"})
        except (ValueError, RecursionError):
            return self.send_json(400, {"error": "invalid_request"})
        if browser:
            device = self.server.store.web_device(self.headers.get("Cookie", ""))
            if self.path == "/web/logout":
                if device:
                    # Another tab may have paired a different account since this page loaded.
                    if device["id"] != payload.get("deviceId"):
                        return self.send_json(409, {"error": "device_changed"})
                    self.server.store.revoke(device["id"])
                return self.send_json(200, {"disconnected": True}, cookie="")
            if device:
                return self.send_json(409, {"error": "already_paired"})
        if "token" in payload:
            pair = self.server.store.connect(
                payload["token"], payload.get("device", "Web" if browser else "Client"), browser=browser
            )
        else:
            pair = self.server.store.pair(payload.get("code"), payload.get("device"), browser=browser)
        if not pair:
            return self.send_json(401, {"error": "invalid_credentials"})
        cookie = pair.pop("token") if browser else None
        self.send_json(200, pair, cookie=cookie)

    def do_GET(self):
        store = self.server.store
        if self.path == "/healthz":
            return self.send_json(200, {"service": "QuotaPace", "version": 1})
        if self.path == "/web/data":
            if not self.web_request():
                return self.send_json(403, {"error": "same_origin_required"})
            device = store.web_device(self.headers.get("Cookie", ""))
            if not device:
                return self.send_json(401, {"error": "device_unauthorized"})
            now = int(time.time())
            data = load(store.snapshot)
            body = {
                "deviceId": device["id"],
                "device": device["label"],
                "scopes": device["scopes"],
                "summary": summary(data, now),
                "forecast": forecast(data, now),
                "details": {},
            }
            if "detail" in device["scopes"]:
                body["details"] = {p: detail(p, data, now, device["scopes"]) for p in LABELS}
            return self.send_json(200, body)
        scopes = store.permissions(self.headers.get("Authorization", ""))
        if not scopes:
            return self.send_json(401, {"error": "device_unauthorized"})
        now = int(time.time())
        data = load(store.snapshot)
        if self.path == "/v1/summary":
            body = summary(data, now)
        elif self.path == "/v1/forecast":
            body = forecast(data, now)
        elif self.path == "/v1/mac" or self.path in {"/v1/pools/" + p for p in LABELS}:
            if "detail" not in scopes:
                return self.send_json(403, {"error": "detail_not_permitted"})
            if self.path == "/v1/mac":
                body = mac_snapshot(data, now, scopes)
            else:
                body = detail(self.path.rsplit("/", 1)[1], data, now, scopes)
        else:
            return self.send_json(404, {"error": "not_found"})
        self.send_json(200, body)


class LocalServer(ThreadingHTTPServer):
    store: Store
    slots = threading.BoundedSemaphore(24)

    def process_request(self, request, address):
        request.settimeout(8)
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        super().process_request(request, address)

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            self.slots.release()


def server(store, port):
    api = LocalServer(("127.0.0.1", port), Handler)
    try:
        store.apply_token()
    except Exception:
        api.server_close()
        raise
    api.store = store
    return api


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(prog="quotapace")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("serve").add_argument("--port", type=int, default=3436)
    sub.add_parser("collect").add_argument("--force", action="store_true")
    sub.add_parser("invite").add_argument(
        "--scope", choices=["summary", "detail", "wallet"], default="detail"
    )
    sub.add_parser("devices")
    sub.add_parser("status")
    sub.add_parser("revoke").add_argument("id")
    args = parser.parse_args()
    store = Store(BASE)
    if args.cmd == "serve":
        try:
            store.server_token_hash = read_server_token(CONFIG / "quotapace/token")
        except (ValueError, OSError):
            raise SystemExit("Check QUOTAPACE_TOKEN or the QuotaPace token file") from None
        with server(store, args.port) as api:
            api.serve_forever()
    elif args.cmd == "collect":
        collect(store, args.force)
    elif args.cmd == "invite":
        scopes = ["summary", "detail", "wallet"]
        print(store.invite(scopes[: scopes.index(args.scope) + 1]))
    elif args.cmd == "revoke":
        if not store.revoke(args.id):
            raise SystemExit("unknown device")
    elif args.cmd == "devices":
        print(json.dumps(store.devices(), ensure_ascii=False))
    elif args.cmd == "status":
        data = load(store.snapshot)
        for p in summary(data, int(time.time()))["pools"]:
            print(
                p["id"],
                p["status"],
                len(data.get(p["id"], {}).get("accounts", [])),
                p["observedAt"],
                p["checkedAt"],
            )


if __name__ == "__main__":
    main()
