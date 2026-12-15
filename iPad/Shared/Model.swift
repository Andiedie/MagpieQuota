import Foundation

enum Provider: String, Codable, CaseIterable, Identifiable {
    case claude, codex, gemini
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum Wire {
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}

struct Summary: Codable {
    let schemaVersion: Int
    let revision: String
    let generatedAt: Date
    let pools: [Pool]
}

struct Pool: Codable, Identifiable {
    enum Status: String, Codable { case ok, stale, estimated, missing, auth, partial }
    let id: Provider
    let label, period: String
    let usedPct, expectedUsedPct, paceUsedPp: Double?
    let nextResetAt: Date?
    let recoveryPp, afterUsedPct: Double?
    let status: Status
    let reason: String?
    let observedAt, checkedAt: Date?
}

enum Mode: String, Codable, CaseIterable {
    case used = "已用", left = "剩余"
    func percent(_ used: Double?, estimated: Bool = false) -> String {
        guard let used else { return "—" }
        return (estimated ? "≈" : "") + String(format: "%.0f%%", (self == .used ? used : 100 - used).rounded())
    }
    func pace(_ difference: Double?) -> String {
        guard let difference else { return "—" }
        let value = (self == .used ? difference : -difference).rounded()
        return (value < 0 ? "−" : "+") + String(format: "%.0f%%", abs(value))
    }
    func recovery(_ points: Double?) -> String { pace(points.map { -$0 }) }
}
extension Pool {
    var delayedAt: Date? { observedAt?.addingTimeInterval(45 * 60) }
    func state(at now: Date) -> String {
        if status == .auth { return "登录失效" }
        if status == .missing || usedPct == nil { return "暂无读数" }
        if let nextResetAt, nextResetAt <= now { return "重置待读" }
        if status == .stale || (delayedAt ?? .distantFuture) <= now { return "旧读数" }
        if status == .estimated { return "估算" }
        if status == .partial { return "部分缺失" }
        return "读数"
    }
    var paceText: String {
        guard let pace = paceUsedPp?.rounded() else { return "配速未知" }
        if pace == 0 { return "接近匀速" }
        return "比匀速" + (pace > 0 ? "快 " : "慢 ") + String(format: "%.0f 个百分点", abs(pace))
    }
}

extension Summary {
    var earliest: Date? { pools.compactMap(\.observedAt).min() }

    func displayPools(fixed: Provider?) -> [Pool] {
        if let fixed { return pools.filter { $0.id == fixed } }
        return Array(pools.prefix(3))
    }

    func transitions(from now: Date) -> [Date] {
        let changes = pools.flatMap { [$0.nextResetAt, $0.delayedAt] }.compactMap { $0 }
        return Set(changes.filter { $0 > now && $0.timeIntervalSince(now) <= 86400 }).sorted()
    }
}

struct Snapshot: Codable {
    let summary: Summary
    let receivedAt: Date
    var offline: Bool
    func accepting(_ fresh: Summary, at now: Date) -> Snapshot {
        Snapshot(summary: fresh.revision == summary.revision ? summary : fresh, receivedAt: now, offline: false)
    }
}

enum Route: Hashable {
    case overview, calendar, settings, fable, wallet, pool(Provider)
    var url: URL {
        let path: String
        switch self {
        case .pool(let id): path = "pool/" + id.rawValue
        case .overview: path = "overview"
        case .fable: path = "fable"
        case .wallet: path = "wallet"
        case .settings: path = "settings"
        case .calendar: path = "calendar"
        }
        return URL(string: "quotapace://" + path)!
    }
    init?(url: URL) {
        let all: [Route] = [.overview, .settings, .calendar, .fable, .wallet] + Provider.allCases.map(Route.pool)
        guard let match = all.first(where: { $0.url == url }) else { return nil }
        self = match
    }
}