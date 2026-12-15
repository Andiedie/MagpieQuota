"""Exercise the real handler and browser UI over local TLS, using invented accounts only."""

import argparse
import base64
import hashlib
import secrets
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from http.server import SimpleHTTPRequestHandler
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "Server"))
from service import Handler, LocalServer, Store, save


class Site(Handler, SimpleHTTPRequestHandler):
    def __init__(self, *args):
        super().__init__(*args, directory=str(ROOT / "public"))

    def do_GET(self):
        if self.path.startswith("/web/"):
            return Handler.do_GET(self)
        return SimpleHTTPRequestHandler.do_GET(self)


def sample():
    now = int(time.time())
    data = {}
    for name, values in [
        ("claude", [72, 45, 28, 81, 32, 60, 51]),
        ("codex", [35, 61]),
        ("gemini", [22]),
    ]:
        items = []
        for i, value in enumerate(values):
            day = 86400
            reset = now + [9000, 70000, 150000, 193000, 302000, 422000, 506000][i]
            if name == "gemini":
                reset += 2 * day
            if name == "codex":
                reset += day
            plan = {
                "claude": ["max", "team-premium", "pro"][i % 3],
                "codex": "pro-200",
                "gemini": "ultra",
            }[name]
            week = {
                "weight": [5, 6.25, 1][i % 3] if name == "claude" else 20,
                "used": value,
                "cap": 80 if i == 0 else 100,
                "reset": reset,
            }
            windows = {
                "7d": week,
                "5h": dict(week, used=(value * 3) % 83, cap=100, reset=now + 4600 + i * 1400),
            }
            if plan == "max":
                windows["fable/7d"] = dict(week, weight=2.5, used=value // 2)
            items.append(
                {
                    "id": f"test-{i + 1:04X}",
                    "plan": plan,
                    "read": now - 180 - i * 60,
                    "windows": windows,
                    "excluded": [] if plan == "max" else ["fable/7d"],
                    "credits": 62.75,
                    "quantity": 2,
                    "expiries": [now + day * (2 + i), None],
                }
            )
        data[name] = {"checked": now - 60, "accounts": items}
    return data


def check(engine, url, store, out, cert, secret):
    # Chromium validates worker scripts outside the page's TLS context. Trust only the test key.
    args = []
    if engine.name == "chromium":
        pub = subprocess.check_output(["openssl", "x509", "-in", cert, "-pubkey", "-noout"])
        der = subprocess.check_output(["openssl", "pkey", "-pubin", "-outform", "DER"], input=pub)
        pin = base64.b64encode(hashlib.sha256(der).digest()).decode()
        args.append("--ignore-certificate-errors-spki-list=" + pin)
    browser = engine.launch(timeout=60000, args=args)
    try:
        phone = engine.name == "webkit"
        context = browser.new_context(
            ignore_https_errors=phone,
            locale="zh-CN",
            timezone_id="Asia/Shanghai",
            viewport={"width": 390, "height": 844} if phone else {"width": 1360, "height": 960},
        )
        page = context.new_page()
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.set_default_timeout(15000)
        response = page.goto(url)
        assert response.status == 200, response.status
        assert page.title() == "QuotaPace", page.title()
        expect(page.locator("#pair")).to_be_visible()
        if out:
            page.screenshot(path=out / f"{engine.name}-pair.png", full_page=True)
        address = page.get_by_label("服务器地址", exact=True)
        password = page.get_by_label("Token", exact=True)
        expect(address).to_have_value(url.rstrip("/"))
        expect(password).to_have_attribute("type", "password")
        expect(page.locator("#pair-form input")).to_have_count(2)
        address.fill("http://example.invalid")
        page.locator("#connect").click()
        expect(page.locator("#pair-error")).to_contain_text("HTTPS")
        address.fill("https://quota.example.org")
        password.fill(secret)
        page.locator("#connect").click()
        expect(page.locator("#pair-error a")).to_have_attribute("href", "https://quota.example.org/")
        expect(password).to_have_value("")
        assert not store.devices()
        address.fill(url)
        password.fill(secret.swapcase())
        page.locator("#connect").click()
        expect(page.locator("#pair-error")).to_contain_text("Token 无效")
        assert not store.devices()
        password.fill(secret)
        with page.expect_response(lambda res: res.url.endswith("/web/data")) as reply:
            page.locator("#connect").click()
        source = reply.value.json()
        expect(page.locator("#board")).to_be_visible()
        assert not page.evaluate("document.cookie")
        assert len(store.devices()) == 1
        expect(password).to_have_value("")
        assert secret not in page.url and secret not in page.content()
        assert secret not in page.evaluate("JSON.stringify([localStorage,sessionStorage])")
        assert page.evaluate("Object.keys(localStorage).every(k=>['qp.theme','qp.mode'].includes(k))")
        assert not errors, errors
        expect(page.locator(".pool")).to_have_count(3)
        expect(page.locator(".entry")).to_have_count(7)
        expect(page.locator(".event")).to_have_count(10)
        expect(page.locator("#accounts")).to_contain_text("Fable 实际可用")
        if out:
            page.screenshot(path=out / f"{engine.name}-board.png")
            if engine.name == "webkit":
                page.set_viewport_size({"width": 1180, "height": 820})
                page.screenshot(path=out / "tablet.png")
                page.set_viewport_size({"width": 390, "height": 844})
        assert page.locator(".entry").first.locator(".cap").first.get_attribute("data-at") == "80"
        for i, window in enumerate(source["details"]["claude"]["accounts"][0]["windows"]):
            raw = float(
                page.locator(".entry")
                .first.locator(".window")
                .nth(i)
                .locator(".tick")
                .get_attribute("data-at")
            )
            assert abs(raw - window["capPct"] * window["expectedUsedPct"] / 100) < 0.00001
        for i, event in enumerate(source["forecast"]["events"]):
            after_text = page.locator(".event strong").nth(i).inner_text()
            assert after_text == str(int(event["afterUsedPct"] + 0.5)) + "%", (event, after_text)
        before = page.locator(".pool .pct").first.inner_text()
        page.locator('[data-mode="left"]').click()
        after = page.locator(".pool .pct").first.inner_text()
        assert float(before.rstrip("%")) + float(after.rstrip("%")) == 100
        page.locator('.pool[data-provider="codex"]').click()
        expect(page.locator(".entry")).to_have_count(2)
        expect(page.locator("#wallet")).to_contain_text("125.5")
        expect(page.locator("#wallet")).to_contain_text("4 张")
        page.locator("#wallet summary").click()
        expect(page.locator("#wallet")).to_contain_text("到期时间未知")
        page.locator("#settings").click()
        page.locator('[data-theme="dark"]').click()
        page.locator("#options .dismiss").click()
        page.reload()
        expect(page.locator("#board")).to_be_visible()
        expect(page.locator("html")).to_have_class("dark")
        expect(page.locator('[data-mode="left"]')).to_have_attribute("aria-pressed", "true")
        page.locator('.pool[data-provider="gemini"]').click()
        expect(page.locator(".entry")).to_have_count(1)
        if out:
            page.screenshot(path=out / f"{engine.name}-dark.png")
        for width in [320, 375, 430, 768, 834, 1024, 1180, 1440]:
            page.set_viewport_size({"width": width, "height": 950})
            assert page.evaluate("document.body.scrollWidth<=innerWidth"), width
        page.locator("#settings").click()
        page.locator("#logout").click()
        expect(page.locator("#pair")).to_be_visible()
        assert not store.devices()
        expect(page.locator('link[rel="manifest"]')).to_have_count(1)
        manifest = page.evaluate("fetch('/manifest.webmanifest').then(r=>r.json())")
        assert manifest["display"] == "standalone" and manifest["start_url"] == "/"
        assert {i["sizes"] for i in manifest["icons"]} >= {"192x192", "512x512"}
        page.locator("#pair .install-help").click()
        expect(page.locator("#install-guide")).to_be_visible()
        page.locator("#install-guide .dismiss").click()
        password.fill(secret)
        page.locator("#connect").click()
        expect(page.locator("#board")).to_be_visible()
        page.locator("#settings").click()
        page.locator("#logout").click()
        expect(page.locator("#pair")).to_be_visible()
        assert not store.devices()
        # Verify the UI still respects existing, limited browser sessions.
        code = store.invite(["summary"])
        page.evaluate(
            "async code => {await fetch('/web/pair',{method:'POST',headers:{'X-QuotaPace':'web','Content-Type':'application/json'},body:JSON.stringify({device:'test',code})})}",
            code,
        )
        page.reload()
        expect(page.locator("#board")).to_be_visible()
        expect(page.locator("#accounts")).to_be_hidden()
        expect(page.locator(".entry")).to_have_count(0)
        expect(page.locator(".event")).to_have_count(10)
        store.revoke(store.devices()[0]["id"])
        page.locator("#refresh").click()
        expect(page.locator("#pair")).to_be_visible()
        expect(page.locator(".pool")).to_have_count(0)
        if engine.name == "chromium":
            page.wait_for_function("!!navigator.serviceWorker.controller")
            cached = page.evaluate(
                "async () => (await (await caches.open((await caches.keys())[0])).keys()).map(r=>new URL(r.url).pathname)"
            )
            assert "/" in cached and all(not item.startswith(("/web/", "/v1/")) for item in cached), (
                cached
            )
            context.set_offline(True)
            page.reload(wait_until="domcontentloaded")
            expect(page.locator("#pair-error")).to_contain_text("无法连接")
            expect(page.locator(".pool")).to_have_count(0)
            print("offline shell only, no cached quota responses")
            context.set_offline(False)
        assert not errors, errors
        print(
            engine.name,
            "Token login, reuse, summary, accounts, marks, forecast, wallet, themes, responsive widths, logout passed",
        )
    finally:
        browser.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cert")
    parser.add_argument("key")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--engine", choices=("chromium", "webkit", "both"), default="both")
    args = parser.parse_args()
    if args.output:
        args.output.mkdir(exist_ok=True, parents=True)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(args.cert, args.key)
    with (
        tempfile.TemporaryDirectory() as tmp,
        LocalServer(("127.0.0.1", 0), Site) as api,
        sync_playwright() as p,
    ):
        api.socket = tls.wrap_socket(api.socket, server_side=True)
        threading.Thread(target=api.serve_forever, daemon=True).start()
        try:
            for engine in (p.chromium, p.webkit):
                if args.engine not in ("both", engine.name):
                    continue
                secret = "Aa.-_" + secrets.token_urlsafe(25)
                api.store = Store(Path(tmp) / engine.name)
                api.store.server_token_hash = hashlib.sha256(secret.encode()).hexdigest()
                save(api.store.snapshot, sample())
                check(
                    engine,
                    f"https://127.0.0.1:{api.server_port}/",
                    api.store,
                    args.output,
                    args.cert,
                    secret,
                )
        finally:
            api.shutdown()


if __name__ == "__main__":
    main()
