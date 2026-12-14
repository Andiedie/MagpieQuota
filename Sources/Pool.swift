import Foundation

let week: TimeInterval = 7 * 24 * 3600
func percent(_ value: Double?, precise: Bool = false) -> String {
    guard let value, value.isFinite else { return "—" }
    if value > 1e-9 && value < (precise ? 0.1 : 1) { return precise ? "<0.1%" : "<1%" }
    return String(format: precise && abs(value.rounded() - value) > 0.05 ? "%.1f%%" : "%.0f%%", value)
}
struct Window: Codable, Equatable {
    var id: String
    var weight: Double?
    var cap: Double?
    var used: Double?
    var reset: Date?
    var since: Date? = nil
    var duration: TimeInterval = week
    var estimated = false
    var capacity: Double? {
        guard let cap, let weight, cap > 0, weight > 0 else { return nil }
        return weight * cap / 100
    }
    var remaining: Double? {
        guard let cap, cap > 0, let used, used >= 0 else { return nil }
        return max(0, cap - used) * 100 / cap
    }
    func current(_ now: Date) -> Window {
        var w = self
        if let past = since ?? reset, past <= now, duration > 0 {
            w.estimated = true
            w.used = 0
            if (reset ?? past) <= now {
                w.reset = past + (floor(now.timeIntervalSince(past) / duration) + 1) * duration
            }
        }
        return w
    }
}
struct Recovery {
    let at: Date, ids: [String], gain: Double?, after: Double?
}
struct Pool {
    let rows: [Window]
    let remaining, expected: Double?
    let events: [Recovery]
    var estimated: Bool { rows.contains { $0.estimated } }
    var used: Double? { remaining.map { 100 - $0 } }
    var tick: Double? { expected.map { 100 - $0 } }
    var pace: String { paceText(remaining, expected) }
    var note: String? {
        if rows.isEmpty { return "无适用额度窗口" }
        if rows.contains(where: { $0.cap == nil }) { return "缺少账号上限" }
        if rows.contains(where: { $0.used == nil }) { return "部分账号未返回用量" }
        if remaining == nil { return "缺少套餐倍率" }
        if expected == nil { return rows.contains { $0.reset == nil } ? "部分重置时间未知" : "缺少套餐倍率" }
        if estimated { return "\(rows.filter{$0.estimated}.count) 个账号重置后待读，暂按满额计" }
        return nil
    }
    init(_ input: [Window], now: Date) {
        let items = input.map { $0.current(now) }
        rows = items
        let capacities = items.compactMap(\.capacity)
        let total = capacities.reduce(0, +)
        func average(_ values: [Double]) -> Double? {
            guard values.count == items.count, let first = values.first else { return nil }
            if values.allSatisfy({ $0 == first }) { return first }
            guard capacities.count == items.count, total > 0 else { return nil }
            return zip(values, capacities).reduce(0) { $0 + $1.0 * $1.1 } / total
        }
        let current = average(items.compactMap(\.remaining))
        remaining = current
        expected = average(
            items.compactMap { w in w.reset.map { min(100, max(0, 100 * $0.timeIntervalSince(now) / w.duration)) }
            })
        let entries = items.filter {
            ($0.remaining ?? 100) < 100 && ($0.reset ?? .distantFuture) <= now + week
                && ($0.reset ?? .distantPast) > now
        }
        let groups = Dictionary(grouping: entries, by: { $0.reset! })
        var sum = items.allSatisfy({ $0.remaining == 100 || $0.reset != nil }) ? current : nil
        events = groups.keys.sorted().map { t in
            let group = groups[t] ?? []
            var gain: Double?
            if capacities.count == items.count, total > 0 {
                gain = group.reduce(0) { $0 + ($1.capacity ?? 0) * (100 - ($1.remaining ?? 100)) } / total
            } else if items.count == 1 {
                gain = current.map { 100 - $0 }
            }
            if let g = gain { sum = sum.map { min(100, $0 + g) } } else { sum = nil }
            return Recovery(at: t, ids: group.map(\.id), gain: gain, after: sum)
        }
    }
}
