import SwiftUI
import Charts

struct DetailView: View {
    @ObservedObject var model: Dashboard
    let pool: Pool
    @Binding var mode: Mode
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var size
    @State private var cardsOpen = false
    private var isFable: Bool { model.route == .fable }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 625 && typeSize <= .xLarge
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { tick in
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            ProviderTitle(provider: pool.id, size: 28).font(.title2.bold())
                            if wide { Text(isFable ? "Fable 周额度" : "账号明细").font(.subheadline).foregroundStyle(.secondary) }
                            Spacer()
                            Button("管理账号") { model.manageAccounts(pool.id) }.font(.subheadline.bold())
                        }
                        if size == .compact && !isFable {
                            WeeklyReading(pool: pool, mode: mode, now: tick.date, count: nil)
                        }
                        if let last = model.snapshot?.receivedAt, tick.date.timeIntervalSince(last) < 86400 {
                            accounts(wide: wide, now: tick.date)
                        } else { Text("超过一天未同步，请重新同步以查看明细。").foregroundStyle(.secondary) }
                        if !isFable { forecast(now: tick.date) }
                        if let checked = pool.checkedAt {
                            Text("服务检查于 \(Stamp.time(checked, now: tick.date))").font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: 900, alignment: .leading).padding(wide ? 30 : 18).frame(maxWidth: .infinity)
                }
            }.refreshable { await model.sync() }
        }.onAppear { cardsOpen = model.route == .wallet }
    }

    @ViewBuilder private func accounts(wide: Bool, now: Date) -> some View {
        if let error = model.detailErrors[pool.id] { Text(error).font(.callout).foregroundStyle(.orange) }
        if let detail = model.details[pool.id] {
            if isFable {
                if let fable = detail.fable {
                    FableReading(detail: detail, mode: mode, estimated: pool.status == .estimated)
                    if let date = fable.nextResetAt {
                        if date > now {
                            Text("\(Stamp.time(date, now: now)) 重置 → \(mode.percent(fable.afterUsedPct))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else { Text("重置待读").foregroundStyle(.orange) }
                    }
                }
                LabeledContent("Fable 可用", value: Mode.used.percent(detail.usableFablePct)).font(.headline)
            }
            if let wallet = detail.wallet { walletView(wallet) }
            let accounts = detail.accounts.filter { account in
                !isFable || account.windows.contains { $0.period == "fable/7d" }
            }
            if !accounts.isEmpty {
                VStack(spacing: 0) {
                    if wide {
                        HStack(spacing: 12) {
                            Text("账号").frame(maxWidth: .infinity, alignment: .leading)
                            Text("套餐 · 倍率").frame(maxWidth: .infinity, alignment: .leading)
                            Text("周额度\(mode.rawValue)").frame(maxWidth: .infinity, alignment: .leading)
                            Text("下次重置").frame(width: 116, alignment: .trailing)
                            Color.clear.frame(width: 14, height: 1)
                        }.font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10)
                    }
                    Divider()
                    ForEach(Array(accounts.enumerated()), id: \.offset) { index, account in
                        accountView(account, index: index, wide: wide)
                        Divider()
                    }
                }
            } else if model.session?.scopes.contains("detail") == true {
                Text("暂无账号明细").foregroundStyle(.secondary)
            } else { Text("未授权查看账号明细").foregroundStyle(.secondary) }
        } else if model.detailErrors[pool.id] == nil { ProgressView() }
    }

    private func accountView(_ account: Details.Account, index: Int, wide: Bool) -> some View {
        let key = "\(pool.id.rawValue)/\(index)/\(account.label)"
        let week = account.windows.first { $0.period == (isFable ? "fable/7d" : "7d") }
        let plan = account.plan.replacingOccurrences(of: "-", with: " ").capitalized
            + (week?.weight.map { " · \($0.formatted())×" } ?? "")
        let open = model.expanded.contains(key)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open { model.expanded.remove(key) } else { model.expanded.insert(key) }
            } label: {
                HStack(spacing: 12) {
                    if wide {
                        Text(account.label).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                        Text(plan).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        reading(week).frame(maxWidth: .infinity)
                        Text(Stamp.time(week?.resetAt)).foregroundStyle(.secondary).frame(width: 116, alignment: .trailing)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(account.label).font(.headline)
                            Text(plan).foregroundStyle(.secondary)
                            reading(week)
                            Text(Stamp.time(week?.resetAt)).foregroundStyle(.secondary)
                        }.padding(.vertical, 10)
                    }
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption)
                        .foregroundStyle(.secondary).frame(width: 14)
                }.font(.subheadline).frame(minHeight: 60).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                if account.windows.isEmpty { Text("暂无适用窗口").foregroundStyle(.secondary) }
                ForEach(Array(account.windows.enumerated()), id: \.offset) { _, window in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(window.title).fontWeight(.semibold)
                            reading(window)
                        }
                        Text("上限 \(Mode.used.percent(window.capPct)) · 原始已用 \(Mode.used.percent(window.rawUsedPct)) · \(Stamp.time(window.resetAt))")
                            .font(.caption).foregroundStyle(.secondary)
                    }.font(.subheadline).padding(.vertical, 10).padding(.horizontal, 12)
                }
            }
        }
    }

    private func reading(_ window: Details.Window?) -> some View {
        HStack(spacing: 8) {
            UsageBar(used: window?.rawUsedPct, expected: window?.rawExpected, cap: window?.capPct, thickness: 5)
            Text(mode.percent(window?.usedPct, estimated: window?.estimated == true))
                .bold().monospacedDigit().fixedSize().frame(minWidth: 48, alignment: .trailing)
        }
    }

    private func walletView(_ wallet: Details.Wallet) -> some View {
        DisclosureGroup(isExpanded: $cardsOpen) {
            if wallet.expiries.isEmpty { Text("暂无到期记录").foregroundStyle(.secondary) }
            ForEach(Array(wallet.expiries.enumerated()), id: \.offset) { index, expiry in
                HStack {
                    Text("重置卡 \(index + 1)")
                    Spacer()
                    if let expiry {
                        if expiry <= .now { Text("已到期").foregroundStyle(.secondary) }
                        else if expiry.timeIntervalSinceNow <= 7 * 86400 { Text("七天内到期").foregroundStyle(.orange) }
                        Text(expiry.formatted(date: .abbreviated, time: .shortened))
                    } else { Text("到期日未知") }
                }.font(.callout).padding(.vertical, 4)
            }
        } label: {
            LabeledContent("\(wallet.credits?.formatted(.number.precision(.fractionLength(2))) ?? "—") 积分",
                           value: "\(wallet.expiries.count) 张重置卡").font(.headline)
        }.padding().background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func forecast(now: Date) -> some View {
        let changes = model.forecast?.changes(at: now, pools: model.pools, provider: pool.id) ?? []
        Button { model.route = .calendar } label: {
            HStack {
                Text("七天重置预测").font(.headline)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let last = changes.last {
                    Text("\(mode.rawValue) · \(mode.percent(pool.usedPct)) → \(mode.percent(last.after))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        if let error = model.forecastError { Text(error).font(.footnote).foregroundStyle(.orange) }
        if changes.isEmpty {
            if !model.busy && model.forecastError == nil { Text("暂无重置事件").foregroundStyle(.secondary) }
        } else if let current = pool.usedPct, changes.allSatisfy({ $0.after != nil }) {
            ForecastChart(now: now, current: current, changes: changes, mode: mode)
        } else { Text("预测读数不完整").foregroundStyle(.secondary) }
    }
}

private struct ForecastChart: View {
    let now: Date
    let current: Double
    let changes: [Forecast.Change]
    let mode: Mode
    private struct Point: Identifiable {
        let id: Date
        let value: Double
    }
    private var points: [Point] {
        var points = [Point(id: now, value: current)]
        for change in changes {
            if let value = change.after { points.append(Point(id: change.event.at, value: value)) }
        }
        let end = now.addingTimeInterval(7 * 86400)
        if let last = points.last, last.id < end { points.append(Point(id: end, value: last.value)) }
        return points
    }
    var body: some View {
        Chart(points) { point in
            let value = mode == .used ? point.value : 100 - point.value
            AreaMark(x: .value("日期", point.id), y: .value(mode.rawValue, value))
                .interpolationMethod(.stepEnd).foregroundStyle(.blue.opacity(0.08))
            LineMark(x: .value("日期", point.id), y: .value(mode.rawValue, value))
                .interpolationMethod(.stepEnd).foregroundStyle(.blue).symbol(.circle).symbolSize(18)
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(values: [0, 50]) { _ in AxisGridLine(stroke: StrokeStyle(dash: [3, 3])) } }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.month(.defaultDigits).day()) } }
        .frame(height: 104).padding(.horizontal, 10)
    }
}

struct CalendarView: View {
    @ObservedObject var model: Dashboard
    let mode: Mode
    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                VStack(alignment: .leading, spacing: 12) {
                    Text("七天重置预测").font(.title2.bold())
                    Text("按当前用量，假设此后没有新增消耗。").font(.caption).foregroundStyle(.secondary)
                    EventsView(model: model, mode: mode, now: tick.date)
                }.padding(24)
            }
        }.refreshable { await model.sync() }
    }
}

