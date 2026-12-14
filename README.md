# Magpie Quota

在 Mac 菜单栏查看 [Magpie](https://github.com/yetone/magpie) 的每周额度。点开供应商，就能比较各账号用了多少、消耗是否快于时间进度，以及下一次重置能恢复多少额度。

[下载最新版](https://github.com/Andiedie/MagpieQuota/releases/latest) · [使用说明](docs/usage.md) · [更新记录](CHANGELOG.md) · [参与开发](CONTRIBUTING.md)

<p><img src="docs/images/menu.png" width="350" alt="菜单栏可放一至三行，左列显示剩余，右列显示已用"></p>

**填充表示已用，灰色细线表示匀速进度，紫色竖线标出账号上限。** 在「剩余」视角下，`+64%` 表示比匀速预期多剩 64 个百分点。切换到「已用」后，同一笔读数会显示 `-64%`。菜单栏和弹窗的配速颜色一致，消耗过快偏红，有富余偏绿，偏离越大颜色越明显。

<p>
  <img src="docs/images/overview.png" width="44%" align="top" alt="概览显示 OpenAI、Claude、Fable 与 Gemini 的周额度和下一次重置">
  <img src="docs/images/windows.png" width="44%" align="top" alt="Claude 演示账号的 5h、7d 和 Fable 额度，紫线标记自设上限">
</p>

*截图来自应用的原生界面，使用虚构账号和读数。*

## 可以看什么

- **多来源。** 同时连接本机和远端 Magpie，按来源选择供应商。拖动排序，前三项常驻菜单栏，其余在概览中查看。
- **多账号。** 按套餐倍率和有效上限合并周额度。展开供应商，各账号会并排显示实际有的 5 小时、7 天和 Fable 周额度。每条都有自己的配速和重置倒计时。
- **未来 7 天。** 按时间查看每次自然重置对整池的影响。预测假设之后没有新增消耗。
- **OpenAI。** 按账号查看 Credits、可用重置卡张数和最近到期时间。可以展开查看每张卡的到期时间，应用不会使用重置卡。

## 安装

需要 macOS 13 或更新版本，以及能返回额度卡的 Magpie 网关。界面语言为简体中文。本机读取账号开关和自设上限时还需要 `/usr/bin/python3`（Python 3.9+）及 Magpie 桌面版或命令行工具。只连接远端时，见[来源设置](docs/usage.md#来源设置)。

### 下载应用

1. 在 [Releases](https://github.com/Andiedie/MagpieQuota/releases/latest) 下载适用于 Apple Silicon 的 ZIP 和同名 `.sha256` 文件。
2. 在下载目录运行 `shasum -a 256 -c MagpieQuota-*.zip.sha256`，确认对应文件显示 `OK`。
3. 解压后将 `MagpieQuota.app` 放入「应用程序」并打开。入口在菜单栏，右键可以打开设置或退出。

预编译包采用本地签名，未经 Apple 公证。macOS 可能阻止首次打开。可以按下方步骤从源码构建，也可以在确认来源和校验值后，按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 处理单个应用的提示。

### 从源码构建

在装有近期 Xcode 或 Xcode 命令行工具的 Mac 上运行以下命令。脚本使用当前架构编译，图标已包含在仓库里。

```sh
git clone https://github.com/Andiedie/MagpieQuota.git
cd MagpieQuota
sh build.sh
open build/MagpieQuota.app
```

## 第一次使用

1. 确认 Magpie 已有可读的订阅额度。默认网关是 `http://127.0.0.1:3425`。
2. 在「设置 → 来源」编辑本机网关或添加远端 HTTPS 地址。需要鉴权时填写网关密钥。点「保存并检测」，勾选要看的供应商。
3. 在「设置 → 菜单栏」调整顺序、选择「已用」或「剩余」，也可以勾选「开机启动」。要分享屏幕时，可以关闭「显示账号邮箱」。

默认每 5 分钟同步 Magpie 已有读数，可在「设置 → 刷新」分别调整同步间隔和主动查询的读数过旧阈值。需要最新用量时，点击账号或供应商旁的刷新按钮。「全部刷新」会查询已选供应商的账号，可能触发上游限流。

## 数据与隐私

网关密钥保存在 macOS 钥匙串。偏好和额度快照保存在 `~/Library/Application Support/MagpieQuota/`。快照不保存账号邮箱或卡片 ID，但包含用量、余额和到期时间。请勿将这些文件附到公开 Issue。手动按账号刷新时，应用会把对应账号标识发送到所选网关。详见[数据流与排查](docs/usage.md)。

## 开发与许可

运行 `sh scripts/check.sh` 可使用合成数据在本机验证，不需要登录供应商。欢迎提交 [Issue](https://github.com/Andiedie/MagpieQuota/issues) 或 Pull Request。

本项目使用 [MIT 许可](LICENSE)。供应商品牌图标来自 [LobeHub Icons](https://github.com/lobehub/lobe-icons)，见[原许可](Logos/LICENSE.txt)。各商标归相应所有者所有。Magpie Quota 是独立的第三方客户端。
