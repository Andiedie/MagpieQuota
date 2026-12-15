import SwiftUI
import WidgetKit

@main struct QuotaPaceApp: App {
    @StateObject private var model = Dashboard()
    @AppStorage("appearance") private var appearance: Appearance = .system
    @AppStorage("perspective") private var mode: Mode = .used
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    BrandTitle().layoutPriority(1)
                    Spacer(minLength: 0)
                    if model.session != nil {
                        if model.route == .settings {
                            Button("完成") { model.closeSettings() }.fontWeight(.semibold).disabled(model.savingSettings)
                        } else {
                            TimelineView(.periodic(from: .now, by: 60)) { tick in
                                DashboardActions(model: model, now: tick.date)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).frame(minHeight: 64).background(Color(.systemBackground))
                Divider()
                if model.session == nil {
                    ConnectionView(model: model)
                } else if model.route == .settings {
                    SettingsView(model: model, mode: $mode).id(model.session?.id)
                } else {
                    DashboardView(model: model)
                }
            }
            .tint(.blue)
            .preferredColorScheme(appearance.scheme)
            .task(id: phase == .active ? model.session?.id : nil) {
                guard phase == .active && model.session != nil else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(10 * 60)) }
                    catch { return }
                    await model.sync()
                }
            }
            .onOpenURL { url in
                guard !model.savingSettings, let route = Route(url: url) else { return }
                if route == .settings { model.openSettings() } else { model.route = route }
            }
            .onChange(of: phase, initial: true) { _, newValue in
                guard newValue == .active else { return }
                model.restore()
                Task { await model.sync() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .quotaPaceRefresh)) { _ in model.restore() }
        }
    }
}

private struct DashboardActions: View {
    @ObservedObject var model: Dashboard
    let now: Date
    var body: some View {
        if let snapshot = model.snapshot {
            ViewThatFits(in: .horizontal) {
                Text("\(Stamp.time(snapshot.receivedAt, now: now)) \(snapshot.offline ? "离线" : "同步")")
                    .fixedSize().font(.subheadline).foregroundStyle(snapshot.offline ? Color.orange : .secondary)
                if snapshot.offline { Image(systemName: "icloud.slash").foregroundStyle(.orange) }
                Color.clear.frame(width: 0, height: 0)
            }
        }
        Button { Task { await model.sync() } } label: {
            Group {
                if model.busy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
            }.frame(width: 44, height: 44)
        }.disabled(model.busy).accessibilityLabel("同步").tint(.secondary)
        Button { model.openSettings() } label: {
            Image(systemName: "gearshape").frame(width: 44, height: 44)
        }.accessibilityLabel("设置").tint(.secondary)
    }
}

struct ConnectionView: View {
    @ObservedObject var model: Dashboard
    @State private var address = ""
    @State private var token = ""
    @FocusState private var field: Field?
    private enum Field { case address, token }
    private var canConnect: Bool { !model.busy && !address.isEmpty && !token.isEmpty }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("连接服务器").font(.title.bold())
                    VStack(alignment: .leading, spacing: 8) {
                        Text("服务器地址").font(.headline)
                        TextField("HTTPS 服务器地址", text: $address).keyboardType(.URL)
                            .textInputAutocapitalization(.never).focused($field, equals: .address)
                            .submitLabel(.next).onSubmit { field = .token }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Token").font(.headline)
                        SecureField("输入 Token，区分大小写", text: $token).keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never).focused($field, equals: .token)
                            .submitLabel(.go).onSubmit(connect)
                    }
                    if let message = model.message { Text(message).foregroundStyle(.red).font(.callout) }
                    Button(action: connect) {
                        HStack {
                            if model.busy { ProgressView() }
                            Text(model.busy ? "正在连接…" : "连接").bold()
                        }.frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent).disabled(!canConnect)
                    Label("请先核对服务器地址。应用不会保存输入的 Token，只将服务器签发的设备凭证存入本机钥匙串。", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().controlSize(.large)
                .padding(28).frame(maxWidth: 500)
                .background(.background, in: RoundedRectangle(cornerRadius: 26))
                .shadow(color: .black.opacity(0.06), radius: 20, y: 12)
                .padding(20).frame(maxWidth: .infinity)
            }.defaultScrollAnchor(.center)
        }
    }

    private func connect() {
        guard canConnect else { return }
        field = nil
        Task { [address, token] in await model.connect(address: address, token: token) }
        token = ""
    }
}

