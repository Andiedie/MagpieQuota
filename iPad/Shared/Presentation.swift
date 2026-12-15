#if os(iOS)
import SwiftUI

enum Stamp {
    static func time(_ date: Date?, now: Date = .now, short: Bool = false) -> String {
        guard let date else { return "—" }
        let clock = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return short ? clock : "今天 " + clock }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "明天 " + clock
        }
        return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date)) " + clock
    }
}

struct BrandTitle: View {
    var compact = false
    var body: some View {
        HStack(spacing: compact ? 5 : 10) {
            Image("QuotaPaceLogo").resizable()
                .frame(width: compact ? 17 : 30, height: compact ? 17 : 30)
                .clipShape(RoundedRectangle(cornerRadius: compact ? 4 : 7, style: .continuous))
                .accessibilityHidden(true)
            Text("QuotaPace").font(compact ? .caption.bold() : .title3.bold())
                .lineLimit(1).minimumScaleFactor(0.75)
        }.accessibilityAddTraits(.isHeader)
    }
}

struct ProviderTitle: View {
    let provider: Provider
    var size: CGFloat = 18
    var body: some View {
        HStack(spacing: 7) {
            Image(provider.rawValue).renderingMode(provider == .codex ? .template : .original)
                .resizable().scaledToFit().foregroundStyle(.primary)
                .frame(width: size, height: size).accessibilityHidden(true)
            Text(provider.title).fontWeight(.semibold)
        }.accessibilityElement(children: .combine)
    }
}

struct UsageBar: View {
    let used: Double?
    var expected: Double? = nil
    var cap: Double? = nil
    var thickness: CGFloat = 7

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                if let used {
                    Capsule().fill(Color(.label).opacity(0.82)).frame(width: width * fraction(used))
                }
                if let expected { marker(expected, width, .secondary) }
                if let cap, cap < 100 { marker(cap, width, .purple) }
            }
            .frame(height: thickness).position(x: width / 2, y: (thickness + 8) / 2)
        }
        .frame(height: thickness + 8).accessibilityHidden(true)
    }

    private func fraction(_ value: Double) -> CGFloat { CGFloat(min(max(value, 0), 100) / 100) }
    private func marker(_ value: Double, _ width: CGFloat, _ color: Color) -> some View {
        Capsule().fill(color).frame(width: 2, height: thickness + 7)
            .background(.background, in: Capsule().inset(by: -1))
            .offset(x: max(0, width - 2) * fraction(value))
    }
}

struct Pace: View {
    let pool: Pool
    let mode: Mode
    private var tint: Color {
        let pace = pool.paceUsedPp?.rounded() ?? 0
        return pace == 0 ? .secondary : (pace > 0 ? .red : .green)
    }
    var body: some View {
        Text(mode.pace(pool.paceUsedPp)).fontWeight(.semibold).foregroundStyle(tint)
            .monospacedDigit().accessibilityLabel(pool.paceText)
    }
}

enum PoolLayout { case sidebar, small, medium, large }

struct PoolRow: View {
    let pool: Pool
    let mode: Mode
    let now: Date
    let layout: PoolLayout
    private var state: String { pool.state(at: now) }
    private var observed: String { Stamp.time(pool.observedAt, now: now, short: true) }
    private var reset: String { Stamp.time(pool.nextResetAt, now: now) }
    private var reading: some View {
        Text(mode.percent(pool.usedPct, estimated: pool.status == .estimated))
            .font(.system(layout == .small ? .title : (layout == .medium ? .body : .title3), design: .rounded, weight: .bold))
            .monospacedDigit()
    }
    private var bar: some View { UsageBar(used: pool.usedPct, expected: pool.expectedUsedPct) }
    private var pace: some View { Pace(pool: pool, mode: mode).font(.subheadline) }

    var body: some View {
        Group {
            if layout == .medium {
                HStack(spacing: 8) {
                    ProviderTitle(provider: pool.id).frame(width: 88, alignment: .leading)
                    if state == "读数" { bar } else { Text(state).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
                    reading.frame(width: 61, alignment: .trailing)
                    pace.frame(width: 50, alignment: .trailing)
                }
            } else {
                VStack(alignment: .leading, spacing: layout == .small ? 3 : 6) {
                    HStack {
                        ProviderTitle(provider: pool.id)
                        Spacer(minLength: 2)
                        if layout == .small { Text(mode.rawValue).font(.caption).foregroundStyle(.secondary) }
                        else { reading }
                        if layout == .large { pace.frame(minWidth: 43, alignment: .trailing) }
                    }
                    if layout == .small { HStack { reading; Spacer(minLength: 2); pace } }
                    bar
                    HStack(spacing: 6) {
                        Text(reset).foregroundStyle(.secondary)
                        if layout == .large {
                            Text("重置后\(mode.rawValue) \(mode.percent(pool.afterUsedPct))").foregroundStyle(.secondary)
                        } else if layout == .sidebar {
                            Text(mode.recovery(pool.recoveryPp)).foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            pace
                        } else { Text("重置").foregroundStyle(.secondary) }
                        if layout == .large { Spacer(minLength: 3); stamp }
                    }.font(.caption)
                    if layout != .large { stamp }
                }
            }
        }
        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.72)
        .frame(maxWidth: .infinity).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private var stamp: some View {
        Text("\(state) \(observed)").font(.caption).foregroundStyle(state == "读数" ? Color.secondary : Color.orange)
    }
}
#endif