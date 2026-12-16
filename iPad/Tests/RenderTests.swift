import XCTest
import SwiftUI
import UIKit
@testable import QuotaPace

private actor TestService {
    static let input = ["Demo", "aB3!"].joined(separator: "-")
    private var detailStatus = 200
    private(set) var requests = 0
    func setDetailStatus(_ status: Int) { detailStatus = status }

    func reply(_ request: URLRequest) throws -> (Data, Int) {
        requests += 1
        let path = try XCTUnwrap(request.url?.path)
        if path != "/v1/pair" {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        }
        let body: String
        switch path {
        case "/v1/pair":
            let data = try XCTUnwrap(request.httpBody)
            let fields = try JSONDecoder().decode([String: String].self, from: data)
            guard fields == ["device": "iPad", "token": Self.input] else { return (data, 401) }
            body = #"{"token":"fixture","serviceId":"testing","scopes":["summary","detail","wallet"],"deviceId":"test-ipad"}"#
        case "/v1/summary":
            body = #"{"schemaVersion":1,"revision":"a","generatedAt":"2026-01-01T10:00:00Z","pools":[{"id":"codex","label":"Codex","period":"7d","usedPct":28,"expectedUsedPct":92,"paceUsedPp":-64,"observedAt":"2026-01-01T09:55:00Z","nextResetAt":"2026-01-02T17:00:00Z","recoveryPp":12,"status":"ok"}]}"#
        case "/v1/pools/codex":
            if detailStatus != 200 { return (Data(), detailStatus) }
            body = #"{"id":"codex","label":"Codex","accounts":[{"label":"账号 0001","email":"long.account.name.for.testing.wrapping.in.split.screen@example.org","plan":"team-premium-enterprise-extended","windows":[{"period":"7d","usedPct":28,"rawUsedPct":28,"capPct":100,"weight":2,"expectedUsedPct":92,"resetAt":"2026-01-02T17:00:00Z","estimated":false}]}],"wallet":{"credits":0,"expiries":[null]}}"#
        case "/v1/forecast":
            body = #"{"events":[{"id":"codex","at":"2026-01-02T17:00:00Z","recoveryPp":12,"afterUsedPct":16}]}"#
        default: return (Data(), 404)
        }
        return (Data(body.utf8), 200)
    }
}

@MainActor final class RenderTests: XCTestCase {
    private func render<Content: View>(_ content: Content, width: CGFloat, name: String,
                                       scheme: ColorScheme = .light) throws -> UIImage {
        let view = content.frame(width: width).background(scheme == .dark ? Color.black : Color.white)
            .environment(\.colorScheme, scheme)
            .environment(\.horizontalSizeClass, width < 600 ? .compact : .regular)
            .environment(\.locale, Locale(identifier: "zh_CN"))
        let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
        XCTAssertEqual(image.size.width, width, accuracy: 1)
        try save(image, name: name)
        return image
    }

    private func save(_ image: @autoclosure () -> UIImage, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["QUOTAPACE_TEST_IMAGES"] else { return }
        let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
        try XCTUnwrap(image().pngData()).write(to: file)
    }

    private func capture(_ view: UIView, name: String) throws {
        try save(UIGraphicsImageRenderer(bounds: view.bounds).image { context in
            view.layer.render(in: context.cgContext)
        }, name: name)
    }

