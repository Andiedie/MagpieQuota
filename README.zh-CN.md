<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong></p>

<h1 align="center">
  <img src="docs/images/icon.png" width="76" alt=""><br>
  QuotaPace
</h1>

<p align="center"><strong>还剩多少额度，什么时候重置？</strong><br>
在浏览器、Mac 菜单栏、iPad 和 Android 桌面查看 Claude、Codex 和 Gemini 的额度与消耗配速。</p>

<p align="center">
  <a href="https://github.com/Andiedie/QuotaPace/actions/workflows/ci.yml"><img alt="macOS CI" src="https://github.com/Andiedie/QuotaPace/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/Andiedie/QuotaPace/commits/main/"><img alt="主分支最近提交" src="https://img.shields.io/github/last-commit/Andiedie/QuotaPace/main?label=updated&amp;color=276e78"></a>
  <a href="https://github.com/Andiedie/QuotaPace/releases/latest"><img alt="最新可下载版本" src="https://img.shields.io/github/v/release/Andiedie/QuotaPace?label=zip&amp;color=286895"></a>
</p>

<p align="center"><a href="#安装"><strong>安装</strong></a> · <a href="#首次使用">首次使用</a> · <a href="#最近更新">最近更新</a> · <a href="https://github.com/Andiedie/QuotaPace/issues">问题反馈</a></p>

<p align="center">
  <img width="398" src="docs/images/overview.png" alt="Codex、Claude、Fable 和 Gemini 的剩余额度、配速和下次重置时间">
  <img width="330" src="docs/images/windows.png" alt="深色模式下两个 Claude 账号的 5 小时、7 天和 Fable 额度及重置预测">
</p>

<p align="center"><em>macOS 截图使用示例账号和额度。</em></p>

**多设备使用**　先部署 [QuotaPace Server](Server/README.md)，配置一个共享 Token。所有设备都用同一地址和 Token 连接。[Web 版](Web/)、[iPad](iPad/) 和 [Android](Android/) 客户端与桌面小组件从同一服务读取快照。网页版可添加到主屏幕。升级后仍可使用原来的 Mac 本地来源。服务端启用 `QUOTAPACE_MANAGE=1` 后，用共享 Token 重新连接即可在任一端管理来源和自动刷新时间。Claude、Codex 的账号及额度上限在 Magpie 管理；Gemini CLI 的 5 小时和每周百分比上限可在 QuotaPace 的共享设置中调整。在 Magpie 手动停用的账号不会出现在 QuotaPace。

**Claude 还剩 28%**。红色的 `-14%` 表示比匀速预期多用了 14 个百分点。点开 Claude，能看到两个账号的周额度分别还剩 6% 和 50%。明天第一个账号重置时，剩余额度会增加 **47 个百分点**。

## 安装

