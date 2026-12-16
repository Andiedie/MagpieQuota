# QuotaPace · iPadOS

使用 SwiftUI、WidgetKit 和 App Intents，最低支持 iPadOS 17。打开 `QuotaPace.xcodeproj`，选择共享方案 `QuotaPace`。工程不依赖第三方包。

## 安装与签名

1. 在 Xcode 中为 `QuotaPace` 和 `QuotaPaceWidget` 选择同一开发团队。工程没有写入团队标识。应用标识为 `fun.ssoo.quotapace`，扩展标识为 `fun.ssoo.quotapace.widget`。
2. 在两个目标的 Signing & Capabilities 中核对 App Groups 和 Keychain Sharing。两者使用相同的 `Shared/QuotaPace.entitlements`，共享容器为 `group.fun.ssoo.quotapace`，钥匙串访问组为 `$(AppIdentifierPrefix)fun.ssoo.quotapace.shared`。描述文件需要覆盖对应权限。如自行更换标识，请同时修改两个 Info.plist 的 `SharedKeychainGroup`、共享权限文件和 `Shared/Storage.swift` 的容器标识。

## 连接服务器

未连接时，填写 **HTTPS 服务器地址** 和 **Token**，轻点「连接服务器」即可同步。应用会沿用已有连接。

- 请核对服务器地址后再提交。地址可含路径前缀，不能含账号、密码、查询参数或片段。应用拒绝重定向。
- 使用服务器启动时读取的共享 Token，同一个 Token 可供多台设备连接。应用会去掉首尾空白，保留大小写和连字符。去掉首尾空白后，Token 必须由 1 至 256 个可见 ASCII 字符组成，不能含空格。
- 应用向 `POST /v1/pair` 提交 JSON 字段 `token` 和 `device`，自动将 `device` 设为 `iPad`。服务器返回 `token`、`serviceId`、`scopes` 和 `deviceId`。其中 `token` 是可单独撤销的设备凭证，后续同步由应用和小组件使用该凭证完成。

首次同步后长按主屏幕，选择「编辑」→「添加小组件」，搜索 QuotaPace。长按组件可以单独选择视角和供应商。小号默认使用服务排序第一项。中号、大号的供应商行可打开详情，右上角按钮可同步。系统决定实际刷新时刻。

## 设置

- 「来源」管理 Magpie 网关和 Gemini CLI 开关。「自动刷新」只设置「账号状态超过 30 分钟时刷新」，默认 30 分钟，可输入 1 至 1440 的整数。两项设置在连接到同一服务器的设备间共享。应用通过设备凭证读取 `GET /v1/settings`，使用当前版本提交 `POST /v1/settings`。来源检测不会保存改动。服务器拒绝并发修改时，应用重新载入设置并提示重新编辑。
- 服务器需要支持设置接口，连接需要 `manage` 权限。旧服务器或只读连接仍可查看已授权的额度和调整本机显示。已有连接和 `perspective` 视角偏好可直接沿用。
- 打开「设置」默认进入「本机显示」，窄屏可用顶部分段栏切换设置页。进入「来源」或「自动刷新」时才读取共享设置。
- 在「本机显示」→「额度视角」切换「已用」或「剩余」。概览、侧栏和明细在百分比前标明当前视角。视角、账号数和外观只保存在此设备。桌面小组件保留各自的供应商和视角选择。
- 在「设置」→「本机显示」中轻点「删除服务器」并确认，可清除这台 iPad 的连接和缓存，返回连接页。取消会保留原连接和数据。删除不影响服务器和其他设备，也会保留本机显示偏好。
- 获得明细权限后，账号行直接显示邮箱，缺少邮箱时显示服务器提供的账号标签。点按可展开查看各窗口的实际用量和上限。账号、套餐和倍率由 Magpie 管理。小组件只读取汇总，不显示邮箱。
- 七天预测按重置时间排序，列出时间、供应商和预计变化。假设没有新增消耗，已用视角显示减少的百分点，剩余视角显示增加的百分点。缺少变化值时列表显示「—」。

## 数据边界

- 输入框隐藏 Token，提交后立即清空。应用不保存共享 Token，也不将它写入日志。设备凭证仅存入本机共享钥匙串。App Group 文件仅保存汇总快照、本地连接标识、接收时间和离线状态。明细、积分、预测和共享设置只保存在应用内存中。网关密钥只在更换或检测时按需提交，界面不回显服务器中已保存的密钥。应用重新启动后若处于离线状态，仅能查看汇总。
- 应用在前台定期同步，也可以手动同步。普通读数显示「刚刚」「5 分钟前」等相对时间，保留估算、缺失和异常提示。读数时间来自 `observedAt`，同步时间来自本机。服务返回相同版本时只更新同步时间。读数满 45 分钟标为旧读数，跨重置点且尚无新快照时提示「重置待读」。
- 首次连接被拒绝时，请核对服务器地址和 Token。已连接后，数据请求返回 401 时清除本机凭证和缓存，需重新连接。返回 403 时隐藏对应内容。断网保留最近汇总。如需撤销设备权限，请在服务器上操作。
- 原始轨道始终显示已用比例。整池细线表示匀速进度。账号紫线代表实际生效的上限，匀速刻度按该账号上限折算，重置时间未知时隐藏。Fable 实际可用量包含通用周额度的限制。切换至剩余视角会反转配速与恢复差值的符号，颜色含义保持一致。

## 离线测试

在本目录执行以下命令。测试使用临时容器和注入的本地响应，未连接外部服务。

```sh
work=$(mktemp -d "${TMPDIR%/}/QuotaPace.XXXXXXXX")
python3 -B Tests/SurfaceTests.py
swiftc -j 1 -warnings-as-errors Shared/*.swift Tests/Checks.swift -o "$work/checks" && "$work/checks"
xcodebuild -jobs 1 -project QuotaPace.xcodeproj -scheme QuotaPace -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/DerivedData" \
  CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild -jobs 1 -project QuotaPace.xcodeproj -scheme QuotaPace -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/Simulator" \
  CODE_SIGNING_ALLOWED=NO build
```

在 Xcode 选择独立 iPad 模拟器，按 ⌘U 执行契约与视图渲染测试。联调时检查首次连接、Token 被拒绝、已有连接恢复、断网、权限变更、旋转与窄分屏，并从每种尺寸的桌面组件逐行验证跳转和刷新。模拟器构建无法验证真机签名和系统调度。