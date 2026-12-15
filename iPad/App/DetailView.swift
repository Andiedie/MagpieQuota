import SwiftUI

struct DetailView: View {
    @ObservedObject var model: Dashboard
    let pool: Pool
    @Binding var mode: Mode
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 625 && typeSize <= .xLarge
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { tick in
                    DetailContent(model: model, pool: pool, mode: mode, wide: wide, now: tick.date)
                }
            }.refreshable { await model.sync() }
        }
    }
}

struct DetailContent: View {
    @ObservedObject var model: Dashboard
    let pool: Pool
    let mode: Mode
    let wide: Bool
    let now: Date
    @Environment(\.horizontalSizeClass) private var size
    @State private var cardsOpen = false
    private var isFable: Bool { model.route == .fable }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if size == .compact && !isFable {
                WeeklyReading(pool: pool, mode: mode, now: now, count: nil)
            } else {
                HStack {
                    ProviderTitle(provider: pool.id, size: 28).font(.title2.bold())
                    if wide { Text(isFable ? "Fable 周额度" : "账号明细").font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            if let last = model.snapshot?.receivedAt, now.timeIntervalSince(last) < 86400 {
                accounts
            } else { Text("超过一天未同步，请重新同步以查看明细。").foregroundStyle(.secondary) }
            if !isFable { forecast }
            if let checked = pool.checkedAt {
                Text("服务检查 · \(Stamp.time(checked, now: now))").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: 900, alignment: .leading).padding(wide ? 30 : 18).frame(maxWidth: .infinity)
            .onAppear { cardsOpen = model.route == .wallet }
    }

    @ViewBuilder private var accounts: some View {
        if let error = model.detailErrors[pool.id] { Text(error).font(.callout).foregroundStyle(.orange) }
        if let detail = model.details[pool.id] {
            if isFable {
                if let fable = detail.fable {
                    FableReading(detail: detail, mode: mode, estimated: pool.status == .estimated)
                    if let date = fable.nextResetAt {
                        if date > now {
                            Text(mode.reset(at: date, recovery: fable.recoveryPp, now: now))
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
                        accountView(account, index: index)
                        Divider()
                    }
                }
            } else if model.session?.scopes.contains("detail") == true {
                Text("暂无账号明细").foregroundStyle(.secondary)
            } else { Text("未授权查看账号明细").foregroundStyle(.secondary) }
        } else if model.detailErrors[pool.id] == nil { ProgressView() }
    }

    private func accountView(_ account: Details.Account, index: Int) -> some View {
        let key = "\(pool.id.rawValue)/\(index)/\(account.label)"
        let week = account.windows.first { $0.period == (isFable ? "fable/7d" : "7d") }
        let plan = account.plan.replacingOccurrences(of: "-", with: " ").capitalized
            + (week?.weight.map { " · \($0.formatted())×" } ?? "")
        // Email addresses must wrap without the extra hyphens used for prose.
        let name = Text(verbatim: account.displayName).typesettingLanguage(Locale.Language(identifier: "zxx"))
            .fontWeight(.semibold).privacySensitive()
            .fixedSize(horizontal: false, vertical: true)
        let tier = Text(verbatim: plan).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        let open = model.expanded.contains(key)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open { model.expanded.remove(key) } else { model.expanded.insert(key) }
            } label: {
                HStack(spacing: 12) {
                    if wide {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        tier.frame(maxWidth: .infinity, alignment: .leading)
                        reading(week).frame(maxWidth: .infinity)
                        Text(Stamp.time(week?.resetAt, now: now)).foregroundStyle(.secondary).frame(width: 116, alignment: .trailing)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            name.font(.headline)
                            tier
                            reading(week)
                            Text(Stamp.time(week?.resetAt, now: now)).foregroundStyle(.secondary)
                        }
                    }
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption)
                        .foregroundStyle(.secondary).frame(width: 14)
                }.font(.subheadline).multilineTextAlignment(.leading)
                    .padding(.vertical, 10).frame(minHeight: 60).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                if account.windows.isEmpty { Text("暂无适用窗口").foregroundStyle(.secondary) }
                ForEach(Array(account.windows.enumerated()), id: \.offset) { _, window in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(window.title).fontWeight(.semibold)
                            reading(window)
                        }
                        Text("上限 \(Mode.used.percent(window.capPct)) · 原始已用 \(Mode.used.percent(window.rawUsedPct)) · \(Stamp.time(window.resetAt, now: now))")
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
                        if expiry <= now { Text("已到期").foregroundStyle(.secondary) }
                        else if expiry.timeIntervalSince(now) <= 7 * 86400 { Text("七天内到期").foregroundStyle(.orange) }
                        Text(Stamp.time(expiry, now: now))
                    } else { Text("到期日未知") }
                }.font(.callout).padding(.vertical, 4)
            }
        } label: {
            LabeledContent("\(wallet.credits?.formatted(.number.precision(.fractionLength(2))) ?? "—") 积分",
                           value: "\(wallet.expiries.count) 张重置卡").font(.headline)
        }.padding().background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var forecast: some View {
        Button { model.route = .calendar } label: {
            HStack {
                Text("七天重置预测").font(.headline)
                Spacer()
                Text("全部供应商").font(.subheadline)
                Image(systemName: "chevron.right").font(.caption)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
        EventsView(model: model, mode: mode, now: now, provider: pool.id)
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
                }.frame(maxWidth: 760, alignment: .leading).padding(24).frame(maxWidth: .infinity)
            }
        }.refreshable { await model.sync() }
    }
}

struct EventsView: View {
    @ObservedObject var model: Dashboard
    let mode: Mode
    let now: Date
    var provider: Provider? = nil
    var limit: Int? = nil

    var body: some View {
        let events = model.forecast?.upcoming(at: now, provider: provider) ?? []
        VStack(alignment: .leading, spacing: 4) {
            if let issue = model.forecastError { Text(issue).font(.footnote).foregroundStyle(.orange) }
            if events.isEmpty {
                if model.busy { ProgressView() }
                else if model.forecastError == nil { Text(model.forecast == nil ? "暂无预测数据" : "暂无重置事件").foregroundStyle(.secondary) }
            }
            ForEach(Array(events.prefix(limit ?? events.count).enumerated()), id: \.offset) { _, event in
                if provider == nil {
                    Button { model.route = .pool(event.id) } label: { row(event) }.buttonStyle(.plain)
                } else {
                    row(event)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ event: Forecast.Event) -> some View {
        let time = Text(Stamp.time(event.at, now: now)).foregroundStyle(.secondary).monospacedDigit()
        let title = ProviderTitle(provider: event.id, size: 16)
        let change = Text(mode.recovery(event.recoveryPp)).monospacedDigit().fontWeight(.semibold)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { time.fixedSize(); title.fixedSize(); Spacer(minLength: 0); change.fixedSize() }
            VStack(alignment: .leading, spacing: 4) {
                HStack { title; Spacer(); change.fixedSize() }
                time
            }.padding(.vertical, 6)
        }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
