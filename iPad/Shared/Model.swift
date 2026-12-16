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
    let recoveryPp: Double?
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
        return (value < 0 ? "-" : "+") + String(format: "%.0f%%", abs(value))
    }
    func recovery(_ points: Double?) -> String { pace(points.map { -$0 }) }

    func reset(at date: Date, recovery points: Double?, now: Date) -> String {
        Stamp.time(date, now: now) + " 重置" + (points.map { " " + recovery($0) } ?? "")
    }
}

enum Stamp {
    static func time(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "—" }
        if date <= now {
            let minutes = Int(now.timeIntervalSince(date) / 60)
            if minutes < 1 { return "刚刚" }
            if minutes < 60 { return "\(minutes) 分钟前" }
            if minutes < 1440 { return "\(minutes / 60) 小时前" }
            return "\(minutes / 1440) 天前"
        }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
        let day: String
        switch days {
        case 0: day = "今天"
        case 1: day = "明天"
        case 2: day = "后天"
        default: day = "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
        }
        return day + String(format: " %d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
}

extension Pool {
    var delayedAt: Date? { observedAt?.addingTimeInterval(45 * 60) }
    func warning(at now: Date) -> String? {
        if status == .auth { return "登录失效" }
        if status == .missing || usedPct == nil { return "暂无读数" }
        if let nextResetAt, nextResetAt <= now { return "重置待读" }
        if status == .stale || (delayedAt ?? .distantFuture) <= now { return "旧读数" }
        if status == .estimated { return "估算" }
        if status == .partial { return "部分缺失" }
        return nil
    }
    func readingTime(at now: Date) -> String {
        let warning = warning(at: now)
        guard let observedAt else { return warning ?? "—" }
        let age = Stamp.time(observedAt, now: now)
        return warning.map { age + " " + $0 } ?? age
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

    static let widgetRefreshInterval: TimeInterval = 30 * 60

    func transitions(from now: Date) -> [Date] {
        let changes = pools.flatMap { [$0.nextResetAt, $0.delayedAt] }.compactMap { $0 }
        var dates = Set(changes.filter { $0 > now && $0.timeIntervalSince(now) <= 86400 })
        // Advance relative labels from the same snapshot, without additional fetches.
        if earliest != nil {
            for offset in stride(from: 60.0, through: Self.widgetRefreshInterval, by: 60) {
                dates.insert(now.addingTimeInterval(offset))
            }
        }
        return dates.sorted()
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
