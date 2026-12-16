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
from datetime import datetime, timedelta
from http.server import SimpleHTTPRequestHandler
from pathlib import Path
from unittest.mock import patch
from zoneinfo import ZoneInfo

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


LONG_EMAIL = "project-infrastructure-and-release-coordination+quota@example.org"


def sample():
    now = int(time.time())
    tomorrow = datetime.fromtimestamp(now, ZoneInfo("Asia/Shanghai")) + timedelta(days=1)
    data = {}
    for name, values in [
        ("claude", [72, 45, 28, 81, 32, 60, 51]),
        ("codex", [31, 90]),
        ("gemini", [22]),
    ]:
        items = []
        for i, value in enumerate(values):
            day = 86400
            reset = now + [9000, 70000, 150000, 268000, 302000, 422000, 506000][i]
            if name == "gemini":
                reset += 2 * day
            if name == "codex":
                reset += day
                if i == 0:
                    reset = int(tomorrow.replace(hour=1, minute=0, second=0).timestamp())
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
                windows["fable/7d"] = dict(week, weight=2.5, used=[22, 32, 24][i // 3])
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
            if i != 2:
                items[-1]["email"] = (
                    LONG_EMAIL if name == "claude" and i == 1 else f"{name}.team{i + 1}@example.org"
                )
        data[name] = {"checked": now - 60, "accounts": items}
    return data


def capture(page, path, *, full_page=False):
    # Playwright briefly injects an empty "body {}" style to sync WebKit animations.
    # Keep the production CSP and check this event only during a WebKit screenshot.
    assert not page.evaluate("window.violations")
    page.mouse.move(0, 0)
    page.evaluate("""async () => {
        await Promise.all([...document.images].filter(img => img.offsetWidth).map(img => img.decode()));
        await Promise.all(document.getAnimations().filter(a => a instanceof CSSTransition)
            .map(a => a.finished.catch(() => {})));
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
    long_name = "工作室 <test> ProjectInfrastructureAndReleaseCoordination"
    page.get_by_label("显示名称").fill(long_name)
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
    expect(page.locator("#shared")).to_contain_text(long_name)
    assert page.locator("#settings-body").evaluate("n => n.scrollWidth <= n.clientWidth + 1")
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


def check_refresh(page, store, engine, out):
    status = page.locator("#settings-message")

    def save_change(control, **fields):
        revision = store.config()["revision"]
        with page.expect_response(lambda res: res.url.endswith("/web/settings")) as reply:
            control.click()
        response = reply.value
        assert response.status == 200
        assert response.request.post_data_json == {
            "deviceId": store.devices()[0]["id"],
            "revision": revision,
            **fields,
        }
        expect(status).to_contain_text("已保存")
        assert response.json() == preferences.public(store.config())
        assert "accounts" not in response.json()

    page.get_by_role("button", name="自动刷新").click()
    expect(page.locator("#editor input, #editor select")).to_have_count(1)
    expect(page.locator("#editor label")).to_have_text("账号状态超过 分钟时刷新")
    minutes = page.get_by_role("spinbutton", name="账号状态超过", exact=False)
    expect(minutes).to_have_value("30")
    if out:
        capture(page, out / f"{engine}-refresh.png")
    save_button = page.get_by_role("button", name="保存", exact=True)
    for value in ["", "0", "1.5", "1441"]:
        minutes.fill(value)
        save_button.click()
        expect(status).to_contain_text("1440")
    assert store.config()["refresh"] == {"staleMinutes": 30}
    minutes.fill("7")
    # Another manager saves first. A stale submission must reload the new revision.
    config = store.config()
    config["revision"] = "other-manager"
    config["refresh"]["staleMinutes"] = 13
    save(store.settings, config)
    with page.expect_response(lambda res: res.url.endswith("/web/settings")) as reply:
        save_button.click()
    assert reply.value.status == 409
    expect(status).to_contain_text("重新加载")
    expect(minutes).to_have_value("13")
    expect(page.locator("#tools")).to_be_hidden()
    for value in [1, 1440]:
        minutes.fill(str(value))
        expect(status).to_be_empty()
        save_change(save_button, action="refresh", refresh={"staleMinutes": value})
        assert store.config()["refresh"] == {"staleMinutes": value}
    page.locator('[data-tab="sources"]').click()
    gemini = page.get_by_role("switch", name="Gemini CLI")
    expect(gemini).to_be_checked()
    for enabled in [False, True]:
        save_change(gemini, action="gemini", enabled=enabled)
        expect(gemini).to_be_checked(checked=enabled)
        assert store.config()["geminiEnabled"] is enabled
        assert store.config()["refresh"] == {"staleMinutes": 1440}


def check_offline(page, store):
    device_id = store.devices()[0]["id"]
    before = page.locator(".pool .quota").all_text_contents()
    page.context.set_offline(True)
    try:
        page.get_by_role("button", name="立即同步").click()
        expect(page.locator("#notice")).to_contain_text("上次成功读取")
        assert page.locator(".pool .quota").all_text_contents() == before
        page.get_by_role("button", name="设置", exact=True).click()
        page.get_by_role("button", name="本机显示").click()
        page.get_by_role("button", name="删除服务器").click()
        dialog = page.get_by_role("dialog")
        dialog.get_by_role("button", name="确认删除").click()
        expect(dialog.get_by_role("alert")).to_contain_text("重试")
        expect(dialog.get_by_role("button", name="确认删除")).to_be_enabled()
        expect(dialog.get_by_role("button", name="取消")).to_be_focused()
        assert store.devices()[0]["id"] == device_id
        page.keyboard.press("Escape")
        page.get_by_role("button", name="完成").click()
    finally:
        page.context.set_offline(False)
    expect(page.locator("#notice")).to_be_empty()
    expect(page.locator("#board")).to_be_visible()
    assert page.locator(".pool .quota").all_text_contents() == before


def check_logout(page, store, out=None):
    engine = page.context.browser.browser_type.name
    remove = page.get_by_role("button", name="删除服务器", exact=True)
    connect = page.get_by_role("button", name="连接服务器", exact=True)
    expect(connect).to_have_count(0)
    expect(remove).to_have_count(1)
    expect(page.locator("#host")).to_have_text(page.evaluate("location.origin"))
    device_id = store.devices()[0]["id"]
    prefs = page.evaluate("JSON.stringify(localStorage)")
    config = store.config()
    text = page.locator("#device").inner_text()
    assert not any(s in text for s in [device_id, "退出此浏览器", "实测", "概览计算", "读取权限"])
    dialog = page.get_by_role("dialog", name="删除服务器？")
    cancel = dialog.get_by_role("button", name="取消")
    confirm = dialog.get_by_role("button", name="确认删除")
    requests = []

    def record(req):
        if req.url.endswith("/web/logout"):
            requests.append(req)

    page.on("request", record)
    remove.focus()
    remove.press("Enter")
    expect(dialog).to_be_visible()
    expect(dialog).to_have_accessible_description(
        "仅在此浏览器中移除连接并退出登录，不影响服务器和其他设备。"
    )
    expect(cancel).to_be_focused()
    if out:
        capture(page, out / f"{engine}-confirm.png")
    cancel.click()
    expect(dialog).to_be_hidden()
    expect(remove).to_be_focused()
    remove.click()
    page.keyboard.press("Escape")
    expect(dialog).to_be_hidden()
    expect(page.locator("#device")).to_be_visible()
    assert not requests and store.devices()[0]["id"] == device_id
    assert page.evaluate("JSON.stringify(localStorage)") == prefs and store.config() == config
    remove.click()
    # Wait separately for the local HTTPS round trip and for the signed-out UI.
    with page.expect_response(lambda res: res.url.endswith("/web/logout"), timeout=18000) as reply:
        confirm.click()
    page.remove_listener("request", record)
    assert len(requests) == 1 and requests[0].method == "POST"
    assert requests[0].post_data_json == {"deviceId": device_id}
    assert reply.value.status == 200 and reply.value.json().get("disconnected") is True
    assert not store.devices()
    expect(page.locator("#pair")).to_be_visible()
    expect(dialog).to_be_hidden()
    expect(connect).to_be_visible()
    expect(remove).to_have_count(0)
    assert page.evaluate("JSON.stringify(localStorage)") == prefs and store.config() == config
    assert "@example.org" not in page.content()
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


def check_hover(page, selector):
    for item in [page.locator(selector).first, page.locator(selector).last]:
        item.hover()
        assert item.evaluate("""node => {
            const s = getComputedStyle(node);
            return parseFloat(s.paddingLeft) >= 12 && parseFloat(s.paddingRight) >= 12
                && parseFloat(s.paddingTop) >= 8 && parseFloat(s.paddingBottom) >= 8
                && parseFloat(s.borderRadius) >= 9;
        }"""), selector
        expect(item).not_to_have_css("background-color", "rgba(0, 0, 0, 0)")


def check_owners(page):
    owners = page.locator(".entry .owner")
    expect(owners.nth(0)).to_have_text("claude.team1@example.org")
    expect(owners.nth(1)).to_have_text(LONG_EMAIL)
    expect(owners.nth(2)).to_have_text("账号 0003")
    assert "@example.org" not in page.evaluate("JSON.stringify([localStorage,sessionStorage])")
    size = page.viewport_size
    long_entry = page.locator(".entry").nth(1)
    for width in [320, 390, 801, 1024, 1180, 1360]:
        page.set_viewport_size(dict(size, width=width))
        assert long_entry.evaluate("""node => {
            const {left, right} = node.getBoundingClientRect();
            const owner = node.querySelector('.owner');
            const tier = node.querySelector('.tier');
            return right > left && left >= 0 && right <= innerWidth && [owner,tier].every(cell =>
                cell.scrollWidth <= cell.clientWidth + 1 && cell.scrollHeight <= cell.clientHeight + 1
            ) && owner.getBoundingClientRect().width >= node.clientWidth * 0.34;
        }"""), width
    page.set_viewport_size(size)


def recovery(item, mode):
    sign = "-" if mode == "已用" else "+"
    return f"{sign}{int(item['recoveryPp'] + 0.5)}%"


def check_reset_colors(page):
    colors = page.evaluate("""() => {
        const color = node => getComputedStyle(node).color;
        const resets = [...document.querySelectorAll('.gain')];
        const paces = [...document.querySelectorAll('.pace.fast, .pace.slow')];
        return {
            resets: resets.map(node => [node.textContent, color(node), color(node.parentElement)]),
            paces: paces.map(color),
        };
    }""")
    assert colors["resets"] and colors["paces"]
    for label, actual, neutral in colors["resets"]:
        assert actual == neutral and actual not in colors["paces"], (label, actual, neutral)


def check_quota(card, data, mode):
    used = data["usedPct"]
    shown = used if mode == "已用" else 100 - used
    assert card.locator(".quota").all_text_contents() == [f"{mode} {int(shown + 0.5)}%"]
    assert card.evaluate("""card => {
        const label = card.querySelector('.quota small');
        const amount = card.querySelector('.pct');
        const pace = card.querySelector('.pace');
        return parseFloat(getComputedStyle(label).fontSize) < parseFloat(getComputedStyle(amount).fontSize)
            && label.getBoundingClientRect().right <= amount.getBoundingClientRect().left
            && amount.getBoundingClientRect().bottom <= pace.getBoundingClientRect().top;
    }""")
    expect(card.locator(".upcoming")).to_have_text(
        card.locator("time").last.text_content() + " 重置 " + recovery(data, mode)
    )


def check_forecast(page, source, mode):
    expect(page.locator("#forecast")).to_be_visible()
    if page.locator("#back").is_visible():
        expect(page.locator(".heading")).to_contain_text(f"{mode}额度变化")
    check_reset_colors(page)
    expect(page.locator("#forecast :is(svg,canvas,table,.track)")).to_have_count(0)
    events = source["forecast"]["events"]
    assert len(events) == 10
    assert [e["at"] for e in events] == sorted(e["at"] for e in events)
    labels = {p["id"]: p["label"] for p in source["summary"]["pools"]}
    for selector, expected in [("#recent", events[:3]), ("#forecast", events)]:
        rows = page.locator(f"{selector} li")
        expect(rows).to_have_count(len(expected))
        for i, event in enumerate(expected):
            row = rows.nth(i)
            stamp = row.locator("time")
            expect(stamp).to_have_attribute("datetime", event["at"])
            assert stamp.get_attribute("title")
            assert stamp.text_content()
            label = labels[event["id"]]
            assert row.text_content() == stamp.text_content() + label + recovery(event, mode)


def check_readings(readings, records):
    assert readings.count() == len(records)
    for index, record in enumerate(records):
        reading = readings.nth(index)
        stamp = record["observedAt"]
        observed = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
        minutes = int((time.time() - observed.timestamp()) // 60)
        assert reading.text_content() == f"{minutes} 分钟前", reading.text_content()
        clock = reading.locator("time")
        expect(clock).to_have_attribute("datetime", stamp)
        exact = observed.astimezone(ZoneInfo("Asia/Shanghai")).strftime("%Y-%m-%d %H:%M:%S")
        expect(clock).to_have_attribute("title", exact)


def set_perspective(page, label):
    settings = page.get_by_role("button", name="设置", exact=True)
    settings.press("Enter")
    expect(page.get_by_role("button", name="来源", exact=True)).to_be_focused()
    device = page.get_by_role("button", name="本机显示", exact=True)
    device.click()
    expect(page.locator('#tabs [aria-pressed="true"]')).to_have_text(["本机显示"])
    assert device.evaluate("""button => {
        const bg = node => getComputedStyle(node).backgroundColor;
        const tabs = button.parentElement;
        return bg(button) !== bg(tabs) && [...tabs.querySelectorAll('button')].every(item =>
            (bg(item) !== 'rgba(0, 0, 0, 0)') === (item === button));
    }""")
    group = page.get_by_role("group", name="额度视角")
    expect(group.get_by_role("button")).to_have_text(["已用", "剩余"])
    group.get_by_role("button", name=label).click()
    expect(group.get_by_role("button", pressed=True)).to_have_text(label)
    expect(page.locator('#navigation [aria-pressed="true"]')).to_have_count(1)
    expect(page.locator("#mobile-settings")).to_have_attribute("aria-pressed", "true")
    page.get_by_role("button", name="完成").press("Enter")
    expect(settings).to_be_focused()


def check_narrow(page, store, engine, out):
    size = page.viewport_size
    page.set_viewport_size({"width": 320, "height": 640})
    data = sample()
    name = "ProjectInfrastructureAndReleaseCoordination"
    data["claude"]["accounts"][1]["plan"] = name
    save(store.snapshot, data)
    with patch.dict("views.LABELS", claude=name):
        page.locator("#refresh").click()
        expect(page.locator(".pool .name").first).to_contain_text(name)

    def fits(selector):
        items = page.locator(selector)
        assert items.count() and items.evaluate_all("""nodes => nodes.every(n =>
            n.clientWidth && n.scrollWidth <= n.clientWidth + 1 &&
            n.getBoundingClientRect().right <= innerWidth)"""), selector

    def beside_logo(title):
        assert title.evaluate("""node => {
            const logo = node.querySelector('img').getBoundingClientRect();
            const range = document.createRange();
            range.selectNodeContents(node);
            return [...range.getClientRects()].some(r => r.left >= logo.right &&
                r.width > 40 && r.top < logo.bottom && r.bottom > logo.top);
        }"""), "The logo must share a line with the provider name"

    fits("#overview, .pool, #recent .event .vendor")
    beside_logo(page.locator(".pool .name").first)
    page.locator(".pool").first.click()
    expect(page.locator("#accounts h2")).to_contain_text(name)
    expect(page.locator(".tier").nth(1)).to_contain_text(name)
    fits("#stage, #accounts h2, .tier, .owner")
    beside_logo(page.locator("#accounts h2"))
    if out:
        capture(page, out / f"{engine}-narrow.png")
    page.locator("#mobile-settings").click()
    page.locator('[data-tab="device"]').click()
    fits("#settings-body, #device .seg, #host, #logout")
    page.locator("#logout").click()
    fits("dialog[open], dialog[open] .actions")
    page.keyboard.press("Escape")
    page.locator("#home").click()
    expect(page.locator('#navigation [aria-pressed="true"]')).to_have_text(["概览"])
    page.set_viewport_size(size)


def check_measurements(page, store):
    data = sample()
    del data["claude"]["accounts"][0]["windows"]["7d"]
    data["codex"]["accounts"][0]["windows"]["7d"]["reset"] = int(time.time()) - 3
    data["gemini"]["error"] = "auth"
    del data["gemini"]["accounts"][0]["read"]
    save(store.snapshot, data)
    with page.expect_response(lambda res: res.url.endswith("/web/data")):
        page.locator("#refresh").click()
    expect(page.locator('.pool[data-provider="claude"] .pct')).to_have_text("—")
    expect(page.locator('.pool[data-provider="codex"] .pct')).to_contain_text("≈")
    expect(page.locator('.pool[data-provider="gemini"]')).to_contain_text("需登录")
    expect(page.locator('.pool[data-provider="gemini"] .read')).to_have_text("—")
    expect(page.locator('.pool[data-provider="codex"] .warning')).to_have_text("估算")
    page.locator('.pool[data-provider="codex"]').click()
    page.locator(".entry summary").first.click()
    expect(page.locator(".entry").first).to_contain_text("重置后估算")
    if page.locator("#back").is_visible():
        page.locator("#back").click()
    page.locator('.pool[data-provider="claude"]').click()
    expect(page.locator(".entry summary .amount").first).to_have_text("—")
    expect(page.locator(".entry summary .track").first).to_have_attribute("aria-label", "原始已用 —")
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
        expect(page.get_by_role("button", name="删除服务器")).to_have_count(0)
        assert page.get_by_role("button", name="连接服务器", exact=True).count() == 1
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
        check_reset_colors(page)
        expect(page.locator("#pools .logo")).to_have_count(3)
        assert "刚刚" in page.locator("#last-sync").text_content()
        check_readings(page.locator(".pool .read"), source["summary"]["pools"])
        assert page.locator("[data-mode]").count() == 2, "Only one perspective selector is allowed"
        expect(page.locator('#device [role="group"][aria-label="额度视角"]')).to_have_count(1)
        expect(page.get_by_role("group", name="额度视角")).to_have_count(0)
        assert page.locator("#pools time").evaluate_all(r"""times => times.length >= 7 && times.every(
            t => t.dateTime && /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(t.title))""")
        expect(page.locator(".pool .count").first).to_have_text("7 个账号")
        assert not any(text in page.content() for text in ["怎么看配速", "已计入通用周额度"])
        for i, pool in enumerate(source["summary"]["pools"]):
            check_quota(page.locator(".pool").nth(i), pool, "已用")
        fable = source["details"]["claude"]["fable"]
        check_quota(page.locator("#fable"), fable, "已用")
        codex = page.locator('.pool[data-provider="codex"]')
        expect(codex.locator(".quota")).to_have_text("已用 67%")
        expect(codex.locator(".upcoming")).to_have_text("明天 1:00 重置 -17%")
        gemini = page.locator('.pool[data-provider="gemini"] .upcoming time')
        assert gemini.text_content().startswith(("后天 ", "3 天后 ")), gemini.text_content()
        expect(page.locator("#fable .quota")).to_have_text("已用 28%")
        expect(page.locator("#fable .pace")).to_have_text("-26%")
        if not phone:
            for selector in [".pool", "#fable", ".entry summary", "#recent .event"]:
                check_hover(page, selector)
            page.mouse.move(0, 0)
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
            expect(page.locator(".heading")).to_contain_text("周额度已用")
            expect(page.get_by_role("button", name="返回概览", exact=True)).to_be_visible()
            assert page.locator(".heading").bounding_box()["height"] <= 48
        else:
            overview = page.locator("#pools").bounding_box()
            detail = page.locator("#accounts").bounding_box()
            assert overview["x"] + overview["width"] <= detail["x"]
            page.locator('.pool[data-provider="claude"]').click()
        check_brand(page)
        expect(page.locator(".entry")).to_have_count(7)
        check_owners(page)
        check_readings(page.locator(".entry .read"), source["details"]["claude"]["accounts"])
        expect(page.locator("#accounts button, #accounts input, #accounts select")).to_have_count(0)
        expect(page.locator(".entry .tier").nth(1)).to_have_text("Team Premium · 6.25×")
        expect(page.locator(".entry").first.locator(".amount").first).to_have_text("90%")
        expect(page.locator("#accounts svg, #accounts canvas, #trend, .axis")).to_have_count(0)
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
        page.locator("#calendar" if phone else "#more").click()
        check_brand(page)
        check_forecast(page, source, "已用")
        if not phone:
            check_hover(page, "#forecast .event")
        if out:
            capture(page, out / f"{engine.name}-forecast.png")
        set_perspective(page, "剩余")
        expect(page.locator("#calendar")).to_have_attribute("aria-pressed", "true")
        check_forecast(page, source, "剩余")
        set_perspective(page, "已用")
        check_forecast(page, source, "已用")
        if phone:
            page.locator("#home").click()
        page.locator("#fable").click()
        usable = source["details"]["claude"]["usableFablePct"]
        expect(page.locator("#accounts")).to_contain_text(f"可用 {int(usable + 0.5)}%")
        expect(page.locator(".entry")).to_have_count(3)
        check_quota(page.locator("#accounts .submeter"), fable, "已用")
        check_reset_colors(page)
        if out:
            capture(page, out / f"{engine.name}-fable.png")
        if phone:
            page.locator("#back").click()
        before = page.locator(".pool .pct").first.inner_text()
        set_perspective(page, "剩余")
        for i, pool in enumerate(source["summary"]["pools"]):
            check_quota(page.locator(".pool").nth(i), pool, "剩余")
        check_quota(page.locator("#fable"), fable, "剩余")
        expect(codex.locator(".quota")).to_have_text("剩余 33%")
        expect(codex.locator(".upcoming")).to_have_text("明天 1:00 重置 +17%")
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
        expect(page.locator("[data-tab]")).to_have_text(["来源", "自动刷新", "本机显示"])
        expect(page.locator("#options")).not_to_contain_text("邮箱")
        expect(page.locator(".source-row button.chip")).to_have_count(0)
        if out:
            capture(page, out / f"{engine.name}-settings.png")
        check_sources(page, store, engine.name, out)
        check_refresh(page, store, engine.name, out)
        page.locator('[data-tab="device"]').click()
        expect(page.locator('#options [data-mode="left"]')).to_have_attribute("aria-pressed", "true")
        if out:
            capture(page, out / f"{engine.name}-device.png")
        page.locator('[data-theme="dark"]').click()
        page.get_by_label("显示账号数").uncheck()
        expect(page.locator("#device select, #device input[type=number]")).to_have_count(0)
        page.locator("#done").click()
        expect(page.locator('#navigation [aria-pressed="true"]')).to_have_count(1)
        expect(page.locator("#home")).to_have_attribute("aria-pressed", "true")
        violations = page.evaluate("window.violations")
        assert not violations, violations[:3]
        page.reload()
        expect(page.locator("#board")).to_be_visible()
        expect(page.locator("html")).to_have_class("dark")
        expect(page.locator(".pool .quota small")).to_have_text(["剩余"] * 3)
        expect(page.locator('#device [data-mode="left"]')).to_have_attribute("aria-pressed", "true")
        expect(page.locator(".pool .count")).to_have_count(0)
        check_reset_colors(page)
        if out:
            page.mouse.move(0, 0)
            capture(page, out / f"{engine.name}-dark-board.png")
        page.locator("#calendar" if phone else "#more").click()
        check_forecast(page, source, "剩余")
        if out:
            capture(page, out / f"{engine.name}-dark-forecast.png")
        if phone:
            page.locator("#home").click()
        if out:
            page.locator("#fable").click()
            capture(page, out / f"{engine.name}-dark-fable.png")
            if phone:
                page.locator("#back").click()
        prefs = set(page.evaluate("Object.keys(localStorage)"))
        assert prefs <= {"qp.theme", "qp.mode", "qp.showCount"}
        page.locator('.pool[data-provider="gemini"]').click()
        if phone:
            expect(page.locator(".heading")).to_contain_text("周额度剩余")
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
        page.set_viewport_size(
            {"width": 390, "height": 844} if phone else {"width": 1360, "height": 960}
        )
        page.get_by_role("button", name="设置", exact=True).click()
        page.locator('[data-tab="device"]').click()
        if out:
            capture(page, out / f"{engine.name}-dark-device.png")
        check_logout(page, store, out)
        if out:
            capture(page, out / f"{engine.name}-dark-pair.png")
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
        check_offline(page, store)
        check_narrow(page, store, engine.name, out)
        check_measurements(page, store)
        page.get_by_role("button", name="设置", exact=True).click()
        page.locator('[data-tab="device"]').click()
        page.get_by_role("button", name="删除服务器").click()
        expect(page.get_by_role("dialog").get_by_role("alert")).to_be_empty()
        # Another tab replaces this connection before the confirmation. Keep the new grant.
        store.revoke(store.devices()[0]["id"])
        code = store.invite(["summary"])
        page.evaluate(
            "async code => {await fetch('/web/pair',{method:'POST',headers:{'X-QuotaPace':'web','Content-Type':'application/json'},body:JSON.stringify({device:'test',code})})}",
            code,
        )
        replacement = store.devices()[0]["id"]
        with page.expect_response(lambda r: r.url.endswith("/web/logout")) as reply:
            page.get_by_role("button", name="确认删除").click()
        assert reply.value.status == 409
        expect(page.get_by_role("dialog")).to_have_count(0)
        expect(page.locator("#panels")).to_be_visible()
        assert store.devices()[0]["id"] == replacement
        expect(page.locator("#board")).to_be_visible()
        expect(page.locator("#accounts")).to_be_hidden()
        expect(page.locator(".entry")).to_have_count(0)
        assert "@example.org" not in page.content()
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
        expect(page.get_by_label("同步间隔")).to_have_count(0)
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
            assert page.evaluate("caches.keys()") == ["quotapace-ui-7"]
            cached = page.evaluate(
                "async () => (await (await caches.open((await caches.keys())[0])).keys()).map(r=>new URL(r.url).pathname)"
            )
            assert set(cached) == {
                "/" if f.name == "index.html" else "/" + f.name
                for f in (ROOT / "public").iterdir()
                if not f.name.startswith(".") and f.name != "sw.js"
            }
            context.set_offline(True)
            page.reload(wait_until="domcontentloaded")
            expect(page.locator("#pair-error")).to_contain_text("无法连接")
            expect(page.locator(".pool")).to_have_count(0)
            assert "@example.org" not in page.content()
            print("offline shell only, no cached quota responses")
            context.set_offline(False)
        assert not errors, errors
        print(
            engine.name,
            "branding, login, split view, emails, relative times, Fable, signed resets, wallet, "
            "refresh, conflicts, local perspective, read-only, CSP, keyboard navigation, long titles, "
            "responsive widths, offline recovery, logout confirmation and device change passed",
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
