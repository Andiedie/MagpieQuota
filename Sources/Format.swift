import Foundation

// Positive means the unused budget exceeds the time remaining.
func paceText(_ remaining: Double?, _ expected: Double?) -> String {
    guard let remaining, let expected, remaining.isFinite, expected.isFinite else { return "—" }
    let delta = Int((remaining - expected).rounded())
    return (delta >= 0 ? "+" : "") + "\(delta)%"
}
