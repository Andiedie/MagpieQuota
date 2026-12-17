import AppKit

// Capture only our own views. No screen capture, desktop automation, or accessibility permission.
func render(_ view: NSView, to url: URL) throws {
    let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.backgroundColor = .windowBackgroundColor
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let rect = view.bounds
    guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { throw ReadError("no bitmap") }
    view.cacheDisplay(in: rect, to: rep)
    guard let bytes = rep.representation(using: .png, properties: [:]) else { throw ReadError("no png") }
    try bytes.write(to: url)
    window.contentView = nil
}
@main struct Render {
    static func main() throws {
        let _ = NSApplication.shared
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath: args[1], isDirectory: true)
        let prefs = Preferences.load()
        guard let snap: Snapshot = Storage.load("snapshot") else {
            throw ReadError("Requires an existing snapshot")
        }
        let now = Date()
        let tray = Tray(prefs: prefs, data: snap, now: now)
        let board = Surface(frame: NSRect(x: 0, y: 0, width: 360, height: 72))
        board.bg = .windowBackgroundColor
        let icon = NSImageView(frame: NSRect(x: 10, y: 7, width: tray.width, height: 20))
        icon.image = tray.image()
        icon.contentTintColor = .labelColor
        board.addSubview(icon)
        try render(board, to: dir.appendingPathComponent("tray.png"))
        let app = NSApplication.shared
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let openai = prefs.selected.first(where: { $0.hasSuffix("|codex") }) ?? ""
            let claude = prefs.selected.first(where: { $0.hasSuffix("|claude") }) ?? ""
            let cases: [[Disclosure]] = [
                [], [.provider(openai)], [.provider(openai), .provider(claude)], [.provider(claude)], [],
            ]
            for (i, rows) in cases.enumerated() {
                let panel = QuotaPanel { _ in }
                var viewPrefs = prefs
                if i == 4 { viewPrefs.perspective = .used }
                panel.display(viewPrefs, snap, expanded: rows, working: nil, message: nil)
                try render(panel.view, to: dir.appendingPathComponent("\(mode)-\(i).png"))
            }
        }
        app.appearance = NSAppearance(named: .aqua)
        let editor = SettingsWindow(prefs: prefs, snapshot: snap, apply: { _ in }, discover: {})
        for i in 0...2 {
            editor.render(i)
            if let v = editor.window?.contentView {
                try render(v, to: dir.appendingPathComponent("settings-\(i).png"))
                editor.window?.contentView = v
            }
        }
        var timings = [Double]()
        for _ in 0..<100 {
            autoreleasepool {
                let start = ProcessInfo.processInfo.systemUptime
                let panel = QuotaPanel { _ in }
                panel.display(prefs, snap, expanded: [], working: nil, message: nil)
                panel.view.layoutSubtreeIfNeeded()
                timings.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
        }
        print("100 warm panel builds ms p50", timings.sorted()[49], "p95", timings.sorted()[94])
        print("menu", tray.tooltip)
    }
}