    // SwiftUI installs native controls only after the host joins a window.
    private func mount(_ controller: UIViewController, width: CGFloat, height: CGFloat) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        return window
    }

    private func temporaryStore() throws -> SharedStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return SharedStore(directory: directory, vault: MemoryVault())
    }

    func testSettingsConflictAndReadOnly() async throws {
        let store = try temporaryStore()
        let session = Session(id: UUID(), base: try Endpoint.base("https://example.invalid"), serviceId: "test",
                              token: "fixture", scopes: ["summary", "detail"])
        try store.replace(with: session)
        let client = Client { request in
            XCTAssertEqual(request.url?.path, "/v1/settings")
            return (Data(#"{"revision":"rev:x","sources":[{"id":"gateway","name":"Demo","url":"https://gateway.invalid","prefix":"team","enabled":true,"providers":["claude","codex"],"hasKey":true}],"geminiEnabled":true,"refresh":{"staleMinutes":30},"extra":0}"#.utf8), request.httpMethod == "POST" ? 409 : 200)
        }
        let model = Dashboard(store: store, repo: Repository(store: store, client: client))
        model.route = .pool(.claude)
        model.openSettings()
        XCTAssertEqual(model.route, .settings)
        let editor = SettingsController()
        await editor.load(model)
        let config = try XCTUnwrap(editor.value)
        XCTAssertTrue(config.geminiEnabled)
        XCTAssertEqual(config.staleMinutes, 30)
        for width: CGFloat in [272, 640] {
            let refresh = RefreshSettings(settings: config).environmentObject(model).environmentObject(editor)
                .frame(width: width)
            let controller = UIHostingController(rootView: refresh)
            let size = controller.sizeThatFits(in: CGSize(width: width, height: 820))
            XCTAssertEqual(size.width, width, accuracy: 1)
            XCTAssertGreaterThan(size.height, 100)
        }
        let saved = await editor.apply(.refresh(17), model: model)
        XCTAssertFalse(saved)
        XCTAssertEqual(editor.value?.revision, "rev:x")
        XCTAssertTrue(editor.notice?.contains("重新载入") == true)
        let denied = Dashboard(store: store, repo: Repository(store: store, client: Client { _ in (Data(), 403) }))
        await editor.load(denied)
        XCTAssertNil(editor.value)
        XCTAssertEqual(editor.notice, ServiceError.readOnly.localizedDescription)
        XCTAssertEqual(denied.session?.id, session.id)
        model.closeSettings()
        XCTAssertEqual(model.route, .pool(.claude))
        for width: CGFloat in [320, 1180] {
            let controller = UIHostingController(rootView: SettingsView(model: model, mode: .constant(.left)))
            controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 820)
            controller.view.layoutIfNeeded()
            XCTAssertGreaterThan(controller.sizeThatFits(in: controller.view.bounds.size).height, 0)
        }
    }

    func testDeviceSettingsRestoresAndChangesPerspective() throws {
        let store = try temporaryStore()
        let session = Session(id: UUID(), base: try Endpoint.base("https://example.invalid/team"),
                              serviceId: "test", token: "fixture", scopes: ["summary"])
        try store.replace(with: session)
        let model = Dashboard(store: store, repo: Repository(store: store, client: Client { _ in
            XCTFail("Local settings must not write to the server")
            throw ServiceError.unavailable
        }))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("剩余", forKey: "perspective")
        let mode = AppStorage(wrappedValue: Mode.used, "perspective", store: defaults)
        let view = DeviceSettings(model: model, mode: mode.projectedValue).defaultAppStorage(defaults)
        func segment(in view: UIView) -> UISegmentedControl? {
            if let control = view as? UISegmentedControl { return control }
            for child in view.subviews {
                if let control = segment(in: child) { return control }
            }
            return nil
        }
        for width: CGFloat in [320, 820] {
            let controller = UIHostingController(rootView: view)
            let window = mount(controller, width: width, height: 680)
            defer { window.isHidden = true }
            let control = try XCTUnwrap(segment(in: controller.view))
            let frame = control.convert(control.bounds, to: controller.view)
            XCTAssertTrue(controller.view.bounds.contains(frame))
            XCTAssertGreaterThan(frame.width, 100)
            XCTAssertEqual(control.titleForSegment(at: 0), "已用")
            XCTAssertEqual(control.titleForSegment(at: 1), "剩余")
            XCTAssertEqual(control.selectedSegmentIndex, 1)
            try capture(controller.view, name: "settings-\(Int(width))")
        }
        mode.projectedValue.wrappedValue = .used
        XCTAssertEqual(defaults.string(forKey: "perspective"), "已用")
        model.disconnect()
        XCTAssertEqual(defaults.string(forKey: "perspective"), "已用")
    }

    func testConnectionViewAfterRejectedToken() async throws {
        let store = try temporaryStore()
        let service = TestService()
        let client = Client { request in try await service.reply(request) }
        let model = Dashboard(store: store, repo: Repository(store: store, client: client))
        await model.connect(address: "https://example.invalid", token: "wrong-token")
        XCTAssertEqual(model.message, ServiceError.rejectedToken.localizedDescription)
        XCTAssertNil(model.session)
        XCTAssertNil(try store.session())
        XCTAssertFalse(model.busy)
    }

    func testConnectionFormLayout() throws {
        let store = try temporaryStore()
        let repo = Repository(store: store, client: Client { _ in throw ServiceError.unavailable })
        let model = Dashboard(store: store, repo: repo)
        model.message = ServiceError.rejectedToken.localizedDescription
        for width: CGFloat in [320, 700] {
            let view = UIHostingController(rootView: ConnectionView(model: model))
            let window = mount(view, width: width, height: 850)
            defer { window.isHidden = true }
            XCTAssertGreaterThan(view.sizeThatFits(in: view.view.bounds.size).height, 0)
            try capture(view.view, name: "connection-\(Int(width))")
        }
    }

    func testOverviewLoadsAllProvidersForSidebar() async throws {
        let store = try temporaryStore()
        let session = Session(id: UUID(), base: try Endpoint.base("https://example.invalid"), serviceId: "test",
                              token: "fixture", scopes: ["summary", "detail", "wallet"])
        try store.replace(with: session)
        let client = Client { request in
            let body: String
            switch request.url?.path {
            case "/v1/summary":
                body = #"""
                {"schemaVersion":1,"revision":"b","generatedAt":"2026-01-01T10:00:00Z","pools":[
                  {"id":"claude","label":"Claude","period":"7d","usedPct":56,"expectedUsedPct":42,"paceUsedPp":14,"status":"ok","observedAt":"2026-01-01T09:55:00Z","nextResetAt":"2026-01-01T17:00:00Z","recoveryPp":17},
                  {"id":"codex","label":"Codex","period":"7d","usedPct":20,"expectedUsedPct":44,"paceUsedPp":-24,"status":"estimated","observedAt":"2026-01-01T09:59:30Z"},
                  {"id":"gemini","label":"Gemini","period":"7d","status":"missing"}]}
                """#
            case "/v1/pools/claude":
                body = #"{"id":"claude","label":"Claude","accounts":[],"fable":{"usedPct":36,"expectedUsedPct":58,"paceUsedPp":-22},"usableFablePct":22}"#
            case "/v1/pools/codex":
                body = #"{"id":"codex","label":"Codex","accounts":[],"wallet":{"credits":42,"expiries":[null]}}"#
            case "/v1/pools/gemini": body = #"{"id":"gemini","label":"Gemini","accounts":[]}"#
            case "/v1/forecast":
                body = #"{"events":[{"id":"claude","at":"2026-01-01T17:00:00Z","recoveryPp":17},{"id":"codex","at":"2026-01-02T12:00:00Z"}]}"#
            default: throw ServiceError.unavailable
            }
            return (Data(body.utf8), 200)
        }
        let model = Dashboard(store: store, repo: Repository(store: store, client: client))
        await model.sync()
        XCTAssertEqual(model.details[.claude]?.fable?.usedPct, 36)
        XCTAssertEqual(model.details[.codex]?.wallet?.credits, 42)
        model.route = .fable
        XCTAssertEqual(model.selection, .claude)
        model.route = .wallet
        XCTAssertEqual(model.selection, .codex)
        let now = try XCTUnwrap(model.snapshot?.summary.generatedAt)
        for mode in Mode.allCases {
            for width: CGFloat in [300, 355, 410] {
                let size: DynamicTypeSize = width == 355 ? .accessibility2 : .large
                let content = OverviewContent(model: model, mode: mode, now: now)
                    .environment(\.dynamicTypeSize, size)
                let image = try render(content, width: width, name: "overview-\(mode)-\(Int(width))",
                                       scheme: mode == .used ? .light : .dark)
                XCTAssertGreaterThan(image.size.height, 250)
            }
        }
    }

    func testLocalRemovalAndReconnect() async throws {
        let store = try temporaryStore()
        let service = TestService()
        let client = Client { request in try await service.reply(request) }
        let repo = Repository(store: store, client: client)
        let model = Dashboard(store: store, repo: repo)
        let address = "https://example.invalid"
        await model.connect(address: address, token: TestService.input)
        let original = try XCTUnwrap(model.session?.id)
        let cache = try XCTUnwrap(store.directory).appendingPathComponent("summary.json")
        let saved = try Data(contentsOf: cache)
        let requestsBefore = await service.requests
        model.route = .wallet
        model.expanded.insert("row")
        model.openSettings()
        await model.connect(address: "https://another.invalid", token: TestService.input)
        model.closeSettings()
        XCTAssertEqual(model.route, .wallet)
        XCTAssertEqual(try store.session()?.id, original)
        XCTAssertEqual(try Data(contentsOf: cache), saved)
        XCTAssertNotNil(model.details[.codex]?.wallet)
        XCTAssertNotNil(model.forecast)
        XCTAssertTrue(model.expanded.contains("row"))

        model.openSettings()
        model.disconnect()
        XCTAssertNil(try store.session())
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertNil(Dashboard(store: store, repo: repo).session)
        XCTAssertNil(model.session)
        XCTAssertNil(model.snapshot)
        XCTAssertNil(model.forecast)
        XCTAssertTrue(model.details.isEmpty && model.expanded.isEmpty)
        XCTAssertEqual(model.route, .overview)
        let requestsAfter = await service.requests
        XCTAssertEqual(requestsAfter, requestsBefore)
        await model.connect(address: address, token: TestService.input)
        XCTAssertNotEqual(try XCTUnwrap(model.session?.id), original)
        XCTAssertEqual(model.selection, .codex)
    }

    func testConnectToRevocation() async throws {
        let store = try temporaryStore()
        let service = TestService()
        let client = Client { request in try await service.reply(request) }
        let repo = Repository(store: store, client: client)
        let model = Dashboard(store: store, repo: repo)
        await model.connect(address: "https://example.invalid", token: " \(TestService.input)\n")
        XCTAssertEqual(try store.session()?.token, "fixture")
        XCTAssertEqual(Dashboard(store: store, repo: repo).session?.id, model.session?.id)
        let pool = try XCTUnwrap(model.pools.first)
        XCTAssertEqual(model.selection, .codex)
        XCTAssertEqual(model.details[.codex]?.accounts.first?.windows.first?.usedPct, 28)
        XCTAssertEqual(model.details[.codex]?.wallet?.credits, 0)
        XCTAssertEqual(model.forecast?.events.first?.recoveryPp, 12)
        let generated = try XCTUnwrap(model.snapshot?.summary.generatedAt)
        for mode in Mode.allCases {
            let list = EventsView(model: model, mode: mode, now: generated).frame(width: 250)
            let image = try XCTUnwrap(ImageRenderer(content: list).uiImage)
            XCTAssertGreaterThanOrEqual(image.size.height, 44)
        }
        XCTAssertEqual(model.details[.codex]?.accounts.first?.displayName,
                       "long.account.name.for.testing.wrapping.in.split.screen@example.org")
        model.expanded.insert("codex/0/账号 0001")
        for width: CGFloat in [320, 580, 625, 834] {
            let detail = DetailContent(model: model, pool: pool, mode: .left, wide: width >= 625, now: generated)
            let image = try render(detail, width: width, name: "detail-\(Int(width))", scheme: width == 580 ? .dark : .light)
            XCTAssertGreaterThan(image.size.height, 200)
        }
        await service.setDetailStatus(403)
        await model.sync()
        XCTAssertNil(model.details[.codex])
        XCTAssertNotNil(model.session)
        XCTAssertNotNil(model.snapshot)
        await service.setDetailStatus(401)
        await model.sync()
        XCTAssertNil(model.session)
        XCTAssertEqual(model.message, ServiceError.expired.localizedDescription)
        XCTAssertNil(model.forecast)
        XCTAssertNil(store.snapshot())
        XCTAssertNil(try store.session())
    }

    func testBrandAssetsAndTitle() throws {
        for asset in ["QuotaPaceLogo"] + Provider.allCases.map(\.rawValue) {
            XCTAssertNotNil(UIImage(named: asset))
        }
        for appearance in [ColorScheme.light, .dark] {
            let brand = BrandTitle().environment(\.colorScheme, appearance)
            let image = try XCTUnwrap(ImageRenderer(content: brand).uiImage)
            XCTAssertGreaterThan(image.size.width, image.size.height)
        }
    }

    func testFableSeparatesQuotaFromPace() throws {
        let detail = try Wire.decode(Details.self, Data(#"{"id":"claude","label":"Claude","accounts":[],"fable":{"usedPct":28,"expectedUsedPct":54,"paceUsedPp":-26,"recoveryPp":17},"usableFablePct":22}"#.utf8))
        for mode in Mode.allCases {
            for width: CGFloat in [220, 410] {
                let view = FableReading(detail: detail, mode: mode, estimated: false).frame(width: width)
                let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
                XCTAssertGreaterThan(image.size.height, 50)
            }
        }
    }

    func testProviderLayouts() throws {
        let pool = Pool(id: .claude, label: "Claude", period: "7d", usedPct: 72, expectedUsedPct: 58,
                        paceUsedPp: 14, nextResetAt: Date().addingTimeInterval(3600), recoveryPp: 47,
                        status: .ok, reason: nil, observedAt: Date(), checkedAt: Date())
        for mode in Mode.allCases {
            for layout in [PoolLayout.small, .medium, .large, .sidebar] {
                let view = PoolRow(pool: pool, mode: mode, now: Date(), layout: layout)
                let image = try render(view, width: layout == .small ? 138 : 310,
                                       name: "row-\(layout)-\(mode)", scheme: mode == .used ? .light : .dark)
                XCTAssertLessThanOrEqual(image.size.height, layout == .medium ? 42 : 140)
            }
        }
    }
}
