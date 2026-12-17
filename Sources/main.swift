import AppKit

@MainActor final class App: NSObject, NSApplicationDelegate {
    private var dashboard: Dashboard?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let prefs = Preferences.load()
        var cached: Snapshot = Storage.load("snapshot") ?? Snapshot()
        let ids = Set(prefs.sources.map(\.id))
        for id in Set(cached.catalog.keys).union(cached.groups.values.map(\.source)).subtracting(ids) {
            cached.purge(id)
        }
        let board = Dashboard(prefs: prefs, snapshot: cached)
        dashboard = board
        board.start()
        if CommandLine.arguments.contains("--settings") {
            board.settings()
        } else if CommandLine.arguments.contains("--show") {
            board.showPanel()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dashboard?.showPanel()
        return false
    }
    func applicationWillTerminate(_ notification: Notification) { dashboard?.shutdown() }
}
// The terminal route must exit before constructing NSApplication or starting its timers.
if CommandLine.arguments.dropFirst().first == "--cli" {
    let arguments = Array(CommandLine.arguments.dropFirst(2))
    Task.detached { exit(await QuotaCommand.main(arguments)) }
    dispatchMain()
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = App()
    app.setActivationPolicy(.accessory)
    let bar = NSMenu()
    let edit = NSMenu(title: "编辑")
    for (name, selector, key) in [
        ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
        edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
    }
    let item = NSMenuItem()
    item.submenu = edit
    bar.addItem(item)
    app.mainMenu = bar
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
