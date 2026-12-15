import Foundation

private func calendarDays(to date: Date, from now: Date) -> Int {
    let c = Calendar.current
    return c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: date)).day ?? 0
}
func shortDate(_ date: Date, now: Date = Date(), relative: Bool = true) -> String {
    let c = Calendar.current
    let base: String
    switch relative ? calendarDays(to: date, from: now) : nil {
    case 0: base = "今天"
    case 1: base = "明天"
    case 2: base = "后天"
    case let day? where (3...7).contains(day): base = "\(day) 天后"
    default:
        let year = c.component(.year, from: date)
        base = (year == c.component(.year, from: now) ? "" : "\(year)/")
            + "\(c.component(.month, from: date))/\(c.component(.day, from: date))"
    }
    return base + String(format: " %d:%02d", c.component(.hour, from: date), c.component(.minute, from: date))
}
func age(_ date: Date?, now: Date = Date()) -> String {
    guard let date else { return "时间未知" }
    let m = max(0, Int(now.timeIntervalSince(date) / 60))
    if m < 1 { return "刚刚" }
    if m < 60 { return "\(m) 分钟前" }
    if m < 1440 { return "\(m/60) 小时前" }
    return "\(m/1440) 天前"
}
func relativeTime(_ time: Date, now: Date) -> String {
    let seconds = time.timeIntervalSince(now)
    if seconds <= 0 { return "现在" }
    if seconds < 60 { return "即将" }
    if seconds < 3600 { return "\(Int(seconds / 60))分钟后" }
    if seconds < 86400 { return "\(Int(seconds / 3600))小时后" }
    return "\(calendarDays(to: time, from: now))天后"
}
