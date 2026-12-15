import SwiftUI

enum Appearance: String, CaseIterable {
    case system = "跟随系统", light = "浅色", dark = "深色"
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor final class SettingsController: ObservableObject {
    @Published private(set) var value: ServerSettings?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var failed = false

    func load(_ model: Dashboard) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        value = nil
        notice = nil
        do { value = try await model.settings() }
        catch { show(error) }
    }

    @discardableResult func apply(_ action: ServerSettings.Action, model: Dashboard) async -> Bool {
        guard let current = value, !busy else { return false }
        busy = true
        defer { busy = false }
        notice = nil
        do {
            let response = try await model.settings(current.change(action))
            failed = false
            if case .source(_, _, _, true) = action {
                notice = "检测连接成功，尚未保存。"
            } else {
                value = response
                notice = "已保存到服务器。"
                Task { await model.sync() }
            }
            return true
        } catch ServiceError.conflict {
            value = nil
            do {
                value = try await model.settings()
                failed = true
                notice = "其他设备已修改设置，已重新载入。请重新编辑。"
            } catch { show(error) }
        } catch {
            if let reason = error as? ServiceError, [.readOnly, .unsupported, .expired].contains(reason) {
                value = nil
            }
            show(error)
        }
        return false
    }

    private func show(_ error: Error) {
        failed = true
        notice = ((error as? ServiceError) ?? (error is DecodingError ? .incompatible : .unavailable)).localizedDescription
    }
}

private enum SettingsPage: String, CaseIterable, Identifiable {
    case sources = "来源", accounts = "账号与额度", refresh = "自动刷新", device = "本机显示"
    var id: Self { self }
    var icon: String {
        switch self {
        case .sources: return "externaldrive"
        case .accounts: return "person"
        case .refresh: return "arrow.clockwise"
        case .device: return "eye"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: Dashboard
    @Binding var mode: Mode
    @StateObject private var editor = SettingsController()
    @State private var page: SettingsPage = .sources
    @State private var provider: Provider = .claude
    @State private var column: NavigationSplitViewColumn = .detail
    @State private var visibility: NavigationSplitViewVisibility = .all
    @Environment(\.horizontalSizeClass) private var size

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: $column) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("设置").font(.title2.bold()).padding(.leading, 12)
                    ForEach(SettingsPage.allCases) { item in
                        if item == .sources || item == .device {
                            Text(item == .sources ? "服务器" : "此设备").font(.subheadline.bold()).foregroundStyle(.secondary)
                                .padding(.leading, 12).padding(.top, 30).padding(.bottom, 6)
                        }
                        Button {
                            page = item
                            column = .detail
                        } label: {
                            Label(item.rawValue, systemImage: item.icon).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                .padding(.horizontal, 12).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(page == item ? Color.blue : .primary)
                            .background(page == item ? Color.blue.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(24)
            }.background(Color(.systemGroupedBackground)).navigationSplitViewColumnWidth(min: 240, ideal: 350, max: 400)
                .toolbar(.hidden, for: .navigationBar)
        } detail: {
            VStack(spacing: 0) {
                if size == .compact || visibility == .detailOnly {
                    Picker("设置", selection: $page) {
                        ForEach(SettingsPage.allCases) { item in Text(item.rawValue).tag(item) }
                    }.pickerStyle(.menu).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal)
                }
                if page == .device {
                    DeviceSettings(model: model, mode: $mode)
                } else {
                    if editor.busy { ProgressView().padding(.vertical, 8) }
                    if let notice = editor.notice {
                        Text(notice).font(.callout).foregroundStyle(editor.failed ? Color.orange : .green)
                            .padding(.horizontal).padding(.top, 10).accessibilityAddTraits(.isStaticText)
                    }
                    if let settings = editor.value {
                        ScrollView {
                            Group {
                                switch page {
                                case .sources: SourceSettings(settings: settings) { id in provider = id; page = .accounts }
                                case .accounts: AccountSettings(settings: settings, provider: $provider)
                                case .refresh: RefreshSettings(settings: settings)
                                case .device: EmptyView()
                                }
                            }.id(settings.revision).frame(maxWidth: 710, alignment: .leading).padding(24).frame(maxWidth: .infinity)
                        }.disabled(editor.busy).scrollDismissesKeyboard(.interactively)
                    } else if !editor.busy {
                        Button("重新载入") { Task { await editor.load(model) } }.padding()
                        Button("本机显示") { page = .device }
                    }
                    Spacer(minLength: 0)
                }
            }.toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        .environmentObject(editor).environmentObject(model)
        .disabled(model.savingSettings)
        .task {
            if let chosen = model.settingsProvider { provider = chosen; page = .accounts }
            await editor.load(model)
        }
    }
}

private extension View {
    func settingsCard() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(.separator), lineWidth: 0.6))
    }
}

