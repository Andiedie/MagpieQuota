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
        for title in ["额度概览", "近期重置", "实测", "Fable", "重置卡"]:
            self.assertIn(title, app + detail)
        for title in ["账号明细", "七天重置预测", "套餐 · 倍率", "Fable 可用"]:
            self.assertIn(title, detail)
        for text in ["进度条显示原始", "已计入通用", "轨道始终", "已连接 QuotaPace"]:
            self.assertNotIn(text, app + detail)
        self.assertIn(".refreshable", app)
        self.assertIn(".refreshable", detail)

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

    def test_settings_controls_and_legacy_preferences(self):
        app = source("App/QuotaPaceApp.swift")
        settings = ROOT / "App/SettingsView.swift"
        self.assertTrue(settings.is_file())
        controls = settings.read_text()
        for label in ["来源", "自动刷新", "本机显示", "添加来源", "编辑来源", "移除来源",
                      "检测连接", "清除密钥",
                      "显示账号数", "外观", "断开连接"]:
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


if __name__ == "__main__":
    unittest.main()
