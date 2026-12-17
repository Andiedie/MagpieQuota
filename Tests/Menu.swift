import AppKit

// Only exercise our own windows, with synthetic preferences and no live sources.
@main @MainActor struct MenuCheck {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let board = Dashboard(prefs: Preferences(sources: [], order: []), snapshot: Snapshot(), persistent: false)
        defer { board.shutdown() }
        board.paint()
        func pump(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, let e = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
                app.sendEvent(e)
            }
        }
        func expect(_ condition: Bool, _ message: String) {
            if !condition {
                print("FAIL", message, "popover", board.popup?.isShown == true, "settings", settings().count)
                board.shutdown()
                exit(1)
            }
        }
        func settings() -> [NSWindow] { app.windows.filter { $0.title == "QuotaPace 设置" && $0.isVisible } }
        let button = board.item.button!
        let end = Date() + 5
        while !Dashboard.canAnchor(button.window?.frame ?? .zero), Date() < end { pump(0.04) }
        expect(Dashboard.canAnchor(button.window?.frame ?? .zero), "status item is ready")
        var click = 0
        func clickMenu() {
            click += 1
            let wasOpen = board.popup?.isShown == true
            let p = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: kind, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: button.window!.windowNumber,
                    context: nil, eventNumber: click, clickCount: 1, pressure: 1)!
                app.postEvent(event, atStart: false)
            }
            let deadline = Date() + 4
            while (board.popup?.isShown == true) == wasOpen && Date() < deadline { pump(0.05) }
            pump(0.12)
        }
        func gear() -> NSWindow {
            expect(board.popup?.isShown == true, "overview available before opening settings")
            let content = board.popup!.contentViewController!.view
            let control = content.subviews.compactMap { $0 as? NSButton }.first { $0.title == "设置" }!
            control.performClick(nil)
            let deadline = Date() + 4
            while settings().first?.isKeyWindow != true && Date() < deadline { pump(0.05) }
            pump(0.5)
            expect(settings().count == 1 && board.popup?.isShown != true, "gear opens one settings window alone")
            return settings()[0]
        }
        func eye(_ title: String) -> NSButton {
            let header = board.popup!.contentViewController!.view.subviews.compactMap { $0 as? NSButton }
            let button = header.first { $0.accessibilityLabel() == title }
            expect(button?.toolTip == title, "email visibility on the mounted popover: " + title)
            return button!
        }
        clickMenu()
        expect(board.popup?.isShown == true && settings().isEmpty, "first click only opens overview")
        eye("隐藏邮箱").performClick(nil)
        board.handle(.toggle(.calendar))
        _ = eye("显示邮箱")
        let calendar = board.popup
        clickMenu()
        clickMenu()
        expect(board.popup !== calendar && board.expanded.isEmpty, "closing the calendar creates a fresh overview")
        _ = eye("显示邮箱")
        let editor = gear()
        clickMenu()
        expect(board.popup?.isShown == true && settings().isEmpty, "menu click after settings only shows overview")
        eye("显示邮箱").performClick(nil)
        _ = eye("隐藏邮箱")
        expect(gear() === editor, "opening settings again preserves the editor")
        let close = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.windowNumber, context: nil,
            characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        expect(editor.performKeyEquivalent(with: close), "Command-W closes the settings window")
        pump(0.12)
        expect(settings().isEmpty, "keyboard close returns to the menu bar")
        pump(0.12)
        clickMenu()
        expect(board.popup?.isShown == true && settings().isEmpty, "closed settings stay closed")
        clickMenu()
        expect(board.popup?.isShown != true && settings().isEmpty, "no extra windows remain")
        print("PASS menu clicks, temporary email visibility, settings exclusivity, editor reuse, close and reopen")
    }
}
