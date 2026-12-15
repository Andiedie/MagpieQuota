import AppKit

// Public screenshot fixture. Never read the user's snapshot for this export.
@main struct Example {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .aqua)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let now = instant("2026-12-14T12:48:00+08:00")!
        func date(_ stamp: String) -> String { "2026-12-" + stamp + ":00+08:00" }
        var prefs = Preferences.initial(rules: ["remotes": ["demo": "Demo"]])
        prefs.perspective = .remaining
        var snap = Snapshot()
        let rows: [(String, [Int], [Int], [String])] = [
            ("pro", [24, 32], [], ["14T18:30", "15T10:00"]),
            ("max", [94, 50], [78, 12], ["15T09:20", "19T15:00"]),
            ("Google AI Pro", [66, 18], [], ["16T13:00", "20T16:40"]),
        ]
        for (i, k) in prefs.order.enumerated() {
            let source = prefs.source(k)!
            let row = rows[i]
            var g = Group(id: k, accounts: [])
            for j in 0...1 {
                let expiry = date(row.3[j])
                var window: JSON = ["name": "7 days", "used": row.1[j], "resetsAt": expiry]
                if i == 2 { window["pool"] = "Gemini" }
                var windows = [window]
                if i == 1 && j == 0 {
                    windows.append(["name": "5 hours", "used": 26, "resetsAt": date("14T16:05")])
                }
                if i == 1 { windows.append(["name": "7 days · Fable", "used": row.2[j], "resetsAt": expiry]) }
                var card: JSON = [
                    "provider": source.path(g.provider), "plan": row.0, "user": "quota+\(i)-\(j)@example.com",
                    "windows": windows, "readAt": date(j == 0 && i == 1 ? "14T12:45" : "14T12:46"),
                ]
                if i == 0 {
                    card["balance"] = j == 0 ? "82.50 credits" : "46 credits"
                    let tickets = j == 0 ? ["15T09:00", "28T18:00"] : ["21T12:00"]
                    card["resets"] = ["count": tickets.count, "each": tickets.map { ["until": date($0)] }] as JSON
                }
                var meta: JSON = ["enabled": true]
                if i == 1 && j == 0 { meta["windows"] = ["5 hours": 80, "7 days · fable": 90] }
                g.accounts.append(Account.parse(card, source: source.id, meta: meta, rules: [:])!)
            }
            snap.groups[k] = g
        }
        let tray = Tray(prefs: prefs, data: snap, now: now)
        precondition(tray.lines.map(\.pace) == ["+64%", "-14%", "+0%"])
        func save(_ view: NSView, _ name: String, pressed: Bool = false) throws {
            let window = NSWindow(
                contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .windowBackgroundColor
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            func children(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(children) }
            if pressed {
                let b = children(view).compactMap { $0 as? RowButton }.first!
                b.highlight(true)
                precondition(b.isHighlighted)
            }
            view.displayIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: folder.appendingPathComponent(name + ".png"))
            window.contentView = nil
        }
        let key = prefs.order[0]
        let id = snap.group(prefs.order[0]).accounts[0].id
        let states: [(String, [Disclosure])] = [
            ("example-unflattened", []), ("pressed", []), ("inline", [.detail(key, "7d")]),
            ("nested", [.detail(key, "7d"), .account(key, "7d", id)]), ("wallet", [.wallet(key)]),
            ("used", [.detail(key, "7d")]),
            ("windows", [.detail(prefs.order[1], "7d")]),
            ("windows-dark", [.detail(prefs.order[1], "7d")]),
        ]
        for (name, open) in states {
            app.appearance = NSAppearance(named: name.hasSuffix("-dark") ? .darkAqua : .aqua)
            let panel = QuotaPanel { _ in }
            var p = prefs
            if name == "used" { p.perspective = .used }
            panel.display(p, snap, expanded: open, working: nil, message: nil, now: now)
            try save(panel.view, name, pressed: name == "pressed")
        }
        app.appearance = NSAppearance(named: .aqua)
        var refreshDemo = prefs
        refreshDemo.active = true
        refreshDemo.staleMinutes = 30
        let editor = SettingsWindow(
            prefs: refreshDemo, snapshot: snap, apply: { _ in }, discover: {},
            login: LoginItem(status: { .notRegistered }, set: { _ in }, openSettings: {}))
        for tab in 0...2 {
            editor.render(tab)
            let surface = editor.window!.contentView!
            editor.window!.contentView = nil
            try save(surface, "settings-\(tab)")
        }
        for dark in [false, true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let strip = Surface(frame: NSRect(x: 0, y: 0, width: 350, height: 112))
            strip.bg = .windowBackgroundColor
            for i in 0..<3 {
                for j in 0..<2 {
                    var p = prefs
                    p.order = Array(prefs.order.prefix(i + 1))
                    if j == 1 { p.perspective = .used }
                    let menu = Tray(prefs: p, data: snap, now: now)
                    let b = NSImageView(
                        frame: NSRect(
                            x: CGFloat(10 + j * 174), y: CGFloat(10 + i * 36), width: menu.width, height: 20)
                    )
                    b.imageScaling = .scaleNone
                    b.image = menu.image()
                    strip.addSubview(b)
                }
            }
            try save(strip, dark ? "menu-dark" : "menu")
        }
        print("PASS synthetic native views", states.count, tray.lines.map(\.text), tray.lines.map(\.pace))
    }
}
