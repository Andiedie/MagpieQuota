import AppKit

final class QuotaPanel: NSViewController {
    let send: (Action) -> Void
    private let width: CGFloat = 424, top: CGFloat = 53, footer: CGFloat = 40
    private var content = Surface(), prefs = Preferences(sources: [], order: []), snap = Snapshot()
    private var pos: CGFloat = 0, expanded = [Disclosure](), work: Scope?, now = Date()
    private var scroller = OverlayScroll(), anchors = [Disclosure: NSRect]()
    private var listEnds = [Disclosure: CGFloat]()
    // Resolve at draw time so a cached popover can follow a change of appearance.
    private let detailInk = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return (dark ? NSColor.white : .black).withAlphaComponent(0.65)
    }
    private var mode: Perspective { prefs.perspective }
    init(send: @escaping (Action) -> Void) {
        self.send = send
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() {
        let surface = Surface(frame: NSRect(x: 0, y: 0, width: width, height: 330))
        // Keep the popover's native rim, but shield both the header and the clear scroll view.
        surface.bg = Palette.paper
        surface.corner = 12
        view = surface
    }
    func display(
        _ prefs: Preferences, _ data: Snapshot, expanded: [Disclosure], working: Scope?, message: String?,
        now: Date = Date()
    ) {
        var offset = scroller.contentView.bounds.minY
        let opening = expanded.first { !self.expanded.contains($0) }
        let changed = opening ?? self.expanded.first { !expanded.contains($0) }
        let oldRect = changed.flatMap { anchors[$0] }
        anchors.removeAll(keepingCapacity: true)
        listEnds.removeAll(keepingCapacity: true)
        self.expanded = expanded
        self.prefs = prefs
        self.snap = data
        work = working
        self.now = now
        let send = self.send
        view.appearance = prefs.theme.appearance
        view.subviews = []
        content = Surface(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        pos = 0
        view.brandMark()
        let picker = NSSegmentedControl(labels: ["已用", "剩余"], trackingMode: .selectOne,
                                        target: self, action: #selector(pickMode(_:)))
        picker.frame = NSRect(x: 231, y: 11, width: 110, height: 30)
        picker.segmentStyle = .rounded
        picker.selectedSegment = mode == .used ? 0 : 1
        picker.setAccessibilityLabel("额度视角")
        view.addSubview(picker)
        let all = view.button(
            345, 10, 32, prefs.server == nil ? "全部刷新" : "同步读数",
            working == .all ? "hourglass" : "arrow.clockwise",
            prefs.server == nil ? "刷新所有已选供应商" : "读取服务器最新快照", h: 32, size: 15
        ) { send(.refresh(.all)) }
        all.imagePosition = .imageOnly
        all.isEnabled = !prefs.selected.isEmpty && working != .all && (prefs.server == nil || working == nil)
        view.button(383, 10, 32, "设置", "gearshape", "打开设置 ⌘,", h: 32, size: 15) {
            send(.settings)
        }.imagePosition = .imageOnly
        let calendar = expanded.contains(.calendar)
        if calendar != self.showingCalendar { offset = 0 }
        showingCalendar = calendar
        if calendar {
            agenda()
        } else if prefs.selected.isEmpty {
            content.text("选择来源与供应商", 18, 40, 388, 16, .semibold, .labelColor, .center)
            content.button(100, 78, 224, "打开设置", "slider.horizontal.3", blue: true) { send(.settings) }
            pos = 150
        } else {
            for (i, k) in prefs.selected.enumerated() {
                if i > 0 { content.line(pos, 18) }
                overview(data.group(k))
            }
        }
        let available = (view.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        // Give an expanded list room to show its account meters together, without
        // growing indefinitely for large sources or exceeding the current screen.
        let listHeight = listEnds.compactMap { key, end in anchors[key].map { end - $0.minY } }.max() ?? 0
        let target = max(660, min(900, top + footer + listHeight + 16))
        let maxH = max(220, min(target, available - 58))
        let height = min(maxH, top + footer + pos)
        let size = NSSize(width: width, height: height)
        // A mounted popover must resize its own window before updating the root view.
        if view.window == nil { view.setFrameSize(size) }
        preferredContentSize = size
        view.line(top - 0.5)
        content.setFrameSize(NSSize(width: width, height: pos))
        scroller = OverlayScroll(frame: NSRect(x: 0, y: top, width: width, height: height - top - footer))
        scroller.drawsBackground = false
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.scrollerStyle = .overlay
        scroller.documentView = content
        view.addSubview(scroller)
        let bottom = height - footer
        let strip = Surface(frame: NSRect(x: 0, y: bottom, width: width, height: footer))
        strip.bg = NSColor.labelColor.withAlphaComponent(0.035)
        strip.line(0)
        let checked = prefs.selected.compactMap { data.checked[data.group($0).source] }.min()
        let synced = checked.map { age($0, now: now) + " 同步" } ?? "等待同步"
        let status = message ?? (working == nil ? synced : (working?.manual == true ? "正在刷新…" : "正在同步…"))
        strip.text(status, 18, 12, 275, 12, .regular, detailInk).toolTip = status == synced
            ? checked.map { shortDate($0, now: now, relative: false) + " 同步" } : status
        strip.button(309, 5, 104, calendar ? "返回概览" : "重置日历", calendar ? "chevron.left" : "calendar",
                     blue: true, h: 30) { send(.toggle(.calendar)) }
        view.addSubview(strip)
        // Keep the clicked row in place. Scroll only enough to expose its first details.
        if let changed, let rect = anchors[changed], let oldRect {
            offset += rect.minY - oldRect.minY
            if opening != nil {
                let end = listEnds[changed].map { $0 + 6 } ?? (rect.maxY + 119)
                offset = min(rect.minY - 5, max(offset, end - scroller.bounds.height))
            }
        }
        scroller.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(pos - scroller.bounds.height, offset))))
        scroller.reflectScrolledClipView(scroller.contentView)
    }
    func source(_ g: Group) -> String { prefs.sourceName(g.id) }
    @discardableResult private func disclosure(
        _ row: Disclosure, _ rect: NSRect, _ hint: String, _ reload: TapButton? = nil
    ) -> Bool {
        let send = self.send
        let open = expanded.contains(row)
        anchors[row] = rect
        let button = content.rowAction(rect, hint, excluding: reload) { send(.toggle(row)) }
        button.setAccessibilityValue(open ? "已展开" : "已收起")
        return open
    }
    private func arrow(_ row: Disclosure, _ x: CGFloat, _ y: CGFloat) {
        let open = expanded.contains(row)
        let chevron = NSImageView(frame: NSRect(x: x, y: y, width: 11, height: 12))
        chevron.image = NSImage(
            systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        chevron.contentTintColor = .secondaryLabelColor
        chevron.setAccessibilityElement(false)
        content.addSubview(chevron)
    }
    @discardableResult private func refresh(_ v: NSView, _ scope: Scope, _ x: CGFloat, _ y: CGFloat, _ tip: String)
        -> TapButton
    {
        let send = self.send
        let busy = work?.covers(scope) == true
        let b = v.button(x, y, 28, "", busy ? "hourglass" : "arrow.clockwise", tip, blue: busy, h: 28, size: 14) {
            send(.refresh(scope))
        }
        b.isEnabled = !busy
        return b
    }
    private var showingCalendar = false
    @objc private func pickMode(_ picker: NSSegmentedControl) {
        send(.perspective(picker.selectedSegment == 0 ? .used : .remaining))
    }
    private func agenda() {
        heading("七天重置预测", "按当前用量")
        let entries = prefs.selected.flatMap { key -> [(Group, Recovery)] in
            let group = snap.group(key)
            return group.pool(now).events.map { (group, $0) }
        }
        if entries.isEmpty {
            content.text("暂无可以量化的重置", 18, pos + 12, 388, 13, .regular, detailInk, .center)
            pos += 67
        }
        for (group, event) in entries.sorted(by: { $0.1.at < $1.1.at }) {
            recoveryRow(group, event, showAccounts: false)
        }
        pos += 8
    }
    private func recoveryRow(_ group: Group, _ event: Recovery, showAccounts: Bool) {
        let row = HoverRow(frame: NSRect(x: 8, y: pos, width: width - 16, height: 41))
        content.addSubview(row)
        let time = shortDate(event.at, now: now)
        let exact = shortDate(event.at, now: now, relative: false)
        row.text(time, 15, showAccounts ? 6 : 12, 162, 13, .medium, .labelColor, .left, true)
        row.text(event.gain.map(mode.recovery) ?? "—", 303, showAccounts ? 5 : 11, 90, 14, .semibold,
                 .labelColor, .right, true)
        if showAccounts {
            let names = group.accounts.filter { event.ids.contains($0.id) }.map(\.alias).joined(separator: "、")
            let owner = row.text(names, 15, 26, 275, 12, .regular, detailInk)
            fit(owner, width: 275)
            row.text(relativeTime(event.at, now: now), 300, 26, 93, 12, .regular, detailInk, .right)
            row.frame.size.height = owner.frame.maxY + 4
            row.toolTip = exact + " · " + names
        } else {
            row.logo(group.provider, 172, 11, 19)
            row.text(prefs.providerName(group.provider), 199, 12, 100, 13, .semibold)
            row.toolTip = source(group) + " · " + exact + " · " + relativeTime(event.at, now: now)
        }
        pos += row.frame.height + 2
    }
    private func next(_ pool: Pool) -> String {
        if pool.rows.contains(where: { $0.reset == nil && $0.remaining != 100 }) { return "重置时间不全" }
        if let ev = pool.events.first {
            return shortDate(ev.at, now: now) + " 重置" + (ev.gain.map { " " + mode.recovery($0) } ?? "")
        }
        if let t = pool.rows.compactMap(\.reset).min() { return shortDate(t, now: now) + " 重置" }
        return "暂无重置数据"
    }
    private func warnings(_ g: Group, _ pools: [Pool]) {
        var seen = Set<String>()
        for text in [
            snap.errors[g.source], g.issue, g.accounts.contains { $0.failed } ? "部分账号未刷新，保留已有读数" : nil,
            g.accounts.contains { $0.cached } ? "部分账号仅有缓存时间" : nil,
        ] + pools.map(\.note) {
            if let text, !text.isEmpty, seen.insert(text).inserted {
                content.text(text, 18, pos + 3, 388, 11.5, .medium, .systemOrange)
                pos += 21
            }
        }
    }
    private func overview(_ g: Group) {
        pos += 14
        let keys = g.hasFable ? ["7d", "fable/7d"] : ["7d"]
        var pools = [Pool]()
        for (i, key) in keys.enumerated() {
            let p = g.pool(now, key)
            let row = Disclosure.detail(g.id, key)
            let pace = mode.pace(p)
            pools.append(p)
            let window = key == "7d" ? "通用" : "Fable"
            let value = (p.estimated ? "≈" : "") + percent(mode.value(p.remaining))
            var reload: TapButton?
            if i > 0 { pos += 14 }
            let start = pos
            let primary = i == 0
            let right: CGFloat = primary && prefs.server == nil ? 371 : 402
            let number = content.text(value, 0, pos + (primary ? 0 : 1), 90, primary ? 21 : 16,
                                      .semibold, .labelColor, .right, true)
            fit(number, width: 90)
            number.frame.origin.x = right + 2 - number.frame.width
            let caption = content.text(mode.label, number.frame.minX - 36, pos + (primary ? 8 : 5), 30,
                                       11.5, .regular, detailInk, .right)
            if primary {
                content.logo(g.provider, 23, pos + 3, 21)
                let label = content.text(prefs.providerName(g.provider), 52, pos + 4, 117, 15, .semibold)
                let nameWidth = min(117, ceil(label.cell?.cellSize.width ?? label.intrinsicContentSize.width))
                label.frame.size.width = nameWidth + 2
                arrow(row, 54 + nameWidth, pos + 8)
                var items = prefs.server == nil ? [source(g)] : []
                if prefs.showCount { items.append("\(g.accounts.count) 个账号") }
                let info = items.joined(separator: " · ")
                let left = 71 + nameWidth
                content.text(info, left, pos + 7, max(0, caption.frame.minX - left - 4), 11.5, .regular, detailInk)
                    .toolTip = info + " · " + age(g.oldest, now: now)
                if prefs.server == nil {
                    reload = refresh(content, .provider(g.id), 377, pos,
                                     "刷新 " + source(g) + " · " + prefs.providerName(g.provider))
                }
            } else {
                let sub = content.text(window, 23, pos + 3, 115, 13, .semibold)
                arrow(row, 27 + sub.intrinsicContentSize.width, pos + 6)
            }
            pos += primary ? 32 : 24
            content.track(p, pos, primary ? 8 : 5, 23, mode: mode)
            pos += primary ? 21 : 17
            let delta = content.text(pace, 23, pos, 61, 13, .semibold, paceInk(p.surplus), .left, true)
            if primary {
                let left = min(85, ceil(delta.cell?.cellSize.width ?? 46) + 30)
                let cached = g.accounts.contains { $0.cached }
                let read = age(g.oldest, now: now) + (cached ? " 缓存" : "")
                content.text(read, left, pos + 1, 188 - left, 11.5, .regular, detailInk)
            }
            content.text(next(p), 190, pos, 212, 12, .medium, detailInk, .right, true)
            pos += 20
            var hint =
                "\(prefs.providerName(g.provider)) · " + (g.hasFable ? window + " · " : "")
                + "\(source(g)) · \(mode.label) \(value) · 配速 \(pace) · \(age(g.oldest,now:now))"
            hint += (mode == .used ? "\n匀速应使用 " : "\n匀速应剩 ") + percent(mode.value(p.expected), precise: true)
            if let read = g.oldest { hint += "\n" + shortDate(read, now: now, relative: false) + " 读数" }
            if let date = p.events.first?.at ?? p.rows.compactMap(\.reset).min() {
                hint += "\n" + shortDate(date, now: now, relative: false) + " 重置"
            }
            if disclosure(
                row, NSRect(x: 8, y: start - 6, width: width - 16, height: pos - start + 11), hint, reload)
            {
                detail(g, key, p)
            }
        }
        if g.provider == "codex" {
            walletLink(g)
        } else if g.accounts.allSatisfy({ $0.windows.isEmpty }), let b = g.accounts.first?.balance {
            content.text(b, 18, pos, 387, 12, .medium)
            pos += 20
        }
        warnings(g, pools)
        pos += 14
    }
    private func walletLink(_ g: Group) {
        let w = g.wallet(now)
        let row = Disclosure.wallet(g.id)
        pos += 8
        content.pillBack(18, pos, 388, 34)
        content.text(w.balance.replacingOccurrences(of: " Credits", with: " 积分"), 30, pos + 9, 136, 12, .semibold)
        let title = w.cards.isEmpty && w.partial ? "重置卡未知" : w.countText + "重置卡"
        if let expiry = w.cards.first?.1 {
            content.text(title, 170, pos + 9, 100, 12, .medium)
            content.text(relativeTime(expiry, now: now) + "到期", 270, pos + 9, 106, 12, .medium,
                         expiry.timeIntervalSince(now) < 86400 ? .systemOrange : detailInk, .right)
        } else {
            content.text(title, 220, pos + 9, 156, 12, .medium, .labelColor, .right)
        }
        arrow(row, 384, pos + 11)
        let hint = "查看 OpenAI Credit 与逐张到期日"
            + (w.cards.first?.1.map { "\n" + shortDate($0, now: now, relative: false) + " 到期" } ?? "")
        let open = disclosure(row, NSRect(x: 18, y: pos, width: 388, height: 34), hint)
        pos += 34
        if open { bank(g) }
    }
    private func heading(_ t: String, _ right: String = "") {
        pos += 14
        content.text(t, 23, pos, 184, 13, .semibold)
        content.text(right, 208, pos, 194, 12, .medium, detailInk, .right)
        pos += 25
    }
    // Wrap even uninterrupted local parts. AppKit's text cell includes side insets.
    private func fit(_ label: NSTextField, width: CGFloat) {
        let natural = ceil(label.cell?.cellSize.width ?? label.intrinsicContentSize.width) + 1
        label.frame.size.width = min(natural, width)
        if natural > width {
            label.cell?.isScrollable = false
            label.cell?.wraps = true
            label.maximumNumberOfLines = 0
            label.lineBreakMode = .byCharWrapping
            label.preferredMaxLayoutWidth = width
            let bounds = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
            label.frame.size.height = ceil(label.cell?.cellSize(forBounds: bounds).height ?? label.intrinsicContentSize.height) + 2
        }
    }
    private func accountHeader(_ account: Account, plan: String, age: String, y: CGFloat) -> CGFloat {
        let right: CGFloat = prefs.server == nil ? 374 : 402
        let stamp = content.text(age, 0, y + 1, 110, 11.5, .regular,
            account.failed ? .systemOrange : detailInk, .right)
        fit(stamp, width: 115)
        stamp.frame.origin.x = right - stamp.frame.width
        let badge = content.text(plan, 0, y + 1, 155, 11.5, .medium, detailInk)
        let name = content.text(account.alias, 35, y, 250, 13, .medium)
        fit(name, width: right - name.frame.minX)
        fit(badge, width: stamp.frame.minX - name.frame.minX - 18)
        if name.frame.maxX + badge.frame.width + 20 <= stamp.frame.minX {
            badge.frame.origin.x = name.frame.maxX + 10
        } else {
            badge.frame.origin = NSPoint(x: name.frame.minX + 4, y: name.frame.maxY + 1)
            stamp.frame.origin.y = badge.frame.minY
        }
        content.pillBack(badge.frame.minX - 4, badge.frame.minY - 1, badge.frame.width + 8, badge.frame.height - 2)
        content.addSubview(badge, positioned: .above, relativeTo: nil)
        return max(0, max(badge.frame.maxY, stamp.frame.maxY) - y - 21)
    }
    private func accountRow(_ a: Account, in g: Group, key: String) {
        let row = Disclosure.account(g.id, key, a.id)
        let bank = key == "wallet"
        content.line(pos, 18)
        let y = pos
        let balance = a.credits.map { amount($0) + " Credits" } ?? a.balance ?? "Credits 未知"
        let validTickets = a.tickets(now)
        let tickets = a.quantity == nil ? "未知" : "\(validTickets.count) 张"
        let ageText = (a.failed ? "失败 · " : "") + age(a.read, now: now)
        let firstLine = y + 6
        arrow(row, 22, firstLine + 2)
        let plan = a.planSummary(g.provider)
        let body = y + accountHeader(a, plan: plan, age: ageText, y: firstLine)
        let reload = prefs.server == nil
            ? refresh(content, .account(g.id, a.id), 377, y + 1, "刷新 " + a.alias) : nil
        let baseline: String
        switch family(g.provider) {
        case "codex": baseline = "Plus"
        case "claude": baseline = "Pro"
        case "gemini": baseline = "Google AI Pro"
        default: baseline = ""
        }
        func relativeRate(_ window: String) -> String {
            guard let rate = a.rateLabel(g.provider, window: window) else { return "未知" }
            return baseline.isEmpty ? rate : rate + " · 相对 " + baseline
        }
        var hint = a.alias + " · " + plan + " · " + (bank ? balance : ageText)
        if let read = a.read { hint += "\n" + shortDate(read, now: now, relative: false) + " 读数" }
        hint += "\n通用周额度倍率 " + relativeRate("7d")
        if a.windows["fable/7d"] != nil {
            hint += "\nFable 7d · 倍率 " + relativeRate("fable/7d")
        }
        let periods = [("5h", "5h"), ("7d", "7d"), ("fable/7d", "Fable 7d")]
        let columns = (bank ? [] : periods).compactMap { id, title in
            a.windows[id].map { (id, title, Pool([$0], now: now)) }
        }
        if bank {
            content.text(balance, 35, body + 26, 190, 12, .semibold, .labelColor, .left, true)
            content.text("重置卡 " + tickets, 230, body + 26, 172, 11.5, .regular, detailInk, .right)
            pos = body + 49
        } else {
            let gap: CGFloat = 16
            let span = (width - 22 - 35 + gap) / CGFloat(max(1, columns.count))
            for (i, column) in columns.enumerated() {
                let (id, title, pool) = column
                let w = pool.rows[0]
                let left = 35 + CGFloat(i) * span
                let right = left + span - gap
                let value = (pool.estimated ? "≈" : "") + percent(mode.value(pool.remaining), precise: true)
                let pace = mode.pace(pool)
                let time = w.reset.map { relativeTime($0, now: now) } ?? "—"
                content.text(title, left, body + 27, 52, 11.5, .medium, detailInk)
                content.text(value, right - 59, body + 25, 59, 13, .semibold, .labelColor, .right, true)
                content.track(pool, body + 43, 5, left, trailing: width - right, mode: mode, accountWindow: id)
                content.text(time, left, body + 58, 65, 11.5, .regular, detailInk, .left, true)
                content.text(
                    pace, right - 46, body + 58, 46, 11.5, .medium,
                    paceInk(pool.surplus), .right, true)
                hint += "\n\(title) · \(mode.label) \(value) · 配速 \(pace)"
                if let cap = w.cap, cap < 100 { hint += " · 上限 " + percent(cap, precise: true) }
                if let date = w.reset { hint += " · " + shortDate(date, now: now, relative: false) + " 重置" }
            }
            if columns.isEmpty { content.text("暂无额度读数", 35, body + 27, 320, 12, .regular, detailInk) }
            pos = body + (columns.isEmpty ? 49 : 81)
        }
        if g.provider == "codex" && !bank {
            let ticketText = "重置卡 " + tickets
            content.text(balance, 35, pos - 1, 139, 11.5, .medium, .labelColor, .left, true)
            content.text(ticketText, 181, pos - 1, 92, 11.5, .medium)
            hint += " · " + balance + " · " + ticketText
            if let first = validTickets.compactMap({ $0 }).min() {
                let expiry = relativeTime(first, now: now) + "到期"
                content.text(
                    expiry, 275, pos - 1, 127, 11.5, .regular,
                    first.timeIntervalSince(now) < 86400 ? .systemOrange : detailInk, .right, true)
                hint += " · " + shortDate(first, now: now, relative: false) + " 到期"
            }
            pos += 21
        }
        if disclosure(row, NSRect(x: 8, y: y + 1, width: width - 16, height: pos - y - 2), hint, reload) {
            func field(_ key: String, _ value: String) {
                content.text(key, 35, pos, 152, 12, .regular, detailInk)
                content.text(value, 190, pos, 207, 12, .medium, .labelColor, .right, true)
                pos += 20
            }
            pos += 4
            field("通用倍率", relativeRate("7d"))
            if a.windows["fable/7d"] != nil { field("Fable 倍率", relativeRate("fable/7d")) }
            field(a.cached ? "缓存时间" : "读数时间", age(a.read, now: now))
            if !bank {
                for (_, title, pool) in columns {
                    let w = pool.rows[0]
                    let prefix = columns.count > 1 ? title + " · " : ""
                    field(prefix + "账号上限", percent(w.cap, precise: true))
                    field(
                        prefix + (mode == .used ? "匀速应使用" : "匀速应剩"),
                        percent(mode.value(pool.expected), precise: true))
                    if let date = w.reset { field(prefix + "重置", shortDate(date, now: now)) }
                }
            }
            if g.provider == "codex" {
                for (i, t) in validTickets.enumerated() {
                    field("第 \(i+1) 张到期", t.map { shortDate($0, now: now) } ?? "—")
                }
            }
            pos += 6
        }
    }
    private func detail(_ g: Group, _ key: String, _ p: Pool) {
        pos += 9
        if key == "fable/7d" {
            content.text("实际可用 " + percent(g.usableFable(now), precise: true),
                         23, pos + 2, 379, 12, .medium, detailInk, .right, true)
                .toolTip = "计入通用周额度限制后的 Fable 余量"
            pos += 26
        }
        for a in g.accounts {
            accountRow(a, in: g, key: key)
        }
        listEnds[.detail(g.id, key)] = pos
        heading("未来 7 天自然重置")
        if p.events.isEmpty {
            content.text("暂无可以量化的重置", 23, pos, 378, 12, .regular, detailInk)
            pos += 24
        }
        for event in p.events { recoveryRow(g, event, showAccounts: true) }
        pos += 7
    }
    private func bank(_ g: Group) {
        let w = g.wallet(now)
        heading("Credit 余额", w.balance)
        for a in g.accounts { accountRow(a, in: g, key: "wallet") }
        heading("重置卡", w.countText)
        for (name, expiry) in w.cards {
            let row = HoverRow(frame: NSRect(x: 8, y: pos, width: width - 16, height: 49))
            content.addSubview(row)
            let owner = row.text(name, 15, 0, 210, 12, .medium)
            fit(owner, width: 210)
            row.frame.size.height = max(49, owner.frame.height + 12)
            owner.frame.origin.y = floor(row.bounds.midY - owner.frame.height / 2)
            let soon = expiry.map { $0.timeIntervalSince(now) < 86400 } ?? false
            row.text(expiry.map { shortDate($0, now: now) + " 到期" } ?? "到期时间未知", 230,
                     row.bounds.midY - 17, 163, 12, .medium, soon ? .systemOrange : .labelColor, .right, true)
            if let date = expiry {
                row.text(relativeTime(date, now: now), 230, row.bounds.midY + 2, 163, 11.5, .regular, detailInk, .right)
                row.toolTip = shortDate(date, now: now, relative: false) + " 到期"
            }
            pos += row.frame.height + 2
        }
        for account in g.accounts {
            let expired = account.expiries.compactMap { $0 }.filter { $0 <= now }.count
            if expired > 0 {
                let notice = content.text(account.alias + " · \(expired) 张到期待核实，已从可用数扣除",
                                          23, pos + 4, 378, 12, .regular, .systemOrange)
                fit(notice, width: 378)
                pos = notice.frame.maxY + 2
            }
        }
        if w.partial {
            content.text("部分账号未返回重置卡数量。", 18, pos + 4, 388, 12, .regular, detailInk)
            pos += 23
        }
        pos += 10
    }
}
