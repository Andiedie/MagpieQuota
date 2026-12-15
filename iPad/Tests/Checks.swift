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
        for destination in [Route.fable, .wallet, .calendar, .settings] {
            precondition(Route(url: destination.url) == destination)
        }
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
        let timeline = Forecast(events: [
            .init(id: .claude, at: now.addingTimeInterval(60), recoveryPp: 47, afterUsedPct: 25),
            .init(id: .codex, at: now.addingTimeInterval(120), recoveryPp: nil, afterUsedPct: nil),
            .init(id: .claude, at: now.addingTimeInterval(604800), recoveryPp: 5, afterUsedPct: 20),
            .init(id: .claude, at: now.addingTimeInterval(604801), recoveryPp: 1, afterUsedPct: 19)
        ])
        let changes = timeline.changes(at: now, pools: [p])
        precondition(changes.map(\.before) == [72, nil, 25])
        precondition(changes.map(\.after) == [25, nil, 20])
        precondition(timeline.changes(at: now, pools: [p], provider: .claude).map(\.after) == [25, 20])
        precondition(Mode.left.percent(changes.last?.after) == "80%")
        print("PASS seven-day forecast changes per provider and partial values")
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
        let claude = Repository(store: store, client: Client { _ in
            (Data(#"{"id":"claude","label":"Claude","accounts":[{"label":"A","plan":"team-premium","windows":[{"period":"7d","weight":6.25,"usedPct":72,"estimated":false}]}],"fable":{"usedPct":36,"expectedUsedPct":58,"paceUsedPp":-22,"nextResetAt":null,"afterUsedPct":null,"extra":true},"usableFablePct":28}"#.utf8), 200)
        })
        let detail = try await claude.detail(.claude, session: replacement)
        precondition(detail.fable?.usedPct == 36 && detail.fable?.paceUsedPp == -22 && detail.usableFablePct == 28)
        precondition(detail.accounts.first?.windows.first?.weight == 6.25 && limited.fable == nil)
        let walletOnly = Session(id: replacement.id, base: base, serviceId: "dev", token: "existing", scopes: ["wallet"])
        let hidden = try await claude.detail(.claude, session: walletOnly)
        precondition(hidden.fable == nil && hidden.usableFablePct == nil && hidden.accounts.isEmpty)
        print("PASS independent Fable metrics, scope and account weight")
        let configuration = Data(#"{"revision":"rev:x","sources":[{"id":"gateway","name":"Demo","url":"https://gateway.invalid","prefix":"team","enabled":true,"providers":["claude","codex"],"hasKey":true}],"accounts":[{"id":"opaque","sourceId":"gateway","provider":"claude","label":"A","plan":"max","enabled":true,"caps":{"7d":80,"fable/7d":90,"custom":95},"weights":{"5h":5,"7d":5,"fable/7d":2.5}}],"refresh":{"magpieMinutes":10,"geminiMinutes":30,"refreshStale":false,"staleMinutes":30,"geminiEnabled":true},"extra":0}"#.utf8)
        let manager = Repository(store: store, client: Client { request in
            precondition(request.url?.path == "/prefix/v1/settings" && request.httpMethod == "GET")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer existing")
            precondition(request.httpBody == nil && request.cachePolicy == .reloadIgnoringLocalCacheData)
            return (configuration, 200)
        })
        let settings = try await manager.settings(session: replacement)
        precondition(settings.revision == "rev:x" && settings.sources[0].hasKey)
        precondition(settings.accounts[0].weights["fable/7d"] == 2.5 && settings.refresh.geminiEnabled)
        for (status, expected) in [(403, ServiceError.readOnly), (404, .unsupported), (409, .conflict),
                                   (400, .invalidSettings), (422, .gateway), (503, .unavailable)] {
            let failing = Repository(store: store, client: Client { _ in (configuration, status) })
            do { _ = try await failing.settings(session: replacement); preconditionFailure() }
            catch let failure as ServiceError { precondition(failure == expected) }
            precondition(vault.value?.id == replacement.id)
        }
        precondition(store.snapshot() == nil)
        print("PASS uncached settings, legacy scope and status handling")
        var source = settings.sources[0]
        source.enabled = false
        let change = settings.change(.source(source))
        let writer = Repository(store: store, client: Client { request in
            precondition(request.url?.path == "/prefix/v1/settings" && request.httpMethod == "POST")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer existing")
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            precondition(json["revision"] as? String == "rev:x" && json["action"] as? String == "source")
            let body = json["source"] as! [String: Any]
            precondition(body["key"] == nil && body["enabled"] as? Bool == false && body["id"] as? String == "gateway")
            return (Data(String(decoding: configuration, as: UTF8.self).replacingOccurrences(of: "rev:x", with: "new").utf8), 200)
        })
        let updated = try await writer.settings(session: replacement, change: change)
        precondition(updated.revision == "new")
        func payload(_ action: ServerSettings.Action) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: settings.change(action).body()) as! [String: Any]
        }
        source.url = "https://other.invalid"
        precondition((try? payload(.source(source))) == nil)
        let changed = try payload(.source(source, clearKey: true))
        precondition((changed["source"] as? [String: Any])?["clearKey"] as? Bool == true)
        let probe = try payload(.source(source, key: "synthetic", test: true))
        precondition(probe["action"] as? String == "test" && (probe["source"] as? [String: Any])?["key"] as? String == "synthetic")
        source.providers = [.gemini]
        precondition((try? payload(.source(source, clearKey: true))) == nil)
        source.providers = [.claude]
        source.prefix = "/test/"
        precondition((try? payload(.source(source, clearKey: true))) == nil)
        source.prefix = ""
        source.url = "https://user@host.invalid/"
        precondition((try? payload(.source(source, clearKey: true))) == nil)
        precondition((try? payload(.remove("local"))) == nil)
        let remove = try payload(.remove("gateway"))
        precondition(remove["id"] as? String == "gateway" && remove["action"] as? String == "remove")
        print("PASS revisioned source writes, key handling, connection tests and removal")
        var account = settings.accounts[0]
        account.enabled = false
        account.weights["7d"] = 6.25
        let savedAccount = try payload(.account(account))
        let fields = savedAccount["account"] as! [String: Any]
        precondition(savedAccount["action"] as? String == "account" && fields["enabled"] as? Bool == false)
        precondition(fields["caps"] as? [String: Double] == account.caps && fields["weights"] as? [String: Double] == account.weights)
        let defaults = try payload(.resetAccount(account.id))
        precondition(defaults["id"] as? String == "opaque" && defaults["action"] as? String == "resetAccount")
        account.caps["7d"] = 100.01
        precondition((try? payload(.account(account))) == nil)
        account.caps = [:]
        account.weights["7d"] = 0
        precondition((try? payload(.account(account))) == nil)
        account.weights = [:]
        precondition((try? payload(.account(account))) != nil)
        var refresh = settings.refresh
        refresh.magpieMinutes = 1
        refresh.staleMinutes = 1440
        refresh.geminiEnabled = false
        let cadence = try payload(.refresh(refresh))
        let refreshData = try JSONSerialization.data(withJSONObject: cadence["refresh"]!)
        let decoded = try JSONDecoder().decode(ServerSettings.Refresh.self, from: refreshData)
        precondition(cadence["action"] as? String == "refresh" && decoded == refresh)
        refresh.geminiMinutes = 1441
        precondition((try? payload(.refresh(refresh))) == nil)
        let revoked = Repository(store: store, client: Client { _ in (configuration, 401) })
        do { _ = try await revoked.settings(session: replacement, change: change); preconditionFailure() }
        catch let failure as ServiceError { precondition(failure == .expired && vault.value == nil) }
        print("PASS full account windows, reset defaults, refresh bounds and expired authorization")
        let numbers = try ServerSettings.Account.numbers(["7d": " 6,25 ", "5h": "", "custom": "0.1"], limit: 1000)
        precondition(numbers == ["7d": 6.25, "custom": 0.1])
        for invalid in ["-1", "0", "100.1", "NaN", "1,2,3", "--"] {
            precondition((try? ServerSettings.Account.numbers(["7d": invalid], limit: 100)) == nil)
        }
        print("PASS account input decimals, automatic values and limits")
    }
}