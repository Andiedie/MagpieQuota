"""Synthetic Gemini CLI inventory on the authenticated loopback settings endpoint."""

from playwright.sync_api import expect

from service import load, save
from Web.tests.wallet import refresh


def account(name, state="disabled", *, enabled=False, plan="unknown", short=None, weekly=None):
    return {
        "id": f"agys:{name}" if name else "native",
        "name": f"agys / {name}" if name else "原生 agy",
        "enabled": enabled,
        "plan": plan,
        "caps": {"5h": short, "7d": weekly},
        "state": state,
    }


def check_gemini_accounts(page, store, out, capture):
    editor = page.locator("#editor")
    engine = page.context.browser.browser_type.name
    viewport = page.viewport_size
    manage = editor.get_by_role("button", name="账号管理")
    back = editor.get_by_role("button", name="返回来源")
    master = editor.get_by_role("switch", name="Gemini CLI")

    def reopen(accounts):
        store.fixture_gemini = accounts
        page.get_by_role("button", name="关闭设置").click()
        page.get_by_role("button", name="设置", exact=True).click()
        expect(master).to_be_checked()
        expect(manage).to_be_visible()
        expect(editor.get_by_role("button", name="上限", exact=True)).to_have_count(0)
        manage.click()
        expect(editor.locator("h2")).to_have_text("Gemini 账号")

    reopen([])
    expect(editor).to_contain_text("未发现 Gemini 账号")
    expect(editor).not_to_contain_text("null")
    back.click()
    expect(master).to_be_visible()
    native = account("", "ready", enabled=True, plan="ultra-5x", short=65.5)
    # A stale enabled bit must not confirm a changed identity by editing its caps.
    changed = account("Work", "changed", enabled=True, weekly=42.5)
    last = account("ProjectInfrastructureAndReleaseCoordination" * 2)
    states = {
        "disabled": "已关闭",
        "pending": "等待采集",
        "missing": "未找到配置",
        "empty": "配置为空",
        "unsafe": "配置不安全",
        "auth": "需要登录",
        "unavailable": "暂不可用",
        "duplicate": "账号重复",
        "future": "状态未知",
    }
    samples = [account(f"Lab-{i}", state) for i, state in enumerate(states)]
    accounts = [native, changed, *samples, *[account(f"Team-{i}") for i in range(15)], last]
    reopen(accounts)
    expect(editor.get_by_text("新账号默认关闭", exact=False)).to_be_in_viewport()
    expect(editor.get_by_role("switch")).to_have_count(len(accounts))
    for sample, label in zip(samples, states.values()):
        row = editor.locator(".source-row").filter(has_text=sample["name"])
        expect(row).to_contain_text(label)
    expect(editor.get_by_role("switch", name=native["name"])).to_be_checked()
    expect(editor.get_by_role("switch", name=changed["name"])).not_to_be_checked()
    first = editor.locator(".source-row").first
    for text in ("原生 agy", "就绪", "Ultra 5×", "5 小时上限 65.5%", "每周上限 100%"):
        expect(first).to_contain_text(text)
    expect(editor.locator(".source-row").nth(1)).to_contain_text("每周上限 42.5%")
    assert "@" not in editor.inner_html() and "agys:" not in editor.inner_html()
    if out:
        capture(page, out / f"{engine}-gemini-accounts.png")
    page.set_viewport_size({"width": 320, "height": 568})
    body = page.locator("#settings-body")
    assert body.evaluate("n => n.scrollWidth <= n.clientWidth + 1")
    switch = editor.get_by_role("switch", name=last["name"])
    switch.scroll_into_view_if_needed()
    expect(switch).to_be_in_viewport()
    expect(switch).not_to_be_checked()
    assert body.evaluate("n => n.scrollTop > n.clientHeight")
    expect(back).to_be_in_viewport()
    assert abs(back.bounding_box()["y"] - body.bounding_box()["y"]) <= 1
    if out:
        capture(page, out / f"{engine}-gemini-last.png")
    edit = editor.get_by_role("button", name=f"编辑 {last['name']}")
    edit.click()
    expect(editor.locator("h2")).to_have_text(last["name"])
    expect(editor.get_by_role("switch", name="启用账号")).not_to_be_checked()
    plan = editor.get_by_role("combobox", name="套餐")
    expect(plan).to_have_value("unknown")
    expect(plan.locator("option")).to_have_text(["套餐未知", "Pro", "Ultra", "Ultra 5×", "Ultra 20×"])
    plan.select_option("pro")
    short = editor.get_by_label("5 小时额度（%）")
    weekly = editor.get_by_label("每周额度（%）")
    for field in (short, weekly):
        expect(field).to_have_value("")
        expect(field).to_have_attribute("placeholder", "100")
    expect(editor).to_contain_text("留空按 100%")
    assert body.evaluate("n => n.scrollWidth <= n.clientWidth + 1")
    for field in (plan, short, weekly):
        assert field.evaluate("""control => {
            const box = control.getBoundingClientRect();
            const label = control.previousElementSibling.getBoundingClientRect();
            return label.right <= box.left && label.bottom <= box.bottom + 1 && box.height >= 44;
        }"""), "Narrow edits must keep labels and controls side by side with full tap targets"
    short.fill("0")
    editor.get_by_role("button", name="保存").click()
    expect(page.locator("#settings-message")).to_contain_text("0.01")
    expect(short).to_be_focused()
    editor.get_by_role("button", name="取消").click()
    expect(edit).to_be_in_viewport()
    expect(switch).not_to_be_checked()
    edit.click()
    expect(plan).to_have_value("unknown")
    expect(short).to_have_value("")
    editor.get_by_role("button", name="取消").click()
    page.set_viewport_size(viewport)
    editor.get_by_role("button", name="编辑 agys / Work").click()
    expect(editor).to_contain_text("账号已变化，请重新开启")
    expect(editor.get_by_role("switch", name="启用账号")).not_to_be_checked()
    expect(short).to_have_value("")
    expect(weekly).to_have_value("42.5")
    if out:
        capture(page, out / f"{engine}-gemini-edit.png")
    editor.get_by_role("button", name="取消").click()
    back.click()
    expect(master).to_be_checked()
    del store.fixture_gemini
    original = load(store.snapshot)
    config = store.config()
    try:
        # The real handler derives the account projection from collector routes.
        routes: dict[str, dict] = {f"agys:team-{i}": {"state": "disabled"} for i in range(18)}
        routes["agys:work"] = {"state": "changed", "changed": True, "binding": "replacement"}
        routes["native"] = {"state": "ready"}
        record = dict(original["gemini"], routes=routes, consentEpoch="replacement")
        save(store.snapshot, dict(original, gemini=record))
        check_account_writes(page, store)
    finally:
        save(store.settings, config)
        save(store.snapshot, original)
    page.get_by_role("button", name="关闭设置").click()
    refresh(page)
    page.get_by_role("button", name="设置", exact=True).click()
    expect(master).to_be_checked()


