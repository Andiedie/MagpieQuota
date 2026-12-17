# 参与开发

欢迎用中文或英文提交 [Issue](https://github.com/Andiedie/QuotaPace/issues) 和 Pull Request。复现问题时请用虚构数据，尤其要遮住邮箱、网关地址、余额和卡片信息。

## 各平台验证

| 平台 | 运行方式 |
| --- | --- |
| Linux 服务 | `python3 -B -m unittest discover -s Server -v` 和 `sh -n Server/install.sh`，无需登录上游 |
| Web | 按 [Web 浏览器检查](Web/README.md#浏览器检查) 运行 `Web/checks.py`，检查 Chromium 和 WebKit |
| Android | 在 `Android/` 使用 JDK 17 和 Android SDK 35，运行 `./gradlew testDebugUnitTest assembleDebug` |
| iPad 和小组件 | 在 `iPad/` 运行 `xcodebuild -project QuotaPace.xcodeproj -scheme QuotaPace -destination 'generic/platform=iOS Simulator' build` |
| macOS | 在仓库根目录运行 `sh scripts/check.sh` |

服务端或客户端更改接口时，核对各客户端的字段、空值和日期解析。测试使用临时 Token 和合成数据。提交前排除真实服务地址、服务器 Token、设备凭据及私有快照。

## Codex 钱包跨端验收

每个供应商只保留一个可访问入口。分别点击 Claude 的通用额度和 Fable、Codex 的周额度和积分，检查是否进入同一份详情。滚到长列表末尾，核对返回导航、账号命中区域与返回后的概览位置。验证两组重置变化的符号以及旧服务器仅提供下一次 Fable 重置的情况。

使用两个虚构账号，保持账号标识和额度窗口不变。A 有 12.50 Credits 和两张可用卡，其中一张 2 小时后到期，另一张日期未知。B 有 0.00 Credits 和零张卡。交换整份钱包后，汇总不变，账号行、展开明细和卡片归属都要跟着变化。保持 A 展开，交换账号顺序，再切换隐藏邮箱和剩余视角，核对展开状态与编号。另测已过期、恰好 24 小时、部分缺失、旧版仅汇总和没有钱包权限的情况。

| 入口 | 检查位置 |
| --- | --- |
| 服务器返回值及授权 | `Server/test_views.py`、`Server/test_service.py`、`Server/test_web.py` |
| Android 解析与屏幕交互 | `StoreTest` 和 [独立空白模拟器检查](Android/README.md#构建和验证) |
| iPad 解析与渲染 | `iPad/Tests/Checks.swift`、`iPad/Tests/RenderTests.swift` |
| 网站 | `Web/checks.py` 调用 `Web/tests/wallet.py`，覆盖 Chromium 和 WebKit |
| Mac 菜单弹窗 | `Tests/main.swift` 使用真实 AppKit 账号行 |

## macOS 本地验证

在已登录图形桌面的 Mac 上安装 Xcode 或命令行工具，确认 `xcrun swiftc --version` 和 `/usr/bin/python3 --version` 可用。Python 需要 3.9 或更新版本。项目不依赖第三方 Swift 或 Python 包。

```sh
sh scripts/check.sh
```

这与 GitHub Actions 的检查相同。它用独立的规则目录测试账号元数据、额度计算、AppKit 控件和刷新范围，最后编译应用并验证本地签名。测试会在钥匙串写入再删除一个随机测试项，并启动一个临时回环 HTTP 服务。无需真实 Magpie 账号。

| 改动内容 | 代码入口 | 建议验证 |
| --- | --- | --- |
| 上限、倍率、配速和预测 | `Sources/Accounts.swift`、`Sources/Pool.swift`、`Sources/Format.swift` | 固定时间，覆盖上限、过期和缺失读数，检查两种视角 |
| 额度读取和刷新 | `Sources/Gateway.swift`、`Resources/owner.py` | `Tests/test_metadata.py`、`Tests/fixture.py`，确认来源隔离和失败时保留旧读数 |
| 菜单栏、弹窗和设置 | `Sources/Tray.swift`、`Sources/QuotaPanel.swift`、`Sources/SettingsWindow.swift` | `Tests/main.swift`，确认各账号数字和刷新按钮对应同一行 |
| 生命周期、保存与调度 | `Sources/Dashboard.swift`、`Sources/Preferences.swift`、`Sources/Scheduling.swift` | 旧偏好加载、重复刷新、休眠唤醒和删除来源 |

### 界面示例

`Example` 只使用合成账号。生成公开插图请从这个入口开始。

```sh
mkdir -p build/demo
TZ=Asia/Shanghai sh Tests/run.sh Example build/demo
```

在有菜单栏的图形桌面运行 `sh Tests/run.sh Menu`，使用合成偏好向测试进程自己的菜单栏按钮发送按下和松开事件。检查概览与设置互斥，重新进入设置能回到原窗口，关闭设置后再点菜单只出现概览。

图标已经随代码提供。只在修改 SVG 时才需要安装 `librsvg`，再运行 `sh assets.sh`。

### 可选的本机检查

以下命令使用当前用户的配置或缓存。请勿在公共 CI 上运行，也请勿上传原始输出。

- `/usr/bin/python3 Tests/test_owner.py` 检查本机 Magpie 的账号摘要。
- `sh Tests/run.sh Live` 读取已选来源并核对实际额度。额外传入 `--check-refresh` 会向第一个账号发起主动查询。
- `sh Tests/run.sh Interactive 50` 用现有快照验证菜单栏和弹窗，要求同时选中 OpenAI、含 Fable 的 Claude 和 Gemini。输出为窗口提交绘制的耗时。
- `mkdir -p build/private && sh Tests/run.sh Render build/private` 导出本机缓存的界面，可能包含真实余额和来源名称。

## 提交和发版

从 `main` 建分支，附上复现步骤和验证结果。修复计算或交互问题时，请加入能复现原问题的自动化测试。应用和安装包不进入 Git 历史。

发布时先更新 `Resources/Info.plist` 中的版本号与构建号和 `CHANGELOG.md`，在目标架构的 Mac 上运行 `sh scripts/check.sh`。确认工作区已提交且远端检查通过，再执行 `sh scripts/package.sh`。它只从当前提交构建，在 `dist/` 生成 ZIP 和 SHA-256 校验文件。把对应的 `v版本号` 标签指向同一个提交，发布这两个附件，注明适用架构和签名方式。下载后再次验证校验值和签名。
