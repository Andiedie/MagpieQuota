#if os(iOS)
import AppIntents
import WidgetKit
import Foundation

extension Notification.Name {
    static let quotaPaceRefresh = Notification.Name("fun.ssoo.quotapace.refresh")
}

struct SyncIntent: AppIntent {
    static var title: LocalizedStringResource = "同步 QuotaPace"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        _ = try? await Repository.shared.sync()
        WidgetCenter.shared.reloadAllTimelines()
        NotificationCenter.default.post(name: .quotaPaceRefresh, object: nil)
        return .result()
    }
}
#endif