def check_account_writes(page, store):
    editor = page.locator("#editor")
    status = page.locator("#settings-message")
    manage = editor.get_by_role("button", name="账号管理")
    master = editor.get_by_role("switch", name="Gemini CLI")
    work = editor.get_by_role("switch", name="agys / work", exact=True)
    edit = editor.get_by_role("button", name="编辑 agys / work", exact=True)
    submit = editor.get_by_role("button", name="保存")
    short = editor.get_by_label("5 小时额度（%）")
    weekly = editor.get_by_label("每周额度（%）")
    plan = editor.get_by_role("combobox", name="套餐")

    revision = None

    def reopen():
        nonlocal revision
        page.get_by_role("button", name="关闭设置").click()
        with page.expect_response("**/web/settings") as reply:
            page.get_by_role("button", name="设置", exact=True).click()
        revision = reply.value.json()["revision"]
        manage.click()

    def post(control, **fields):
        nonlocal revision  # The public revision also guards against a changed identity.
        with (
            page.expect_response("**/web/settings") as reply,
            page.expect_response("**/web/data") as sync,
        ):
            control.click()
        response = reply.value
        assert response.ok and "no-store" in response.headers["cache-control"]
        assert response.request.post_data_json == {
            "deviceId": store.devices()[0]["id"],
            "revision": revision,
            **fields,
        }
        assert sync.value.ok and "@" not in response.text()
        expect(status).to_contain_text("已保存")
        assert response.json()["revision"] != revision
        revision = response.json()["revision"]
        return {row["id"]: row for row in response.json()["geminiAccounts"]}

    reopen()
    expect(work).not_to_be_checked()
    expect(editor).to_contain_text("账号已变化，请重新开启")
    change = {"action": "geminiAccount", "id": "agys:work", "enabled": True}
    first = post(work, **change, plan="unknown", caps={"5h": None, "7d": None})
    assert first["agys:work"]["enabled"]
    expect(work).to_be_checked()
    expect(work).to_be_in_viewport()
    expect(work).to_be_focused()
    expect(editor).not_to_contain_text("账号已变化")
    edit.click()
    expect(editor.get_by_role("switch", name="启用账号")).to_be_checked()
    plan.select_option("ultra-20x")
    weekly.fill("45.5")
    saved = post(submit, **change, plan="ultra-20x", caps={"5h": None, "7d": 45.5})
    assert first["native"] == saved["native"]
    expect(edit).to_be_in_viewport()
    expect(edit).to_be_focused()
    expect(editor).to_contain_text("Ultra 20×")
    reopen()
    edit.click()
    expect(plan).to_have_value("ultra-20x")
    expect(short).to_have_value("")
    expect(weekly).to_have_value("45.5")
    short.fill("0.01")
    weekly.fill("")
    editor.get_by_role("switch", name="启用账号").uncheck()
    post(submit, **dict(change, enabled=False), plan="ultra-20x", caps={"5h": 0.01, "7d": None})
    expect(work).not_to_be_checked()
    post(work, **change, plan="ultra-20x", caps={"5h": 0.01, "7d": None})
    expect(work).to_be_checked()
    editor.get_by_role("button", name="返回来源").click()
    post(master, action="gemini", enabled=False)
    expect(master).not_to_be_checked()
    manage.click()
    expect(editor).to_contain_text("总开关已关闭")
    expect(work).to_be_checked()
    editor.get_by_role("button", name="编辑 原生 agy").click()
    plan.select_option("pro")
    short.fill("60")
    weekly.fill("100")
    post(
        submit,
        action="geminiAccount",
        id="native",
        enabled=True,
        plan="pro",
        caps={"5h": 60, "7d": 100},
    )
    assert store.config()["geminiCaps"] == {"5h": 60, "7d": 100}
    edit.click()
    expect(short).to_have_value("0.01")
    expect(weekly).to_have_value("")
    snapshot = load(store.snapshot)
    snapshot["gemini"]["consentEpoch"] = "next-identity"
    save(store.snapshot, snapshot)
    with page.expect_response("**/web/settings") as reply:
        submit.click()
    assert reply.value.status == 409
    expect(status).to_contain_text("重新加载")
    expect(manage).to_be_visible()
    assert "agys" not in page.evaluate("JSON.stringify([localStorage,sessionStorage])")
