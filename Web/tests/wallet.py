"""Exercise changing Codex wallets without changing the quota readings."""

from copy import deepcopy
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

from playwright.sync_api import expect

from service import load, save


def check_layout(page, out, capture):
    size = page.viewport_size
    engine = page.context.browser.browser_type.name

    def shot(label):
        if out:
            page.locator("#stage").evaluate("stage => stage.scrollTop = 0")
            capture(page, out / f"{engine}-wallet-{label}.png")

    shot("collapsed")
    page.locator(".entry summary").first.press("Enter")
    expect(page.locator(".entry summary").first).to_be_focused()
    page.locator(".entry summary").first.blur()
    expect(page.locator(".entry[open] .card-expiry")).to_have_count(1)
    shot("expanded")
    page.locator("#privacy").click()
    shot("private")
    page.locator("#privacy").click()
    for width in [320, 390, 768, 801, 1024, 1180, 1440]:
        page.set_viewport_size({"width": width, "height": 980})
        for scale in [1, 1.6]:
            page.evaluate("scale => document.documentElement.style.fontSize = `${15 * scale}px`", scale)
            assert page.evaluate("""() => {
                const nodes = document.querySelectorAll(`#stage, #accounts, .entry summary, .wallet-line,
                    .provider-head, .card-list, .card-expiry, .window, .entry .owner, .account-wallet > span`);
                return [...nodes].every(n => !n.clientWidth || (n.scrollWidth <= n.clientWidth + 1 &&
                    n.getBoundingClientRect().right <= innerWidth + 1));
            }"""), (engine, width, scale)
            assert page.locator(".entry summary:has(.account-wallet)").evaluate_all("""rows => rows.length === 1 && rows.every(n => {
                const box = s => n.querySelector(s).getBoundingClientRect();
                const line = box('.account-wallet');
                return line.width > 0 && line.top > box('.measurement').bottom &&
                    line.bottom <= n.getBoundingClientRect().bottom && line.top > box('.tier').bottom;
            })"""), (engine, width, scale)
            if width == 390 and scale == 1:
                # A short address fits next to the card number when expiry wraps as a unit.
                assert page.locator(
                    "#wallet .card-expiry .owner"
                ).evaluate_all("""names =>
                    names.every(n => n.offsetHeight < 1.5 * parseFloat(getComputedStyle(n).lineHeight))""")
            if width == 320 and scale > 1:
                assert page.locator(
                    ".account-wallet"
                ).first.evaluate("""line =>
                    line.lastChild.getBoundingClientRect().top >= line.firstChild.getBoundingClientRect().bottom""")
                shot("large")
    page.evaluate("document.documentElement.style.removeProperty('font-size')")
    page.set_viewport_size(size)
    page.locator(".entry summary").first.click()


def refresh(page):
    with page.expect_response("**/web/data") as reply:
        page.locator("#refresh").click()
    expect(page.locator("#refresh")).to_be_enabled()
    assert reply.value.ok and "no-store" in reply.value.headers["cache-control"]
    return reply.value.json()


def replay(page, store, data):
    # Only for incompatible or stale snapshots the current handler cannot produce.
    with patch.object(store, "fixture_response", data, create=True):
        assert refresh(page) == data


def check_wallet(page, store, out, capture, set_perspective):
    snapshot = store.snapshot
    original = load(snapshot)
    fixtures = deepcopy(original)
    try:
        data = refresh(page)
        a, b = data["details"]["codex"]["accounts"]
        keys = [a["accountKey"], b["accountKey"]]
        assert all(keys) and len(set(keys)) == 2
        expiry = a["wallet"]["expiries"][0]
        assert expiry and a["wallet"] == {"credits": 12.5, "quantity": 2, "expiries": [expiry, None]}
        assert b["wallet"] == {"credits": 0, "quantity": 0, "expiries": []}
        check_accounts(page, a, b, expiry, out, capture, set_perspective)
        check_exchange(page, snapshot, fixtures, keys, expiry)
        check_expiry(page, store, refresh(page), out, capture)
        check_missing(page, snapshot, fixtures, out, capture)
        check_legacy(page, store, data)
    finally:
        save(snapshot, original)
    refresh(page)


