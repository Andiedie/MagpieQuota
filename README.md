<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>

<h1 align="center">
  <img src="docs/images/icon.png" width="76" alt=""><br>
  QuotaPace
</h1>

<p align="center"><strong>Check your quota and next reset.</strong><br>
Check Claude, Codex and Gemini usage in a browser, in the Mac menu bar or on your iPad and Android home screens.</p>

<p align="center">
  <a href="https://github.com/Andiedie/QuotaPace/actions/workflows/ci.yml"><img alt="macOS CI" src="https://github.com/Andiedie/QuotaPace/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/Andiedie/QuotaPace/commits/main/"><img alt="Last commit on main" src="https://img.shields.io/github/last-commit/Andiedie/QuotaPace/main?label=updated&amp;color=276e78"></a>
  <a href="https://github.com/Andiedie/QuotaPace/releases/latest"><img alt="Latest downloadable release" src="https://img.shields.io/github/v/release/Andiedie/QuotaPace?label=zip&amp;color=286895"></a>
</p>

<p align="center"><a href="#install"><strong>Get the app</strong></a> · <a href="#first-run">First run</a> · <a href="#recent-changes">What’s new</a> · <a href="https://github.com/Andiedie/QuotaPace/issues">Issues</a></p>

<p align="center">
  <img width="398" src="docs/images/overview.png" alt="Weekly quota remaining for Codex, Claude, Fable and Gemini, with the next reset for each">
  <img width="330" src="docs/images/windows.png" alt="Two Claude accounts in dark mode with 5-hour, weekly and Fable limits and upcoming resets">
</p>

<p align="center"><em>The macOS screenshots use sample accounts and quota readings.</em></p>

**Multiple devices** · Deploy [QuotaPace Server](Server/README.md) and configure a shared token at startup. Enter the server URL and the same token on each device. The installable [web app](Web/), [iPad](iPad/) and [Android](Android/) clients and widgets use the same snapshots. Local sources are still available on the Mac. When the server owner enables `QUOTAPACE_MANAGE=1`, new shared-token connections can manage sources and one refresh threshold on all four platforms. Manage Claude and Codex accounts and limits in Magpie; set Gemini CLI 5-hour and weekly percentage caps in QuotaPace settings. Accounts disabled manually in Magpie are hidden from QuotaPace. Existing read-only connections retain their permissions.

**Claude has 28% left.** The red `-14%` means you’ve used 14 percentage points more than an even pace would suggest. Click Claude to see which account is running low. One has 6% left for the week and the other has 50%. The next reset restores **47 percentage points** of the combined quota.

## Install

