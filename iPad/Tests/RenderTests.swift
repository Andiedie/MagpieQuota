import XCTest
import SwiftUI
import UIKit
@testable import QuotaPace

private actor TestService {
    static let input = ["Demo", "aB3!"].joined(separator: "-")
    private var detailStatus = 200
    func setDetailStatus(_ status: Int) { detailStatus = status }

    func reply(_ request: URLRequest) throws -> (Data, Int) {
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
            body = #"{"schemaVersion":1,"revision":"a","generatedAt":"2026-01-01T10:00:00Z","pools":[{"id":"codex","label":"Codex","period":"7d","usedPct":28,"expectedUsedPct":92,"paceUsedPp":-64,"status":"ok"}]}"#
        case "/v1/pools/codex":
            if detailStatus != 200 { return (Data(), detailStatus) }
            body = #"{"id":"codex","label":"Codex","accounts":[{"label":"账号 0001","email":"long.account.name.for.testing.wrapping.in.split.screen@example.org","plan":"team-premium-enterprise-extended","windows":[{"period":"7d","usedPct":28,"rawUsedPct":28,"capPct":100,"estimated":false}]}],"wallet":{"credits":0,"expiries":[null]}}"#
        case "/v1/forecast":
            body = #"{"events":[{"id":"codex","at":"2026-01-04T10:00:00Z","recoveryPp":12,"afterUsedPct":16}]}"#
        default: return (Data(), 404)
        }
        return (Data(body.utf8), 200)
    }
}

@MainActor final class RenderTests: XCTestCase {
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
        let view = UIHostingController(rootView: ConnectionView(model: model))
        for width: CGFloat in [320, 700] {
            view.view.frame = CGRect(x: 0, y: 0, width: width, height: 850)
            view.view.layoutIfNeeded()
            XCTAssertGreaterThan(view.sizeThatFits(in: view.view.bounds.size).height, 0)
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
                body = #"{"schemaVersion":1,"revision":"b","generatedAt":"2026-01-01T10:00:00Z","pools":[{"id":"claude","label":"Claude","period":"7d","usedPct":56,"status":"ok"},{"id":"codex","label":"Codex","period":"7d","usedPct":20,"status":"estimated"}]}"#
            case "/v1/pools/claude":
                body = #"{"id":"claude","label":"Claude","accounts":[],"fable":{"usedPct":36},"usableFablePct":22}"#
            case "/v1/pools/codex":
                body = #"{"id":"codex","label":"Codex","accounts":[],"wallet":{"credits":42,"expiries":[null]}}"#
            default: body = #"{"events":[]}"#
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
        for size in [DynamicTypeSize.large, .accessibility2] {
            let content = OverviewContent(model: model, mode: .constant(.used), now: .now)
                .environment(\.dynamicTypeSize, size).frame(width: 355)
            let image = try XCTUnwrap(ImageRenderer(content: content).uiImage)
            XCTAssertGreaterThan(image.size.height, 250)
        }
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
        for width: CGFloat in [320, 580, 834] {
            let detail = DetailContent(model: model, pool: pool, mode: .left, wide: width >= 625, now: .now)
                .frame(width: width)
            let image = try XCTUnwrap(ImageRenderer(content: detail).uiImage)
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
                    .frame(width: layout == .small ? 138 : 310, height: layout == .medium ? 42 : 140)
                XCTAssertNotNil(ImageRenderer(content: view).uiImage)
            }
        }
    }
}
