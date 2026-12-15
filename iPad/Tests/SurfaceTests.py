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

    def test_sidebar_and_account_surfaces(self):
        app = source("App/QuotaPaceApp.swift")
        detail = source("App/DetailView.swift")
        self.assertIn("NavigationSplitView(", app)
        for title in ["额度概览", "近期重置", "实测", "Fable", "重置卡"]:
            self.assertIn(title, app + detail)
        for title in ["账号明细", "管理账号", "七天重置预测", "套餐 · 倍率", "Fable 可用"]:
            self.assertIn(title, detail)
        for text in ["进度条显示原始", "已计入通用", "轨道始终", "已连接 QuotaPace"]:
            self.assertNotIn(text, app + detail)
        self.assertIn(".refreshable", app)
        self.assertIn(".refreshable", detail)
        self.assertIn(".stepEnd", detail)

    def test_settings_controls_and_legacy_preferences(self):
        app = source("App/QuotaPaceApp.swift")
        settings = ROOT / "App/SettingsView.swift"
        self.assertTrue(settings.is_file())
        controls = settings.read_text()
        for label in ["来源", "账号与额度", "自动刷新", "本机显示", "添加来源", "编辑来源", "移除来源",
                      "检测连接", "清除密钥", "计入额度", "计算上限", "倍率", "恢复自动", "读数过旧时主动刷新",
                      "显示账号数", "外观", "同步间隔", "断开连接"]:
            self.assertIn(label, controls)
        for action in [".refresh(", ".source(", ".remove(", ".account(", ".resetAccount("]:
            self.assertIn(action, controls)
        self.assertIn("SecureField(", controls)
        self.assertIn(".confirmationDialog(", controls)
        self.assertIn("NavigationSplitView(", controls)
        self.assertIn('@AppStorage("perspective")', app)
        for key in ["showCount", "appearance", "syncMinutes"]:
            self.assertIn('@AppStorage("' + key + '")', app)
            self.assertIn('@AppStorage("' + key + '")', controls)
        self.assertIn(".preferredColorScheme(", app)
        self.assertIn("Task.sleep(", app)


if __name__ == "__main__":
    unittest.main()
