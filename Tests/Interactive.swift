import AppKit
import QuartzCore

// Exercise only this process's own AppKit windows and controls. No input event injection.
@main struct Interactive {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let runner = Runner()
        app.delegate = runner
        withExtendedLifetime(runner) { app.run() }
    }
}
@MainActor final class Runner: NSObject, NSApplicationDelegate {
    private func verify(_ value: Bool, _ text: String) {
        if !value {
            print("FAIL", text)
            exit(1)
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.run() }
    }
    private func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    private func exerciseThreshold() {
        var settings = Preferences.initial(rules: [:])
        settings.active = true
        let editor = SettingsWindow(prefs: settings, snapshot: Snapshot(), apply: { settings = $0 }, discover: {})
        editor.render(2)
        editor.showWindow(self)
        guard let window = editor.window else { exit(1) }
        defer { editor.close() }
        func selectCustom() -> (NSTextField, NSButton, NSButton) {
            let picker = all(window.contentView!).compactMap { $0 as? Choice }.first { $0.toolTip == "读数过旧阈值" }!
            picker.selectItem(withTitle: "自定义…")
            picker.choose()
            RunLoop.main.run(until: Date() + 0.4)
            guard let sheet = window.attachedSheet else {
                print("FAIL missing threshold sheet")
                exit(1)
            }
            let fields = all(sheet.contentView!)
            return (
                fields.compactMap { $0 as? NSTextField }.first { $0.isEditable }!,
                fields.compactMap { $0 as? NSButton }.first { $0.title == "确定" }!,
                fields.compactMap { $0 as? NSButton }.first { $0.title == "取消" }!
            )
        }
        let (field, confirm, _) = selectCustom()
        for value in ["", "0", "4.5", "1441", "1", "1440", "37"] {
            field.stringValue = value
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            verify(confirm.isEnabled == ["1", "1440", "37"].contains(value), "custom minute validation")
        }
        confirm.performClick(nil)
        RunLoop.main.run(until: Date() + 0.4)
        verify(settings.staleMinutes == 37 && settings.minutes == 5, "applying custom threshold")
        let (other, _, cancel) = selectCustom()
        other.stringValue = "60"
        cancel.performClick(nil)
        RunLoop.main.run(until: Date() + 0.4)
        verify(settings.staleMinutes == 37 && window.attachedSheet == nil, "cancelling preserves threshold")
        print("PASS threshold sheet validation, save and cancel")
    }
    private func run() {
        guard let snap: Snapshot = Storage.load("snapshot") else {
            print("no snapshot")
            exit(1)
        }
        var prefs = Preferences.load()
        prefs.fable.removeAll()
        let board = Dashboard(prefs: prefs, snapshot: snap, persistent: false)
        board.paint()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.exercise(board, prefs) }
    }
    private func exercise(_ board: Dashboard, _ prefs: Preferences) {
        let initial = board.paintCount
        for _ in 0..<100 { board.paint() }
        verify(board.paintCount == initial, "unchanged tray redrew")
        guard let button = board.item.button else { exit(1) }
        print("button", button.bounds, "image", button.image?.size as Any, "redraws", board.paintCount - initial)
        print(
            "status", button.window?.isVisible as Any, button.window?.frame as Any, button.action as Any,
            button.isEnabled)
        if CommandLine.arguments.count > 2, let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) {
            button.cacheDisplay(in: button.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        button.performClick(nil)
        RunLoop.main.run(until: Date() + 0.12)
        guard let pop = board.popup, let panel = pop.contentViewController as? QuotaPanel, pop.isShown else {
            print("popover did not open")
            exit(1)
        }
        // Exercise both activation paths. An accessory can remain inactive while its popover is visible.
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        RunLoop.main.run(until: Date() + 0.06)
        verify(board.popup == nil && !pop.isShown, "losing app focus dismisses the popover")
        button.performClick(nil)
        RunLoop.main.run(until: Date() + 0.06)
        verify(board.popup === pop && pop.isShown, "click restores the closed panel")
        let workspace = NSWorkspace.shared.notificationCenter
        if let other = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }) {
            workspace.post(
                name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: other])
            verify(board.popup == nil, "other foreground app closes even if status item never became key")
            button.performClick(nil)
        }
        workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
        verify(board.popup == nil, "space switch closes overview")
        button.performClick(nil)
        button.performClick(nil)
        verify(board.popup == nil, "second menu click closes")
        button.performClick(nil)
        RunLoop.main.run(until: Date() + 0.06)
        verify(board.popup === pop && pop.isShown, "panel reusable after repeated focus changes")
        let esc = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.view.window!.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false,
            keyCode: 53)!
        NSApp.sendEvent(esc)
        RunLoop.main.run(until: Date() + 0.05)
        verify(board.popup == nil, "escape dismisses the active popover")
        button.performClick(nil)
        RunLoop.main.run(until: Date() + 0.06)
        verify(board.popup === pop && pop.isShown, "reopen after escape")
        print("PASS dismiss on focus loss, app switch, Space, repeated click and escape")
        let root = panel.view
        func checkBackdrop() {
            guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                print("FAIL cannot inspect mounted panel")
                exit(1)
            }
            root.cacheDisplay(in: root.bounds, to: bitmap)
            let inset = Int(7 * CGFloat(bitmap.pixelsWide) / root.bounds.width)
            for y in [bitmap.pixelsHigh / 2, bitmap.pixelsHigh - 3 * inset] {
                let coverage = bitmap.colorAt(x: inset, y: y)?.alphaComponent ?? 0
                verify(coverage > 0.99, "mounted header and scrolling content shield the backdrop")
            }
        }
        func checkPlacement() {
            guard let frame = root.window?.frame else {
                print("window missing")
                exit(1)
            }
            print("panel frame", frame, "target", panel.preferredContentSize, "actual", root.bounds.size)
            verify(
                frame.height >= panel.preferredContentSize.height
                    && root.bounds.height == panel.preferredContentSize.height, "window fits current route")
            verify(NSScreen.screens.contains { $0.frame.contains(frame) }, "popover must fit inside one display")
            checkBackdrop()
        }
        checkPlacement()
        func tap(_ name: String) {
            guard
                let b = all(root).compactMap({ $0 as? TapButton }).first(where: {
                    $0.toolTip?.hasPrefix(name) == true || $0.title == name
                })
            else {
                print("FAIL missing", name)
                exit(1)
            }
            b.scrollToVisible(b.bounds)
            root.layoutSubtreeIfNeeded()
            let p = NSPoint(x: b.bounds.midX, y: b.bounds.midY)
            let hit = root.hitTest(b.convert(p, to: root.superview))
            verify(hit === b, "hit test " + name)
            b.performClick(nil)
            RunLoop.main.run(until: Date() + 0.25)
            checkPlacement()
        }
        func titles() -> [String] { all(root).compactMap { ($0 as? NSTextField)?.stringValue } }
        guard let key = prefs.selected.first(where: { $0.hasSuffix("|codex") }),
            let claude = prefs.selected.first(where: { $0.hasSuffix("|claude") }),
            let first = board.data.group(key).accounts.first
        else { exit(1) }
        guard
            let row = all(root).compactMap({ $0 as? RowButton }).first(where: {
                $0.toolTip?.hasPrefix("Codex · ") == true
            })
        else { exit(1) }
        let refresh = row.excluded!
        func move(_ p: NSPoint) {
            let e = NSEvent.mouseEvent(
                with: .mouseMoved, location: row.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: row.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            row.mouseMoved(with: e)
        }
        move(NSPoint(x: row.bounds.maxX - 6, y: row.bounds.midY))
        verify(row.hovering, "hover covers right end of progress bar")
        move(refresh.convert(NSPoint(x: 14, y: 14), to: row))
        verify(!row.hovering, "refresh excluded from hover")
        func hover(_ b: TapButton) {
            let point = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
            let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: b.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            b.mouseMoved(with: event)
            verify(b.hovering, "button hover")
            b.mouseExited(with: event)
            verify(!b.hovering, "button hover clears")
        }
        hover(refresh as! TapButton)
        for title in ["全部刷新", "设置"] {
            hover(all(root).compactMap { $0 as? TapButton }.first { $0.title == title }!)
        }
        verify(
            !all(root).compactMap { $0 as? NSButton }.contains { $0.title == "读图说明" || $0.toolTip == "返回" },
            "no help or back")
        func checkAccountList(_ key: String, _ window: String) {
            verify(!titles().contains { $0.contains("上限内") || $0 == "账号明细" }, "no redundant list headings")
            let meters = all(root).compactMap { $0 as? Meter }
            let rows = all(root).compactMap { $0 as? RowButton }.filter { b in
                board.data.group(key).accounts.contains { a in b.toolTip?.hasPrefix(a.alias + " · ") == true }
            }
            let list = all(root).compactMap { $0 as? NSScrollView }.first!
            let visible = list.documentVisibleRect
            print(
                "list", board.data.group(key).provider, window, "visible rows",
                rows.filter { visible.contains($0.frame) }.count, "of", rows.count, "viewport", visible, "last",
                rows.last?.frame as Any)
            verify(rows.count == board.data.group(key).accounts.count, "all accounts visible in the list")
            for row in rows {
                let bars = meters.filter { row.frame.contains($0.frame) }
                let account = board.data.group(key).accounts.first {
                    row.toolTip?.hasPrefix($0.alias + " · ") == true
                }!
                let keys = ["5h", "7d", "fable/7d"].filter { account.windows[$0] != nil }
                verify(bars.compactMap(\.windowKey) == keys, "one meter per reported allowance")
                verify(
                    bars.allSatisfy { !row.excluded!.frame.intersects($0.frame) }, "account meter clear of refresh"
                )
                if rows.count <= 7 && (root.window?.screen?.visibleFrame.height ?? 0) > 850 {
                    verify(
                        visible.contains(row.frame), "fit up to seven accounts without scrolling on this display")
                    let plan = account.planSummary(board.data.group(key).provider)
                    let badge = row.superview!.subviews.compactMap { $0 as? NSTextField }.first {
                        row.frame.contains($0.frame) && $0.stringValue == plan
                    }!
                    let badgeCenter = NSPoint(x: badge.bounds.midX, y: badge.bounds.midY)
                    verify(root.hitTest(badge.convert(badgeCenter, to: root.superview)) === row,
                        "clicking a plan toggles the same account")
                    for bar in bars {
                        let hit = root.hitTest(
                            bar.convert(NSPoint(x: bar.bounds.midX, y: bar.bounds.midY), to: root.superview))
                        verify(hit === row, "clicking the meter toggles its own row")
                    }
                    let reload = row.excluded!
                    let target = root.hitTest(reload.convert(NSPoint(x: 14, y: 14), to: root.superview))
                    verify(target === reload, "individual refresh remains clickable")
                }
            }
        }
        tap("Codex · ")
        checkAccountList(key, "7d")
        verify(
            board.expanded == [.detail(key, "7d")] && titles().contains("Claude") && titles().contains("QuotaPace"),
            "provider stays inline")
        tap(first.alias + " · ")
        verify(titles().contains("通用倍率") && board.expanded.last == .account(key, "7d", first.id), "inline account")
        tap(first.alias + " · ")
        verify(!titles().contains("通用倍率"), "account collapses")
        tap("查看 OpenAI")
        verify(
            board.expanded.last == .wallet(key) && board.expanded.contains(.detail(key, "7d"))
                && titles().filter { $0 == first.alias }.count >= 2 && titles().contains("重置卡"),
            "wallet opens alongside account list")
        tap("查看 OpenAI")
        tap("Codex · ")
        tap("Claude · 通用 · ")
        verify(board.expanded.count == 1, "Claude expands")
        checkAccountList(claude, "7d")
        tap("Claude · 通用 · ")
        guard
            all(root).compactMap({ $0 as? RowButton }).first(where: {
                $0.toolTip?.hasPrefix("Claude · Fable · ") == true
            }) != nil
        else {
            print("Fable missing")
            exit(1)
        }
        tap("Claude · Fable · ")
        verify(board.expanded.last == .detail(claude, "fable/7d"), "Fable inline")
        checkAccountList(claude, "fable/7d")
        root.layoutSubtreeIfNeeded()
        guard let scroll = all(root).compactMap({ $0 as? NSScrollView }).first, let doc = scroll.documentView
        else { exit(1) }
        verify(scroll.scrollerStyle == .overlay, "overlay style")
        doc.scrollToVisible(NSRect(x: 1, y: doc.bounds.maxY - 2, width: 10, height: 2))
        verify(scroll.documentVisibleRect.maxY >= doc.bounds.maxY - 1, "last recovery visible")
        tap("Claude · Fable · ")
        verify(board.expanded.isEmpty, "all providers collapse")
        tap("Gemini · ")
        guard let gemini = prefs.selected.first(where: { family(board.data.group($0).provider) == "gemini" })
        else { exit(1) }
        verify(board.expanded.contains(.detail(gemini, "7d")), "Gemini expands")
        checkAccountList(gemini, "7d")
        tap("Gemini · ")
        verify(board.expanded.isEmpty, "last provider collapses")
        verify(pop.contentSize == panel.preferredContentSize, "popover size")
        print("PASS AppKit hover, independent disclosures, account details, scrolling, placement")
        let control = all(root).compactMap { $0 as? TapButton }.first { $0.title == "全部刷新" }!
        pop.close()
        board.showPanel()
        verify(
            board.popup?.contentViewController === panel && control.window != nil,
            "quick reopen reuses mounted controls")
        board.popup?.close()
        var next = prefs
        next.minutes = 15
        board.configure(next)
        board.showPanel()
        verify(
            board.popup?.contentViewController !== panel && board.prefs.minutes == 15,
            "no reuse after settings change")
        verify(
            !all(board.popup!.contentViewController!.view).contains { $0 is Choice }, "no interval picker in popup"
        )
        board.popup?.close()
        board.configure(prefs)
        let n = Int(CommandLine.arguments.dropFirst().first ?? "1") ?? 1
        var samples = [Double]()
        for _ in 0..<n {
            autoreleasepool {
                let start = CACurrentMediaTime()
                board.showPanel()
                guard let p = board.popup, p.isShown, let win = p.contentViewController?.view.window else {
                    print("missing window")
                    exit(1)
                }
                win.displayIfNeeded()
                CATransaction.flush()
                samples.append((CACurrentMediaTime() - start) * 1000)
                p.close()
            }
        }
        print(
            "open until window draw submission in ms", samples.count, "first after invalidation", samples[0],
            "p50", samples.sorted()[max(0, n / 2 - 1)],
            "p95", samples.sorted()[Int(ceil(Double(n) * 0.95)) - 1])
        board.shutdown()
        exerciseThreshold()
        NSApp.terminate(nil)
    }
}
