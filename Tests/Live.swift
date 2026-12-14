import AppKit

@main struct Live {
    @MainActor static func main() async throws {
        let _ = NSApplication.shared
        let prefs = Preferences.load()
        let g = Gateway()
        let out = await g.collect(prefs, previous: Snapshot(), scope: .discover)
        let snap = out.snapshot
        print("sources", snap.catalog.count, "issues", snap.errors.count)
        let t = Date()
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        let serialized = try JSONEncoder().encode(snap)
        guard !serialized.contains(64) else { throw ReadError("Unexpected email in cached data") }
        let panel = QuotaPanel { _ in }
        for k in prefs.selected {
            let item = snap.group(k)
            let pool = item.pool(t)
            panel.display(prefs, snap, expanded: [.detail(k, "7d")], working: nil, message: nil, now: t)
            let labels = views(panel.view).compactMap { $0 as? NSTextField }
            let emails = prefs.showEmail ? item.accounts.compactMap(\.email) : []
            let displayed = emails.filter { value in labels.contains { $0.stringValue == value } }
            let truncated = labels.filter {
                emails.contains($0.stringValue) && ($0.cell?.cellSize.width ?? 0) > $0.bounds.width
            }
            print(
                item.provider, "accounts", item.accounts.count, "emails available", emails.count, "displayed",
                displayed.count, "truncated", truncated.count)
            guard displayed.count == emails.count else { throw ReadError("Account label did not render") }
            // Read the account row only. Provider totals and the separate wallet cannot satisfy these checks.
            for name in item.hasFable ? ["7d", "fable/7d"] : ["7d"] {
                panel.display(prefs, snap, expanded: [.detail(k, name)], working: nil, message: nil, now: t)
                let all = views(panel.view)
                let buttons = all.compactMap { $0 as? RowButton }
                let accounts = item.accounts.filter { !$0.excluded.contains(name) }
                var verified = 0
                var wallets = 0
                for a in accounts {
                    let label = prefs.showEmail ? a.alias : a.shortName
                    guard let row = buttons.first(where: { $0.toolTip?.hasPrefix(label + " · ") == true }) else {
                        throw ReadError("Missing account")
                    }
                    let contents = row.superview!.subviews.filter { row.frame.contains($0.frame) }
                    let fields = contents.compactMap { $0 as? NSTextField }
                    let text = fields.map(\.stringValue)
                    let plan = a.planSummary(item.provider)
                    guard let badge = fields.first(where: { $0.stringValue == plan }),
                        badge.intrinsicContentSize.width <= badge.frame.width,
                        row.toolTip?.contains(plan) == true,
                        row.excluded?.frame.intersects(badge.frame) != true
                    else { throw ReadError("Missing or truncated account plan") }
                    let meters = contents.compactMap { $0 as? Meter }
                    let periods = ["5h", "7d", "fable/7d"].filter { a.windows[$0] != nil }
                    guard meters.compactMap(\.windowKey) == periods else {
                        throw ReadError("Window list mismatch")
                    }
                    for (meter, id) in zip(meters, periods) {
                        let window = a.windows[id]!.current(t)
                        let one = Pool([window], now: t)
                        let cap = window.cap.flatMap { $0 > 0 && $0 < 100 ? $0 : nil }
                        let tick = cap.map { limit in one.tick.map { $0 * limit / 100 } } ?? one.tick
                        let fill = cap == nil ? one.used : window.used.flatMap { $0 >= 0 ? min(100, $0) : nil }
                        guard meter.used == fill, meter.tick == tick, meter.cap == cap,
                            text.contains(prefs.perspective.pace(one)),
                            meter.frame.maxX <= row.frame.maxX
                        else { throw ReadError("Personal progress mismatch") }
                        if let deadline = window.reset, !text.contains(relativeTime(deadline, now: t)) {
                            throw ReadError("Reset time mismatch")
                        }
                    }
                    verified += 1
                    if item.provider == "codex" {
                        let balance = a.credits.map { amount($0) + " Credits" } ?? a.balance ?? "Credits 未知"
                        let count = a.quantity == nil ? "未知" : "\(a.tickets(t).count) 张"
                        guard text.contains(balance), text.contains("重置卡 " + count) else {
                            throw ReadError("Missing per-account credits or cards")
                        }
                        if let expiry = a.tickets(t).compactMap({ $0 }).min(),
                            !text.contains(relativeTime(expiry, now: t) + "到期")
                        {
                            throw ReadError("Card expiry mismatch")
                        }
                        wallets += 1
                    }
                }
                print(
                    "PASS account plans and meters", item.provider, name, verified, "wallet rows", wallets,
                    "5h", accounts.filter { $0.windows["5h"] != nil }.count,
                    "capped windows", accounts.flatMap { $0.windows.values }.filter { ($0.cap ?? 100) < 100 }.count
                )
            }
            var hidden = prefs
            hidden.showEmail = false
            panel.display(
                hidden, snap, expanded: [.detail(k, "7d"), .wallet(k)], working: nil, message: nil, now: t)
            guard
                !views(panel.view).contains(where: {
                    ($0.toolTip ?? "").contains("@") || (($0 as? NSTextField)?.stringValue ?? "").contains("@")
                })
            else { throw ReadError("Email in private mode") }
            let privateLabels = views(panel.view).compactMap { ($0 as? NSTextField)?.stringValue }
            let expectedCopies = item.provider == "codex" ? 2 : 1
            for (title, accounts) in Dictionary(grouping: item.accounts, by: { $0.planSummary(item.provider) }) {
                guard privateLabels.filter({ $0 == title }).count == accounts.count * expectedCopies else {
                    throw ReadError("Missing private plan in account list or wallet")
                }
            }
            guard pool.remaining != nil, pool.tick != nil else { throw ReadError("Missing selected pool") }
        }
        guard snap.errors.isEmpty else { throw ReadError("Source error") }
        if CommandLine.arguments.contains("--check-refresh"), let k = prefs.selected.first,
            let a = snap.group(k).accounts.first
        {
            let next = await g.collect(prefs, previous: snap, scope: .account(k, a.id))
            print("scoped read", next.attempts, next.updated, next.recent, next.failed)
            guard next.attempts == 1 && next.failed == 0 && next.updated + next.recent == 1 else {
                throw ReadError("Account refresh failed")
            }
        }
    }
}