private struct SaveRow: View {
    var cancel: () -> Void
    var save: () -> Void
    var body: some View {
        HStack {
            Text("所有连接的设备").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button("取消", action: cancel).buttonStyle(.bordered)
            Button("保存", action: save).buttonStyle(.borderedProminent)
        }
    }
}

private struct SourceSettings: View {
    let settings: ServerSettings
    let jump: (Provider) -> Void
    @EnvironmentObject private var model: Dashboard
    @EnvironmentObject private var editor: SettingsController
    @State private var edit: ServerSettings.Source?

    var body: some View {
        if let edit {
            SourceEditor(source: edit) { self.edit = nil }
        } else {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("Magpie 来源").font(.title2.bold())
                    Spacer()
                    Button {
                        edit = .init(id: "", name: "", url: "", prefix: "", enabled: true, providers: [.claude, .codex], hasKey: false)
                    } label: { Label("添加来源", systemImage: "plus") }.disabled(settings.sources.count >= 8)
                }
                ForEach(settings.sources) { source in
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(source.name).font(.headline)
                                Text(source.url + (source.prefix.isEmpty ? "" : "/" + source.prefix))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("编辑") { edit = source }
                            Toggle(source.name, isOn: Binding(get: { source.enabled }, set: { enabled in
                                var draft = source
                                draft.enabled = enabled
                                Task { await editor.apply(.source(draft), model: model) }
                            })).labelsHidden()
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], alignment: .leading) {
                            ForEach(source.providers) { id in
                                Button { jump(id) } label: { ProviderTitle(provider: id) }.buttonStyle(.bordered).tint(.secondary)
                            }
                            Button("检测") { Task { await editor.apply(.source(source, test: true), model: model) } }
                        }.font(.subheadline)
                    }.settingsCard()
                }
                Text("独立采集").font(.subheadline.bold()).foregroundStyle(.secondary)
                Toggle(isOn: Binding(get: { settings.refresh.geminiEnabled }, set: { enabled in
                    var refresh = settings.refresh
                    refresh.geminiEnabled = enabled
                    Task { await editor.apply(.refresh(refresh), model: model) }
                })) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Gemini CLI").font(.headline)
                        Text("服务器本机").font(.subheadline).foregroundStyle(.secondary)
                        Button { jump(.gemini) } label: { ProviderTitle(provider: .gemini) }.buttonStyle(.bordered)
                    }
                }.settingsCard()
                Text("共享设置").font(.subheadline.bold()).foregroundStyle(.secondary)
                VStack(spacing: 16) {
                    LabeledContent("保存到", value: model.session?.base.host ?? "—")
                    Divider()
                    LabeledContent("生效范围", value: "所有连接的设备")
                }.settingsCard()
            }
        }
    }
}

private struct SourceEditor: View {
    @State var source: ServerSettings.Source
    var dismiss: () -> Void
    @State private var key = ""
    @State private var clearKey = false
    @State private var confirm = false
    @EnvironmentObject private var editor: SettingsController
    @EnvironmentObject private var model: Dashboard
    private var local: Bool { source.id == "local" }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text(source.id.isEmpty ? "添加来源" : "编辑来源").font(.title2.bold())
                Spacer()
                if !local && !source.id.isEmpty {
                    Button("移除来源", role: .destructive) { confirm = true }
                        .confirmationDialog("从所有连接的设备移除该来源？", isPresented: $confirm, titleVisibility: .visible) {
                            Button("确认移除", role: .destructive) {
                                Task { if await editor.apply(.remove(source.id), model: model) { dismiss() } }
                            }
                            Button("取消", role: .cancel) {}
                        }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                LabeledContent("显示名称") { TextField("名称", text: $source.name) }
                Divider()
                LabeledContent("网关地址") {
                    if local { Text(source.url) }
                    else { TextField("HTTPS 网关地址", text: $source.url).keyboardType(.URL) }
                }
                Divider()
                LabeledContent("网关密钥") {
                    SecureField(source.hasKey ? "已配置，留空保留" : "可选", text: $key)
                        .disabled(clearKey).privacySensitive()
                }
                if source.hasKey { Toggle("清除密钥", isOn: $clearKey).onChange(of: clearKey) { _, clear in if clear { key = "" } } }
                Divider()
                LabeledContent("转发前缀") { TextField("可选", text: $source.prefix) }
                Toggle("启用来源", isOn: $source.enabled)
            }.textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled().settingsCard()
            Text("供应商").font(.subheadline.bold()).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], alignment: .leading) {
                ForEach([Provider.claude, .codex]) { provider in
                    Toggle(isOn: Binding(get: { source.providers.contains(provider) }, set: { on in
                        source.providers.removeAll { $0 == provider }
                        if on { source.providers.append(provider) }
                    })) { ProviderTitle(provider: provider) }.toggleStyle(.button)
                }
            }
            Button { submit(test: true) } label: { Label("检测连接", systemImage: "arrow.clockwise") }
            SaveRow(cancel: dismiss, save: { submit(test: false) })
        }
    }

    private func submit(test: Bool) {
        Task {
            let success = await editor.apply(.source(source, key: key, clearKey: clearKey, test: test), model: model)
            if success && !test { key = ""; dismiss() }
        }
    }
}

