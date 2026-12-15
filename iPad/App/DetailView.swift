import SwiftUI

struct DetailView: View {
    @ObservedObject var model: Dashboard
    let pool: Pool
    @Binding var mode: Mode

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        ProviderTitle(provider: pool.id).font(.title2)
                        Spacer()
                        PerspectivePicker(mode: $mode).frame(maxWidth: 150)
                    }
                    overview(at: tick.date)
                    if let last = model.snapshot?.receivedAt, tick.date.timeIntervalSince(last) < 86400 {
                        accounts
                    } else { Text("超过一天未同步，请重新同步以查看明细。").foregroundStyle(.secondary) }
                    EventsView(model: model, mode: mode, provider: pool.id, now: tick.date)
                }
                .frame(maxWidth: 850, alignment: .leading).padding(24).frame(maxWidth: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.sync() }
    }

    private func overview(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("周额度\(mode.rawValue)").font(.headline)
                    Text("\(pool.state(at: now)) \(Stamp.time(pool.observedAt, now: now))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(mode.percent(pool.usedPct, estimated: pool.status == .estimated))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
            }
            UsageBar(used: pool.usedPct, expected: pool.expectedUsedPct, thickness: 10)
            HStack {
                Text(pool.paceText).foregroundStyle(.secondary)
                Spacer()
                Pace(pool: pool, mode: mode)
            }
            if let reset = pool.nextResetAt, reset > now {
                Text("\(Stamp.time(reset, now: now)) 重置后，预计\(mode.rawValue) \(mode.percent(pool.afterUsedPct))。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let reason = pool.reason, !reason.isEmpty { Text(reason).font(.footnote).foregroundStyle(.orange) }
            if let checked = pool.checkedAt { Text("服务检查于 \(Stamp.time(checked, now: now))").font(.caption).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var accounts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("账号用量").font(.headline)
            if let error = model.detailErrors[pool.id] { Text(error).font(.callout).foregroundStyle(.secondary) }
            if let detail = model.details[pool.id] {
                if !detail.accounts.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.accounts.enumerated()), id: \.offset) { index, account in
                            if index > 0 { Divider() }
                            accountView(account, index: index)
                        }
                    }.card()
                    Text("进度条显示原始已用量，灰线标出匀速位置，紫线标出自设上限。")
                        .font(.caption).foregroundStyle(.secondary)
                    if pool.id == .claude, let usable = detail.usableFablePct {
                        LabeledContent("Fable 实际可用", value: Mode.used.percent(usable)).font(.headline)
                        Text("已计入通用周额度对 Fable 的限制。").font(.caption).foregroundStyle(.secondary)
                    }
                } else if model.session?.scopes.contains("detail") == true {
                    Text("暂无账号明细").foregroundStyle(.secondary)
                } else { Text("未授权查看账号明细").foregroundStyle(.secondary) }
                if let wallet = detail.wallet { walletView(wallet) }
            } else if model.detailErrors[pool.id] == nil { ProgressView() }
        }
    }

    private func accountView(_ account: Details.Account, index: Int) -> some View {
        let key = "\(pool.id.rawValue)/\(index)/\(account.label)"
        let week = account.windows.first { $0.period == "7d" }
        return DisclosureGroup(isExpanded: Binding(get: { model.expanded.contains(key) }, set: { value in
            if value { model.expanded.insert(key) } else { model.expanded.remove(key) }
        })) {
            if account.windows.isEmpty { Text("暂无适用窗口").foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 20)], alignment: .leading, spacing: 18) {
                ForEach(Array(account.windows.enumerated()), id: \.offset) { _, window in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(window.title)
                            Spacer(minLength: 4)
                            Text(mode.percent(window.usedPct, estimated: window.estimated)).monospacedDigit()
                        }.font(.subheadline.bold())
                        UsageBar(used: window.rawUsedPct, expected: window.rawExpected, cap: window.capPct, thickness: 6)
                        Text(Stamp.time(window.resetAt)).foregroundStyle(.secondary)
                        Text("上限 \(Mode.used.percent(window.capPct)) · 原始已用 \(Mode.used.percent(window.rawUsedPct))")
                            .foregroundStyle(.purple).minimumScaleFactor(0.8)
                    }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(.vertical, 10)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.label).font(.headline)
                    Text(account.plan).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(mode.percent(week?.usedPct, estimated: week?.estimated == true)).bold().monospacedDigit()
            }.frame(minHeight: 52).contentShape(Rectangle())
        }
    }

    private func walletView(_ wallet: Details.Wallet) -> some View {
        DisclosureGroup {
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
            LabeledContent("可用积分", value: wallet.credits?.formatted() ?? "—").font(.headline)
        }.card()
    }
}

struct CalendarView: View {
    @ObservedObject var model: Dashboard
    let mode: Mode
    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                EventsView(model: model, mode: mode, provider: nil, now: tick.date).padding(24)
            }
        }.navigationTitle("重置日历").refreshable { await model.sync() }
    }
}

private struct EventsView: View {
    @ObservedObject var model: Dashboard
    let mode: Mode
    let provider: Provider?
    let now: Date

    var body: some View {
        let events = model.forecast?.upcoming(at: now, provider: provider) ?? []
        VStack(alignment: .leading, spacing: 10) {
            Text("未来七天").font(.headline)
            if let issue = model.forecastError { Text(issue).font(.callout).foregroundStyle(.secondary) }
            if events.isEmpty {
                if model.busy { ProgressView() }
                else if model.forecastError == nil { Text(model.forecast == nil ? "暂无预测数据" : "暂无重置事件").foregroundStyle(.secondary) }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(events.enumerated()), id: \.offset) { index, event in
                        if index > 0 { Divider() }
                        Button { model.route = .pool(event.id) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(Stamp.time(event.at, now: now)).fontWeight(.semibold)
                                    Text(event.id.title).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(mode.recovery(event.recoveryPp)).fontWeight(.semibold)
                                    Text("\(mode.rawValue)变为 \(mode.percent(event.afterUsedPct))").font(.caption).foregroundStyle(.secondary)
                                }
                                if provider == nil { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
                            }.frame(minHeight: 58).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.card()
                Text("假设此后没有新增消耗，时间按设备所在时区显示。").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    func card() -> some View {
        padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
