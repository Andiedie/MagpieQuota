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
from unittest.mock import patch

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "Server"))
import preferences
from service import Handler, LocalServer, Store, save

CADDY = (ROOT / "Caddyfile.example").read_text()
CSP = CADDY.split('Content-Security-Policy "', 1)[1].split('"', 1)[0]


def check_site():
    endpoints = "/web/settings /v1/settings"
    assert f"@settings path {endpoints}" in CADDY
    assert f"@small not path {endpoints}" in CADDY
    for group, size in [("settings", "8KB"), ("small", "2KB")]:
        body = CADDY.split(f"request_body @{group} {{", 1)[1].split("}", 1)[0]
        assert body.strip() == f"max_size {size}"
    assert "unsafe-inline" not in CSP and "connect-src 'self'" in CSP
    assets = CADDY.split("@assets path ", 1)[1].splitlines()[0].split()
    assert set(assets) == {
        "/" if f.name == "index.html" else "/" + f.name
        for f in (ROOT / "public").iterdir()
        if not f.name.startswith(".")
    }


class Site(Handler, SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Content-Security-Policy", CSP)
        super().end_headers()

    def __init__(self, *args):
        super().__init__(*args, directory=str(ROOT / "public"))

    def do_GET(self):
        if self.path == "/web/data" and getattr(self.server.store, "pause", False):
            self.server.store.pause = False
            self.server.store.started.set()
            self.server.store.release.wait(timeout=12)
            return
        if self.path == "/web/settings" and getattr(self.server.store, "legacy", False):
            return self.send_error(404)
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
                    "id": f"{name}-{i + 1:012x}",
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


def capture(page, path, *, full_page=False):
    # Playwright briefly injects an empty "body {}" style to sync WebKit animations.
    # Keep the production CSP and check this event only during a WebKit screenshot.
    assert not page.evaluate("window.violations")
    page.evaluate("""async () => {
        await Promise.all([...document.images].filter(img => img.offsetWidth).map(img => img.decode()));
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    }""")
    page.screenshot(caret="initial", path=path, full_page=full_page)
    if page.context.browser.browser_type.name == "webkit":
        events = page.evaluate("window.violations.splice(0)")
        assert events in ([], [["style-src-elem", "inline", 5, ""]]), events


def check_brand(page):
    brand = page.locator(".brand:visible")
    expect(brand).to_have_text("QuotaPace")
    logo = brand.locator("img")
    expect(logo).to_have_attribute("src", "/icon-192.png")
    box = logo.bounding_box()
    assert box["x"] <= 40 and box["y"] <= 24 and box["width"] >= 24, box
    assert logo.evaluate("img => img.complete && img.naturalWidth > 0")


def check_sources(page, store, engine, out):
    def click(name):
        page.get_by_role("button", name=name, exact=True).click()

    status = page.locator("#settings-message")
    click("编辑")
    check_brand(page)
    expect(page.get_by_label("网关地址")).to_have_attribute("readonly", "")
    expect(page.get_by_text("移除来源")).to_have_count(0)
    click("取消")
    click("添加来源")
    page.get_by_label("显示名称").fill("工作室 <test>")
    address = page.get_by_label("网关地址")
    address.fill("http://quota.invalid")
    click("保存")
    expect(status).to_contain_text("HTTPS")
    address.fill("https://quota.invalid")
    page.get_by_label("转发前缀").fill("team")
    page.get_by_label("启用来源").uncheck()
    click("Codex")
    if out:
        capture(page, out / f"{engine}-edit.png")
    key = secrets.token_urlsafe(32)
    password = page.get_by_label("网关密钥", exact=True)
    expect(password).to_have_attribute("type", "password")
    password.fill(key)
    # Replace only the upstream probe. The HTTP handler validates the real draft.
    with patch("service.check_source", side_effect=OSError) as probe:
        click("检测连接")
        expect(status).to_contain_text("无法连接网关")
        assert probe.call_count == 1
        probe.side_effect = None
        click("检测连接")
        expect(status).to_contain_text("连接正常")
        assert probe.call_count == 2
        assert probe.call_args.args[0]["prefix"] == "team"
        assert len(store.config()["sources"]) == 1
    click("保存")
    expect(page.locator(".source-row")).to_have_count(3)
    expect(page.locator("#shared")).to_contain_text("工作室 <test>")
    saved = store.config()["sources"][1]
    assert saved["key"] == key and saved["providers"] == ["claude"] and not saved["enabled"]
    page.locator(".source-row").nth(1).get_by_text("编辑").click()
    expect(password).to_have_value("")
    assert key not in page.content() + page.evaluate("JSON.stringify([localStorage,sessionStorage])")
    page.get_by_label("显示名称").fill("备用网关")
    click("保存")
    expect(page.locator(".source-row").nth(1)).to_contain_text("备用网关")
    assert store.config()["sources"][1]["key"] == key
    page.locator(".source-row").nth(1).get_by_text("编辑").click()
    address.fill("https://next.invalid")
    click("保存")
    expect(status).to_contain_text("重新输入")
    page.get_by_label("清除密钥").check()
    click("保存")
    expect(page.locator(".source-row").nth(1)).to_contain_text("next.invalid")
    assert "key" not in store.config()["sources"][1]
    page.locator(".source-row").nth(1).get_by_text("编辑").click()
    click("移除来源")
    assert len(store.config()["sources"]) == 2
    click("确认移除")
    expect(page.locator(".source-row")).to_have_count(2)
    assert len(store.config()["sources"]) == 1


def check_accounts(page, store, engine, out):
    page.locator('[data-tab="accounts"]').click()
    expect(page.locator("#editor")).to_contain_text("计入额度")
    page.get_by_label("当前账号").select_option(index=1)
    expect(page.locator("#editor")).to_contain_text("Team Premium")
    page.get_by_label("当前账号").select_option(index=0)
    expect(page.get_by_label("Fable 周倍率")).to_have_value("2.5")
    cap = page.get_by_label("7 天上限")
    cap.fill("101")
    page.get_by_role("button", name="保存", exact=True).click()
    expect(page.locator("#settings-message")).to_contain_text("100")
    cap.fill("75.5")
    expect(page.locator("#settings-message")).to_be_empty()
    page.get_by_label("Fable 周倍率").fill("3.75")
    page.get_by_label("计入额度").uncheck()
    if out:
        capture(page, out / f"{engine}-accounts.png")
    with page.expect_response(lambda res: res.url.endswith("/web/settings")) as reply:
        page.get_by_role("button", name="保存", exact=True).click()
    response = reply.value
    assert response.status == 200
    sent = response.request.post_data_json
    assert sent["deviceId"] == store.devices()[0]["id"]
    assert sent["account"]["caps"] == {"7d": 75.5, "5h": 100, "fable/7d": 80}
    assert sent["account"]["weights"] == {"7d": 5, "5h": 5, "fable/7d": 3.75}
    expect(page.locator("#settings-message")).to_contain_text("已保存")
    assert len(store.readings()["claude"]["accounts"]) == 6
    expect(page.get_by_label("计入额度")).not_to_be_checked()
    page.get_by_role("button", name="恢复默认").click()
    page.get_by_role("button", name="确认恢复").click()
    expect(cap).to_have_value("80")
    assert len(store.readings()["claude"]["accounts"]) == 7
    page.get_by_role("button", name="Gemini", exact=True).click()
    expect(page.get_by_label("当前账号").locator("option")).to_have_count(1)


def check_refresh(page, store, engine, out):
    page.locator('[data-tab="refresh"]').click()
    assert "Magpie 缓存" in page.locator("#editor").inner_text()
    save_button = page.get_by_role("button", name="保存", exact=True)
    status = page.locator("#settings-message")
    interval = page.get_by_label("Magpie 缓存")
    interval.fill("0")
    save_button.click()
    expect(status).to_contain_text("1440")
    interval.fill("7")
    # Another manager saves first. A stale submission must reload the new revision.
    config = store.config()
    config["revision"] = "other-manager"
    config["refresh"]["magpieMinutes"] = 13
    save(store.settings, config)
    save_button.click()
    expect(status).to_contain_text("重新加载")
    expect(interval).to_have_value("13")
    expect(page.locator("#tools")).to_be_hidden()
    interval.fill("7")
    page.get_by_label("Gemini CLI").fill("19")
    page.get_by_label("读数过旧时主动刷新").check()
    page.get_by_label("读数超过").fill("1440")
    expect(status).to_be_empty()
    if out:
        capture(page, out / f"{engine}-refresh.png")
    save_button.click()
    expect(status).to_contain_text("已保存")
    expected = {
        "magpieMinutes": 7,
        "geminiMinutes": 19,
        "refreshStale": True,
        "staleMinutes": 1440,
        "geminiEnabled": True,
    }
    assert store.config()["refresh"] == expected
    page.locator('[data-tab="sources"]').click()
    gemini = page.get_by_role("switch", name="Gemini CLI")
    gemini.click()
    expect(gemini).not_to_be_checked()
    assert store.config()["refresh"] == dict(expected, geminiEnabled=False)
    gemini.click()
    expect(gemini).to_be_checked()
    assert store.config()["refresh"] == expected


def check_logout(page, store):
    # Wait separately for the local HTTPS round trip and for the signed-out UI.
    with page.expect_response(lambda res: res.url.endswith("/web/logout"), timeout=18000) as reply:
        page.locator("#logout").click()
    assert reply.value.status == 200 and reply.value.json().get("disconnected") is True
    assert not store.devices()
    expect(page.locator("#pair")).to_be_visible()
    assert (
        page.evaluate("""async () => (await fetch('/web/data', {
        headers: {'X-QuotaPace':'web'}, cache:'no-store'
    })).status""")
        == 401
    )


def check_overlap(page, store):
    # An in-flight snapshot must not prevent fresh data after a settings save.
    store.started = threading.Event()
    store.release = threading.Event()
    store.pause = True
    try:
        page.locator("#refresh").click()
        assert store.started.wait(timeout=3)
        page.get_by_role("button", name="设置", exact=True).click()
        with page.expect_response(lambda res: res.url.endswith("/web/data"), timeout=4000):
            page.get_by_role("switch", name="Gemini CLI").click()
        expect(page.locator('.pool[data-provider="gemini"] .pct')).to_have_text("—")
        page.get_by_role("switch", name="Gemini CLI").click()
        expect(page.locator('.pool[data-provider="gemini"] .pct')).not_to_have_text("—")
        page.locator("#done").click()
    finally:
        store.release.set()


def check_measurements(page, store):
    data = sample()
    del data["claude"]["accounts"][0]["windows"]["7d"]
    data["codex"]["accounts"][0]["windows"]["7d"]["reset"] = int(time.time()) - 3
    data["gemini"]["error"] = "auth"
    save(store.snapshot, data)
    with page.expect_response(lambda res: res.url.endswith("/web/data")):
        page.locator("#refresh").click()
    expect(page.locator('.pool[data-provider="claude"] .pct')).to_have_text("—")
    expect(page.locator('.pool[data-provider="codex"] .pct')).to_contain_text("≈")
    expect(page.locator('.pool[data-provider="gemini"]')).to_contain_text("需登录")
    page.locator('.pool[data-provider="claude"]').click()
    expect(page.locator(".entry summary .amount").first).to_have_text("—")
    expect(page.locator("#trend circle")).to_have_count(0)
    page.locator(".entry summary").first.click()
    expect(page.locator(".entry").first).to_contain_text("暂无周额度读数")
    save(store.snapshot, sample())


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
        page.add_init_script("""window.violations = [];
            addEventListener('securitypolicyviolation', e => violations.push([e.effectiveDirective, e.blockedURI, e.lineNumber, e.sourceFile]))""")
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.set_default_timeout(15000)
        response = page.goto(url)
        assert response.status == 200, response.status
        assert page.title() == "QuotaPace", page.title()
        expect(page.locator("#pair")).to_be_visible()
        check_brand(page)
        if out:
            capture(page, out / f"{engine.name}-pair.png", full_page=True)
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
        expect(page.locator("#pair-error")).to_contain_text("Token 无效", timeout=20000)
        assert not store.devices()
        password.fill(secret)
        with page.expect_response(lambda res: res.url.endswith("/web/data")) as reply:
            page.locator("#connect").click()
        source = reply.value.json()
        expect(page.locator("#board")).to_be_visible()
        check_brand(page)
        assert not page.evaluate("document.cookie")
        assert len(store.devices()) == 1
        expect(password).to_have_value("")
        assert secret not in page.url and secret not in page.content()
        assert secret not in page.evaluate("JSON.stringify([localStorage,sessionStorage])")
        assert page.evaluate("Object.keys(localStorage).every(k=>['qp.theme','qp.mode'].includes(k))")
        assert not errors, errors
        expect(page.locator(".pool")).to_have_count(3)
        expect(page.locator("#recent .event")).to_have_count(3)
        expect(page.locator("#pools .logo")).to_have_count(3)
        expect(page.locator(".pool .read").first).to_contain_text("实测")
        expect(page.locator(".pool .count").first).to_have_text("7 个账号")
        assert not any(text in page.content() for text in ["怎么看配速", "已计入通用周额度"])
        if out:
            capture(page, out / f"{engine.name}-board.png")
            if phone:
                page.set_viewport_size({"width": 1180, "height": 820})
                capture(page, out / "tablet.png")
                assert (
                    page.locator(".tier")
                    .nth(1)
                    .evaluate("n => n.offsetHeight <= 1.5 * parseFloat(getComputedStyle(n).lineHeight)")
                )
                page.set_viewport_size({"width": 390, "height": 844})
        if phone:
            expect(page.locator("#accounts")).to_be_hidden()
            page.locator('.pool[data-provider="claude"]').click()
            expect(page.locator("#pools")).to_be_hidden()
        else:
            overview = page.locator("#pools").bounding_box()
            detail = page.locator("#accounts").bounding_box()
            assert overview["x"] + overview["width"] <= detail["x"]
        check_brand(page)
        expect(page.locator(".entry")).to_have_count(7)
        expect(page.locator(".entry").first.locator(".amount").first).to_have_text("90%")
        expect(page.locator("#trend circle")).to_have_count(7)
        expect(page.locator("#trend")).to_contain_text("七天重置预测")
        points = page.locator("#trend circle").evaluate_all(
            "nodes => nodes.map(n => +n.getAttribute('cy'))"
        )
        events = [event for event in source["forecast"]["events"] if event["id"] == "claude"]
        assert all(
            abs(y - (80 - event["afterUsedPct"] * 0.68)) < 1e-5 for y, event in zip(points, events)
        )
        if phone:
            labels = page.locator(".axis span").evaluate_all(
                "nodes => nodes.map(n => n.offsetLeft + n.offsetWidth / 2)"
            )
            assert abs((labels[2] - labels[0]) / (labels[7] - labels[0]) - 2 / 7) < 0.015, labels
        page.locator(".entry summary").first.click()
        if out:
            capture(page, out / f"{engine.name}-detail.png")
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
        page.locator("#trend button").click()
        expect(page.locator("#forecast .event")).to_have_count(10)
        check_brand(page)
        for i, event in enumerate(source["forecast"]["events"]):
            after_text = page.locator("#forecast .event strong").nth(i).inner_text()
            assert after_text == str(int(event["afterUsedPct"] + 0.5)) + "%", (event, after_text)
        if phone:
            page.locator("#home").click()
        fable = source["details"]["claude"]["fable"]
        expect(page.locator("#fable strong")).to_have_text(f"{int(fable['usedPct'] + 0.5)}%")
        page.locator("#fable").click()
        usable = source["details"]["claude"]["usableFablePct"]
        expect(page.locator("#accounts")).to_contain_text(f"可用 {int(usable + 0.5)}%")
        expect(page.locator(".entry")).to_have_count(3)
        if phone:
            page.locator("#back").click()
        before = page.locator(".pool .pct").first.inner_text()
        page.locator('#panels [data-mode="left"]').click()
        after = page.locator(".pool .pct").first.inner_text()
        assert float(before.rstrip("%")) + float(after.rstrip("%")) == 100
        page.locator('.pool[data-provider="codex"]').click()
        expect(page.locator(".entry")).to_have_count(2)
        expect(page.locator("#wallet")).to_contain_text("125.5")
        expect(page.locator("#wallet")).to_contain_text("4 张")
        page.locator("#wallet summary").click()
        expect(page.locator("#wallet")).to_contain_text("到期时间未知")
        page.get_by_role("button", name="设置", exact=True).click()
        check_brand(page)
        expect(page.locator('#navigation [aria-pressed="true"]')).to_have_count(1)
        expect(page.locator("#mobile-settings")).to_have_attribute("aria-pressed", "true")
        expect(page.locator("#shared")).to_contain_text("本机 Magpie")
        expect(page.locator("#shared")).to_contain_text("Gemini CLI")
        if out:
            capture(page, out / f"{engine.name}-settings.png")
        check_sources(page, store, engine.name, out)
        check_accounts(page, store, engine.name, out)
        check_refresh(page, store, engine.name, out)
        page.locator('[data-tab="device"]').click()
        expect(page.locator('#options [data-mode="left"]')).to_have_attribute("aria-pressed", "true")
        page.locator('[data-theme="dark"]').click()
        page.get_by_label("显示账号数").uncheck()
        page.get_by_label("同步间隔").select_option("30")
        page.locator("#done").click()
        expect(page.locator('#navigation [aria-pressed="true"]')).to_have_count(1)
        expect(page.locator("#home")).to_have_attribute("aria-pressed", "true")
        violations = page.evaluate("window.violations")
        assert not violations, violations[:3]
        page.reload()
        expect(page.locator("#board")).to_be_visible()
        expect(page.locator("html")).to_have_class("dark")
        expect(page.locator('#panels [data-mode="left"]')).to_have_attribute("aria-pressed", "true")
        expect(page.locator(".pool .count")).to_have_count(0)
        assert page.evaluate("localStorage.getItem('qp.syncTime')") == "30"
        page.locator('.pool[data-provider="gemini"]').click()
        expect(page.locator(".entry")).to_have_count(1)
        expect(page.locator("#accounts .logo")).to_have_attribute("src", "/gemini.png")
        assert page.locator("#accounts .logo").evaluate(
            "async img => {await img.decode(); return img.naturalWidth}"
        )
        if out:
            capture(page, out / f"{engine.name}-dark.png")
        for width in [320, 375, 430, 768, 834, 1024, 1180, 1440]:
            page.set_viewport_size({"width": width, "height": 950})
            assert page.evaluate("""document.body.scrollWidth<=innerWidth &&
                ['overview','stage'].every(id => {const n=document.getElementById(id);
                return n.scrollWidth <= n.clientWidth + 1})"""), width
        page.get_by_role("button", name="设置", exact=True).click()
        page.locator('[data-tab="device"]').click()
        check_logout(page, store)
        page.set_viewport_size(
            {"width": 390, "height": 844} if phone else {"width": 1360, "height": 960}
        )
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
        check_overlap(page, store)
        check_measurements(page, store)
        page.get_by_role("button", name="设置", exact=True).click()
        page.locator('[data-tab="device"]').click()
        check_logout(page, store)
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
        if phone:
            page.locator("#calendar").click()
        expect(page.locator("#forecast .event")).to_have_count(10)
        store.legacy = True
        page.get_by_role("button", name="设置", exact=True).click()
        expect(page.locator("#shared")).to_contain_text("不支持")
        page.locator("#done").click()
        store.legacy = False
        page.get_by_role("button", name="设置", exact=True).click()
        expect(page.locator("#shared")).to_contain_text("只读")
        expect(page.locator("#shared input")).to_have_count(0)
        page.locator('[data-tab="device"]').click()
        expect(page.get_by_label("同步间隔")).to_have_value("30")
        page.locator("#done").click()
        store.revoke(store.devices()[0]["id"])
        page.locator("#refresh").click()
        expect(page.locator("#pair")).to_be_visible()
        expect(page.locator(".pool")).to_have_count(0)
        if engine.name == "chromium":
            page.wait_for_function("navigator.serviceWorker.controller?.state === 'activated'")
            cdp = context.new_cdp_session(page)
            assert not cdp.send("Page.getAppManifest")["errors"]
            assert not cdp.send("Page.getInstallabilityErrors")["installabilityErrors"]
            assert page.evaluate("caches.keys()") == ["quotapace-ui-4"]
            cached = page.evaluate(
                "async () => (await (await caches.open((await caches.keys())[0])).keys()).map(r=>new URL(r.url).pathname)"
            )
            assert "/settings.js" in cached and "/settings.css" in cached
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
            "branding, login, split view, Fable, forecast, wallet, settings, conflicts, "
            "preferences, read-only, CSP, responsive widths and logout passed",
        )
    finally:
        browser.close()


def main():
    check_site()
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
                api.store = Store(
                    Path(tmp) / engine.name,
                    server_token_hash=hashlib.sha256(secret.encode()).hexdigest(),
                    manage=True,
                )
                save(api.store.settings, preferences.defaults())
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