private struct AccountSettings: View {
    let settings: ServerSettings
    @Binding var provider: Provider
    @State private var accountID: String?
    private var accounts: [ServerSettings.Account] { settings.accounts.filter { $0.provider == provider } }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("账号与额度").font(.title2.bold())
            Picker("供应商", selection: $provider) {
                ForEach(Provider.allCases) { item in Text(item.title).tag(item) }
            }.pickerStyle(.segmented).onChange(of: provider) { _, _ in accountID = nil }
            if let account = accounts.first(where: { $0.id == accountID }) ?? accounts.first {
                LabeledContent("当前账号") {
                    Picker("当前账号", selection: Binding(get: { account.id }, set: { accountID = $0 })) {
                        ForEach(accounts) { option in
                            let source = settings.sources.first { $0.id == option.sourceId }?.name
                            Text(option.label + (source.map { " · " + $0 } ?? "")).tag(option.id)
                        }
                    }.labelsHidden()
                }
                AccountEditor(original: account).id(account.id)
            } else { Text("暂无账号").foregroundStyle(.secondary) }
        }
    }
}

private struct AccountEditor: View {
    let original: ServerSettings.Account
    @State private var enabled: Bool
    @State private var caps: [String: String]
    @State private var weights: [String: String]
    @State private var confirm = false
    @State private var invalid = false
    @EnvironmentObject private var editor: SettingsController
    @EnvironmentObject private var model: Dashboard

    init(original: ServerSettings.Account) {
        self.original = original
        _enabled = State(initialValue: original.enabled)
        _caps = State(initialValue: original.caps.mapValues { String($0) })
        _weights = State(initialValue: original.weights.mapValues { String($0) })
    }

    private var windows: [String] {
        let keys = Set(original.caps.keys).union(original.weights.keys)
        let common = ["5h", "7d", "fable/7d"]
        return common.filter { keys.contains($0) || $0 == "7d" } + keys.subtracting(common).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 14) {
                Toggle("计入额度", isOn: $enabled)
                Divider()
                LabeledContent("套餐", value: original.plan.replacingOccurrences(of: "-", with: " ").capitalized)
            }.settingsCard()
            Text("计算上限与倍率").font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(windows, id: \.self) { period in
                    let title = ["7d": "7 天", "5h": "5 小时", "fable/7d": "Fable 周"][period] ?? period
                    Text(title).font(.headline)
                    LabeledContent("计算上限 (%)") {
                        TextField("自动", text: Binding(get: { caps[period] ?? "" }, set: { caps[period] = $0 }))
                            .accessibilityLabel(title + "计算上限")
                    }
                    LabeledContent("倍率 (×)") {
                        TextField("自动", text: Binding(get: { weights[period] ?? "" }, set: { weights[period] = $0 }))
                            .accessibilityLabel(title + "倍率")
                    }
                    if period != windows.last { Divider() }
                }
            }.keyboardType(.decimalPad).textFieldStyle(.roundedBorder).settingsCard()
            if invalid { Text("上限须大于 0 且不超过 100，倍率须大于 0 且不超过 1000。").font(.footnote).foregroundStyle(.red) }
            Button("恢复自动设置") { confirm = true }
                .confirmationDialog("恢复此账号的自动设置？", isPresented: $confirm, titleVisibility: .visible) {
                    Button("恢复自动设置", role: .destructive) { Task { await editor.apply(.resetAccount(original.id), model: model) } }
                    Button("取消", role: .cancel) {}
                }
            SaveRow(cancel: {
                enabled = original.enabled
                caps = original.caps.mapValues { String($0) }
                weights = original.weights.mapValues { String($0) }
                invalid = false
            }, save: save)
        }
    }

    private func save() {
        var account = original
        account.enabled = enabled
        do {
            account.caps = try ServerSettings.Account.numbers(caps, limit: 100)
            account.weights = try ServerSettings.Account.numbers(weights, limit: 1000)
            invalid = false
            Task { await editor.apply(.account(account), model: model) }
        } catch { invalid = true }
    }
}