The **macOS 13+** app works with your [Magpie](https://github.com/yetone/magpie) gateway or your QuotaPace server.

- **[Download for Apple silicon](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.3)** · Download `QuotaPace-1.6.3-arm64.zip` and its `.sha256` file. Run `shasum -a 256 -c QuotaPace-1.6.3-arm64.zip.sha256` in the download folder. After `OK`, unzip the app and move it to `~/Applications`. This build is ad hoc signed and has no Apple notarization.
- **Build the Mac client from source** · Install Xcode or its Command Line Tools and run the following commands.

```sh
git clone https://github.com/Andiedie/QuotaPace.git
cd QuotaPace
sh build.sh
open build/QuotaPace.app
```

The download uses an ad hoc signature and hasn’t been notarized by Apple. If macOS blocks it, review [Apple’s guidance on opening downloaded apps](https://support.apple.com/en-us/102445).

- **Web, iPad and Android** · The [web app](Web/) is installable as a PWA. Build the [iPad](iPad/) and [Android](Android/) clients from their directories; each README lists requirements, signing and widget checks.

## First run

**Using a server** · Enter the HTTPS base URL without `/v1` and the server token. The web app fills in its own address. On the Mac, choose **设置 → 来源 → 连接服务器**. To remove a server from this device, select **删除服务器** in Settings and confirm. The Mac resumes its saved local sources. Other devices keep their connections. On iPad and Android, connect in the app before adding a home screen widget.

Choose **额度视角** in Settings to display usage or remaining quota on this device. The menu bar button opens the overview. Use the gear or ⌘, in the overview to open Settings.

**Reading Magpie directly on a Mac**

1. Click the menu bar icon, then **设置 → 来源** (Settings → Sources). The local address is `http://127.0.0.1:3425`. Choose **编辑** (Edit) to change it or **添加来源** (Add Source) for a remote HTTPS gateway.
2. Enter the gateway key if required. Click **保存并检测** (Save and Detect) after editing, then select the providers you want to track.
3. In **菜单栏** (Menu Bar), drag providers into your preferred order. The first three appear in the menu bar. Click the icon to see the rest.

<details>
<summary>View source settings, provider order and account limits</summary>

<p align="center">
  <img width="362" src="docs/images/sources.png" alt="Sources tab with local Gemini and a second Magpie source for Codex and Claude">
</p>

For local account status and custom limits, you need Magpie Desktop or the Magpie CLI and Python 3.9+ at `/usr/bin/python3`. For a remote gateway, provide an SSH alias for the machine holding the accounts, or select **没有 SSH 时，按返回账号的原始额度计算** to use the raw quotas. With raw quotas the app cannot check custom limits or exclude disabled accounts on that host.

</details>

## Read the menu bar

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
    <img width="350" src="docs/images/menu.png" alt="One, two and three menu bar rows. The same Codex balance shows 72% remaining or 28% used.">
  </picture>
</p>

The left column shows **剩余** (remaining) and the right shows **已用** (used). Switching views flips the sign. **Green** means you have room to spare. **Red** means you’re using quota faster than an even pace. Larger gaps get stronger colors.

- **The fill** always shows usage. The thin gray line shows where you’d be if you used the same amount each hour.
- **The purple line** marks an account cap: one set in Magpie for Claude or Codex, or the 5-hour or weekly Gemini CLI cap set in QuotaPace. Your percentage is relative to that cap. Each account shows the windows Magpie reports, such as `5h`, `7d` and `Fable 7d`.
- **The countdown** tells you when each window resets. Hover for the exact time. Expand a provider to see how resets over the next seven days affect its total, weighted by plan size and account limits.

<details>
<summary>Check Codex credits and expiring reset cards</summary>

Open Codex anywhere on its card to see each account’s credits, available reset cards and next expiry. Expand an account for its dates. Below the account list, dated cards appear in expiry order with their owners. Orange marks less than 24 hours remaining. Undated cards count toward the total. Empty balances and unavailable benefits stay hidden. Viewing these details spends no credits or cards.

<p align="center">
  <img width="346" src="docs/images/accounts.png" alt="Two Codex accounts with weekly balances, credits and upcoming resets">
  <img width="377" src="docs/images/wallet.png" alt="Credit balances by account and three reset cards sorted by expiry">
</p>

</details>

<details>
<summary>Why does a reading still look old after a sync?</summary>

Sync reads the latest stored measurements. Set one age threshold for automatic refresh, 30 minutes by default. The collector requests a fresh reading when an account’s measurement is older than that threshold or missing. Syncing does not change the measurement time.

</details>

## Recent changes

The [v1.6.3 release](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.3) adds separate 5-hour and weekly Gemini CLI cap settings. After connecting to a server with shared management enabled, open Settings → Sources → Gemini CLI → 上限 (Caps) on Mac, Android, iPad or Web. It also hides accounts manually disabled in Magpie while keeping temporarily paused accounts. The purple cap marker stays on account tracks, and the overall bar is normalized to the effective cap. See the [changelog](CHANGELOG.md).

<p align="center">
  <img width="420" src="docs/images/gemini-caps.png" alt="Gemini CLI caps editor with separate 5-hour and weekly percentage fields and a 100% default placeholder">
</p>

| Recent release | What changed |
| --- | --- |
| [1.6.3](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.3) | Set separate Gemini CLI 5-hour and weekly caps; hide accounts manually disabled in Magpie. |
| [1.6.2](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.2) | Show the installed version and build under 关于 across all clients; center iPad loading states. |
| [1.6.1](https://github.com/Andiedie/QuotaPace/releases/tag/v1.6.1) | Explain sync, missing readings and reset estimates consistently, and add `issues` to JSON. |

[Release downloads](https://github.com/Andiedie/QuotaPace/releases) · [Full changelog in Chinese](CHANGELOG.md) · [macOS build and test history](https://github.com/Andiedie/QuotaPace/actions/workflows/ci.yml)

## Privacy and support

Account details show email addresses by default. Before sharing your screen, select the eye in the toolbar to replace addresses and account labels with temporary numbers. The same account keeps its number in the full list and in Fable. Select the crossed-out eye to show addresses again. The choice applies to the current browser tab or app session. Quotas, plans and balances remain visible.

Private server snapshots include email addresses, usage, balances and expiry dates. Local Mac snapshots omit emails and card IDs. The server stores gateway keys for managed sources. Local mode uses macOS Keychain.

[Report a problem](https://github.com/Andiedie/QuotaPace/issues/new?template=bug_report.md) or [suggest a feature](https://github.com/Andiedie/QuotaPace/issues/new) in English or Chinese. Include your macOS and app versions, what you did and what you expected to see. Please use fictional numbers and leave out keys, gateway addresses, configuration files and snapshots.

[macOS CLI and JSON (Chinese)](docs/cli.md) · [User guide in Chinese](docs/usage.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE) · [LobeHub icon license](Logos/LICENSE.txt)
