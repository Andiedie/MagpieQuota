import Foundation

extension Scope {
    func covers(_ other: Scope) -> Bool {
        if self == other { return true }
        switch (self, other) {
        case (.all, _) where other.manual: return true
        case (.provider(let g), .account(let other, _)): return g == other
        default: return false
        }
    }
}
struct RefreshQueue {
    private var pending = [Scope]()
    mutating func enqueue(_ next: Scope) {
        if pending.contains(where: { $0.covers(next) }) { return }
        pending.removeAll { next.covers($0) }
        if next.manual, let i = pending.firstIndex(where: { !$0.manual }) {
            pending.insert(next, at: i)
        } else {
            pending.append(next)
        }
    }
    mutating func take() -> Scope? { pending.isEmpty ? nil : pending.removeFirst() }
    static func retryMinutes(_ failures: Int) -> Int { [1, 2, 5, 15][min(3, max(0, failures - 1))] }
}