struct DashboardView: View {
    @ObservedObject var model: Dashboard
    @AppStorage("perspective") private var mode: Mode = .used
    @Environment(\.horizontalSizeClass) private var size
    @State private var column: NavigationSplitViewColumn = .sidebar
    @State private var visibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: $column) {
            Overview(model: model, mode: $mode)
                .navigationSplitViewColumnWidth(min: 300, ideal: 410, max: 470)
                .toolbar(.hidden, for: .navigationBar)
        } detail: {
            VStack(spacing: 0) {
                if size == .compact || visibility == .detailOnly {
                    HStack {
                        Button {
                            model.route = .overview
                            visibility = .all
                        } label: { Label("概览", systemImage: "chevron.left") }
                        Spacer()
                        PerspectivePicker(mode: $mode).frame(maxWidth: 150)
                    }.padding(.horizontal).frame(minHeight: 50)
                }
                if let message = model.message {
                    Text(message).font(.footnote).padding(8).frame(maxWidth: .infinity).background(.orange.opacity(0.14))
                }
                if model.route == .calendar {
                    CalendarView(model: model, mode: mode)
                } else if let pool = model.pools.first(where: { $0.id == model.selection }) {
                    DetailView(model: model, pool: pool, mode: $mode).id(model.route)
                } else if model.busy { ProgressView("正在同步…") }
                else { ContentUnavailableView("暂无读数", systemImage: "chart.bar") }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: model.route, initial: true) { _, route in
            column = route == .overview ? .sidebar : .detail
            if let id = model.selection { Task { await model.loadDetail(id) } }
        }
        .onChange(of: column) { _, value in
            if size == .compact && value == .sidebar { model.route = .overview }
        }
    }
}

struct Overview: View {
    @ObservedObject var model: Dashboard
    @Binding var mode: Mode
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                OverviewContent(model: model, mode: $mode, now: tick.date)
            }
        }
        .background(scheme == .dark ? Color(white: 0.14) : Color(red: 0.965, green: 0.969, blue: 0.976))
        .refreshable { await model.sync() }
    }
}

struct OverviewContent: View {
    @ObservedObject var model: Dashboard
    @Binding var mode: Mode
    let now: Date
    @AppStorage("showCount") private var showCount = true
    @Environment(\.colorScheme) private var scheme
    private let rowInset: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("额度概览").font(.title3.bold())
                Spacer()
                PerspectivePicker(mode: $mode).frame(maxWidth: 135)
            }.padding(.horizontal, rowInset).padding(.bottom, 18)
            if let message = model.message { Text(message).font(.callout).foregroundStyle(.orange) }
            if model.pools.isEmpty && !model.busy {
                Button("重新同步") { Task { await model.sync() } }.padding()
            }
            ForEach(model.pools) { pool in
                let selected = model.selection == pool.id
                let detail = model.details[pool.id]
                VStack(spacing: 12) {
                    Button { model.route = .pool(pool.id) } label: {
                        WeeklyReading(pool: pool, mode: mode, now: now,
                                      count: showCount && model.session?.scopes.contains("detail") == true
                                        ? detail?.accounts.count : nil)
                    }
                    if pool.id == .claude, let detail, detail.fable != nil || detail.usableFablePct != nil {
                        Button { model.route = .fable } label: {
                            FableReading(detail: detail, mode: mode, estimated: pool.status == .estimated)
                        }
                    }
                    if let wallet = detail?.wallet {
                        Button { model.route = .wallet } label: {
                            WalletLabel(wallet: wallet).padding(.horizontal, 12).frame(minHeight: 40)
                                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, rowInset).padding(.vertical, 16)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(scheme == .dark ? Color(.secondarySystemBackground) : .white)
                            .stroke(.primary.opacity(0.08))
                            .shadow(color: .black.opacity(0.035), radius: 2, y: 2)
                    }
                }
                if !selected { Divider().padding(.horizontal, rowInset) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("近期重置").font(.headline)
                    Spacer()
                    Button("未来七天 ›") { model.route = .calendar }.font(.subheadline.bold())
                }.frame(minHeight: 44)
                EventsView(model: model, mode: mode, now: now, limit: 3)
            }.padding(.horizontal, rowInset).padding(.top, 10)
        }.padding(.horizontal, 22).padding(.vertical, 18)
    }
}

