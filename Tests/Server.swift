import AppKit
import Foundation

@main struct ServerTests {
    static var count = 0
    static func expect(_ ok: Bool, _ name: String) {
        if !ok {
            print("FAIL", name)
            exit(1)
        }
        count += 1
    }
    static let address = "https://quota.example.invalid/service"
    static let sharedToken = "aB-9!+"
    static let secret = "fixture-only-token"
    static let pairReply = #"{"serviceId":"demo","scopes":["summary","detail","wallet"],"token":"fixture-only-token","deviceId":"demo-device"}"#
    static func response(_ request: URLRequest, _ status: Int = 200, _ body: String) -> (Data, URLResponse) {
        let reply = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), reply)
    }
    static let shared = #"""
        {"revision":"r-A","future":1,
         "sources":[{"id":"local","name":"本机 Magpie","url":"http://127.0.0.1:3425","enabled":true,"prefix":"","providers":["claude","codex"],"hasKey":false},
                    {"id":"gw-a","name":"主网关","url":"https://gateway.example.invalid","enabled":true,"prefix":"team","providers":["claude"],"hasKey":true}],
         "accounts":[{"id":"account-A","sourceId":"gw-a","provider":"claude","label":"账号 AAAA","plan":"max","enabled":true,
                      "caps":{"7d":80,"fable/7d":85},"weights":{"7d":5,"5h":2,"fable/7d":2.5}},
                     {"id":"account-B","sourceId":"local","provider":"codex","label":"账号 BBBB","plan":"plus","enabled":false,"caps":{},"weights":{}}],
         "refresh":{"magpieMinutes":10,"geminiMinutes":30,"refreshStale":false,"staleMinutes":17,"geminiEnabled":true}}
        """#
    @MainActor static func checkSettings(_ link: ServerLink) async throws {
        var requests = [URLRequest](), code = 200
        let api = ServerClient { request in
            requests.append(request)
            return response(request, code, code == 200 ? shared : "untrusted gateway message")
        }
        let keys = ServerKeys(load: { $0 == link.keyID ? secret : nil }, save: { _, _ in false })
        let state = try await api.settings(link, keys: keys)
        expect(requests.count == 1 && requests[0].httpMethod == "GET" && requests[0].httpBody == nil
            && requests[0].url?.absoluteString == address + "/v1/settings"
            && requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer " + secret,
            "older pairing can request shared settings with its own bearer")
        expect(state.revision == "r-A" && state.sources[1].hasKey && state.accounts[1].caps.isEmpty,
               "opaque revision, source key flag and missing windows")
        var source = state.sources[1]
        source.prefix = "new"
        _ = try await api.settings(link, keys: keys, change: state.edit(source, test: true))
        let outgoing = requests.last!
        let json = try JSONSerialization.jsonObject(with: outgoing.httpBody!) as! JSON
        let edited = dictionary(json["source"])
        expect(outgoing.httpMethod == "POST" && outgoing.url == requests[0].url
            && outgoing.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret
            && outgoing.value(forHTTPHeaderField: "Content-Type") == "application/json"
            && json["revision"] as? String == "r-A" && json["action"] as? String == "test"
            && edited["prefix"] as? String == "new" && edited["key"] == nil && edited["hasKey"] == nil,
            "test is separate from save and reuses the stored key only by omission")
        source.url = "https://new.example.invalid"
        do {
            _ = try await api.settings(link, keys: keys, change: state.edit(source))
            expect(false, "changing host requires an explicit credential decision")
        } catch { expect(requests.count == 2, "never send the old gateway key to a new host") }
        _ = try await api.settings(link, keys: keys, change: state.edit(source, clearKey: true))
        let cleared = try JSONSerialization.jsonObject(with: requests.last!.httpBody!) as! JSON
        expect(cleared["action"] as? String == "source" && dictionary(cleared["source"])["clearKey"] as? Bool == true,
               "explicit key deletion is distinct from preserving a key")
        for (status, reason) in [(400,"检查"), (401,"重新连接"), (403,"只读"), (404,"不支持"), (409,"更新"), (422,"网关")] {
            code = status
            do {
                _ = try await api.settings(link, keys: keys)
                expect(false, "reject failed settings request")
            } catch {
                expect(error.localizedDescription.contains(reason) && !error.localizedDescription.contains("untrusted"),
                       "safe actionable settings failure \(status)")
            }
        }
    }
    @MainActor static func manageSettings(_ prefs: Preferences, _ snapshot: Snapshot) async throws {
        var writes = [JSON](), reads = 0, code = 200
        var applied = prefs
        let editor = SettingsWindow(prefs: prefs, snapshot: snapshot, apply: { applied = $0 }, discover: {},
            manage: { link, data in
                expect(link == prefs.server, "settings use the active link")
                if let data { writes.append(try JSONSerialization.jsonObject(with: data) as! JSON) } else { reads += 1 }
                if let failure = SettingsFailure(rawValue: code) {
                    if code == 409 { code = 200 }
                    throw failure
                }
                let body = shared.replacingOccurrences(of: "r-A", with: "r-\(writes.count)")
                return try JSONDecoder().decode(SharedSettings.self, from: Data(body.utf8))
            })
        defer { editor.cancelPairing(); editor.close() }
        func children(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(children) }
        func controls<T>(_ type: T.Type) -> [T] { children(editor.window!.contentView!).compactMap { $0 as? T } }
        func labels() -> [String] { controls(NSTextField.self).map(\.stringValue) }
        func input(_ label: String) -> NSTextField {
            let field = controls(NSTextField.self).first { $0.isEditable && $0.accessibilityLabel() == label }
            expect(field != nil, "editable " + label)
            return field!
        }
        func tap(_ label: String) {
            let action = controls(NSButton.self).first { ($0.title == label || $0.toolTip == label) && $0.isEnabled }
            expect(action != nil, "available action " + label)
            action!.performClick(nil)
        }
        func show(_ page: String) {
            let tabs = controls(NSSegmentedControl.self).first { $0.segmentCount == 4 }!
            let labels = (0..<4).map { tabs.label(forSegment: $0) ?? "" }
            expect(labels == ["来源", "账号", "刷新", "本机"], "shared and device settings are distinct")
            tabs.selectedSegment = labels.firstIndex(of: page)!
            NSApp.sendAction(tabs.action!, to: tabs.target, from: tabs)
        }
        func waitFor(_ text: String) async throws {
            let end = Date() + 2
            while Date() < end && !labels().contains(where: { $0.contains(text) }) {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            expect(labels().contains { $0.contains(text) }, "settings show " + text)
        }
        // The first click from a popover arrives while the initial settings GET is pending.
        editor.showAccounts("codex")
        try await waitFor("账号与额度")
        expect(controls(Choice.self).first { $0.toolTip == "当前账号" }?.selectedItem?.representedObject as? String == "account-B",
               "detail opens the selected provider even while the initial request is in flight")
        show("来源")
        try await waitFor("主网关")
        expect(labels().contains("QuotaPace") && labels().contains("Gemini CLI") && reads == 1,
               "branded shared settings load once on open")
        tap("编辑 主网关")
        let name = input("显示名称"), key = input("网关密钥")
        expect(key is NSSecureTextField && key.stringValue.isEmpty, "gateway secrets are never prefilled")
        name.stringValue = "新网关"
        editor.update(prefs, snapshot, busy: true)
        expect(input("显示名称") === name && labels().contains("QuotaPace"), "background sync preserves the draft")
        tap("检测连接")
        try await waitFor("连接正常")
        expect(writes.last?["action"] as? String == "test" && input("显示名称").stringValue == "新网关",
               "connection check does not commit the draft")
        tap("保存")
        try await waitFor("已保存")
        expect(writes.last?["action"] as? String == "source" && dictionary(writes.last?["source"])["name"] as? String == "新网关"
               && applied == prefs, "server save never writes device preferences")
        tap("添加来源")
        input("显示名称").stringValue = "新来源"
        input("网关地址").stringValue = "https://two.example.invalid"
        let newKey = input("网关密钥")
        newKey.stringValue = "test-value"
        tap("保存")
        try await waitFor("已保存")
        let added = dictionary(writes.last?["source"])
        expect(added["id"] as? String == "" && added["key"] as? String == "test-value" && newKey.stringValue.isEmpty,
               "new source sends key once and clears the field")
        tap("编辑 本机 Magpie")
        expect(!input("网关地址").isEnabled && !controls(NSButton.self).contains { $0.title == "移除来源" },
               "local source has a fixed address and cannot be deleted")
        tap("取消")
        tap("编辑 主网关")
        let before = writes.count
        tap("移除来源")
        expect(before == writes.count, "removal needs confirmation")
        tap("确认移除")
        try await waitFor("已移除")
        expect(writes.last?["action"] as? String == "remove" && writes.last?["id"] as? String == "gw-a"
               && writes.last?["revision"] as? String == "r-3", "removal uses current revision and stable source identity")
        show("账号")
        tap("管理 claude")
        expect(input("Fable 周倍率").stringValue == "2.5" && input("5 小时上限").stringValue.isEmpty,
               "show actual values and leave omitted caps blank")
        input("7 天上限").stringValue = "0"
        let beforeInvalid = writes.count
        tap("保存")
        expect(writes.count == beforeInvalid && labels().contains { $0.contains("上限") && $0.contains("100") },
               "invalid cap never sent")
        input("7 天上限").stringValue = "72.25"
        input("Fable 周倍率").stringValue = "3.5"
        tap("计入额度")
        tap("保存")
        try await waitFor("已保存")
        let account = dictionary(writes.last?["account"])
        expect(writes.last?["action"] as? String == "account" && account["id"] as? String == "account-A"
               && account["enabled"] as? Bool == false
               && account["caps"] as? [String: Double] == ["7d":72.25,"fable/7d":85]
               && account["weights"] as? [String: Double] == ["5h":2,"7d":5,"fable/7d":3.5],
               "account edit preserves all untouched windows and omitted keys")
        tap("恢复自动值")
        try await waitFor("已恢复")
        expect(writes.last?["action"] as? String == "resetAccount" && writes.last?["id"] as? String == "account-A",
               "account defaults reset by opaque ID")
        show("刷新")
        expect(labels().contains("上次实测") && labels().contains(shortDate(snapshot.group("local|claude").oldest!)),
               "shared refresh page shows observed time independent of the synchronization time")
        input("Magpie 缓存").stringValue = "1441"
        tap("保存")
        expect(labels().contains { $0.contains("1440") }, "invalid intervals are not saved")
        input("Magpie 缓存").stringValue = "1440"
        input("Gemini CLI").stringValue = "1"
        tap("读数过旧时主动刷新")
        input("读数超过").stringValue = "42"
        editor.update(prefs, snapshot, busy: false)
        tap("保存")
        try await waitFor("已保存")
        let policy = dictionary(writes.last?["refresh"])
        expect(writes.last?["action"] as? String == "refresh" && policy["magpieMinutes"] as? Int == 1440
               && policy["geminiMinutes"] as? Int == 1 && policy["staleMinutes"] as? Int == 42
               && policy["refreshStale"] as? Bool == true && policy["geminiEnabled"] as? Bool == true
               && applied == prefs, "shared refresh policy includes Gemini and preserves local preferences")
        code = 409
        let count = writes.count
        tap("保存")

        try await waitFor("重新载入")
        expect(writes.count == count + 1 && reads == 2, "conflict reloads without replaying the write")
        show("来源")
        tap("编辑 主网关")
        let discarded = input("网关密钥")
        discarded.stringValue = "discard-me"
        show("本机")
        expect(discarded.stringValue.isEmpty, "switching to local preferences clears the gateway key draft")
        show("来源")
        try await waitFor("主网关")
        code = 403
        tap("重新载入")
        try await waitFor("只读")
        expect(!labels().contains("主网关") && !controls(NSButton.self).contains { $0.title == "添加来源" },
               "read-only access clears prior editable data")
        show("本机")
        expect(controls(Choice.self).contains { $0.toolTip == "外观" } &&
               controls(NSButton.self).contains { $0.title == "显示账号数" }, "server displays device-only preferences")
        expect(controls(NSButton.self).contains { $0.title == "开机启动" }, "server mode retains local startup controls")
    }
    @MainActor static func main() async throws {
        var calls = [URLRequest]()
        var status = 200
        var payload = pairReply
        let client = ServerClient { request in
            calls.append(request)
            return response(request, status, payload)
        }
        for bad in ["http://localhost", "https://me@x.test", "https://x.test?a", "https://x.test#frag", "https://"] {
            do {
                _ = try await client.pair(address: bad, token: sharedToken)
                expect(false, "reject invalid server")
            } catch { expect(calls.isEmpty, "validate HTTPS before sending shared token") }
        }
        for bad in ["", " \n\t", "a b", "a\nb", "a\tb", "a\u{7f}b", "a５b", String(repeating: "a", count: 257)] {
            do {
                _ = try await client.pair(address: address, token: bad)
                expect(false, "reject invalid token")
            } catch { expect(calls.isEmpty, "invalid token never submitted") }
        }
        guard let pairing = try? await client.pair(address: address + "/", token: " \t" + sharedToken + "\r\n") else {
            expect(false, "accept a mixed-case shared token with hyphens and punctuation")
            return
        }
        let post = calls[0]
        expect(post.url?.absoluteString == address + "/v1/pair" && post.httpMethod == "POST", "pair over HTTPS")
        let body = try JSONDecoder().decode([String: String].self, from: post.httpBody!)
        expect(body == ["token": sharedToken, "device": "macOS"], "preserve token except surrounding whitespace")
        expect(post.value(forHTTPHeaderField: "Content-Type") == "application/json", "JSON pairing request")
        expect(post.value(forHTTPHeaderField: "Authorization") == nil, "no bearer on token exchange")
        expect(pairing.link.serviceId == "demo" && pairing.token == secret, "decode service and credential")
        let saved = try JSONEncoder().encode(pairing.link)
        let json = String(decoding: saved, as: UTF8.self)
        expect(!json.contains(secret) && !json.contains(sharedToken), "no credentials in connection metadata")
        let link = try JSONDecoder().decode(ServerLink.self, from: saved)
        expect(link == pairing.link && link.address == address, "connection restored from non-secret metadata")
        payload = #"{"groups":{"local|claude":{"id":"local|claude","accounts":[]},"local|codex":{"id":"local|codex","accounts":[]},"local|agy-cli":{"id":"local|agy-cli","accounts":[]}},"checked":{"local":1234},"errors":{},"catalog":{}}"#
        let snap = try await client.read(link, token: secret)
        expect(snap.checked["local"] == Date(timeIntervalSinceReferenceDate: 1234), "Swift date epoch")
        let get = calls[1]
        expect(get.url?.absoluteString == address + "/v1/mac" && get.httpMethod == "GET" && get.httpBody == nil,
               "server read uses snapshot endpoint")
        expect(get.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret, "device authorization")
        payload = pairReply
        for value in ["!", String(repeating: "~", count: 256)] {
            _ = try await client.pair(address: address, token: " " + value + "\n")
            let sent = try JSONDecoder().decode([String: String].self, from: calls.last!.httpBody!)
            expect(sent["token"] == value, "accept visible ASCII and length boundaries after trimming")
        }
        for (http, reason) in [(401, "撤销"), (403, "权限"), (302, "重定向"), (200, "格式")] {
            status = http
            payload = secret
            do {
                _ = try await client.read(link, token: secret)
                expect(false, "server error")
            } catch {
                expect(error.localizedDescription.contains(reason) && !error.localizedDescription.contains(secret),
                       "actionable error without response body")
            }
        }
        try await checkSettings(link)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let local = Source(id: "local", name: "Local fixture", url: "https://local.invalid", enabled: false)
        var settings = Preferences(sources: [local], order: ["local|codex"], active: true)
        let legacy = try JSONEncoder().encode(settings)
        expect(try JSONDecoder().decode(Preferences.self, from: legacy).server == nil, "local by default")
        settings.server = link
        let current = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
        expect(current == settings && current.order == ["local|codex"], "keep local choices across restart")
        expect(current.visible == ["local|claude", "local|codex", "local|agy-cli"], "server row order ignores local sources")
        expect(!current.shouldRefresh(read: nil, at: Date()), "server never actively polls providers")
        let ref = Date()
        let normal = Window(id: "A", weight: 1, cap: 100, used: 60, reset: ref + week)
        let fable = Window(id: "A", weight: 1, cap: 100, used: 24, reset: ref + week)
        let account = Account(id: "A", plan: "max", read: ref, cached: false, failed: false,
                              windows: ["7d": normal, "fable/7d": fable], excluded: [], expiries: [])
        let claude = Group(id: "local|claude", accounts: [account])
        var remote = snap
        remote.groups[claude.id] = claude
        let tray = Tray(prefs: current, data: remote, now: ref)
        expect(tray.lines.first?.text == "40%" && !tray.tooltip.contains("Fable"), "server tray uses the common week")
        expect(tray.tooltip.contains("Codex") && tray.tooltip.contains("Gemini") && !tray.tooltip.contains("Local fixture"),
               "server labels do not come from local preferences")
        let panel = QuotaPanel { _ in }
        panel.display(current, remote, expanded: [.detail(claude.id, "fable/7d")], working: nil, message: nil, now: ref)
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        @MainActor func branded(_ root: NSView) -> Bool {
            guard let title = root.subviews.compactMap({ $0 as? NSTextField }).first(where: { $0.stringValue == "QuotaPace" }),
                let logo = root.subviews.compactMap({ $0 as? NSImageView }).first(where: {
                    $0.image != nil && $0.frame.minX < 26 && $0.frame.minY < 26 && $0.frame.width >= 22
                }) else { return false }
            return title.frame.minX >= logo.frame.maxX && title.frame.minX < 65 && title.frame.minY < 26
                && title.frame.width >= (title.cell?.cellSize.width ?? 0)
        }
        expect(branded(panel.view), "app icon and name at top left of account details")
        let labels = views(panel.view).compactMap { ($0 as? NSTextField)?.stringValue }
        expect(labels.contains("Codex") && labels.contains("Gemini") && labels.contains("76%"), "server overview")
        let meters = views(panel.view).compactMap { $0 as? Meter }
        expect(meters.first?.used == 60 && labels.contains("Fable") && labels.contains("实际可用 40%"),
               "common weekly allowance precedes Fable, whose usable amount respects both caps")
        expect(labels.contains { $0.contains("实测") } && labels.contains { $0.contains("重置 → 100%") },
               "actual observation and predicted value after reset")
        let actions = views(panel.view).compactMap { $0 as? TapButton }.filter { !($0 is RowButton) }
        expect(actions.contains { $0.title == "管理账号" }, "shared account controls reachable from expanded detail")
        expect(actions.contains { $0.title == "同步读数" } && !actions.contains { $0.toolTip?.hasPrefix("刷新 ") == true },
               "one read-only sync action without account or provider refreshes")
        try await manageSettings(current, remote)
        settings.server = nil
        expect(try JSONDecoder().decode(Preferences.self, from: legacy) == settings, "local preferences preserved")
        var store = [String: String]()
        var writable = true
        let keys = ServerKeys(load: { store[$0] }, save: { key, value in
            guard writable else { return false }
            store[key] = value.isEmpty ? nil : value
            return true
        })
        let cached = Snapshot(groups: ["local|codex": Group(id: "local|codex", accounts: [account])])
        let board = Dashboard(prefs: settings, snapshot: cached, persistent: false, serverClient: client, serverKeys: keys)
        defer { board.shutdown() }
        payload = pairReply.replacingOccurrences(of: secret, with: sharedToken)
        do {
            try await board.connect(address: address, token: " " + sharedToken + " ")
            expect(false, "do not save a shared token echoed as the device credential")
        } catch {
            expect(store.isEmpty && board.prefs.server == nil && !error.localizedDescription.contains(sharedToken),
                   "reject echoed credential without exposing it or changing local state")
        }
        payload = pairReply
        writable = false
        do {
            try await board.connect(address: address, token: sharedToken)
            expect(false, "deny failed secret storage")
        } catch {
            expect(board.prefs.server == nil && store.isEmpty, "key write failure preserves local mode")
            expect(error.localizedDescription.contains("钥匙串") && error.localizedDescription.contains("重试"),
                   "keychain failure allows retry with the same token")
        }
        writable = true
        let snapshotBody = String(decoding: try JSONEncoder().encode(remote), as: UTF8.self)
        var history = [URLRequest]()
        var delay = false
        let transport = ServerClient { request in
            history.append(request)
            if request.httpMethod == "POST" { return response(request, 200, pairReply) }
            if delay { try? await Task.sleep(nanoseconds: 60_000_000) }
            return response(request, status, snapshotBody)
        }
        let live = Dashboard(prefs: settings, snapshot: cached, persistent: false, serverClient: transport, serverKeys: keys)
        defer { live.shutdown() }
        @MainActor func idle(_ dashboard: Dashboard) async throws {
            let until = Date() + 3
            while dashboard.working != nil && Date() < until { try await Task.sleep(nanoseconds: 5_000_000) }
            expect(dashboard.working == nil, "refresh completed")
        }
        try await live.connect(address: address, token: sharedToken)
        expect(live.prefs.server != nil && Array(store.values) == [secret], "store only the device credential")
        expect(live.data.group("local|codex").accounts.isEmpty, "no local cache during server load")
        try await idle(live)
        expect(live.data.group(claude.id).hasFable, "paired dashboard fetched remote snapshot")
        let restored = Dashboard(prefs: live.prefs, snapshot: cached, persistent: false, serverClient: transport, serverKeys: keys)
        expect(restored.data.groups.isEmpty, "remote restart ignores local snapshot")
        restored.request(.discover)
        try await idle(restored)
        expect(restored.data.group(claude.id).hasFable && history.filter { $0.httpMethod == "POST" }.count == 1
               && history.last?.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret,
               "reuse saved device key on restart without another token exchange")
        restored.shutdown()
        for scope in [Scope.sync, .all, .account(claude.id, "A"), .provider(claude.id)] {
            let before = history.count
            live.request(scope)
            try await idle(live)
            expect(history.count == before + 1 && history.last?.url?.path == "/service/v1/mac"
                   && history.last?.httpMethod == "GET", "each refresh is exactly one server read")
        }
        status = 503
        live.request(.sync)
        try await idle(live)
        expect(live.data.group(claude.id).hasFable && live.data.errors["local"] != nil, "transient errors retain server data")
        status = 401
        live.request(.all)
        try await idle(live)
        expect(live.data.groups.isEmpty && live.data.errors["local"]?.contains("撤销") == true
               && live.data.errors["local"]?.contains("本机") == true && live.data.errors["local"]?.contains("重新连接") == true,
               "revocation clears data and points to the device tab for reconnection")
        status = 200
        delay = true
        live.request(.all)
        try await Task.sleep(nanoseconds: 10_000_000)
        try live.disconnect()
        try await idle(live)
        expect(store.isEmpty && live.prefs == settings, "revert removes key and restores local configuration")
        expect(live.data.group("local|codex").accounts.count == 1 && live.data.groups[claude.id] == nil,
               "late server responses cannot overwrite local data")
        var submitted = false, returned = false, reloads = 0
        let editor = SettingsWindow(prefs: settings, snapshot: cached, apply: { _ in }, discover: { reloads += 1 },
            connect: { host, value in
                _ = try await client.pair(address: host, token: value)
                submitted = host == address && value == sharedToken
            },
            disconnect: { returned = true })
        defer { editor.close() }
        @MainActor func buttons() -> [NSButton] {
            views(editor.window!.contentView!).compactMap { $0 as? NSButton }
        }
        @MainActor func textFields() -> [NSTextField] {
            views(editor.window!.contentView!).compactMap { $0 as? NSTextField }
        }
        @MainActor func tap(_ title: String) {
            guard let button = buttons().first(where: { $0.title == title && $0.isEnabled }) else {
                expect(false, "missing enabled button " + title)
                return
            }
            expect(button.frame.width >= (button.cell?.cellSize.width ?? 0) - 1, "button fits " + title)
            button.performClick(nil)
        }
        editor.render(1)
        expect(branded(editor.window!.contentView!), "local settings identity")
        tap("连接 QuotaPace Server…")
        expect(branded(editor.window!.contentView!), "pairing form identity")
        let fields = textFields().filter { $0.isEditable }
        expect(fields.count == 2 && fields[1] is NSSecureTextField, "HTTPS URL and secure token entry")
        expect(fields.allSatisfy { $0.stringValue.isEmpty }, "no preset production URL or token")
        expect(fields[1].accessibilityLabel() == "Token" && fields[1].placeholderString?.contains("区分大小写") == true,
               "accessible token field explains case sensitivity")
        let hints = textFields().filter { !$0.isEditable && $0.stringValue.contains("Token") }
        expect(hints.contains { $0.stringValue == "Token" } && hints.contains { $0.stringValue.contains("钥匙串") }
               && hints.allSatisfy { $0.frame.width >= ($0.cell?.cellSize.width ?? 0) }, "visible token and storage hints fit")
        fields[0].stringValue = address
        fields[1].stringValue = sharedToken
        editor.update(settings, cached, busy: true)
        status = 401
        payload = sharedToken
        tap("连接")
        let retryDeadline = Date() + 3
        while !fields[1].isEnabled && Date() < retryDeadline { try await Task.sleep(nanoseconds: 5_000_000) }
        expect(!submitted && fields[1].isEnabled && fields[1].stringValue.isEmpty,
               "a failed connection clears the token and permits retry")
        expect(textFields().contains { $0.stringValue.contains("Token 无效") }
               && textFields().allSatisfy { !$0.stringValue.contains(sharedToken) }, "invalid token error hides credentials")
        status = 200
        payload = pairReply
        fields[1].stringValue = sharedToken
        tap("连接")
        let submitDeadline = Date() + 3
        while !submitted && Date() < submitDeadline { try await Task.sleep(nanoseconds: 5_000_000) }
        expect(submitted && fields[1].stringValue.isEmpty, "settings accepts a retry and clears the token")
        editor.update(current, remote, busy: false)
        expect(!buttons().contains { $0.title == "添加来源…" }, "remote view hides local source editing")
        editor.render(3)
        expect(textFields().contains { $0.stringValue.contains("再次连接") && $0.stringValue.contains("Token") },
               "disconnect explains how to reconnect with a reusable token")
        tap("重新连接…")
        let reconnect = textFields().filter { $0.isEditable }
        expect(reconnect.map(\.stringValue) == [address, ""], "reconnect only pre-fills the server address")
        reconnect[1].stringValue = sharedToken
        tap("取消")
        expect(reconnect[1].stringValue.isEmpty, "cancel clears the secure field")
        tap("同步读数")
        expect(reloads == 1, "server sync action")
        editor.render(2)
        expect(!buttons().contains { $0.title == "读数过旧时主动刷新" }, "no upstream setting on server")
        editor.render(0)
        expect(!buttons().contains { $0.toolTip?.hasPrefix("上移 ") == true }, "server order fixed")
        editor.render(3)
        tap("断开并返回本机")
        expect(returned, "user can revert to local sources")
        print("PASS \(count) QuotaPace Server checks")
    }
}
