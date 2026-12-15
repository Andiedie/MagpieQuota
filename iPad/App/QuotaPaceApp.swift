import SwiftUI
import WidgetKit

@main struct QuotaPaceApp: App {
    @StateObject private var model = Dashboard()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if model.session == nil {
                    PairingView(model: model)
                } else {
                    DashboardView(model: model)
                }
            }
            .tint(.teal)
            .onOpenURL { url in
                if let route = Route(url: url) { model.route = route }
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

struct PairingView: View {
    @ObservedObject var model: Dashboard
    @State private var address = ""
    @State private var code = ""
    @FocusState private var field: Field?
    private enum Field { case address, code }

    var body: some View {
        ZStack {
            LinearGradient(colors: [.teal.opacity(0.14), Color(.systemGroupedBackground)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Image(systemName: "chart.bar.xaxis").font(.largeTitle.bold()).foregroundStyle(.white)
                        .frame(width: 68, height: 68).background(.teal.gradient, in: RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("连接 QuotaPace").font(.largeTitle.bold())
                        Text("在管理端生成一次性配对码，在此查看每周额度、配速和重置时间。")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("服务地址").font(.headline)
                        TextField("HTTPS 服务地址", text: $address).keyboardType(.URL)
                            .textInputAutocapitalization(.never).focused($field, equals: .address)
                            .submitLabel(.next).onSubmit { field = .code }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("配对码").font(.headline)
                        SecureField("16 位大写字母或数字，可含连字符", text: $code)
                            .textInputAutocapitalization(.characters).focused($field, equals: .code)
                            .onSubmit(connect)
                    }
                    if let message = model.message { Text(message).foregroundStyle(.red).font(.callout) }
                    Button(action: connect) {
                        HStack {
                            if model.busy { ProgressView() }
                            Text(model.busy ? "正在连接…" : "配对并同步").bold()
                        }.frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent).disabled(model.busy || address.isEmpty || code.isEmpty)
                    Label("请先核对服务地址。设备凭证保存在钥匙串中，仅用于读取授权数据。", systemImage: "lock.shield")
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
        guard !model.busy else { return }
        field = nil
        Task { await model.pair(address: address, code: code) }
    }
}

struct DashboardView: View {
    @ObservedObject var model: Dashboard
    @AppStorage("perspective") private var mode: Mode = .used
    @Environment(\.horizontalSizeClass) private var size
    @State private var column: NavigationSplitViewColumn = .sidebar

    private var selection: Binding<Route?> {
        Binding(get: {
            if model.route == .overview {
                return size == .regular ? model.selection.map(Route.pool) : nil
            }
            return model.route
        }, set: { model.route = $0 ?? .overview })
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            List(selection: selection) {
                Section {
                    PerspectivePicker(mode: $mode).listRowBackground(Color.clear)
                    ForEach(model.pools) { pool in
                        NavigationLink(value: Route.pool(pool.id)) {
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                PoolRow(pool: pool, mode: mode, now: context.date, layout: .sidebar)
                                    .padding(.vertical, 7)
                            }
                        }
                    }
                } footer: {
                    if let snapshot = model.snapshot {
                        Text("\(snapshot.offline ? "离线 · 上次同步" : "同步于") \(Stamp.time(snapshot.receivedAt))")
                    }
                }
                Section {
                    NavigationLink(value: Route.calendar) { Label("重置日历", systemImage: "calendar") }
                    NavigationLink(value: Route.settings) { Label("设置", systemImage: "slider.horizontal.3") }
                }
                if let message = model.message { Text(message).font(.callout).foregroundStyle(.orange) }
                if model.pools.isEmpty && !model.busy { Button("重新同步") { Task { await model.sync() } } }
            }
            .listStyle(.sidebar).navigationTitle("额度概览")
            .navigationSplitViewColumnWidth(min: 268, ideal: 320, max: 420)
            .toolbar { syncButton }.refreshable { await model.sync() }
        } detail: {
            Group {
                switch model.route {
                case .calendar: CalendarView(model: model, mode: mode)
                case .settings: SettingsView(model: model, mode: $mode)
                case .overview, .pool:
                    if let pool = model.pools.first(where: { $0.id == model.selection }) {
                        DetailView(model: model, pool: pool, mode: $mode).id(pool.id)
                    } else if model.busy { ProgressView("正在同步…") }
                    else { ContentUnavailableView("暂无读数", systemImage: "chart.bar", description: Text(model.message ?? "请同步或重新选择供应商。")) }
                }
            }
            .toolbar { syncButton }
            .safeAreaInset(edge: .top) {
                if let message = model.message {
                    Text(message).font(.footnote).padding(8).frame(maxWidth: .infinity).background(.orange.opacity(0.14))
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: model.route, initial: true) { _, route in
            column = route == .overview ? .sidebar : .detail
            if case .pool(let id) = route { Task { await model.loadDetail(id) } }
        }
        .sheet(isPresented: Binding(get: { model.showGuide && model.snapshot != nil }, set: { model.showGuide = $0 })) {
            VStack(alignment: .leading, spacing: 18) {
                Label("已连接 QuotaPace", systemImage: "checkmark.circle.fill").font(.title.bold()).foregroundStyle(.teal)
                Text(model.session?.base.host ?? "")
                Text("已授权 · " + permissions(model.session))
                Text("长按主屏幕空白处，选择「编辑」→「添加小组件」，搜索 QuotaPace。长按小组件可切换供应商和已用／剩余视角。")
                Button("查看额度") { model.showGuide = false }.buttonStyle(.borderedProminent)
            }.padding(30).presentationDetents([.medium])
        }
    }

    private var syncButton: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { Task { await model.sync() } } label: {
                if model.busy { ProgressView() } else { Label("同步", systemImage: "arrow.triangle.2.circlepath") }
            }.disabled(model.busy).accessibilityLabel("同步")
        }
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

private func permissions(_ session: Session?) -> String {
    [("summary", "汇总与预测"), ("detail", "账号明细"), ("wallet", "积分")]
        .compactMap { session?.scopes.contains($0.0) == true ? $0.1 : nil }.joined(separator: "、")
}

struct SettingsView: View {
    @ObservedObject var model: Dashboard
    @Binding var mode: Mode
    @State private var confirm = false

    var body: some View {
        Form {
            Section("额度视角") {
                PerspectivePicker(mode: $mode)
                Text("轨道始终填充已用量，细线表示匀速进度。红色表示用得快，绿色表示有富余。切换剩余视角会反转配速符号。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("当前服务") {
                LabeledContent("地址", value: model.session?.base.absoluteString ?? "—")
                LabeledContent("本机权限", value: permissions(model.session))
                LabeledContent("服务计算", value: Stamp.time(model.snapshot?.summary.generatedAt))
                LabeledContent("最近同步", value: Stamp.time(model.snapshot?.receivedAt))
                Button("添加桌面小组件") { model.showGuide = true }.disabled(model.snapshot == nil)
            }
            Section {
                Button("解除配对", role: .destructive) { confirm = true }
            } footer: { Text("更换服务前请先解除配对。此操作仅删除本机凭证和缓存。如需撤销设备权限，请在管理端操作。") }
        }
        .navigationTitle("设置")
        .confirmationDialog("删除本机的配对和缓存？", isPresented: $confirm, titleVisibility: .visible) {
            Button("解除配对", role: .destructive) { model.disconnect() }
            Button("取消", role: .cancel) {}
        }
    }
}
