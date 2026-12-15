import Foundation

func shortDate(_ date: Date, now: Date = Date()) -> String {
    let c = Calendar.current
    let base =
        c.isDate(date, inSameDayAs: now)
        ? "今天"
        : (c.isDate(date, inSameDayAs: c.date(byAdding: .day, value: 1, to: now) ?? now)
            ? "明天"
            : (c.component(.year, from: date) == c.component(.year, from: now)
                ? "" : "\(c.component(.year,from:date))/")
                + "\(c.component(.month,from:date))/\(c.component(.day,from:date))")
    return base + String(format: " %02d:%02d", c.component(.hour, from: date), c.component(.minute, from: date))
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
    return "\(Int(seconds / 86400))天后"
}
func stamp(_ date: Date?, now: Date) -> String {
    guard let date else { return "—" }
    let value = shortDate(date, now: now)
    return Calendar.current.isDate(date, inSameDayAs: now) ? String(value.suffix(5)) : value
}
