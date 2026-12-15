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
        expect(tray.lines.first?.text == "76%" && tray.tooltip.contains("Fable"), "automatic server Fable")
        expect(tray.tooltip.contains("Codex") && tray.tooltip.contains("Gemini") && !tray.tooltip.contains("Local fixture"),
               "server labels do not come from local preferences")
        let panel = QuotaPanel { _ in }
        panel.display(current, remote, expanded: [.detail(claude.id, "fable/7d")], working: nil, message: nil, now: ref)
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        let labels = views(panel.view).compactMap { ($0 as? NSTextField)?.stringValue }
        expect(labels.contains("Codex") && labels.contains("Gemini") && labels.contains("76%"), "server overview")
        let actions = views(panel.view).compactMap { $0 as? TapButton }.filter { !($0 is RowButton) }
        expect(actions.contains { $0.title == "同步读数" } && !actions.contains { $0.toolTip?.hasPrefix("刷新 ") == true },
               "one read-only sync action without account or provider refreshes")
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
               && live.data.errors["local"]?.contains("重新连接") == true, "revocation clears data and suggests reconnecting")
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
        tap("连接 QuotaPace Server…")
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
        editor.render(1)
        tap("断开并返回本机")
        expect(returned, "user can revert to local sources")
        print("PASS \(count) QuotaPace Server checks")
    }
}
