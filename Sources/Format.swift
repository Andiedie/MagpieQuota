import Foundation

// Positive means the unused budget exceeds the time remaining.
func paceDifference(_ remaining: Double?, _ expected: Double?) -> Int? {
    guard let remaining, let expected else { return nil }
    return Int(exactly: (remaining - expected).rounded())
}
func paceText(_ remaining: Double?, _ expected: Double?) -> String {
    guard let delta = paceDifference(remaining, expected) else { return "—" }
    return (delta >= 0 ? "+" : "") + "\(delta)%"
}