def check_accounts(page, a, b, expiry, out, capture, set_perspective):
    rows = page.locator(".entry")
    summaries = rows.locator("summary")
    assert "12.50 Credits" in summaries.first.inner_text(), summaries.first.inner_text()
    expect(summaries.first).to_contain_text("重置卡 2 张")
    expect(summaries.last.locator(".account-wallet")).to_have_count(0)
    first = summaries.first.locator(".account-wallet time")
    expect(first).to_have_attribute("datetime", expiry)
    assert first.inner_text().startswith(("今天 ", "明天 ")) and first.get_attribute("title")
    expect(summaries.last.locator(".account-wallet time")).to_have_count(0)
    check_layout(page, out, capture)
    summaries.first.click()
    cards = rows.first.locator(".card-expiry")
    expect(cards).to_have_count(1)
    expect(cards.first.locator("time")).to_have_attribute("datetime", expiry)
    expect(rows.first).not_to_contain_text("未知")

    total = page.locator(".provider-head .wallet-line")
    expect(page.locator("#wallet .balance, #wallet summary")).to_have_count(0)
    tickets = page.locator("#wallet .card-expiry")
    assert "12.50 积分" in total.inner_text(), total.inner_text()
    expect(total).to_contain_text("2 张重置卡")
    assert page.locator("#wallet").evaluate('n => n.previousElementSibling.matches(".entry")')
    expect(tickets.locator(".owner")).to_have_text([a["email"]])
    expect(tickets.first.locator("time")).to_have_attribute("datetime", expiry)
    expect(tickets).to_have_count(1)
    baseline = total.inner_text()
    set_perspective(page, "已用")
    assert total.inner_text() == baseline
    expect(rows.locator(".account-wallet").first).to_contain_text("12.50 Credits")
    expect(page.locator(".entry[open] .owner")).to_have_text(a["email"])
    set_perspective(page, "剩余")
    assert total.inner_text() == baseline


def check_exchange(page, snapshot, fixtures, keys, expiry):
    summaries = page.locator(".entry summary")
    total = page.locator(".provider-head .wallet-line")
    balances = page.locator(".entry summary")
    tickets = page.locator("#wallet .card-expiry")
    baseline = total.inner_text()
    a, b = fixtures["codex"]["accounts"]
    # Equal totals must not hide an exchange of the complete wallets.
    for field in ("credits", "quantity", "expiries"):
        a[field], b[field] = b[field], a[field]
    save(snapshot, fixtures)
    refresh(page)
    assert total.inner_text() == baseline
    expect(balances.last).to_contain_text("12.50 Credits")
    expect(summaries.last).to_contain_text("重置卡 2 张")
    expect(summaries.first.locator(".account-wallet")).to_have_count(0)
    expect(tickets.locator(".owner")).to_have_text([b["email"]])
    expect(page.locator(".entry[open] .card-expiry")).to_have_count(0)
    page.locator("#privacy").click()
    expect(balances.locator(".owner")).to_have_text(["账号 1", "账号 2"])
    expect(tickets.locator(".owner")).to_have_text(["账号 2"])
    expect(page.locator(".entry[open] .owner")).to_have_text("账号 1")
    markup = page.content() + page.locator("body").aria_snapshot()
    saved = page.evaluate("JSON.stringify([localStorage,sessionStorage])")
    assert all(value not in markup + saved for value in ["@example.org", *keys])
    assert "12.5" not in saved and expiry not in saved
    # Rename A to match B and reorder while A is expanded and hidden.
    a["email"] = b["email"]
    fixtures["codex"]["accounts"].reverse()
    save(snapshot, fixtures)
    response = refresh(page)
    assert [a["accountKey"] for a in response["details"]["codex"]["accounts"]] == keys[::-1]
    opened = page.locator(".entry[open] .owner")
    assert opened.all_text_contents() == ["账号 2"], opened.all_text_contents()
    expect(balances.first).to_contain_text("12.50 Credits")
    expect(tickets.locator(".owner")).to_have_text(["账号 1"])
    expect(page.locator("#wallet")).to_be_visible()
    del a["email"]
    save(snapshot, fixtures)
    refresh(page)
    expect(opened).to_have_text("账号 2")
    markup = page.content() + page.locator("body").aria_snapshot()
    assert not any(item in markup for item in ["账号 0001", "@example.org", *keys])
    page.locator("#privacy").click()
    expect(opened).to_have_text("账号 0001")
    expect(tickets.locator(".owner")).to_have_text([b["email"]])


