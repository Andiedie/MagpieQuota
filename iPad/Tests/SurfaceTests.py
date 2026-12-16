"""Offline checks for app and extension targets, without starting a simulator."""
import json
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def source(name):
    return (ROOT / name).read_text()


class SurfaceTests(unittest.TestCase):
    def test_brand_is_outside_navigation(self):
        app = source("App/QuotaPaceApp.swift")
        window = app.split("WindowGroup {")[1].split(".onOpenURL")[0]
        self.assertLess(window.find("BrandTitle("), window.find("ConnectionView("))
        self.assertIn("BrandTitle(", window)
        self.assertIn("DashboardView(", window)
        self.assertIn("SettingsView(", window)
        shared = source("Shared/Presentation.swift")
        self.assertRegex(shared, r'(?s)struct BrandTitle.*?Image\("QuotaPaceLogo"\).*?Text\("QuotaPace"\)')
        self.assertIn("BrandTitle(", source("Widget/QuotaPaceWidget.swift"))

    @unittest.skipUnless(shutil.which("magick"), "ImageMagick required for pixel comparison")
    def test_home_icon_matches_header(self):
        icon = ROOT / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
        header = ROOT / "Shared/Logos.xcassets/QuotaPaceLogo.imageset/icon-192.png"
        size = subprocess.check_output(["magick", "identify", "-format", "%wx%h %[opaque]", icon], text=True)
        self.assertEqual(size.lower(), "1024x1024 true")

        def pixels(path):
            return subprocess.check_output(["magick", path, "-resize", "64x64!", "-depth", "8", "RGB:-"])

        # Allow for antialiasing at different source resolutions.
        actual, reference = pixels(icon), pixels(header)
        self.assertEqual(len(actual), len(reference))
        mse = sum((a - b) ** 2 for a, b in zip(actual, reference)) / len(reference)
        self.assertLess(mse ** 0.5, 6)

    def test_images_in_both_targets(self):
        for image, filename in [("QuotaPaceLogo", "icon-192"), ("claude", "claude"),
                                ("codex", "codex"), ("gemini", "gemini")]:
            folder = ROOT / "Shared/Logos.xcassets" / (image + ".imageset")
            self.assertTrue((folder / "Contents.json").is_file(), image)
            item = json.loads((folder / "Contents.json").read_text())["images"][0]
            self.assertEqual((folder / item["filename"]).read_bytes(),
                             (ROOT.parent / "Web/public" / (filename + ".png")).read_bytes())
        phases = source("QuotaPace.xcodeproj/project.pbxproj").split("Begin PBXResourcesBuildPhase")[1]
        self.assertEqual(phases.count("Logos.xcassets in Resources"), 2)

    def test_long_email_only_in_account_detail(self):
        detail = source("App/DetailView.swift")
        self.assertTrue("Text(verbatim: account.displayName)" in detail)
        self.assertIn(".privacySensitive()", detail)
        self.assertTrue(".typesettingLanguage(" in detail, "avoid inserting word hyphens in identifiers")
        self.assertIn(".fixedSize(horizontal: false, vertical: true)", detail)
        for path in ["App/SettingsView.swift", "Shared/Storage.swift", "Widget/QuotaPaceWidget.swift",
                     "Shared/Presentation.swift"]:
            self.assertNotRegex(source(path), r"(?i)email|邮箱|account\.displayName")

    def test_sidebar_and_account_surfaces(self):
        app = source("App/QuotaPaceApp.swift")
        detail = source("App/DetailView.swift")
        self.assertIn("NavigationSplitView(", app)
        for title in ["额度概览", "近期重置", "Fable", "重置卡"]:
            self.assertIn(title, app + detail)
        for title in ["账号明细", "七天重置预测", "套餐 · 倍率", "Fable 可用"]:
            self.assertIn(title, detail)
        for text in ["进度条显示原始", "已计入通用", "轨道始终", "已连接 QuotaPace", "服务检查", "假设此后"]:
            self.assertNotIn(text, app + detail)
        self.assertIn(".refreshable", app)
        self.assertIn(".refreshable", detail)

    def test_reading_time_in_app_and_widget(self):
        app = source("App/QuotaPaceApp.swift")
        widget = source("Shared/Presentation.swift")
        self.assertNotIn("实测", app + widget + source("App/SettingsView.swift"))
        self.assertIn("ReadingTime(pool: pool, now: now)", app)
        self.assertIn("ReadingTime(pool: pool, now: now)", widget.split("struct PoolRow:")[1])
        self.assertIn("pool.readingTime(at: now)", widget)

    def test_seven_day_forecast_is_a_list_of_changes(self):
        detail = source("App/DetailView.swift")
        for removed in ["Charts", "Chart(", "ForecastChart", "AreaMark", "LineMark", ".chart", "AxisMarks", "→",
                        "change.before", "change.after", "last.after", "重置后"]:
            self.assertFalse(removed in detail, removed)
        self.assertIn("EventsView(", source("App/QuotaPaceApp.swift"))
        self.assertEqual(detail.count("EventsView("), 2)
        events = detail.split("struct EventsView:")[1]
        for text in [".upcoming(", "Stamp.time(", "ProviderTitle(", "mode.recovery(event.recoveryPp)"]:
            self.assertIn(text, events)
        self.assertNotRegex(events, r"mode\.percent|UsageBar|Grid\(|Table\(")

    def test_next_reset_uses_recovery_only(self):
        detail = source("App/DetailView.swift")
        for path, field in [("App/QuotaPaceApp.swift", "pool.recoveryPp"), ("App/DetailView.swift", "fable.recoveryPp"),
                            ("Shared/Presentation.swift", "pool.recoveryPp")]:
            code = source(path)
            self.assertTrue("mode.reset(" in code, path)
            self.assertIn(field, code)
            self.assertNotIn("afterUsedPct", code)
            self.assertNotIn("重置后", code)
        self.assertNotIn("expiry.formatted", detail)
        self.assertNotIn("short: true", source("Widget/QuotaPaceWidget.swift"))

    def test_only_device_settings_can_edit_perspective(self):
        app = source("App/QuotaPaceApp.swift")
        settings = source("App/SettingsView.swift")
        device = settings.split("struct DeviceSettings:")[1]
        readings = app.split("struct DashboardView:")[1] + source("App/DetailView.swift") + source("Shared/Presentation.swift")
        self.assertNotRegex(readings, r'Picker\(|\$mode|@Binding var mode|@AppStorage\("perspective"\)')
        self.assertEqual(app.count('@AppStorage("perspective")'), 1)
        self.assertIn("SettingsView(model: model, mode: $mode)", app)
        self.assertIn("DashboardView(model: model, mode: mode)", app)
        self.assertEqual(settings.count("selection: $mode"), 1)
        self.assertIn('Picker("额度视角", selection: $mode)', device)
        self.assertIn("Mode.allCases", device)
        widget = source("Widget/QuotaPaceWidget.swift")
        self.assertIn('default: .used) var perspective: ViewChoice', widget)
        self.assertIn('entry.configuration.perspective.mode', widget)
        self.assertIn('entry.configuration.source.provider', widget)
        self.assertNotIn("@AppStorage", widget)

    def test_account_readings_include_perspective(self):
        detail = source("App/DetailView.swift")
        reading = detail.split("private func reading(")[1].split("private func walletView(")[0]
        self.assertIn("QuotaValue(mode: mode, used: window?.usedPct", reading)
        self.assertIn("window?.estimated", reading)
        self.assertNotIn('Text("周额度\\(mode.rawValue)', detail)

    def test_labeled_readings_and_fable_pace(self):
        app = source("App/QuotaPaceApp.swift")
        shared = source("Shared/Presentation.swift")
        self.assertTrue("struct QuotaValue:" in shared)
        value = shared.split("struct QuotaValue:")[1].split("enum PoolLayout")[0]
        self.assertLess(value.index("Text(mode.rawValue)"), value.index("mode.percent("))
        self.assertIn(".caption", value)
        self.assertIn("QuotaValue(", shared.split("struct PoolRow:")[1])
        self.assertIn("QuotaValue(", app.split("struct WeeklyReading:")[1].split("struct FableReading:")[0])
        fable = app.split("struct FableReading:")[1].split("struct WalletLabel:")[0]
        self.assertLess(fable.index("QuotaValue("), fable.index("UsageBar("))
        self.assertLess(fable.index("UsageBar("), fable.index("mode.pace("))
        self.assertIn(".padding(.horizontal,", app.split(".buttonStyle(.plain)")[-1].split(".background {")[0])

    def test_read_only_account_details(self):
        detail = source("App/DetailView.swift")
        self.assertRegex(detail, r"(?s)if size == \.compact && !isFable \{\s*WeeklyReading\(.*?\} else \{\s*HStack \{\s*ProviderTitle")
        self.assertIn("window.capPct", detail)
        self.assertIn("window?.rawExpected", detail)
        self.assertIn("week?.weight", detail)
        self.assertIn("UsageBar(", detail)
        app = "\n".join(path.read_text() for path in (ROOT / "App").glob("*.swift"))
        code = app + source("Shared/Settings.swift")
        for removed in ["账号与额度", "管理账号", "计入额度", "恢复自动设置", "AccountEditor", "AccountSettings",
                        "manageAccounts", "settingsProvider", "resetAccount", "case account(", "ServerSettings.Account"]:
            self.assertFalse(removed in code, removed)
        self.assertNotRegex(source("Shared/Settings.swift"), r"\baccounts?\b")

    def test_single_refresh_threshold_and_separate_gemini(self):
        settings = source("App/SettingsView.swift")
        refresh = settings.split("struct RefreshSettings:")[1].split("struct DeviceSettings:")[0]
        sources = settings.split("struct SourceSettings:")[1].split("struct SourceEditor:")[0]
        self.assertEqual(refresh.count("TextField("), 1)
        for label in ["账号状态超过", "分钟时刷新", ".numberPad", ".refresh("]:
            self.assertIn(label, refresh)
        self.assertNotRegex(refresh, r"Toggle\(|[Gg]emini|[Mm]agpie")
        self.assertIn("Gemini CLI", sources)
        self.assertIn(".gemini(", sources)
        self.assertNotIn(".refresh(", sources)
        code = settings + source("App/QuotaPaceApp.swift") + source("Shared/Settings.swift")
        for obsolete in ["同步间隔", "syncMinutes", "magpieMinutes", "geminiMinutes", "refreshStale"]:
            self.assertFalse(obsolete in code, obsolete)

    def test_connect_only_when_disconnected(self):
        app = source("App/QuotaPaceApp.swift")
        self.assertRegex(app, r"if model.session == nil \{\s*ConnectionView\(model: model\)\s*\} else if model.route == .settings")
        login = app.split("struct ConnectionView:")[1].split("struct DashboardView:")[0]
        self.assertIn('model.busy ? "正在连接…" : "连接服务器"', login)
        self.assertEqual(app.count("连接服务器"), 1)
        self.assertNotRegex(login, "设备凭证|钥匙串")
        self.assertNotIn("连接服务器", source("App/SettingsView.swift"))
        widget = source("Widget/QuotaPaceWidget.swift")
        self.assertIn('if !entry.connected { Text("连接服务器") }', widget)
        self.assertRegex(widget, r'if entry.connected \{\s*Button\(intent: SyncIntent\(')

    def test_delete_requires_local_confirmation(self):
        settings = source("App/SettingsView.swift")
        device = settings.split("struct DeviceSettings:")[1]
        for path in ["App/QuotaPaceApp.swift", "App/DetailView.swift", "Widget/QuotaPaceWidget.swift"]:
            self.assertNotIn("删除服务器", source(path))
        self.assertNotRegex(settings, "断开连接|本机权限|服务计算|编辑主屏幕|生效范围")
        self.assertIn("if let session = model.session", device)
        self.assertIn('Button("删除服务器", role: .destructive) { confirm = true }', device)
        self.assertIn('.alert("删除服务器？", isPresented: $confirm)', device)
        self.assertIn('Button("取消", role: .cancel) {}', device)
        self.assertIn('Button("删除服务器", role: .destructive) { model.disconnect() }', device)
        self.assertIn("仅从本机移除", device)
        self.assertIn("不影响服务器和其他设备", device)
        self.assertEqual(settings.count("model.disconnect()"), 1)

    def test_settings_controls_and_legacy_preferences(self):
        app = source("App/QuotaPaceApp.swift")
        settings = ROOT / "App/SettingsView.swift"
        self.assertTrue(settings.is_file())
        controls = settings.read_text()
        for label in ["来源", "自动刷新", "本机显示", "添加来源", "编辑来源", "移除来源",
                      "检测连接", "清除密钥",
                      "显示账号数", "外观", "删除服务器"]:
            self.assertIn(label, controls)
        for action in [".refresh(", ".source(", ".remove("]:
            self.assertIn(action, controls)
        self.assertIn("SecureField(", controls)
        self.assertIn(".confirmationDialog(", controls)
        self.assertIn("NavigationSplitView(", controls)
        self.assertIn('@AppStorage("perspective")', app)
        for key in ["showCount", "appearance"]:
            self.assertIn('@AppStorage("' + key + '")', app)
            self.assertIn('@AppStorage("' + key + '")', controls)
        self.assertIn(".preferredColorScheme(", app)
        self.assertIn("Task.sleep(", app)

    def test_large_text_overview_prioritizes_names_and_stacks_wallet(self):
        app = source("App/QuotaPaceApp.swift")
        weekly = app.split("struct WeeklyReading:")[1].split("struct FableReading:")[0]
        self.assertIn(".layoutPriority(1)", weekly.split("private var title:")[1])
        wallet = app.split("struct WalletLabel:")[1]
        self.assertIn("ViewThatFits(in: .horizontal)", wallet)
        self.assertIn("VStack(alignment: .leading", wallet)

    def test_local_settings_navigation(self):
        settings = source("App/SettingsView.swift")
        navigation = settings.split("struct SettingsView:")[1].split("private extension View")[0]
        self.assertIn("page: SettingsPage = .device", navigation)
        self.assertIn("page != .device", navigation)
        self.assertIn("size == .compact || visibility == .detailOnly", navigation)
        self.assertIn('Picker("设置", selection: $page)', navigation)
        self.assertIn(".pickerStyle(.segmented)", navigation)
        app = source("App/QuotaPaceApp.swift")
        self.assertIn('Button("完成") { model.closeSettings() }', app)
        self.assertIn('Label("概览", systemImage: "chevron.left")', app)
        self.assertIn("column = route == .overview ? .sidebar : .detail", app)


if __name__ == "__main__":
    unittest.main()