Mac 版支持 **macOS 13 及以上**。可连接已有的 [Magpie](https://github.com/yetone/magpie) 网关，或连接自己的 QuotaPace 服务。

- **[下载 Apple 芯片版](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.3)** · 下载 `QuotaPace-1.6.3-arm64.zip` 和配套的 `.sha256` 文件。在下载目录运行 `shasum -a 256 -c QuotaPace-1.6.3-arm64.zip.sha256`，确认显示 `OK` 后解压并移入 `~/Applications`。应用使用本地临时签名，未经 Apple 公证。
- **从源码构建 Mac 客户端** · 安装 Xcode 或 Xcode 命令行工具后执行下面的命令。

```sh
git clone https://github.com/Andiedie/QuotaPace.git
cd QuotaPace
sh build.sh
open build/QuotaPace.app
```

下载包使用本地签名，未经 Apple 公证。如果 macOS 阻止打开，请先阅读 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

- **Web、iPad 和 Android** · [Web 版](Web/)可作为 PWA 添加到主屏幕；[iPad](iPad/) 和 [Android](Android/) 客户端从各自目录的工程构建，说明中列出依赖、签名和桌面组件测试。

## 首次使用

**使用服务器**　填写 HTTPS 根地址和 Token。地址无需加 `/v1`，网页版会自动填入本站地址。Mac 用户在「设置 → 来源」点「连接服务器」。在设置里点「删除服务器」并确认后，只有这台设备会移除连接，Mac 会自动恢复原来的本机来源。iPad 和 Android 用户先在应用内连接服务器，再从系统桌面添加小组件。

在设置的「额度视角」里选择「已用」或「剩余」，每台设备单独保存。点击 Mac 菜单栏图标打开概览，点齿轮或按 ⌘, 打开设置。

**在 Mac 上直接读取 Magpie**

1. 点菜单栏图标，打开「设置 → 来源」。本机默认地址是 `http://127.0.0.1:3425`。点「编辑」可以修改地址，点「添加来源」可以连接远端 HTTPS 网关。
2. 如果网关需要鉴权，填入网关密钥。修改后点「保存并检测」，勾选想看的供应商。
3. 在「菜单栏」页拖动供应商调整顺序。前三项常驻菜单栏，点开图标就能看到其余供应商。

<details>
<summary>查看来源设置、菜单栏排序和账号上限的读取方式</summary>

<p align="center">
  <img width="362" src="docs/images/sources.png" alt="来源设置，本机选择 Gemini，另一个来源选择 Codex 和 Claude">
</p>

读取本机账号的启用状态和自设上限，需要 Magpie 桌面版或命令行工具，以及 `/usr/bin/python3`（Python 3.9 或更高版本）。连接远端时，可填写账号所在主机的 SSH 别名。也可以勾选「没有 SSH 时，按返回账号的原始额度计算」，这种方式无法读取远端的自设上限，也无法排除已停用的账号。

</details>

## 看懂菜单栏

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
    <img width="350" src="docs/images/menu.png" alt="菜单栏显示一至三行，左列为剩余，右列为已用，同一份 Codex 额度剩余 72%，已用 28%">
  </picture>
</p>

左列看「剩余」，右列看「已用」。切换视角时，配速的正负号会变。**绿色表示有富余，红色表示用得偏快**，偏离匀速越多，颜色越明显。

- **填充部分**始终表示已用额度。灰色细线表示如果每小时用量相同，现在应该用到哪里。
- **紫线**标出账号上限：可以是 Magpie 中为 Claude 或 Codex 设置的自设上限，也可以是 QuotaPace 中为 Gemini CLI 设置的 5 小时或每周上限。百分比按上限内的额度计算。展开供应商后，各账号会按实际情况并排显示 `5h`、`7d` 和 `Fable 7d`。
- **倒计时**显示离重置还有多久，悬停可看准确时间。展开供应商，还能看到未来 7 天每次重置能恢复多少额度。合计时会考虑各账号的套餐倍率和上限。

<details>
<summary>查看 Codex 余额和即将到期的重置卡</summary>

点击 Codex 卡片的任意位置可查看各账号的积分、可用重置卡数量和最近到期时间。点账号可查看逐张到期时间。账号列表下方按到期顺序列出卡片和归属，不足 24 小时标成橙色。无日期的卡只计入张数。为零或缺失的权益会隐藏。查看不会消耗积分或重置卡。

<p align="center">
  <img width="346" src="docs/images/accounts.png" alt="两个 Codex 账号的周额度、余额和下次重置时间">
  <img width="377" src="docs/images/wallet.png" alt="按账号查看 Credits 和三张按到期时间排序的重置卡">
</p>

</details>

<details>
<summary>为什么刚同步过，读数还是几小时前的？</summary>

同步读取已有状态。自动刷新只设置一个时间，默认 30 分钟。某个账号的实测读数超过这个时间，或没有可用读数时，才向来源请求新数据。刚完成同步的读数也可能来自更早的测量。

</details>

## 最近更新

[v1.6.3 版](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.3) 在连接启用了共享管理的服务器后，可在四端的「设置 → 来源 → Gemini CLI → 上限」中分别设置 5 小时额度和每周额度的百分比上限；两项互相独立，留空按 100% 计算。紫色上限线只在账号额度条显示，整体条按生效上限折算。在 Magpie 手动停用的账号会从列表、汇总、积分和预测中隐藏，系统自动临时停用仍照常显示。详见[更新记录](CHANGELOG.md)。

<p align="center">
  <img width="420" src="docs/images/gemini-caps.png" alt="Gemini 上限页，分别设置 5 小时额度和每周额度的百分比上限，留空时显示 100% 占位">
</p>

| 最近版本 | 使用上的变化 |
| --- | --- |
| [1.6.3](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.3) | 分别设置 Gemini CLI 的 5 小时和每周上限；隐藏 Magpie 中手动停用的账号。 |
| [1.6.2](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.2) | 四端新增「关于」显示已安装版本和构建号；iPad 等待提示居中。 |
| [1.6.1](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.1) | 统一同步、缺失读数和重置估算的说明，JSON 增加 `issues`。 |

[已发布版本](https://github.com/Andiedie/QuotaPace/releases) · [完整更新记录](CHANGELOG.md) · [macOS 构建与测试记录](https://github.com/Andiedie/QuotaPace/actions/workflows/ci.yml)

## 隐私与反馈

账号明细直接显示邮箱。分享屏幕前，点工具栏的眼睛可以把邮箱地址和账号标签临时换成编号；同一个账号在完整列表和 Fable 中使用同一个编号。点带斜线的眼睛可以恢复。选择只在当前浏览器标签或应用会话内生效，额度、套餐和余额仍会显示。服务器私有快照包含邮箱、用量、余额和到期时间。Mac 本地快照不保存邮箱和卡片 ID。网关密钥保存在服务器或 Mac 本地模式的钥匙串里。

欢迎用中文或英文[反馈问题](https://github.com/Andiedie/QuotaPace/issues/new?template=bug_report.md)或[提出建议](https://github.com/Andiedie/QuotaPace/issues/new)。请写明 macOS 和应用版本、操作步骤及预期结果。举例时请用虚构数据，别上传密钥、网关地址、配置文件或快照。

[Mac 命令行与 JSON](docs/cli.md) · [使用与排查指南](docs/usage.md) · [参与开发](CONTRIBUTING.md) · [MIT 许可](LICENSE) · [LobeHub 图标许可](Logos/LICENSE.txt)
