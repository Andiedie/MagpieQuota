# QuotaPace · iPadOS

使用 SwiftUI、WidgetKit 和 App Intents，最低支持 iPadOS 17。打开 `QuotaPace.xcodeproj`，选择共享方案 `QuotaPace`。工程不依赖第三方包。

## 安装与签名

1. 在 Xcode 中为 `QuotaPace` 和 `QuotaPaceWidget` 选择同一开发团队。工程没有写入团队标识。应用标识为 `fun.ssoo.quotapace`，扩展标识为 `fun.ssoo.quotapace.widget`。
2. 在两个目标的 Signing & Capabilities 中核对 App Groups 和 Keychain Sharing。两者使用相同的 `Shared/QuotaPace.entitlements`，共享容器为 `group.fun.ssoo.quotapace`，钥匙串访问组为 `$(AppIdentifierPrefix)fun.ssoo.quotapace.shared`。描述文件需要覆盖对应权限。如自行更换标识，请同时修改两个 Info.plist 的 `SharedKeychainGroup`、共享权限文件和 `Shared/Storage.swift` 的容器标识。
3. 在 iPad 上运行应用，手动输入可信的 HTTPS 服务地址和一次性配对码。配对码由 16 位大写字母或数字组成，可带分隔连字符。服务地址可含路径前缀，不含账号、查询和片段。应用拒绝重定向。
4. 首次同步后长按主屏幕，选择「编辑」→「添加小组件」，搜索 QuotaPace。长按组件可以单独选择视角和供应商。小号默认使用服务排序第一项。中号、大号的供应商行可打开详情，右上角按钮可同步。系统决定实际刷新时刻。

## 数据边界

- 配对凭证仅存在本机共享钥匙串。App Group 文件仅保存汇总快照、配对代号、接收时间和离线状态。明细、积分及预测只保存在应用内存中。应用重新启动后若处于离线状态，仅能查看汇总。
- 读数时间来自 `observedAt`。同步时间来自本机。服务返回相同版本时只更新同步时间。超过读数时间 45 分钟标为旧读数，跨重置点且尚无新快照时提示「重置待读」。应用不会自行推算新用量。
- 返回 401 时删除配对和缓存，403 时隐藏对应内容。断网保留最近汇总。「解除配对」仅清理本机，如需撤销服务端授权，请在管理端处理。
- 原始轨道始终显示已用比例。整池细线表示匀速进度。账号紫线代表自设上限，匀速刻度按该账号上限折算，重置时间未知时隐藏。Fable 实际可用量包含通用周额度的限制。切换至剩余视角会反转配速与恢复差值的符号，颜色含义保持一致。

## 离线测试

在本目录执行以下命令。测试使用临时容器和注入的本地响应，未连接外部服务。

```sh
work=$(mktemp -d "${TMPDIR%/}/QuotaPace.XXXXXXXX")
swiftc -warnings-as-errors Shared/*.swift Tests/Checks.swift -o "$work/checks" && "$work/checks"
xcodebuild -project QuotaPace.xcodeproj -scheme QuotaPace -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/DerivedData" \
  CODE_SIGNING_ALLOWED=NO build-for-testing
```

在 Xcode 选择独立 iPad 模拟器，按 ⌘U 执行契约与视图渲染测试。联调时检查首次配对、断网、权限变更、旋转与窄分屏，并从每种尺寸的桌面组件逐行验证跳转和刷新。模拟器构建无法验证真机签名和系统调度。
