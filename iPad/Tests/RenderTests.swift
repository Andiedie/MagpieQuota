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
            body = #"{"id":"codex","label":"Codex","accounts":[{"label":"A","plan":"Pro","windows":[{"period":"7d","usedPct":28,"rawUsedPct":28,"capPct":100,"estimated":false}]}],"wallet":{"credits":0,"expiries":[null]}}"#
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
        XCTAssertEqual(model.forecast?.events.first?.afterUsedPct, 16)
        let detail = DetailView(model: model, pool: pool, mode: .constant(.left)).frame(width: 580, height: 860)
        XCTAssertNotNil(ImageRenderer(content: detail).uiImage)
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

    func testProviderLayouts() throws {
        let pool = Pool(id: .claude, label: "Claude", period: "7d", usedPct: 72, expectedUsedPct: 58,
                        paceUsedPp: 14, nextResetAt: Date().addingTimeInterval(3600), recoveryPp: 47,
                        afterUsedPct: 25, status: .ok, reason: nil, observedAt: Date(), checkedAt: Date())
        for mode in Mode.allCases {
            for layout in [PoolLayout.small, .medium, .large, .sidebar] {
                let view = PoolRow(pool: pool, mode: mode, now: Date(), layout: layout)
                    .frame(width: layout == .small ? 138 : 310, height: layout == .medium ? 42 : 140)
                XCTAssertNotNil(ImageRenderer(content: view).uiImage)
            }
        }
    }
}