private struct RefreshSettings: View {
    let settings: ServerSettings
    @State private var magpie: String
    @State private var gemini: String
    @State private var stale: String
    @State private var active: Bool
    @State private var invalid = false
    @EnvironmentObject private var editor: SettingsController
    @EnvironmentObject private var model: Dashboard

    init(settings: ServerSettings) {
        self.settings = settings
        _magpie = State(initialValue: String(settings.refresh.magpieMinutes))
        _gemini = State(initialValue: String(settings.refresh.geminiMinutes))
        _stale = State(initialValue: String(settings.refresh.staleMinutes))
        _active = State(initialValue: settings.refresh.refreshStale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("自动刷新").font(.title2.bold())
            VStack(spacing: 14) {
                minutes("Magpie 缓存", $magpie)
                Divider()
                minutes("Gemini CLI", $gemini)
                Divider()
                Toggle("读数过旧时主动刷新", isOn: $active)
                if active { minutes("读数超过", $stale) }
            }.settingsCard()
            if invalid { Text("请输入 1 至 1440 之间的整数分钟。").foregroundStyle(.red).font(.footnote) }
            Text("上次实测").font(.headline)
            VStack(spacing: 14) {
                ForEach(model.pools) { pool in
                    LabeledContent { Text(Stamp.time(pool.observedAt)) } label: { ProviderTitle(provider: pool.id) }
                }
            }.settingsCard()
            SaveRow(cancel: {
                magpie = String(settings.refresh.magpieMinutes)
                gemini = String(settings.refresh.geminiMinutes)
                stale = String(settings.refresh.staleMinutes)
                active = settings.refresh.refreshStale
                invalid = false
            }, save: save)
        }
    }

    private func minutes(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack {
                TextField("分钟", text: text).textFieldStyle(.roundedBorder).keyboardType(.numberPad)
                    .frame(maxWidth: 90).accessibilityLabel(title)
                Text("分钟")
            }
        }
    }

    private func save() {
        guard let m = Int(magpie), let g = Int(gemini), let s = active ? Int(stale) : settings.refresh.staleMinutes,
              [m, g, s].allSatisfy({ (1...1440).contains($0) }) else { invalid = true; return }
        invalid = false
        let draft = ServerSettings.Refresh(magpieMinutes: m, geminiMinutes: g, refreshStale: active,
                                           staleMinutes: s, geminiEnabled: settings.refresh.geminiEnabled)
        Task { await editor.apply(.refresh(draft), model: model) }
    }
}

private struct DeviceSettings: View {
    @ObservedObject var model: Dashboard
    @Binding var mode: Mode
    @AppStorage("showCount") private var showCount = true
    @AppStorage("appearance") private var appearance: Appearance = .system
    @AppStorage("syncMinutes") private var syncMinutes = 10
    @State private var confirm = false

    private var permissions: String {
        [("summary", "汇总与预测"), ("detail", "账号明细"), ("wallet", "积分"), ("manage", "共享设置")]
            .compactMap { model.session?.scopes.contains($0.0) == true ? $0.1 : nil }.joined(separator: "、")
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("本机显示").font(.title2.bold())
                VStack(spacing: 16) {
                    LabeledContent("额度视角") { PerspectivePicker(mode: $mode).frame(maxWidth: 160) }
                    Divider()
                    Toggle("显示账号数", isOn: $showCount)
                    Divider()
                    LabeledContent("外观") {
                        Picker("外观", selection: $appearance) {
                            ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden()
                    }
                    Divider()
                    LabeledContent("前台同步间隔") {
                        Picker("同步间隔", selection: $syncMinutes) {
                            ForEach([5, 10, 30], id: \.self) { Text("\($0) 分钟").tag($0) }
                        }.labelsHidden()
                    }
                }.settingsCard()
                Text("仅此设备").font(.headline)
                VStack(spacing: 16) {
                    DisclosureGroup("桌面小组件") { Text("编辑主屏幕 → 添加小组件 → QuotaPace").font(.callout) }
                    Divider()
                    LabeledContent("服务器地址", value: model.session?.base.absoluteString ?? "—")
                    LabeledContent("本机权限", value: permissions)
                    LabeledContent("服务计算", value: Stamp.time(model.snapshot?.summary.generatedAt))
                    LabeledContent("最近同步", value: Stamp.time(model.snapshot?.receivedAt))
                }.settingsCard()
                Button("断开连接", role: .destructive) { confirm = true }
                    .confirmationDialog("断开连接并删除本机凭证和缓存？", isPresented: $confirm, titleVisibility: .visible) {
                        Button("断开连接", role: .destructive) { model.disconnect() }
                        Button("取消", role: .cancel) {}
                    }
            }.frame(maxWidth: 710, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }
    }
}