struct WeeklyReading: View {
    let pool: Pool
    let mode: Mode
    let now: Date
    let count: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { title.fixedSize(); Spacer(minLength: 0); value.fixedSize() }
                VStack(alignment: .leading) { title; value }
            }
            UsageBar(used: pool.usedPct, expected: pool.expectedUsedPct)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { stamp.fixedSize(); Spacer(minLength: 0); reset.fixedSize() }
                VStack(alignment: .leading, spacing: 4) { stamp; reset }
            }.font(.subheadline)
            if let reason = pool.reason, !reason.isEmpty {
                Text(reason).font(.footnote).foregroundStyle(.orange)
            }
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private var title: some View {
        HStack {
            ProviderTitle(provider: pool.id, size: 24).font(.title3)
            if let count { Text("\(count) 个账号").font(.subheadline).foregroundStyle(.secondary) }
        }
    }
    private var value: some View {
        QuotaValue(mode: mode, used: pool.usedPct, estimated: pool.status == .estimated, font: .title.bold())
    }
    private var stamp: some View {
        let state = pool.state(at: now)
        return HStack(spacing: 7) {
            Pace(pool: pool, mode: mode)
            Text("\(Stamp.time(pool.observedAt, now: now)) \(state == "读数" ? "实测" : state)")
                .foregroundStyle(state == "读数" ? Color.secondary : .orange)
        }
    }
    @ViewBuilder private var reset: some View {
        if let date = pool.nextResetAt, date > now {
            Text(mode.reset(at: date, recovery: pool.recoveryPp, now: now)).foregroundStyle(.secondary)
        }
    }
}

struct FableReading: View {
    let detail: Details
    let mode: Mode
    let estimated: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Fable").fontWeight(.semibold)
                Spacer(minLength: 4)
                if let fable = detail.fable {
                    QuotaValue(mode: mode, used: fable.usedPct, estimated: estimated, font: .headline)
                } else {
                    Text("可用 \(Mode.used.percent(detail.usableFablePct))").bold()
                }
            }
            if let fable = detail.fable {
                UsageBar(used: fable.usedPct, expected: fable.expectedUsedPct, thickness: 4)
                let pace = fable.paceUsedPp?.rounded() ?? 0
                Text(mode.pace(fable.paceUsedPp)).fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(pace == 0 ? Color.secondary : (pace > 0 ? .red : .green))
            }
        }.font(.subheadline).frame(minHeight: 40).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

struct WalletLabel: View {
    let wallet: Details.Wallet
    var body: some View {
        HStack {
            Text("\(wallet.credits?.formatted(.number.precision(.fractionLength(2))) ?? "—") 积分")
            Spacer()
            Text("\(wallet.expiries.count) 张重置卡")
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline.weight(.semibold)).contentShape(Rectangle())
    }
}

struct PerspectivePicker: View {
    @Binding var mode: Mode
    var body: some View {
        Picker("额度视角", selection: $mode) {
            ForEach(Mode.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
        }.pickerStyle(.segmented)
    }
}