def check_expiry(page, store, data, out, capture):
    codex = data["details"]["codex"]
    b, a = codex["accounts"]
    summaries = page.locator(".entry summary")
    total = page.locator(".provider-head .wallet-line")
    tickets = page.locator("#wallet .card-expiry")
    now = datetime.fromisoformat(data["summary"]["generatedAt"].replace("Z", "+00:00"))

    def iso(hours):
        return (
            (now + timedelta(hours=hours)).astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
        )

    def advance(hours):
        page.evaluate("iso => { Date.now = () => Date.parse(iso); }", iso(hours))
        replay(page, store, data)

    def colors(hours):
        nodes = page.locator(f'.expiry time[datetime="{iso(hours)}"]')
        return nodes.evaluate_all("nodes => nodes.map(n => getComputedStyle(n).color)")

    b["wallet"]["expiries"] = [iso(4), None]
    # The old snapshot remains unchanged while the browser clock crosses both limits.
    a["wallet"].update(quantity=4, expiries=[None, iso(24), iso(-1), iso(0)])
    codex["wallet"].update(quantity=6, expiries=a["wallet"]["expiries"] + b["wallet"]["expiries"])
    # Measure only painted elements. On phones WebKit defers styles on the hidden overview.
    size = page.viewport_size
    page.set_viewport_size({"width": 1180, "height": 950})
    summaries.first.click()
    page.evaluate("window.savedClock = Date.now")
    try:
        advance(0)
        expect(total).to_contain_text("4 张重置卡")
        expect(summaries.last).to_contain_text("重置卡 2 张")
        expect(tickets).to_have_count(2)
        expect(tickets.locator(".owner")).to_have_text([b["email"], a["label"]])
        expect(tickets.nth(0).locator("time")).to_have_attribute("datetime", iso(4))
        expect(tickets.nth(1).locator("time")).to_have_attribute("datetime", iso(24))
        assert not colors(0) and not colors(-1)
        for theme in ["light", "dark"]:
            page.emulate_media(color_scheme=theme)
            page.wait_for_function(
                "dark => document.documentElement.classList.contains('dark') === dark",
                arg=theme == "dark",
            )
            assert len(colors(4)) == 5 and len(set(colors(4))) == 1, (theme, colors(4))
            assert set(colors(4)).isdisjoint(colors(24)), (theme, colors(4), colors(24))
            assert colors(4)[0] == ("rgb(181, 75, 0)" if theme == "light" else "rgb(255, 172, 88)")
        if out:
            engine = page.context.browser.browser_type.name
            capture(page, out / f"{engine}-wallet-dark.png")
        advance(4)
        expect(total).to_contain_text("3 张重置卡")
        expect(summaries.first).to_contain_text("重置卡 1 张")
        expect(summaries.first.locator(".expiry")).to_have_count(0)
        assert not colors(4) and set(colors(24)) == {"rgb(255, 172, 88)"}
        advance(24)
        expect(total).to_contain_text("2 张重置卡")
        expect(page.locator("#wallet")).to_have_count(0)
    finally:
        page.evaluate("Date.now = window.savedClock; delete window.savedClock")
        page.emulate_media(color_scheme="light")
        page.set_viewport_size(size)


def check_missing(page, snapshot, fixtures, out, capture):
    b, a = fixtures["codex"]["accounts"]
    summaries = page.locator(".entry summary")
    total = page.locator(".provider-head .wallet-line")
    # A zero and a missing reading both omit only the affected benefit.
    a.update(credits=0, quantity=None, expiries=[])
    b.update(credits=None, quantity=0, expiries=[])
    save(snapshot, fixtures)
    refresh(page)
    benefits = page.locator(".wallet-line, #wallet, .card-expiry")
    expect(benefits).to_have_count(0)
    expect(page.locator(".entry")).to_have_count(2)
    for value in ["未知", "已知", "小计", "0.00 Credits", "重置卡 0 张"]:
        assert value not in page.locator("#accounts").inner_text()
    b["credits"] = 12.5
    a.update(quantity=2, credits=None, expiries=[None])
    save(snapshot, fixtures)
    refresh(page)
    expect(total).to_contain_text("12.50")
    expect(total).to_contain_text("2 张")
    expect(summaries.first).to_contain_text("12.50 Credits")
    expect(summaries.first).not_to_contain_text("重置卡")
    expect(summaries.last).to_contain_text("重置卡 2 张")
    expect(summaries.last).not_to_contain_text("Credits")
    expect(page.locator("#wallet, .expiry")).to_have_count(0)
    assert "小计" not in total.text_content()
    if out:
        page.locator("#stage").evaluate("stage => stage.scrollTop = 0")
        engine = page.context.browser.browser_type.name
        capture(page, out / f"{engine}-wallet-partial.png")
    for account in (a, b):
        account.update(credits=None, quantity=None, expiries=[])
    save(snapshot, fixtures)
    refresh(page)
    expect(benefits).to_have_count(0)
    expect(page.locator(".entry")).to_have_count(2)


def check_legacy(page, store, data):
    codex = data["details"]["codex"]
    total = page.locator(".provider-head .wallet-line")
    tickets = page.locator("#wallet .card-expiry")
    expiry = codex["wallet"]["expiries"][0]
    now = data["summary"]["generatedAt"]
    # Old servers expose aggregate cards only, even when account labels are available.
    for account in codex["accounts"]:
        del account["wallet"], account["accountKey"]
    codex["wallet"] = {"credits": 12.5, "expiries": [None, expiry, now], "partial": False}
    replay(page, store, data)
    expect(total).to_contain_text("12.50 积分")
    expect(total).to_contain_text("2 张重置卡")
    expect(tickets).to_have_count(1)
    expect(tickets.first.locator("time")).to_have_attribute("datetime", expiry)
    expect(page.locator(".account-wallet, #wallet .owner, .entry .card-expiry")).to_have_count(0)

    # Fail closed even if a response with reduced scopes still includes stale wallet fields.
    codex["accounts"][1]["wallet"] = {"credits": 12.5, "quantity": 1, "expiries": [expiry]}
    data["scopes"].remove("wallet")
    replay(page, store, data)
    expect(page.locator(".entry")).to_have_count(2)
    expect(page.locator(".wallet-line, #wallet, .account-wallet, .card-expiry")).to_have_count(0)
    assert "Credits" not in page.locator("#board").text_content()
