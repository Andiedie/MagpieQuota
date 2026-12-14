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
func countdown(_ time: Date, now: Date = Date()) -> String {
    let m = max(0, Int(time.timeIntervalSince(now) / 60))
    if m < 1 { return "不足 1 分钟" }
    if m >= 1440 { return "\(m/1440) 天 \(m%1440/60) 小时" }
    return (m >= 60 ? "\(m/60) 小时 " : "") + "\(m%60) 分钟"
}
