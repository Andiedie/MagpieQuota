import Foundation

final class MemoryVault: Vault {
    var value: Session?
    func read() throws -> Session? { value }
    func write(_ session: Session?) throws { value = session }
}

private actor Counter {
    var value = 0
    func increment() { value += 1 }
}

#if TEST_BUNDLE
import XCTest
@testable import QuotaPace

final class ContractTests: XCTestCase {
    func testContracts() async throws { try await Checks.main() }
}
#else
@main enum Runner {
    static func main() async throws { try await Checks.main() }
}
#endif
struct Checks {
    static func main() async throws {
        let raw = #"{"schemaVersion":1,"revision":"a","generatedAt":"2026-01-01T10:00:00Z","pools":[{"id":"claude","label":"Claude","period":"7d","usedPct":72,"expectedUsedPct":58,"paceUsedPp":14,"nextResetAt":"2026-01-01T10:20:00Z","recoveryPp":47,"afterUsedPct":25,"status":"ok","reason":null,"observedAt":"2026-01-01T09:55:00Z","checkedAt":"2026-01-01T10:00:00Z"}]}"#
        let summary = try Wire.decode(Summary.self, Data(raw.utf8))
        let p = summary.pools[0]
        precondition(Mode.used.percent(p.usedPct) == "72%")
        precondition(Mode.left.percent(p.usedPct) == "28%")
        precondition(Mode.left.percent(p.afterUsedPct) == "75%")
        precondition(Mode.left.pace(p.paceUsedPp) == "−14%")
        precondition(Mode.used.pace(0.1) == "+0%" && Mode.left.pace(0.2) == "+0%")
        precondition(Mode.used.recovery(p.recoveryPp) == "−47%")
        precondition(Mode.left.percent(nil) == "—" && Mode.left.percent(0) == "100%")
        print("PASS summary, missing values, perspective, pace and reset")
        let now = summary.generatedAt
        precondition(p.state(at: now) == "读数")
        precondition(p.state(at: p.nextResetAt!) == "重置待读")
        precondition(summary.transitions(from: now).contains(p.nextResetAt!))
        let cached = Snapshot(summary: summary, receivedAt: now, offline: false)
        let next = cached.accepting(summary, at: now.addingTimeInterval(600))
        precondition(next.receivedAt > now && next.summary.pools[0].observedAt == p.observedAt)
        precondition(Route(url: Route.pool(.codex).url) == .pool(.codex))
        precondition(Route(url: URL(string: "quotapace://pool/unknown")!) == nil)
        precondition(Route(url: Route.overview.url) == .overview)
        print("PASS timeline, timestamps and links")
        let base = try Endpoint.base("https://example.invalid/prefix/")
        for invalid in ["http://example.invalid", "https://name@example.invalid", "https://example.invalid/?key=value", "https://example.invalid/#fragment"] {
            precondition((try? Endpoint.base(invalid)) == nil)
        }
        precondition(Route.pool(.codex).url.absoluteString == "quotapace://pool/codex")
        let sharedToken = ["Test", "aB9_!"].joined(separator: "-")
        let visibleASCII = String(decoding: 33...126, as: UTF8.self)
        for token in [sharedToken, "!", visibleASCII, String(repeating: "~", count: 256)] {
            let pair = try Endpoint.pair(" \t\(token)\r\n").request(base, token: nil)
            precondition(pair.url?.absoluteString == "https://example.invalid/prefix/v1/pair")
            precondition(pair.httpMethod == "POST" && pair.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(pair.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let json = try JSONDecoder().decode([String: String].self, from: pair.httpBody!)
            precondition(json == ["token": token, "device": "iPad"])
        }
        for invalid in ["", " \t\n", "a b", "a\tb", "a\nb", "a\u{0}", "\u{7f}", "６", String(repeating: "a", count: 257)] {
            do { _ = try Endpoint.pair(invalid).request(base, token: nil); preconditionFailure() }
            catch let error as ServiceError {
                precondition(error == .invalidToken && error.localizedDescription.contains("Token"))
            }
        }
        for resource in [Endpoint.summary,.forecast,.pool(.gemini)] {
            let req = try resource.request(base, token: "fixture")
            precondition(req.httpMethod == "GET" && req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            precondition(req.url!.path.hasPrefix("/prefix/v1/") && req.url!.query == nil)
        }
        let details = try Wire.decode(Details.self, Data(#"{"id":"codex","label":"Codex","accounts":[],"wallet":{"credits":0,"expiries":[null]}}"#.utf8))
        precondition(details.wallet?.credits == 0)
        print("PASS endpoint validation, request contract, nullable wallet")
        for status in [400, 401, 403] {
            do { try Client.validate(status: status, pairing: true); preconditionFailure() }
            catch let error as ServiceError {
                precondition(error == .rejectedToken && error.localizedDescription.contains("Token"))
            }
        }
        for status in [302, 404, 429, 503] {
            do { try Client.validate(status: status, pairing: true); preconditionFailure() }
            catch let error as ServiceError { precondition(error == .unavailable) }
        }
        precondition(ServiceError.expired.localizedDescription.contains("重新连接"))
        for (status, expected) in [(401, ServiceError.expired), (403, .forbidden), (302, .unavailable)] {
            do { try Client.validate(status: status, pairing: false); preconditionFailure() }
            catch let value as ServiceError { precondition(value == expected) }
        }
        let forecast = try Wire.decode(Forecast.self, Data(#"{"events":[{"id":"codex","at":"2026-01-04T10:00:00Z","recoveryPp":10,"afterUsedPct":null},{"id":"claude","at":"2026-01-02T10:00:00Z","recoveryPp":0,"afterUsedPct":20}]}"#.utf8))
        precondition(forecast.upcoming(at: now).map(\.id) == [.claude,.codex])
        precondition(forecast.upcoming(at: now.addingTimeInterval(86400)).count == 1)
        precondition((try? Client.parseSummary(Data(raw.replacingOccurrences(of: "Version\":1", with: "Version\":2").utf8))) == nil)
        print("PASS connection errors, forecast and schema")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let vault = MemoryVault()
        let store = SharedStore(directory: directory, vault: vault)
        let response = Data(#"{"token":"fixture","serviceId":"dev","scopes":["summary","detail"],"deviceId":"test-device"}"#.utf8)
        let connection = Repository(store: store, client: Client { request in
            let json = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
            precondition(json == ["token": sharedToken, "device": "iPad"])
            return (response, 200)
        })
        let session = try await connection.connect(address: base.absoluteString, token: " \(sharedToken) ")
        precondition(session.scopes.contains("summary") && session.token == "fixture" && session.serviceId == "dev")
        precondition(vault.value?.token == session.token)
        let saved = try JSONEncoder().encode(vault.value)
        precondition(!String(decoding: saved, as: UTF8.self).contains(sharedToken))
        let echo = Repository(store: store, client: Client { _ in (response, 200) })
        do {
            _ = try await echo.connect(address: base.absoluteString, token: " fixture ")
            preconditionFailure("A shared token cannot serve as a device credential")
        } catch let error as ServiceError { precondition(error == .incompatible) }
        precondition(vault.value?.id == session.id)
        print("PASS shared token exchange and device credential isolation")
        let counter = Counter()
        let repo = Repository(store: store, client: Client { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            await counter.increment()
            try await Task.sleep(nanoseconds: 30_000_000)
            return (Data(raw.utf8), 200)
        })
        async let first = repo.sync()
        async let second = repo.sync()
        _ = try await (first, second)
        let count = await counter.value
        precondition(count == 1 && store.snapshot()?.summary.revision == "a")
        let bytes = try Data(contentsOf: directory.appendingPathComponent("summary.json"))
        let cache = String(decoding: bytes, as: UTF8.self)
        precondition(!cache.contains(session.token) && !cache.contains(sharedToken))
        for status in [503,403,401] {
            let failing = Repository(store: store, client: Client { _ in (Data(), status) })
            do { _ = try await failing.sync(); preconditionFailure() } catch {}
            let current = try store.session()
            if status == 503 { precondition(store.snapshot()?.offline == true) }
            else { precondition(store.snapshot() == nil) }
            precondition((current == nil) == (status == 401))
        }
        // A session saved by the previous app version has no server-side device ID.
        let legacy = #"{"id":"00000000-0000-4000-8000-000000000001","base":"https://example.invalid/prefix/","serviceId":"dev","token":"existing","scopes":["summary","detail"]}"#
        let replacement = try JSONDecoder().decode(Session.self, from: Data(legacy.utf8))
        try store.replace(with: replacement)
        try store.revoke(session)
        let active = try store.session()
        precondition(active?.id == replacement.id)
        print("PASS coalescing, private cache, offline, forbidden, revocation and reconnect race")
        let granted = Repository(store: store, client: Client { request in
            precondition(request.url!.path == "/prefix/v1/pools/codex")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer existing")
            return (Data(#"{"id":"codex","label":"Codex","accounts":[{"label":"A","plan":"Pro","windows":[{"period":"fable/7d","usedPct":50,"rawUsedPct":40,"capPct":80,"resetAt":null,"estimated":true}]}],"wallet":{"credits":42,"expiries":[]}}"#.utf8), 200)
        })
        let limited = try await granted.detail(.codex, session: replacement)
        let window = limited.accounts[0].windows[0]
        precondition(limited.wallet == nil && window.title == "Fable 周" && Mode.left.percent(window.usedPct, estimated: window.estimated) == "≈50%")
        let sample = try Wire.decode(Details.self, Data(#"{"id":"claude","label":"Claude","usableFablePct":40,"accounts":[{"label":"A","plan":"Max","windows":[{"period":"7d","capPct":80,"rawUsedPct":30,"expectedUsedPct":50,"estimated":false}]}]}"#.utf8))
        precondition(sample.usableFablePct == 40 && sample.accounts[0].windows[0].rawExpected == 40)
        precondition(window.rawExpected == nil)
        print("PASS cap-adjusted account marker and usable Fable")
        precondition(summary.displayPools(fixed: .codex).isEmpty)
        precondition(summary.displayPools(fixed: nil).first?.id == .claude)
        precondition(summary.earliest == p.observedAt)
        precondition(summary.transitions(from: now) == [p.nextResetAt!,p.delayedAt!])
        print("PASS existing session, scoped detail, account windows and widget selection")
    }
}