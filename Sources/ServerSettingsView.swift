import AppKit

// The window owns this view only for the lifetime of the current connection.
// A snapshot refresh must not replace a field being edited or cancel a pending save.
final class ServerSettingsView: NSView {
    typealias Request = (ServerLink, Data?) async throws -> SharedSettings
    override var isFlipped: Bool { true }
    private let link: ServerLink, request: Request
    private let scroll = OverlayScroll(), list = Surface()
    private let status = NSTextField(labelWithString: "")
    private weak var tabs: NSSegmentedControl?
    private var page = 0, state: SharedSettings?
    private var observations = [String: String]()
    private var observationFields = [String: NSTextField]()
    private var task: Task<Void, Never>?
    var saving: Bool { task != nil && state != nil }
    private weak var secret: NSSecureTextField?
    private let width: CGFloat = 546
    private let muted = NSColor.secondaryLabelColor

    init(_ link: ServerLink, tabs: NSSegmentedControl, request: @escaping Request) {
        self.link = link
        self.request = request
        self.tabs = tabs
        super.init(frame: NSRect(x: 18, y: 114, width: 546, height: 495))
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: 464)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        list.frame = scroll.bounds
        scroll.documentView = list
        addSubview(scroll)
        status.frame = NSRect(x: 0, y: 470, width: width, height: 22)
        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.lineBreakMode = .byTruncatingTail
        addSubview(status)
    }
    required init?(coder: NSCoder) { fatalError() }
    func cancel() {
        task?.cancel()
        task = nil
        secret?.stringValue = ""
        tabs?.isEnabled = true
        state = nil
        list.subviews = []
    }
    func show(_ index: Int, provider: String? = nil) {
        if let provider {
            selectedProvider = provider
            selectedID = nil
        }
        page = index
        if state == nil { load() } else { render() }
    }
    func updateMeasurements(_ snapshot: Snapshot) {
        for provider in providers {
            let group = snapshot.group("local|" + (provider == "gemini" ? "agy-cli" : provider))
            let cached = group.accounts.contains { $0.cached }
            let stamp = group.oldest.map { shortDate($0) + (cached ? " 缓存" : "") } ?? "—"
            observations[provider] = stamp
            observationFields[provider]?.stringValue = stamp
        }
    }
    private func clear() {
        secret?.stringValue = ""
        observationFields.removeAll()
        list.subviews = []
        list.frame.size.height = scroll.bounds.height
        scroll.contentView.scroll(to: .zero)
        notify("")
    }
    private func notify(_ message: String, error: Bool = false) {
        status.stringValue = message
        status.toolTip = message
        status.textColor = error ? .systemRed : muted
    }
    private func load() {
        guard task == nil else { return }
        clear()
        submit(nil, message: "")
    }
    private func failure(_ error: Error) {
        state = nil
        clear()
        list.text(error.localizedDescription, 0, 46, width, 14, .medium, muted, .center)
        list.button(200, 84, 146, "重新载入", "arrow.clockwise", blue: true) { [weak self] in self?.load() }
    }
    private func submit(_ data: Data?, message: String = "已保存到服务器", test: Bool = false) {
        guard task == nil else { return }
        func enabled(_ view: NSView) -> [NSControl] {
            if let c = view as? NSControl { return c.isEnabled ? [c] : [] }
            return view.subviews.flatMap(enabled)
        }
        let controls = enabled(list)
        for c in controls { c.isEnabled = false }
        tabs?.isEnabled = false
        notify(data == nil ? "正在读取服务器设置…" : test ? "正在检测…" : "正在保存…")
        let request = self.request, link = self.link
        task = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled {
                    for c in controls { c.isEnabled = true }
                    self?.tabs?.isEnabled = true
                    self?.task = nil
                }
            }
            do {
                let next = try await request(link, data)
                guard let self, !Task.isCancelled else { return }
                self.state = next
                if !test { self.render() }
                self.notify(message)
            } catch {
                guard let self, !Task.isCancelled else { return }
                switch error as? SettingsFailure {
                case .conflict:
                    self.state = nil
                    self.clear()
                    do {
                        let latest = try await request(link, nil)
                        guard !Task.isCancelled else { return }
                        self.state = latest
                        self.render()
                        self.notify("服务器设置已更新，已重新载入。请检查后再编辑。", error: true)
                    } catch { if !Task.isCancelled { self.failure(error) } }
                case .expired, .readOnly, .unsupported: self.failure(error)
                default:
                    if data == nil { self.failure(error) }
                    else { self.notify(error.localizedDescription, error: true) }
                }
            }
        }
    }
    private func render() {
        clear()
        guard let state else { return }
        switch page {
        case 0: sources(state)
        case 1: accounts(state)
        case 2: refreshPolicy(state)
        default: break
        }
    }
    private func card(_ y: CGFloat, _ height: CGFloat) -> Surface {
        let box = Surface(frame: NSRect(x: 0, y: y, width: width, height: height))
        box.corner = 12
        box.border = .separatorColor
        list.addSubview(box)
        list.frame.size.height = max(list.frame.height, y + height + 4)
        return box
    }
    private func field(_ parent: NSView, _ y: CGFloat, _ label: String, _ value: String,
                       hint: String = "", secure: Bool = false) -> NSTextField {
        parent.text(label, 14, y + 16, 165, 13, .medium)
        let field: NSTextField = secure ? NSSecureTextField() : NSTextField()
        field.frame = NSRect(x: 196, y: y + 9, width: 336, height: 30)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.alignment = .right
        field.font = .systemFont(ofSize: 14)
        field.stringValue = value
        field.placeholderString = hint
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(label)
        parent.addSubview(field)
        return field
    }
    private func heading(_ title: String) { list.text(title, 0, 11, 310, 17, .semibold) }
    private func saveBar(_ y: CGFloat, save: @escaping () -> Void) {
        list.text("所有连接的设备", 0, y + 7, 262, 12, .regular, muted)
        list.button(408, y, 62, "取消", h: 30) { [weak self] in self?.render() }.keyEquivalent = "\u{1b}"
        let button = CommitButton(frame: NSRect(x: 477, y: y, width: 69, height: 32), save: save)
        list.addSubview(button)
        list.frame.size.height = max(list.frame.height, y + 40)
    }
    private func sources(_ state: SharedSettings) {
        heading("Magpie 来源")
        list.button(337, 6, 92, "重新载入", "arrow.clockwise", blue: true) { [weak self] in self?.load() }
        list.button(435, 6, 111, "添加来源", "plus", blue: true) { [weak self] in
            self?.edit(.init(id: "", name: "", url: "", prefix: "", enabled: true,
                             providers: ["claude", "codex"], hasKey: false))
        }.isEnabled = state.sources.count < 8
        var y: CGFloat = 49
        for source in state.sources {
            let box = card(y, 106)
            box.text(source.name, 14, 13, 365, 15, .semibold)
            let address = source.id == "local" ? "服务器本机" : source.url
            box.text(address + (source.prefix.isEmpty ? "" : " / " + source.prefix), 14, 36, 374, 12, .regular, muted)
            box.button(437, 14, 48, "编辑", nil, "编辑 " + source.name, blue: true) { [weak self] in self?.edit(source) }
            box.addSubview(SwitchView(493, 17, source.name, source.enabled) { [weak self] enabled in
                var draft = source
                draft.enabled = enabled
                self?.saveSource(draft)
            })
            for (index, provider) in source.providers.prefix(2).enumerated() {
                chip(box, provider, CGFloat(index) * 110 + 14, 62)
            }
            box.button(418, 63, 116, "检测连接", "arrow.clockwise", "检测 " + source.name, blue: true, size: 12) {
                [weak self] in self?.saveSource(source, test: true)
            }
            y += 117
        }
        list.text("独立采集", 0, y + 4, 230, 12, .medium, muted)
        y += 30
        let cli = card(y, 76)
        cli.logo("gemini", 14, 26, 22)
        cli.text("Gemini CLI", 48, 17, 230, 15, .semibold)
        cli.text("服务器本机", 48, 40, 223, 12, .regular, muted)
        cli.addSubview(SwitchView(493, 25, "Gemini CLI", state.refresh.geminiEnabled) { [weak self] enabled in
            var refresh = state.refresh
            refresh.geminiEnabled = enabled
            self?.saveRefresh(refresh)
        })
        y += 92
        list.text("共享设置", 0, y, 230, 12, .medium, muted)
        let info = card(y + 25, 86)
        info.text("保存到", 14, 13, 94)
        info.text(link.address, 110, 14, 422, 12, .regular, muted, .right)
        info.line(43, 14)
        info.text("生效范围", 14, 57, 98)
        info.text("所有连接的设备", 114, 57, 418, 12, .regular, muted, .right)
    }
    private func chip(_ box: NSView, _ provider: String, _ x: CGFloat, _ y: CGFloat) {
        box.pillBack(x, y, 102, 31)
        box.logo(provider, x + 9, y + 7, 17)
        box.text(provider == "codex" ? "Codex" : brand(provider), x + 33, y + 8, 65, 12, .medium)
    }
    private func saveSource(_ draft: SharedSettings.Gateway, key: String = "", erase: Bool = false, test: Bool = false) {
        guard let state else { return }
        do {
            let change = try state.edit(draft, key: key, clearKey: erase, test: test)
            submit(change, message: test ? "连接正常 · " + draft.name : "已保存到服务器", test: test)
        } catch { notify(error.localizedDescription, error: true) }
    }
    private func edit(_ source: SharedSettings.Gateway) {
        clear()
        heading(source.id.isEmpty ? "添加来源" : "编辑来源")
        if !source.id.isEmpty && source.id != "local" {
            let remove = list.button(432, 7, 114, "移除来源") {}
            remove.contentTintColor = .systemRed
            remove.tapped = { [weak self, weak remove] in
                guard let self, let remove, let state = self.state else { return }
                if remove.title != "确认移除" {
                    remove.title = "确认移除"
                    self.notify("将从所有设备移除此来源。", error: true)
                    return
                }
                do {
                    let change = try JSONEncoder().encode(["revision": state.revision, "action": "remove", "id": source.id])
                    self.submit(change, message: "已移除来源")
                } catch { self.notify("无法移除来源。", error: true) }
            }
        }
        let fields = card(49, 200)
        let name = field(fields, 0, "显示名称", source.name)
        let url = field(fields, 50, "网关地址", source.url, hint: "https://")
        url.isEnabled = source.id != "local"
        let key = field(fields, 100, "网关密钥", "", hint: source.hasKey ? "已配置，留空保留" : "可选", secure: true)
        secret = key as? NSSecureTextField
        let prefix = field(fields, 150, "转发前缀", source.prefix, hint: "可选")
        for y: CGFloat in [50, 100, 150] { fields.line(y, 14) }
        let clear = NSButton(checkboxWithTitle: "清除原密钥", target: nil, action: nil)
        clear.frame = NSRect(x: 422, y: 259, width: 124, height: 25)
        clear.isHidden = !source.hasKey
        list.addSubview(clear)
        list.text("供应商", 0, 266, 203, 12, .medium, muted)
        let choices = ["claude", "codex"].enumerated().map { i, id -> NSButton in
            let x = CGFloat(i) * 135
            let choice = NSButton(checkboxWithTitle: id == "claude" ? "Claude" : "Codex", target: nil, action: nil)
            choice.state = source.providers.contains(id) ? .on : .off
            list.pillBack(x, 293, 125, 34)
            list.logo(id, x + 10, 301, 17)
            choice.frame = NSRect(x: x + 33, y: 299, width: 90, height: 22)
            list.addSubview(choice)
            return choice
        }
        let send: (Bool) -> Void = { [weak self] test in
            func text(_ value: NSTextField) -> String { value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
            var draft = source
            draft.name = text(name)
            draft.url = text(url)
            draft.prefix = text(prefix)
            draft.providers = zip(["claude", "codex"], choices).compactMap { $1.state == .on ? $0 : nil }
            self?.saveSource(draft, key: text(key), erase: clear.state == .on, test: test)
        }
        list.button(0, 343, 113, "检测连接", "arrow.clockwise", blue: true) { send(true) }
        saveBar(389) { send(false) }
        window?.makeFirstResponder(name)
    }
    private var selectedProvider: String?
    private var selectedID: String?
    private let providers = ["claude", "codex", "gemini"]
    private func accounts(_ state: SharedSettings) {
        heading("账号与额度")
        let provider = selectedProvider ?? providers.first { p in state.accounts.contains { $0.provider == p } } ?? "claude"
        for (index, name) in providers.enumerated() {
            let x = CGFloat(index) * 184
            if provider == name { list.pillBack(x, 46, 177, 34) }
            list.logo(name, x + 43, 54, 18)
            list.text(name == "codex" ? "Codex" : brand(name), x + 69, 55, 98, 13, .medium,
                      provider == name ? .controlAccentColor : .labelColor)
            list.rowAction(NSRect(x: x, y: 46, width: 177, height: 34), "管理 " + name) { [weak self] in
                self?.selectedProvider = name
                self?.selectedID = nil
                self?.render()
            }.setAccessibilityValue(provider == name ? "已选择" : "未选择")
        }
        let members = state.accounts.filter { $0.provider == provider }
        guard let member = members.first(where: { $0.id == selectedID }) ?? members.first else {
            list.text("暂无账号", 0, 133, width, 13, .regular, muted, .center)
            return
        }
        let info = card(94, 93)
        info.text("当前账号", 14, 16, 104, 13, .medium)
        let picker = Choice(NSRect(x: 132, y: 11, width: 400, height: 26), items: [], current: -1, help: "当前账号") {
            [weak self, weak info] _ in
            guard let picker = info?.subviews.compactMap({ $0 as? Choice }).first else { return }
            self?.selectedID = picker.selectedItem?.representedObject as? String
            self?.render()
        }
        // Aliases can collide across sources. Never use a display string as an account identity.
        for account in members {
            let source = state.sources.first { $0.id == account.sourceId }?.name ?? "Gemini CLI"
            let title = source + " · " + account.label + (account.enabled ? "" : "（暂停）")
            let option = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            option.representedObject = account.id
            picker.menu?.addItem(option)
            if account.id == member.id { picker.select(option) }
        }
        info.addSubview(picker)
        info.line(46, 14)
        let enabled = NSButton(checkboxWithTitle: "计入额度", target: nil, action: nil)
        enabled.frame = NSRect(x: 12, y: 58, width: 144, height: 23)
        enabled.state = member.enabled ? .on : .off
        info.addSubview(enabled)
        info.text(member.plan.isEmpty ? "套餐未知" : member.plan, 191, 61, 341, 13, .medium, muted, .right)
        list.text("周期", 14, 205, 116, 12, .medium, muted)
        list.text("计算上限 (%)", 141, 205, 176, 12, .medium, muted, .right)
        list.text("套餐倍率 (×)", 337, 205, 188, 12, .medium, muted, .right)
        let names = [("5h", "5 小时"), ("7d", "7 天"), ("fable/7d", "Fable 周")]
        let windows = names.filter { id, _ in id == "7d" || member.caps[id] != nil || member.weights[id] != nil }
        let height = CGFloat(windows.count) * 46
        let limits = card(228, height)
        var entries = [(String, NSTextField, NSTextField)]()
        for (i, window) in windows.enumerated() {
            let (id, name) = window
            let y = CGFloat(i) * 46
            if i > 0 { limits.line(y, 14) }
            limits.text(name, 14, y + 15, 117, 13, .medium)
            let cap = number(limits, name + "上限", member.caps[id], 157, y + 9, 164)
            let weight = number(limits, name + "倍率", member.weights[id], 369, y + 9, 162)
            entries.append((id, cap, weight))
        }
        list.button(410, 6, 136, "恢复自动值", "arrow.counterclockwise", blue: true) { [weak self] in
            do {
                let change = ["revision": state.revision, "action": "resetAccount", "id": member.id]
                self?.submit(try JSONEncoder().encode(change), message: "已恢复自动值")
            } catch { self?.notify("无法恢复自动值。", error: true) }
        }
        saveBar(249 + height) { [weak self] in
            var caps = member.caps, weights = member.weights
            func value(_ input: NSTextField, _ maximum: Double) throws -> Double? {
                let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { return nil }
                guard let n = Double(text), n.isFinite, n > 0, n <= maximum else {
                    throw ReadError(maximum == 100 ? "上限需大于 0 且不超过 100%。" : "倍率需大于 0 且不超过 1000。")
                }
                return n
            }
            do {
                for (id, cap, weight) in entries {
                    caps[id] = try value(cap, 100)
                    weights[id] = try value(weight, 1000)
                }
                let account: JSON = ["id": member.id, "enabled": enabled.state == .on, "caps": caps, "weights": weights]
                let change: JSON = ["revision": state.revision, "action": "account", "account": account]
                self?.selectedID = member.id
                self?.submit(try JSONSerialization.data(withJSONObject: change))
            } catch { self?.notify(error.localizedDescription, error: true) }
        }
    }
    private func number(_ parent: NSView, _ label: String, _ value: Double?, _ x: CGFloat, _ y: CGFloat,
                        _ w: CGFloat) -> NSTextField {
        let input = NSTextField(frame: NSRect(x: x, y: y, width: w, height: 28))
        input.bezelStyle = .roundedBezel
        input.alignment = .right
        input.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        input.setAccessibilityLabel(label)
        input.placeholderString = "自动"
        input.stringValue = value.map { NSDecimalNumber(value: $0).stringValue } ?? ""
        parent.addSubview(input)
        return input
    }
    private func refreshPolicy(_ state: SharedSettings) {
        heading("自动刷新")
        list.text("服务器 · 分钟", 312, 14, 232, 12, .medium, muted, .right)
        let box = card(50, 197)
        let policy = state.refresh
        let magpie = field(box, 0, "Magpie 缓存", String(policy.magpieMinutes))
        let gemini = field(box, 49, "Gemini CLI", String(policy.geminiMinutes))
        let stale = field(box, 147, "读数超过", String(policy.staleMinutes))
        stale.isEnabled = policy.refreshStale
        let active = Toggle(box, 12, 111, 345, "读数过旧时主动刷新", policy.refreshStale) { on in
            stale.isEnabled = on
        }
        for y: CGFloat in [49, 98, 147] { box.line(y, 14) }
        list.text("上次实测", 0, 265, 190, 12, .medium, muted)
        let readings = card(289, 114)
        for (index, provider) in providers.enumerated() {
            let y = CGFloat(index) * 38
            if index > 0 { readings.line(y, 14) }
            readings.logo(provider, 14, y + 10, 18)
            readings.text(provider == "codex" ? "Codex" : brand(provider), 42, y + 11, 129, 13, .medium)
            observationFields[provider] = readings.text(observations[provider] ?? "—", 177, y + 11,
                                                       355, 12, .regular, muted, .right, true)
        }
        saveBar(420) { [weak self] in
            let values = [magpie, gemini, stale].compactMap { Int($0.stringValue.trimmingCharacters(in: .whitespaces)) }
            guard values.count == 3 && values.allSatisfy(Preferences.staleRange.contains) else {
                self?.notify("请输入 1–1440 分钟的整数。", error: true)
                return
            }
            var draft = policy
            draft.magpieMinutes = values[0]
            draft.geminiMinutes = values[1]
            draft.staleMinutes = values[2]
            draft.refreshStale = active.state == .on
            self?.saveRefresh(draft)
        }
    }
    private func saveRefresh(_ refresh: SharedSettings.Refresh) {
        guard let state else { return }
        do {
            let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(refresh))
            let change: JSON = ["action": "refresh", "revision": state.revision, "refresh": value]
            submit(try JSONSerialization.data(withJSONObject: change))
        } catch { notify("请检查刷新设置。", error: true) }
    }
}

private final class CommitButton: NSButton {
    private let save: () -> Void
    init(frame: NSRect, save: @escaping () -> Void) {
        self.save = save
        super.init(frame: frame)
        title = "保存"
        bezelStyle = .rounded
        keyEquivalent = "\r"
        target = self
        action = #selector(commit)
    }
    @objc private func commit() { save() }
    required init?(coder: NSCoder) { fatalError() }
}

private final class SwitchView: NSSwitch {
    private let change: (Bool) -> Void
    init(_ x: CGFloat, _ y: CGFloat, _ label: String, _ on: Bool, change: @escaping (Bool) -> Void) {
        self.change = change
        super.init(frame: NSRect(x: x, y: y, width: 40, height: 25))
        setAccessibilityLabel(label)
        state = on ? .on : .off
        target = self
        action = #selector(toggle)
    }
    @objc private func toggle() {
        let enabled = state == .on
        // Reflect the server's acknowledged state, including on a failed write.
        state = enabled ? .off : .on
        change(enabled)
    }
    required init?(coder: NSCoder) { fatalError() }
}
