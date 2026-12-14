<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>

<h1 align="center">
  <img src="docs/images/icon.png" width="76" alt=""><br>
  Magpie Quota
</h1>

<p align="center"><strong>Check your quota and next reset.</strong><br>
Track OpenAI, Claude and Gemini in your Mac menu bar with <a href="https://github.com/yetone/magpie">Magpie</a>.</p>

<p align="center">
  <a href="https://github.com/Andiedie/MagpieQuota/actions/workflows/ci.yml"><img alt="macOS CI" src="https://github.com/Andiedie/MagpieQuota/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/Andiedie/MagpieQuota/commits/main/"><img alt="Last commit on main" src="https://img.shields.io/github/last-commit/Andiedie/MagpieQuota/main?label=updated&amp;color=276e78"></a>
  <a href="https://github.com/Andiedie/MagpieQuota/releases/latest"><img alt="Latest downloadable release" src="https://img.shields.io/github/v/release/Andiedie/MagpieQuota?label=zip&amp;color=286895"></a>
</p>

<p align="center"><a href="#install"><strong>Get the app</strong></a> · <a href="#first-run">First run</a> · <a href="#recent-changes">What’s new</a> · <a href="https://github.com/Andiedie/MagpieQuota/issues">Issues</a></p>

<p align="center">
  <img width="398" src="docs/images/overview.png" alt="Weekly quota remaining for OpenAI, Claude, Fable and Gemini, with the next reset for each">
  <img width="330" src="docs/images/windows.png" alt="Two Claude accounts in dark mode with 5-hour, weekly and Fable limits and upcoming resets">
</p>

<p align="center"><em>Real macOS screenshots of 1.4.1 with sample accounts and quotas. The app is in Simplified Chinese.</em></p>

**Claude has 28% left.** The red `-14%` means you’ve used 14 percentage points more than an even pace would suggest. Click Claude to see which account is running low. One has 6% left for the week and the other has 50%. If you stop using Claude now, the next reset brings the total back to **75%**.

## Install

