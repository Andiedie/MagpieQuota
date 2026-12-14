import AppKit

final class QuotaPanel: NSViewController {
    let send: (Action) -> Void
    private let width: CGFloat = 424, top: CGFloat = 55, foot: CGFloat = 48
    private var content = Surface(), prefs = Preferences(sources: [], order: []), snap = Snapshot()
    private var pos: CGFloat = 0, expanded = [Disclosure](), work: Scope?, now = Date()
    private var scroller = OverlayScroll(), anchors = [Disclosure: NSRect]()
    private var listEnds = [Disclosure: CGFloat]()
    private var mode: Perspective { prefs.perspective }
    init(send: @escaping (Action) -> Void) {
        self.send = send
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() { view = Surface(frame: NSRect(x: 0, y: 0, width: width, height: 330)) }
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
        view.subviews = []
        content = Surface(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        pos = 0
        view.text("额度概览", 18, 17, 78, 16, .semibold)
        let ages = prefs.selected.map { data.group($0).oldest }
        let oldest = ages.contains(nil) ? nil : ages.compactMap { $0 }.min()
        let subtitle =
            message
            ?? (working == nil
                ? (prefs.selected.isEmpty ? "" : "最早读数 " + age(oldest, now: now))
                : (working?.manual == true ? "正在刷新…" : "正在同步…"))
        let info = view.text(subtitle, 100, 21, 197, 11.5, .regular, .secondaryLabelColor)
        info.toolTip = subtitle
        let all = view.button(
            304, 14, 105, working == .all ? "全部刷新中" : "全部刷新", "arrow.clockwise", "刷新所有已选供应商", blue: true
        ) { send(.refresh(.all)) }
        all.isEnabled = !prefs.selected.isEmpty && working != .all
        if prefs.selected.isEmpty {
            content.text("选择来源与供应商", 18, 40, 388, 16, .semibold, .labelColor, .center)
            content.button(100, 78, 224, " 打开设置…", "slider.horizontal.3", blue: true) { send(.settings) }
            pos = 150
        } else {
            for (i, k) in prefs.selected.enumerated() {
                if i > 0 { content.line(pos, 18) }
                var group = data.group(k)
                if !prefs.showEmail { for i in group.accounts.indices { group.accounts[i].email = nil } }
                overview(group)
            }
        }
        let available = (view.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        // Give an expanded list room to show its account meters together, without
        // growing indefinitely for large sources or pushing the footer off screen.
        let listHeight = listEnds.compactMap { key, end in anchors[key].map { end - $0.minY } }.max() ?? 0
        let target = max(660, min(780, top + listHeight + 16 + foot))
        let maxH = max(220, min(target, available - 58))
        let height = min(maxH, top + pos + foot)
        let size = NSSize(width: width, height: height)
        // A mounted popover must resize its own window before updating the root view.
        if view.window == nil { view.setFrameSize(size) }
        preferredContentSize = size
        view.line(top - 0.5)
        view.line(height - foot)
        content.setFrameSize(NSSize(width: width, height: pos))
        scroller = OverlayScroll(frame: NSRect(x: 0, y: top, width: width, height: height - top - foot))
        scroller.drawsBackground = false
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.scrollerStyle = .overlay
        scroller.documentView = content
        view.addSubview(scroller)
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
        let y = height - foot + 11
        view.button(10, y, 78, " 设置…", "gearshape", "打开设置 ⌘,") { send(.settings) }
        view.text("自动刷新", 254, y + 5, 57, 12, .regular, .secondaryLabelColor)
        view.addSubview(
            Choice(
                NSRect(x: 319, y: y + 2, width: 86, height: 23), items: intervals.map(intervalName),
                current: intervals.firstIndex(of: prefs.minutes) ?? 0, help: "自动同步 Magpie 读数"
            ) { i in send(.interval(intervals[i])) })
    }
    func source(_ g: Group) -> String { prefs.source(g.id)?.name ?? g.source }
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
    private func next(_ pool: Pool) -> String {
        if pool.rows.contains(where: { $0.reset == nil && $0.remaining != 100 }) { return "重置时间不全" }
        if let ev = pool.events.first {
            return shortDate(ev.at, now: now) + " 重置" + (ev.gain.map { "  " + mode.recovery($0) } ?? "")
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
        let main = prefs.fable.contains(g.id) && g.hasFable ? "fable/7d" : "7d"
        let keys = g.hasFable ? [main, main == "7d" ? "fable/7d" : "7d"] : [main]
        var pools = [Pool]()
        for (i, key) in keys.enumerated() {
            let p = g.pool(now, key)
            let row = Disclosure.detail(g.id, key)
            let pace = mode.pace(p)
            pools.append(p)
            let first = i == 0
            let window = key == "7d" ? "通用" : "Fable"
            var reload: TapButton?
            let start = pos + (first ? 0 : 10)
            if first {
                content.logo(g.provider, 18, pos + 3, 21)
                let label = content.text(brand(g.provider), 47, pos + 4, 117, 15, .semibold)
                let nameWidth = min(117, ceil(label.cell?.cellSize.width ?? label.intrinsicContentSize.width))
                label.frame.size.width = nameWidth + 2
                arrow(row, 49 + nameWidth, pos + 8)
                let info = [source(g)] + (g.hasFable ? [window] : []) + ["\(g.accounts.count) 个账号"]
                let infoLine = content.text(
                    info.joined(separator: " · "), 66 + nameWidth, pos + 7, 195 - nameWidth, 11.5, .regular,
                    .secondaryLabelColor)
                infoLine.toolTip = info.joined(separator: " · ") + " · " + age(g.oldest, now: now)
                reload = refresh(content, .provider(g.id), 380, pos, "刷新 " + source(g) + " · " + brand(g.provider))
            } else {
                pos += 10
                let sub = content.text(window + " 周额度", 18, pos + 3, 156, 13, .semibold)
                arrow(row, 22 + sub.intrinsicContentSize.width, pos + 6)
            }
            let right: CGFloat = first ? 373 : 405
            let value = (p.estimated ? "≈" : "") + percent(mode.value(p.remaining))
            let num = content.text(
                value, right - 90, pos + (first ? 0 : 2), 90, first ? 21 : 15, .semibold, .labelColor, .right, true
            )
            let amountWidth = num.intrinsicContentSize.width
            content.text(
                mode.label, right - amountWidth - 33, pos + (first ? 8 : 5), 31, 11.5, .regular,
                .secondaryLabelColor,
                .right)
            pos += first ? 32 : 24
            content.track(p, pos, first ? 8 : 5, mode: mode)
            pos += first ? 21 : 17
            content.text(
                pace, 18, pos, 63, 13, .semibold, p.pace.hasPrefix("-") ? .systemOrange : .secondaryLabelColor,
                .left, true)
            if first {
                content.text(age(g.oldest, now: now), 77, pos + 1, 104, 11.5, .regular, .secondaryLabelColor)
            }
            content.text(next(p), 174, pos, 232, 12, .regular, .secondaryLabelColor, .right, true)
            pos += 20
            let hint =
                "\(brand(g.provider)) · " + (g.hasFable ? window + " · " : "")
                + "\(source(g)) · \(mode.label) \(value) · 配速 \(pace) · \(age(g.oldest,now:now))"
            if disclosure(
                row, NSRect(x: 9, y: start - 5, width: width - 18, height: pos - start + 9), hint, reload)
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
        pos += 12
    }
    private func walletLink(_ g: Group) {
        let w = g.wallet(now)
        let row = Disclosure.wallet(g.id)
        pos += 8
        content.pillBack(18, pos, 388, 34)
        content.text(w.balance, 29, pos + 9, 135, 12, .semibold)
        content.text("重置卡 " + w.countText, 164, pos + 9, 111, 12, .medium)
        if let d = w.cards.first?.1 {
            let soon = d.timeIntervalSince(now) < 86400
            let date = shortDate(d, now: now).components(separatedBy: " ").first ?? ""
            content.text(
                date + " 到期", 274, pos + 9, 107, 12, .medium, soon ? .systemOrange : .secondaryLabelColor, .right)
        }
        arrow(row, 387, pos + 11)
        let open = disclosure(row, NSRect(x: 18, y: pos, width: 388, height: 34), "查看 OpenAI Credit 与逐张到期日")
        pos += 34
        if open { bank(g) }
    }
    private func heading(_ t: String, _ right: String = "") {
        pos += 14
        content.text(t, 18, pos, 230, 13, .semibold)
        content.text(right, 208, pos, 198, 12, .medium, .secondaryLabelColor, .right)
        pos += 25
    }
    private func accountRow(_ a: Account, in g: Group, key: String, window w: Window?) {
        let row = Disclosure.account(g.id, key, a.id)
        let bank = key == "wallet"
        content.line(pos, 18)
        let y = pos
        let pool = w.map { Pool([$0], now: now) }
        let pace = pool.map(mode.pace) ?? "—"
        let balance = a.credits.map { amount($0) + " Credits" } ?? a.balance ?? "Credits 未知"
        let validTickets = a.tickets(now)
        let tickets = a.quantity == nil ? "未知" : "\(validTickets.count) 张"
        let number =
            w == nil ? "不适用" : (w?.estimated == true ? "≈" : "") + percent(mode.value(w?.remaining), precise: true)
        let firstLine = y + 7
        arrow(row, 18, firstLine + 2)
        let name = content.text(a.alias, 35, firstLine, bank ? 202 : 262, 13, .medium)
        name.lineBreakMode = .byTruncatingMiddle
        content.text(
            bank ? balance : number, bank ? 242 : 302, firstLine, bank ? 130 : 70, bank ? 12 : 14,
            .semibold, .labelColor, .right, true)
        let reload = refresh(content, .account(g.id, a.id), 379, y + 1, "刷新 " + a.alias)
        let ageText = (a.failed ? "失败 · " : "") + age(a.read, now: now)
        let plan = a.plan.isEmpty ? "" : a.plan + " · "
        var hint = a.alias + " · " + (bank ? balance : mode.label + " " + number)
        if let pool {
            content.track(pool, y + 29, 5, 35, trailing: 18, mode: mode)
            content.text(
                pace, 35, y + 43, 51, 12, .semibold,
                pool.pace.hasPrefix("-") ? .systemOrange : .secondaryLabelColor, .left, true)
            hint += " · 配速 " + pace
        }
        let infoY = y + (pool == nil ? 27 : 43)
        let infoX: CGFloat = pool == nil ? 35 : 91
        content.text(
            plan + ageText, infoX, infoY, 254 - infoX, 11.5, .regular,
            a.failed ? .systemOrange : .secondaryLabelColor)
        let reset = w?.reset.map { shortDate($0, now: now) + " 重置" } ?? "—"
        content.text(
            bank ? "重置卡 " + tickets : reset, 258, infoY, 148, 11.5, .regular, .secondaryLabelColor, .right, true)
        pos = infoY + 22
        if g.provider == "codex" && !bank {
            let ticketText = "重置卡 " + tickets
            content.text(balance, 35, pos - 1, 139, 11.5, .medium, .labelColor, .left, true)
            content.text(ticketText, 181, pos - 1, 92, 11.5, .medium)
            hint += " · " + balance + " · " + ticketText
            if let first = validTickets.compactMap({ $0 }).min() {
                let expiry = shortDate(first, now: now) + " 到期"
                content.text(
                    expiry, 275, pos - 1, 131, 11.5, .regular,
                    first.timeIntervalSince(now) < 86400 ? .systemOrange : .secondaryLabelColor, .right, true)
                hint += " · " + expiry
            }
            pos += 21
        }
        if disclosure(row, NSRect(x: 10, y: y + 1, width: width - 20, height: pos - y - 2), hint, reload) {
            func field(_ key: String, _ value: String) {
                content.text(key, 35, pos, 152, 12, .regular, .secondaryLabelColor)
                content.text(value, 190, pos, 207, 12, .medium, .labelColor, .right, true)
                pos += 20
            }
            pos += 4
            field("套餐", a.plan.isEmpty ? "—" : a.plan)
            field(a.cached ? "缓存时间" : "读数时间", a.read.map { shortDate($0, now: now) } ?? "—")
            if let w, let pool {
                field("账号上限", percent(w.cap, precise: true))
                field("匀速应" + (mode == .used ? "使用" : "剩"), percent(mode.value(pool.expected), precise: true))
                if let date = w.reset { field("距重置", countdown(date, now: now)) }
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
        pos += 10
        content.text(
            "整池" + mode.label + " " + percent(mode.value(p.remaining), precise: true), 18, pos, 184, 12, .medium,
            .secondaryLabelColor)
        let expected = (mode == .used ? "匀速应使用 " : "匀速应剩 ") + percent(mode.value(p.expected), precise: true)
        content.text(expected, 202, pos, 204, 12, .medium, .secondaryLabelColor, .right)
        pos += 18
        if key == "fable/7d" {
            content.text("计入通用周上限后可用 " + percent(g.usableFable(now), precise: true), 18, pos + 4, 388, 12, .medium)
            pos += 23
        }
        heading("账号明细", "上限内" + mode.label)
        for a in g.accounts {
            let w = p.rows.first { $0.id == a.id }
            accountRow(a, in: g, key: key, window: w)
        }
        listEnds[.detail(g.id, key)] = pos
        heading("未来 7 天自然重置", "重置后" + mode.label)
        content.text("整池变化", 222, pos - 25, 74, 12, .medium, .secondaryLabelColor, .right)
        if p.events.isEmpty {
            content.text("暂无可以量化的重置", 18, pos, 388, 12, .regular, .secondaryLabelColor)
            pos += 24
        }
        for ev in p.events {
            content.line(pos, 18)
            pos += 8
            content.text(shortDate(ev.at, now: now), 18, pos, 198, 13, .medium, .labelColor, .left, true)
            let names = g.accounts.filter { ev.ids.contains($0.id) }.map(\.alias).joined(separator: "、")
            let owner = content.text(names, 18, pos + 19, 241, 11.5, .regular, .secondaryLabelColor)
            owner.lineBreakMode = .byTruncatingMiddle
            owner.toolTip = names
            content.text(
                countdown(ev.at, now: now) + "后", 264, pos + 19, 142, 11.5, .regular, .secondaryLabelColor, .right,
                true)
            content.text(
                ev.gain.map(mode.recovery) ?? "—", 222, pos, 74, 13, .medium,
                .labelColor, .right, true)
            content.text(
                percent(mode.value(ev.after), precise: true), 315, pos, 91, 14, .semibold, .labelColor, .right,
                true)
            pos += 39
        }
        pos += 7
        content.text("按之后没有新增消耗估算。", 18, pos, 388, 12, .regular, .secondaryLabelColor)
        pos += 23
    }
    private func bank(_ g: Group) {
        let w = g.wallet(now)
        heading("Credit 余额", w.balance)
        for a in g.accounts { accountRow(a, in: g, key: "wallet", window: nil) }
        heading("重置卡", w.countText)
        for (name, expiry) in w.cards {
            content.line(pos, 18)
            pos += 8
            content.text(name, 18, pos + 5, 216, 12, .medium).lineBreakMode = .byTruncatingMiddle
            let soon = expiry.map { $0.timeIntervalSince(now) < 86400 } ?? false
            content.text(
                expiry.map { shortDate($0, now: now) + " 到期" } ?? "到期时间未知", 238, pos, 168, 12, .medium,
                soon ? .systemOrange : .labelColor, .right, true)
            if let date = expiry {
                content.text(
                    "还剩 " + countdown(date, now: now), 238, pos + 19, 168, 11.5, .regular, .secondaryLabelColor,
                    .right)
            }
            pos += 41
        }
        for account in g.accounts {
            let expired = account.expiries.compactMap { $0 }.filter { $0 <= now }.count
            if expired > 0 {
                content.text(
                    account.alias + " · \(expired) 张到期待核实，已从可用数扣除", 18, pos + 4, 388, 12, .regular, .systemOrange)
                pos += 23
            }
        }
        if w.partial {
            content.text("部分账号未返回重置卡数量。", 18, pos + 4, 388, 12, .regular, .secondaryLabelColor)
            pos += 23
        }
        pos += 10
        content.text("Credit 和重置卡归各账号所有，不计入周额度。", 18, pos, 388, 12, .regular, .secondaryLabelColor)
        pos += 34
    }
}