struct EventsView: View {
    @ObservedObject var model: Dashboard
    let mode: Mode
    let now: Date
    var limit: Int? = nil

    var body: some View {
        let changes = model.forecast?.changes(at: now, pools: model.pools) ?? []
        VStack(alignment: .leading, spacing: 0) {
            if let issue = model.forecastError { Text(issue).font(.footnote).foregroundStyle(.orange) }
            if changes.isEmpty {
                if model.busy { ProgressView() }
                else if model.forecastError == nil { Text(model.forecast == nil ? "暂无预测数据" : "暂无重置事件").foregroundStyle(.secondary) }
            }
            ForEach(Array(changes.prefix(limit ?? changes.count).enumerated()), id: \.offset) { _, change in
                Button { model.route = .pool(change.event.id) } label: {
                    let time = Text(Stamp.time(change.event.at, now: now)).foregroundStyle(.secondary)
                    let title = ProviderTitle(provider: change.event.id, size: 16)
                    let value = Text("\(mode.percent(change.before)) → \(mode.percent(change.after))").monospacedDigit()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) { time.fixedSize(); Spacer(); title.fixedSize(); Spacer(); value.fixedSize() }
                        VStack(alignment: .leading) { title; time; value }.padding(.vertical, 6)
                    }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if limit == nil { Divider() }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