Magpie Quota is an independent app for **macOS 13 or later**. It connects to a [Magpie](https://github.com/yetone/magpie) gateway that already tracks your subscriptions.

- **[Download for Apple silicon](https://github.com/Andiedie/MagpieQuota/releases/latest)** · The packaged app is **v1.2.1**. Download the `arm64.zip` and its `.sha256` file. In the download folder, run `shasum -a 256 -c MagpieQuota-*.zip.sha256`. After you see `OK`, unzip the app, move it to Applications and open it.
- **Build the version shown above** · The `main` branch has **1.4.1**, including the color scale, side-by-side limits and adjustable refresh threshold. With Xcode or its Command Line Tools installed, run the following on your Mac.

```sh
git clone https://github.com/Andiedie/MagpieQuota.git
cd MagpieQuota
sh build.sh
open build/MagpieQuota.app
```

The download uses an ad hoc signature and hasn’t been notarized by Apple. If macOS blocks it, review [Apple’s guidance on opening downloaded apps](https://support.apple.com/en-us/102445).

## First run

1. Click the menu bar icon, then **设置 → 来源** (Settings → Sources). The local address is `http://127.0.0.1:3425`. Choose **编辑** (Edit) to change it or **添加来源** (Add Source) for a remote HTTPS gateway.
2. Enter the gateway key if required. Click **保存并检测** (Save and Detect) after editing, then select the providers you want to track.
3. In **菜单栏** (Menu Bar), drag providers into your preferred order. The first three appear in the menu bar. Click the icon to see the rest.

<details>
<summary>View source settings, provider order and account limits</summary>

<p align="center">
  <img width="362" src="docs/images/sources.png" alt="Sources tab with local Gemini and a second Magpie source for OpenAI and Claude">
  <img width="362" src="docs/images/menu-settings.png" alt="Menu Bar tab with drag handles, email visibility and launch at login">
</p>

For local account status and custom limits, you need Magpie Desktop or the Magpie CLI and Python 3.9+ at `/usr/bin/python3`. For a remote gateway, provide an SSH alias for the machine holding the accounts, or select **没有 SSH 时，按返回账号的原始额度计算** to use the raw quotas. With raw quotas the app cannot check custom limits or exclude disabled accounts on that host.

</details>

## Read the menu bar

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
    <img width="350" src="docs/images/menu.png" alt="One, two and three menu bar rows. The same OpenAI balance shows 72% remaining or 28% used.">
  </picture>
</p>

The left column shows **剩余** (remaining) and the right shows **已用** (used). Switching views flips the sign. **Green** means you have room to spare. **Red** means you’re using quota faster than an even pace. Larger gaps get stronger colors.

- **The fill** always shows usage. The thin gray line shows where you’d be if you used the same amount each hour.
- **The purple line** marks a custom cap. Your percentage is relative to that cap. Each account shows the windows Magpie reports, such as `5h`, `7d` and `Fable 7d`.
- **The countdown** tells you when each window resets. Hover for the exact time. Expand a provider to see how resets over the next seven days affect its total, weighted by plan size and account limits.

<details>
<summary>Check OpenAI credits and expiring reset cards</summary>

Click OpenAI to compare accounts. Click the Credits row for individual expiry times. Cards expiring within 24 hours appear in orange. Magpie Quota never spends credits or redeems cards.

<p align="center">
  <img width="346" src="docs/images/accounts.png" alt="Two OpenAI accounts with weekly balances, credits and upcoming resets">
  <img width="377" src="docs/images/wallet.png" alt="Credit balances by account and three reset cards sorted by expiry">
</p>

</details>

<details>
<summary>Why does a reading still look old after a sync?</summary>

By default the app reads Magpie’s stored figures every five minutes. To ask a provider for a fresh reading now, click the refresh arrow beside the account or provider.

In **设置 → 刷新** (Settings → Refresh), enable **读数过旧时主动刷新** to check the age of each reading at sync time. With the settings below, only accounts with readings older than 30 minutes or missing timestamps trigger a provider query. Turning off scheduled sync pauses these checks.

<p align="center"><img width="506" src="docs/images/refresh.png" alt="Refresh settings with five-minute sync and a 30-minute age threshold"></p>

</details>

## Recent changes

| Version on `main` | What changed |
| --- | --- |
| [1.4.1](https://github.com/Andiedie/MagpieQuota/commit/5d737ebdd22acb368eb7080f17b49876e0699cc0) | An opaque background keeps small text readable over busy windows. |
| [1.4.0](https://github.com/Andiedie/MagpieQuota/commit/530de670aba2ada3adad8f1ba850e117f1a831a9) | See pace in red and green in the menu bar. Choose how old a reading can get before the app requests an update. |
| [1.3.0](https://github.com/Andiedie/MagpieQuota/commit/505b97976dce475400bf3226e85619e20871ae9f) | Compare limits side by side and open the app automatically at login. |

[Release downloads](https://github.com/Andiedie/MagpieQuota/releases) · [Full changelog in Chinese](CHANGELOG.md) · [macOS build and test history](https://github.com/Andiedie/MagpieQuota/actions/workflows/ci.yml)

## Privacy and support

Before sharing your screen, turn off **显示账号邮箱** (Show Account Emails) under **菜单栏**. Gateway keys live in macOS Keychain. Local snapshots omit emails and card IDs but contain usage, balances and expiry dates. Refresh requests send the account identifier to your chosen gateway.

[Report a problem](https://github.com/Andiedie/MagpieQuota/issues/new?template=bug_report.md) or [suggest a feature](https://github.com/Andiedie/MagpieQuota/issues/new) in English or Chinese. Include your macOS and app versions, what you did and what you expected to see. Please use fictional numbers and leave out keys, gateway addresses, configuration files and snapshots.

[User guide in Chinese](docs/usage.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE) · [LobeHub icon license](Logos/LICENSE.txt)