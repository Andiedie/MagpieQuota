import AppKit
import ServiceManagement

// The Login Items pane is the source of truth, including changes made outside this app.
struct LoginItem {
    let status: () -> SMAppService.Status
    let set: (Bool) throws -> Void
    let openSettings: () -> Void
    static let system = LoginItem(
        status: {
            guard Bundle.main.bundleURL.pathExtension == "app" else { return .notFound }
            return SMAppService.mainApp.status
        },
        set: { enabled in
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        }, openSettings: { SMAppService.openSystemSettingsLoginItems() })
}

final class OverlayScroll: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
}
private final class Toggle: NSButton {
    var change: ((Bool) -> Void)?
    init(
        _ parent: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ caption: String, _ on: Bool,
        change: @escaping (Bool) -> Void
    ) {
        super.init(frame: NSRect(x: x, y: y, width: w, height: 22))
        setButtonType(.switch)
        self.change = change
        title = caption
        state = on ? .on : .off
        target = self
        action = #selector(tapped)
        parent.addSubview(self)
    }
    @objc func tapped() { change?(state == .on) }
    required init?(coder: NSCoder) { fatalError() }
}
private final class Grip: NSView {
    var finish: ((Int) -> Void)?
    private var start: CGFloat = 0
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        for x in [6, 11] {
            for y in [8, 13, 18] { pill(NSRect(x: x, y: y, width: 2, height: 2), .secondaryLabelColor) }
        }
    }
    override func mouseDown(with e: NSEvent) {
        start = e.locationInWindow.y
        NSCursor.closedHand.push()
    }
    override func mouseDragged(with e: NSEvent) {
        let dy = start - e.locationInWindow.y
        if let row = superview { row.setFrameOrigin(NSPoint(x: 0, y: CGFloat(row.tag) * 50 + dy)) }
    }
    override func mouseUp(with e: NSEvent) {
        NSCursor.pop()
        finish?(Int(((start - e.locationInWindow.y) / 50).rounded()))
    }
}
private final class RankRow: NSView {
    override var isFlipped: Bool { true }
    var index = 0
    override var tag: Int { index }
}
final class SettingsWindow: NSWindowController {
    private var prefs: Preferences, snapshot: Snapshot
    private let apply: (Preferences) -> Void, discover: () -> Void
    private let tabs = NSSegmentedControl(
        labels: ["菜单栏", "来源", "刷新"], trackingMode: .selectOne, target: nil, action: nil)
    private var scroll = OverlayScroll(), offsets = [Int: CGFloat](), page = 0
    private var searching = false
    private let login: LoginItem
    private let connect: @MainActor (String, String) async throws -> Void
    private let disconnect: @MainActor () throws -> Void
    private var pairingTask: Task<Void, Never>?
    private weak var sharedTokenField: NSSecureTextField?
    private weak var submitPairing: TapButton?
    private weak var loginToggle: Toggle?
    private weak var loginApproval: TapButton?
    private let width: CGFloat = 506, height: CGFloat = 468
    init(
        prefs: Preferences, snapshot: Snapshot, apply: @escaping (Preferences) -> Void,
        discover: @escaping () -> Void, login: LoginItem = .system,
        connect: @escaping @MainActor (String, String) async throws -> Void = { _, _ in throw CancellationError() },
        disconnect: @escaping @MainActor () throws -> Void = { throw CancellationError() }
    ) {
        self.prefs = prefs
        self.snapshot = snapshot
        self.apply = apply
        self.discover = discover
        self.login = login
        self.connect = connect
        self.disconnect = disconnect
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 506, height: 468),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.isReleasedWhenClosed = false
        w.title = "QuotaPace 设置"
        w.center()
        tabs.segmentStyle = .rounded
        tabs.target = self
        tabs.action = #selector(switchTab)
        for i in 0...2 { tabs.setWidth(92, forSegment: i) }
        render(0)
        NotificationCenter.default.addObserver(
            self, selector: #selector(readLoginStatus),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }
    @objc private func readLoginStatus() {
        guard let loginToggle else { return }
        let status = login.status()
        loginToggle.state = status == .enabled ? .on : .off
        loginApproval?.isHidden = status != .requiresApproval
    }
    private func changeLogin(_ enabled: Bool) {
        defer { readLoginStatus() }
        do {
            if enabled && login.status() == .requiresApproval {
                login.openSettings()
                return
            }
            try login.set(enabled)
            if login.status() == .requiresApproval { login.openSettings() }
        } catch {
            if login.status() == .requiresApproval {
                login.openSettings()
                return
            }
            guard let window, window.isVisible else { return }
            let alert = NSAlert()
            alert.messageText = "无法更改开机启动"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好的")
            alert.addButton(withTitle: "打开登录项")
            alert.beginSheetModal(for: window) { [weak self] result in
                if result == .alertSecondButtonReturn { self?.login.openSettings() }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func switchTab() { render(tabs.selectedSegment) }
    func update(_ prefs: Preferences, _ snap: Snapshot, busy: Bool) {
        self.prefs = prefs
        snapshot = snap
        searching = busy
        if sharedTokenField == nil && window?.attachedSheet == nil { render(page) }
    }
    private func change(_ adjust: (inout Preferences) -> Void) {
        adjust(&prefs)
        apply(prefs)
        render(page)
    }
    private func customThreshold() {
        guard let window else { return }
        // Restore the existing selection behind the sheet, including when the user cancels.
        render(page)
        let alert = NSAlert()
        alert.messageText = "读数过旧阈值（分钟）"
        let range = Preferences.staleRange
        let input = NSTextField(string: String(prefs.staleMinutes))
        input.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        input.placeholderString = "\(range.lowerBound)–\(range.upperBound)"
        input.setAccessibilityLabel(alert.messageText)
        alert.accessoryView = input
        let confirm = alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let observer = NotificationCenter.default.addObserver(
            forName: NSControl.textDidChangeNotification, object: input, queue: .main
        ) { _ in
            MainActor.assumeIsolated { confirm.isEnabled = Int(input.stringValue).map(range.contains) ?? false }
        }
        alert.window.initialFirstResponder = input
        alert.beginSheetModal(for: window) { [weak self] response in
            NotificationCenter.default.removeObserver(observer)
            if response == .alertFirstButtonReturn, let n = Int(input.stringValue), range.contains(n) {
                self?.change { $0.staleMinutes = n }
            }
        }
    }
    func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
        sharedTokenField?.stringValue = ""
        sharedTokenField = nil
    }
    private func pairingForm() {
        let root = Surface(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.bg = .windowBackgroundColor
        window?.contentView = root
        root.text("连接 QuotaPace Server", 26, 26, 450, 19, .semibold)
        root.text("连接后只读取服务器快照。本机来源会暂停，随时可以切回。", 26, 64, 454, 13)
        root.text("服务器 HTTPS 地址", 26, 112, 450, 13, .medium)
        let address = NSTextField(string: prefs.server?.address ?? "")
        address.placeholderString = "https://"
        address.setAccessibilityLabel("服务器 HTTPS 地址")
        address.frame = NSRect(x: 26, y: 138, width: 454, height: 26)
        address.cell?.isScrollable = true
        root.addSubview(address)
        root.text("Token", 26, 190, 450, 13, .medium)
        let tokenField = NSSecureTextField(frame: NSRect(x: 26, y: 216, width: 454, height: 26))
        tokenField.setAccessibilityLabel("Token")
        tokenField.placeholderString = "输入服务器 Token，区分大小写，请保留连字符"
        tokenField.cell?.isScrollable = true
        root.addSubview(tokenField)
        sharedTokenField = tokenField
        root.text("只向上方地址发送 Token。本机不保存 Token，钥匙串仅保存设备凭据。", 26, 260, 454, 12, .regular, .secondaryLabelColor)
        let status = root.text("", 26, 309, 454, 13, .regular, .systemRed)
        status.maximumNumberOfLines = 3
        status.lineBreakMode = .byWordWrapping
        status.frame.size.height = 66
        root.button(230, 413, 99, "取消") { [weak self] in
            self?.cancelPairing()
            self?.render(1)
        }.keyEquivalent = "\u{1b}"
        let submit = root.button(345, 411, 142, "连接", blue: true, h: 32) { [weak self] in
            guard let self, self.pairingTask == nil, let submit = self.submitPairing else { return }
            let host = address.stringValue, value = tokenField.stringValue
            tokenField.stringValue = ""
            submit.isEnabled = false
            address.isEnabled = false
            tokenField.isEnabled = false
            status.textColor = .secondaryLabelColor
            status.stringValue = "正在连接…"
            let connect = self.connect
            self.pairingTask = Task { @MainActor [weak self] in
                do {
                    try await connect(host, value)
                    guard !Task.isCancelled, let self else { return }
                    self.pairingTask = nil
                    self.sharedTokenField = nil
                    self.render(1)
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.pairingTask = nil
                    submit.isEnabled = true
                    address.isEnabled = true
                    tokenField.isEnabled = true
                    status.textColor = .systemRed
                    status.stringValue = error.localizedDescription
                    self.window?.makeFirstResponder(tokenField)
                }
            }
        }
        submit.keyEquivalent = "\r"
        submitPairing = submit
        window?.makeFirstResponder(address.stringValue.isEmpty ? address : tokenField)
    }
    private func serverDetails(_ root: Surface, _ list: Surface, _ link: ServerLink) {
        root.text("QuotaPace Server · 只读", 22, 64, 290, 15, .semibold)
        root.button(366, 57, 118, searching ? "同步中…" : "同步读数", "arrow.clockwise", blue: true) {
            [weak self] in self?.discover()
        }.isEnabled = !searching
        list.text(link.address, 18, 18, 432, 13, .medium)
        let error = snapshot.errors["local"]
        let status = snapshot.checked["local"].map { "上次同步 " + age($0) } ?? "等待读数"
        list.text(error ?? status, 18, 46, 432, 12, .regular, error == nil ? .secondaryLabelColor : .systemOrange)
        list.line(82, 16)
        list.text("Claude、Codex、Gemini", 18, 101, 430, 13, .medium)
        list.text("只读取服务器快照，不会向供应商发起刷新。本机来源已暂停。", 18, 130, 435, 12, .regular, .secondaryLabelColor)
        list.text("断开会移除本机的设备凭据。再次连接可使用同一 Token。", 18, 160, 430, 12, .regular, .secondaryLabelColor)
        list.button(14, 202, 128, "重新连接…", blue: true) { [weak self] in self?.pairingForm() }
        list.button(290, 202, 164, "断开并返回本机") { [weak self] in
            guard let self else { return }
            do { try self.disconnect() }
            catch {
                guard let window = self.window else { return }
                let alert = NSAlert()
                alert.messageText = error.localizedDescription
                alert.beginSheetModal(for: window)
            }
        }
    }
    func render(_ index: Int) {
        if scroll.documentView != nil { offsets[page] = scroll.contentView.bounds.minY }
        page = index
        tabs.selectedSegment = index
        let root = Surface(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.bg = .windowBackgroundColor
        window?.contentView = root
        tabs.frame = NSRect(x: 104, y: 16, width: 298, height: 29)
        root.addSubview(tabs)
        let list = Surface(frame: NSRect(x: 0, y: 0, width: width - 36, height: 348))
        list.bg = .controlBackgroundColor
        list.corner = 12
        var y: CGFloat = 0
        switch index {
        case 1:
            if let link = prefs.server {
                serverDetails(root, list, link)
                y = 251
                break
            }
            root.button(15, 422, 254, "连接 QuotaPace Server…", "link", blue: true) { [weak self] in
                self?.pairingForm()
            }
            root.text("Magpie 来源", 22, 64, 230, 15, .semibold)
            let reload = root.button(266, 57, 104, searching ? "检测中…" : "重新检测", "arrow.clockwise", blue: true) {
                [weak self] in self?.discover()
            }
            reload.isEnabled = !searching
            root.button(376, 57, 110, "添加来源…", "plus", blue: true) { [weak self] in self?.edit(nil) }
            for s in prefs.sources {
                if y > 0 { list.line(y, 12) }
                y += 12
                _ = Toggle(list, 14, y, 236, s.name, s.enabled) { [weak self] value in
                    self?.change { p in
                        if let i = p.sources.firstIndex(where: { $0.id == s.id }) { p.sources[i].enabled = value }
                    }
                }
                list.button(337, y - 2, 54, "编辑…", nil, "编辑 " + s.name, blue: true) { [weak self] in self?.edit(s)
                }
                list.button(396, y - 2, 60, "移除…", nil, "移除 " + s.name) { [weak self] in self?.remove(s) }
                y += 26
                let status =
                    s.enabled
                    ? snapshot.errors[s.id] ?? snapshot.checked[s.id].map { "上次同步 " + age($0) } ?? "等待检测" : "已暂停"
                let origin = s.prefix.isEmpty ? (s.isLocal ? "本机 Magpie" : s.url) : "转发前缀 " + s.prefix
                list.text(
                    origin + "  ·  " + status, 18, y, 434, 11.5, .regular,
                    s.enabled && snapshot.errors[s.id] != nil ? .systemOrange : .secondaryLabelColor)
                y += 24
                let picked = prefs.order.filter { $0.hasPrefix(s.id + "|") }.map { snapshot.group($0).provider }
                let ids = Set((snapshot.catalog[s.id] ?? []) + picked).sorted()
                if ids.isEmpty {
                    list.text("未发现供应商，可重新检测连接和转发前缀。", 18, y, 428, 12, .regular, .secondaryLabelColor)
                    y += 24
                }
                for (i, id) in ids.enumerated() {
                    let x: CGFloat = i % 2 == 0 ? 18 : 242
                    let k = s.id + "|" + id
                    list.logo(id, x, y + 3, 16)
                    let caption =
                        ids.filter { brand($0) == brand(id) }.count > 1 ? brand(id) + " · " + id : brand(id)
                    let toggle = Toggle(list, x + 21, y, 193, caption, prefs.order.contains(k)) {
                        [weak self] value in self?.change { $0.select(k, value) }
                    }
                    toggle.toolTip = s.name + " · " + id
                    toggle.isEnabled = s.enabled
                    if i % 2 == 1 || i == ids.count - 1 { y += 30 }
                }
                y += 6
            }
            if prefs.sources.isEmpty {
                list.text("添加本机或远端 Magpie 来源", 16, 34, 438, 13, .regular, .secondaryLabelColor, .center)
                y = 92
            }
        case 2:
            root.text("自动刷新", 22, 64, 250, 15, .semibold)
            list.text("同步间隔", 18, 18, 218, 13, .medium)
            list.addSubview(
                Choice(
                    NSRect(x: 313, y: 14, width: 140, height: 25), items: intervals.map(intervalName),
                    current: intervals.firstIndex(of: prefs.minutes) ?? 0, help: "自动刷新间隔"
                ) { [weak self] i in self?.change { $0.minutes = intervals[i] } })
            list.line(50, 16)
            if prefs.server != nil {
                list.text("仅同步服务器快照，不会主动刷新供应商。", 18, 66, 435, 12, .regular, .secondaryLabelColor)
            } else {
                let active = Toggle(list, 15, 64, 282, "读数过旧时主动刷新", prefs.active) { [weak self] v in
                    self?.change { $0.active = v }
                }
                active.isEnabled = prefs.minutes > 0
                active.toolTip = "同步时只向供应商查询超过阈值的账号"
                let values = Set([1, 2, 5, 10, 15, 20, 30, 45, 60, 90, 120, prefs.staleMinutes]).sorted()
                let current = values.firstIndex(of: prefs.staleMinutes) ?? 0
                let threshold = Choice(
                    NSRect(x: 313, y: 62, width: 140, height: 25),
                    items: values.map { "超过 \($0) 分钟" } + ["自定义…"], current: current, help: "读数过旧阈值"
                ) { [weak self] i in
                    if values.indices.contains(i) {
                        self?.change { $0.staleMinutes = values[i] }
                    } else if i == values.count {
                        self?.customThreshold()
                    }
                }
                threshold.isEnabled = active.isEnabled && prefs.active
                list.addSubview(threshold)
            }
            y = 103
            list.text("已选供应商", 18, y, 216, 13, .semibold)
            list.text("读数时间", 295, y, 154, 12, .regular, .secondaryLabelColor, .right)
            y += 28
            for k in prefs.selected {
                let g = snapshot.group(k)
                list.line(y, 16)
                y += 10
                list.logo(g.provider, 18, y, 16)
                list.text(prefs.providerName(g.provider) + " · " + prefs.sourceName(k), 43, y, 248)
                list.text(age(g.oldest), 295, y, 154, 12, .regular, .secondaryLabelColor, .right)
                y += 27
            }
            y += 6
        default:
            root.text("额度视角", 22, 62, 72, 13, .medium)
            root.addSubview(
                Choice(
                    NSRect(x: 94, y: 57, width: 95, height: 26), items: Perspective.allCases.map(\.label),
                    current: prefs.perspective == .used ? 1 : 0, help: "额度视角"
                ) { [weak self] i in
                    self?.change { $0.perspective = Perspective.allCases[i] }
                })
            _ = Toggle(root, 20, 94, 157, "显示额度百分比", prefs.numbers) { [weak self] v in
                self?.change { $0.numbers = v }
            }
            if prefs.server == nil {
                _ = Toggle(root, 191, 94, 154, "显示账号邮箱", prefs.showEmail) { [weak self] v in
                    self?.change { $0.showEmail = v }
                }
            } else {
                root.text("服务器 · 只读", 202, 96, 137, 12, .medium, .secondaryLabelColor)
            }
            let im = NSImageView(frame: NSRect(x: 315, y: 60, width: 170, height: 30))
            im.image = Tray(prefs: prefs, data: snapshot, now: Date()).image()
            im.contentTintColor = .labelColor
            root.addSubview(im)
            let launch = Toggle(root, 362, 94, 120, "开机启动", false) { [weak self] enabled in
                self?.changeLogin(enabled)
            }
            launch.toolTip = "登录 Mac 时自动打开 QuotaPace"
            loginToggle = launch
            loginApproval = root.button(344, 120, 138, "在登录项中允许", blue: true) { [weak self] in
                self?.login.openSettings()
            }
            readLoginStatus()
            root.text("显示顺序", 22, 127, 250, 13, .medium)
            if prefs.server != nil {
                for (i, k) in prefs.visible.enumerated() {
                    let group = snapshot.group(k)
                    if i > 0 { list.line(y, 12) }
                    list.logo(group.provider, 18, y + 15, 20)
                    let name = prefs.providerName(group.provider) + (prefs.usesFable(group) ? " · Fable" : "")
                    list.text(name, 54, y + 16, 249, 13, .medium)
                    list.text("菜单栏 \(i + 1)", 307, y + 16, 140, 12, .regular, .secondaryLabelColor, .right)
                    y += 50
                }
                break
            }
            for (i, k) in prefs.order.enumerated() {
                let g = snapshot.group(k)
                let name = brand(g.provider)
                let alias = prefs.source(k)?.name ?? ""
                let label = name + " · " + alias
                let row = RankRow(frame: NSRect(x: 0, y: y, width: 470, height: 50))
                row.index = i
                list.addSubview(row)
                if i > 0 { row.line(0, 12) }
                let handle = Grip(frame: NSRect(x: 5, y: 12, width: 21, height: 27))
                handle.toolTip = "拖动调整顺序"
                row.addSubview(handle)
                handle.finish = { [weak self] delta in
                    self?.change { p in
                        guard let old = p.order.firstIndex(of: k) else { return }
                        p.order.remove(at: old)
                        p.order.insert(k, at: min(p.order.count, max(0, old + delta)))
                    }
                }
                row.logo(g.provider, 33, 15, 20)
                row.text(name, 64, 6, 157, 13, .medium)
                row.text(alias, 64, 25, 158, 11.5, .regular, .secondaryLabelColor)
                if g.provider == "claude" {
                    row.addSubview(
                        Choice(
                            NSRect(x: 220, y: 13, width: 88, height: 25), items: ["通用", "Fable"],
                            current: prefs.fable.contains(k) ? 1 : 0, help: "Claude 菜单栏主池"
                        ) { [weak self] i in
                            self?.change { if i == 1 { $0.fable.insert(k) } else { $0.fable.remove(k) } }
                        })
                }
                let place =
                    prefs.visible.firstIndex(of: k).map { "菜单栏 \($0+1)" }
                    ?? (prefs.source(k)?.enabled == true ? "仅弹窗" : "已暂停")
                row.text(place, 307, 17, 82, 11.5, .regular, .secondaryLabelColor, .right)
                for d in [-1, 1] {
                    let b = row.button(
                        d < 0 ? 397 : 428, 12, 28, "", d < 0 ? "chevron.up" : "chevron.down",
                        (d < 0 ? "上移 " : "下移 ") + label
                    ) { [weak self] in self?.change { $0.move(k, d) } }
                    b.isEnabled = prefs.order.indices.contains(i + d)
                }
                y += 50
            }
            if prefs.order.isEmpty {
                list.text("在「来源」中选择供应商", 18, 28, 430, 13, .regular, .secondaryLabelColor, .center)
                y = 80
            }
        }
        list.frame.size.height = y
        scroll = OverlayScroll(
            frame: NSRect(x: 18, y: index == 0 ? 155 : 98, width: 470, height: min(y, index == 0 ? 252 : 309)))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        root.addSubview(scroll)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, y - scroll.bounds.height), offsets[index] ?? 0)))
        scroll.reflectScrolledClipView(scroll.contentView)
        if index == 0 {
            root.button(12, 424, 167, prefs.server == nil ? "选择来源和供应商…" : "服务器设置…", "plus", blue: true) { [weak self] in self?.render(1) }
        }
        let done = NSButton(title: "完成", target: self, action: #selector(doneEditing))
        done.frame = NSRect(x: 398, y: 420, width: 93, height: 33)
        done.keyEquivalent = "\r"
        root.addSubview(done)
    }
    @objc private func doneEditing() { window?.close() }
    private func remove(_ s: Source) {
        let alert = NSAlert()
        alert.messageText = "移除「\(s.name)」？"
        alert.informativeText = "将清除本应用保存的来源、密钥和额度缓存。Magpie 上的账号与设置会保留。"
        alert.addButton(withTitle: "移除").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if s.hasKey && !Keys.set(s.id, "") {
            let error = NSAlert()
            error.messageText = "未能移除钥匙串条目，来源已保留。"
            error.runModal()
            return
        }
        snapshot.purge(s.id)
        change { $0.remove(s.id) }
    }
    private func edit(_ original: Source?) {
        var s = original ?? Source(name: "", url: "")
        let form = Surface(frame: NSRect(x: 0, y: 0, width: 398, height: 299))
        let dialog = NSAlert()
        dialog.messageText = original == nil ? "添加 Magpie 来源" : "编辑 Magpie 来源"
        dialog.informativeText = "远端使用 HTTPS。密钥仅存于 macOS 钥匙串。"
        func field(_ label: String, _ value: String, _ placeholder: String, _ y: CGFloat, secure: Bool = false)
            -> NSTextField
        {
            form.text(label, 0, y + 4, 90, 12, .medium)
            let input: NSTextField = secure ? NSSecureTextField() : NSTextField()
            input.frame = NSRect(x: 92, y: y, width: 303, height: 24)
            input.stringValue = value
            input.placeholderString = placeholder
            input.setAccessibilityLabel(label)
            input.cell?.isScrollable = true
            form.addSubview(input)
            return input
        }
        let name = field("显示名称", s.name, "例如 工作室", 0)
        let url = field("网关地址", s.url, Source.local, 35)
        let key = field("网关密钥", "", s.hasKey ? "留空保留原密钥" : "需要鉴权时填写", 70, secure: true)
        let prefix = field("转发前缀", s.prefix, "直连时留空", 105)
        let owner = field("SSH 别名", s.owner, "远端读取账号开关和上限时填写", 140)
        let raw = NSButton(checkboxWithTitle: "没有 SSH 时，按返回账号的原始额度计算", target: nil, action: nil)
        raw.state = s.fullCaps ? .on : .off
        raw.frame = NSRect(x: 0, y: 178, width: 395, height: 24)
        form.addSubview(raw)
        let clear = NSButton(checkboxWithTitle: "清除已保存的网关密钥", target: nil, action: nil)
        clear.frame = NSRect(x: 0, y: 207, width: 395, height: 24)
        clear.isHidden = !s.hasKey
        form.addSubview(clear)
        let notice = form.text("", 1, 244, 392, 12, .regular, .systemRed)
        notice.maximumNumberOfLines = 2
        notice.frame.size.height = 48
        notice.lineBreakMode = .byWordWrapping
        dialog.accessoryView = form
        dialog.addButton(withTitle: "保存并检测")
        dialog.addButton(withTitle: "取消")
        dialog.window.initialFirstResponder = name
        func value(_ t: NSTextField) -> String { t.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        while dialog.runModal() == .alertFirstButtonReturn {
            s.name = value(name)
            s.owner = value(owner)
            s.prefix = value(prefix)
            s.fullCaps = raw.state == .on
            guard !s.name.isEmpty, !prefs.sources.contains(where: { $0.id != s.id && $0.name == s.name }) else {
                notice.stringValue = "请填写未使用的来源名称。"
                continue
            }
            guard let address = Source.validate(value(url)) else {
                notice.stringValue = "请填写 HTTPS 或本机地址，移除账号、查询参数和片段。"
                continue
            }
            guard Source.validHost(s.owner), !s.prefix.contains("|"), !s.prefix.hasPrefix("/"),
                !s.prefix.hasSuffix("/")
            else {
                notice.stringValue = "请检查 SSH 别名或转发前缀。"
                continue
            }
            guard !prefs.sources.contains(where: { $0.id != s.id && $0.url == address && $0.prefix == s.prefix })
            else {
                notice.stringValue = "此地址和前缀已添加。"
                continue
            }
            let secret = value(key)
            let erase = clear.state == .on
            if original?.allowsReuse(at: address) == false && secret.isEmpty && !erase {
                notice.stringValue = "更换地址时请重新输入密钥，或勾选清除原密钥。"
                continue
            }
            s.url = address
            guard s.isLocal || !s.owner.isEmpty || s.fullCaps else {
                notice.stringValue = "请指定 SSH 别名，或确认按原始额度计算。"
                continue
            }
            if erase && !secret.isEmpty {
                notice.stringValue = "填写新密钥前请取消清除选项。"
                continue
            }
            if erase || !secret.isEmpty {
                guard Keys.set(s.id, secret) else {
                    notice.stringValue = "未能写入钥匙串，请重试。"
                    continue
                }
                s.hasKey = !secret.isEmpty
            }
            if let i = prefs.sources.firstIndex(where: { $0.id == s.id }) {
                prefs.sources[i] = s
            } else {
                prefs.sources.append(s)
            }
            apply(prefs)
            if original == s { discover() }
            render(1)
            return
        }
    }
}
