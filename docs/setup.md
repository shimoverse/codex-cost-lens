# Install ChatGPT Cost Lens on a Mac

[Overview](../README.md) · [Ask an agent to install it](agent-install.md) · [Connect another Mac](sync.md) · [Troubleshooting](#troubleshooting)

## Before you start

Choose **Apple menu → About This Mac**. Look for an Apple M-series chip and macOS 26 or newer. The download is signed and notarized. You can install, run and [update ChatGPT Cost Lens](#update-or-uninstall) without Homebrew, a GitHub account or an API key.

| If you want… | You’ll need… |
| --- | --- |
| Weekly balance and reset time | A local Codex installation signed in with ChatGPT and an account reporting a weekly limit. A browser login alone won’t connect ChatGPT Cost Lens. |
| Reset history and optional early alerts | The [separately installed companion](../reset-history/README.md), the signed app and weekly checks on this Mac. |
| Estimated API costs | Supported Codex or ChatGPT Work records on this Mac, [connected Macs](sync.md) or the [optional Hermes plug-in](../hermes/README.md). Leave weekly checks on to include eligible [account history](methodology.md#account-history). |
| [OpenClaw on Telegram](openclaw.md) | ChatGPT Cost Lens 0.14.0 or later on the Mac running the local OpenClaw gateway, with permission to read usage reports. No extra plug-in or Telegram login is needed in ChatGPT Cost Lens. |
| A subscription comparison | Your monthly renewal day and fee in USD. You can add these later. |

**Do I need the ChatGPT desktop app?** ChatGPT Cost Lens itself is a Mac app. For online checks, it looks for Codex inside ChatGPT for Mac, then Codex for Mac, then the standalone [Codex CLI](https://developers.openai.com/codex/cli/). If you’re starting fresh, [download ChatGPT for Mac](https://learn.chatgpt.com/docs/app), install it in Applications, open it and sign in with your ChatGPT account. If you already use a supported Codex client, you can keep it. [What counts on web and mobile](coverage.md#phone-and-browser).

## 1. Download and open

**Upgrading from Cost Lens?** Since version 0.14.2, Finder shows **ChatGPT Cost Lens**. The installer still uses `Cost-Lens.dmg` and the file is still `Cost Lens.app`. Replace the existing copy to keep one installation. Your plan and Mac pairings carry over.

1. [Download Cost-Lens.dmg](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg) from GitHub. If the link returns **404**, open the [public release page](https://github.com/shimoverse/codex-cost-lens/releases/latest) and choose **Cost-Lens.dmg** under **Assets**. If it’s missing there, [report the broken download](https://github.com/shimoverse/codex-cost-lens/issues).
2. In **Downloads**, double-click **Cost-Lens.dmg**. Drag **ChatGPT Cost Lens** onto **Applications** in the window. If your login can’t write to the system folder, use the **Applications** folder in your home folder (`~/Applications`). For an upgrade, quit the running app and replace it in its current folder.
3. Eject the disk image in Finder. Open **Applications → ChatGPT Cost Lens**. Confirm **Open** if macOS asks whether to open the downloaded app.

<p align="center"><img src="install.png" alt="Installer illustration showing the ChatGPT Cost Lens icon on the left, an arrow and the Applications folder on the right" width="620"></p>

If macOS says it cannot verify the app or reports damage, stop and download the official release again. Keep [Mac security protections](https://support.apple.com/en-us/102445) enabled. [Optional verification steps](agent-install.md#install-on-each-mac).

## 2. Choose where to use ChatGPT Cost Lens

If you see **iCloud sync**, your Macs can [connect automatically](sync.md#icloud-sync) using the same Apple Account and iCloud Drive. Choose **Done** to keep syncing. Choose **Turn off iCloud on this Mac** for the options below. The official download includes iCloud sync from 0.17.0. Fresh installs with iCloud Drive start weekly checks and begin sharing eligible usage once the Codex workspace is verified. Turning sync off leaves any copies already in iCloud.

<p align="center"><img src="onboarding.png" width="430" alt="One Mac or several? Continue with Google, connect with a code or use this Mac only."></p>

- **Use this Mac only** keeps your estimate on this Mac. You can connect other Macs later from **Sync Macs**.
- **Connect with a code** lets you [pair nearby Macs](sync.md#pair-two-macs) on the same Wi-Fi or Ethernet network.
- **Continue with Google** lets you [sync across networks](sync.md#google-sync) through Firebase. After the first successful sync, this Mac can only use Google sync. You can still pause, sign out or delete shared data.

All sync options require weekly checks and the same ChatGPT account and workspace in Codex. The [default source build](../README.md#build-from-source) offers local use and code pairing. Analytics is optional. If your release includes **Share app usage**, it defaults to off for European Mac regions and on elsewhere, including unknown regions. Change it during setup or click the shield below the version in the dashboard sidebar. [What’s shared](coverage.md#privacy).

## 3. Choose what to show

After **Use this Mac only**, leave **Show weekly allowance left in the menu bar** selected for online checks. If you chose sync instead, finish connecting first. A linked Mac gets the plan from the primary Mac. With Google, you can set up a plan if your workspace doesn’t already have one.

- **Try it now** — Choose **Use last 30 days**. You’ll see today and a rolling window, even without a fee. Click **Set up plan** later to add your subscription.
- **Compare a monthly plan** — Choose a [renewal day](#find-your-renewal-day), enter your monthly fee in USD and review the dates. Choose **Save plan**. Use **Edit plan** if the fee or renewal changes.

<p align="center"><img src="setup.png" width="422" alt="Plan settings with Read invoice PDF, a renewal day picker, monthly fee field, weekly allowance checkbox, Use last 30 days and Save plan"></p>

### Find your renewal day

The weekly reset and your monthly renewal are separate. ChatGPT Cost Lens can’t get the next charge date from the weekly balance. Check where you subscribed.

| Purchased through | Where to look |
| --- | --- |
| ChatGPT on the web | [Settings → Billing](https://chatgpt.com/#settings/Billing) or [download a recent invoice](https://help.openai.com/en/articles/12356340-finding-past-chatgpt-invoices) |
| Apple App Store | iPhone Settings → your name → Subscriptions → ChatGPT |
| Google Play | Play Store → profile → Payments & subscriptions → Subscriptions → ChatGPT |

If your plan renews on March 18, choose **Day 18**. The cycle runs March 18 through April 17. A renewal on the 31st moves to the last available day in a shorter month.

**Read invoice PDF…** can suggest the day from a current monthly ChatGPT invoice. It looks for a single service period in selectable text using English or YYYY-MM-DD dates. The PDF stays on your Mac. For scans, older invoices or ambiguous dates, enter the day yourself. Check the result and enter the fee before saving.

## 4. Check the menu bar

Look near the top right of your screen for the C-shaped gauge beside your weekly allowance. The gauge follows the menu bar’s light or dark appearance. Click it to see the blue and teal icon in the menu header. The app lives in the menu bar and has no Dock icon.

<p align="center"><img src="menu-bar.png" width="150" alt="Light and dark menu bar examples with the C-shaped gauge and 65% left"></p>

The menu shows your allowance and estimate. **Open dashboard** opens a resizable window for daily costs, projects, prices, comparisons and optional integrations. Close that window to keep ChatGPT Cost Lens running in the menu bar. The power icon quits the app. **Back** or **Esc** leaves an unfinished plan unchanged.

Click the gauge to see **Weekly Codex allowance**, the next reset and available saved resets. Choose **View in ChatGPT** to open your plan’s usage page in a browser. Hover over the percentage in the panel to see when Codex last checked the balance. **Local scan** shows the last completed local reading. The app scans at launch, about once a minute while awake, and whenever you open the menu or dashboard. An in-progress scan can serve both windows. The circular arrow also requests fresh account history and a sync if iCloud or Google is enabled.

Choose **Today** or **Last 30 days** below the weekly balance. With a saved plan, **This cycle** shows your estimate so far. **Past cycles** lists the three previous periods with their estimates. Choose **Open dashboard → Models and pricing** for a cycle to compare its estimate with your saved monthly fee.

**What does ≈ mean?** ChatGPT Cost Lens estimated part of the total from daily account tokens for past days. Choose **Open dashboard → Models and pricing** and expand **Other usage** for the amount from [account history](methodology.md#account-history). **Today** always uses recorded requests only.

ChatGPT Cost Lens provides best-effort estimates for informational purposes only. In version 0.10.6 or later, hover over the estimated cost to see this reminder.

<p align="center"><img src="menu.png" width="368" alt="Sample menu with an API estimate, weekly reading, saved resets, refresh arrow and power icon"></p>

Select **Last 30 days → Open dashboard** for the [daily cost chart](coverage.md#daily-costs). Hover over a bar to inspect that day or click to keep it selected. Switch to **By model** for a cost breakdown or **Messages** for local prompts and final replies when available. Choose **Account activity** in the sidebar for [daily token counts](coverage.md#account-activity) reported by OpenAI. Those totals can lag by several days.

For [projects and chats](coverage.md#projects-and-chats), click a folder name in the sidebar or search **All chats**. Linked rows open in ChatGPT or Codex for Mac.

Choose **Compare API costs** in the dashboard to [try Fast, web search, voice, image output or a ChatGPT export](coverage.md#compare-api-costs).

## Optional integrations

Choose **Open dashboard → Hermes & OpenClaw** on the Mac running the agent. Each integration has its own setup and sharing switch.

- **OpenClaw on Telegram** — Turn on **Track Telegram usage on this Mac** on the gateway Mac. Select **Today**, then **Refresh today** after a normal exchange. **Last 30 days** fills in gradually while ChatGPT Cost Lens runs. The dashboard keeps this estimate separate because the same work may already appear in Codex. [Set up the local command and check the result](openclaw.md) or [view it on a second Mac](sync.md#share-openclaw-estimates).
- **Hermes** — Expand **Hermes on this Mac** and [install and enable the plug-in](../hermes/README.md). Eligible new requests contribute to the main estimate. See the amount under **All chats → Including other activity**.

## Troubleshooting

| What you see | What to try |
| --- | --- |
| No window or Dock icon | Open ChatGPT Cost Lens from Applications. If it’s already running, this opens its panel. For a crowded menu bar, hold Command and drag the gauge closer to the clock. |
| `…` or `—` beside the gauge | The dots mean checking. A dash means off, unavailable or expired. Check the weekly setting, confirm the Codex sign-in and click refresh. A dash never means 0% left. |
| A different percentage from ChatGPT | Compare the same account, workspace and **weekly** period in [ChatGPT Usage](https://chatgpt.com/settings/usage). Refresh and hover over the percentage to check the time. **Last local record** is historical. |
| No estimate for these dates | Check the dates and refresh. With weekly checks on, verify the Codex sign-in and workspace. An unavailable account can temporarily hide local Codex records even when Hermes records appear. [Check coverage and missing records](coverage.md#api-estimates). |
| **This cycle** and **Last 30 days** look similar | Compare the start dates. Only the extra days change the difference. Check **Account activity** for those dates and **Models and pricing** for any estimated history. |
| **Save plan** is unavailable | Choose a renewal day and enter a positive USD amount with up to two decimal places. For a linked Mac, edit the plan on the primary Mac. |
| No account activity for today | Leave weekly checks on, switch to **Last 30 days** and click the refresh arrow. OpenAI can omit dates or the entire daily report. The live balance works independently. |
| A second Mac or Hermes is missing | [Check both Macs](sync.md#troubleshooting) or [verify a new Hermes request](../hermes/README.md#check-it-worked). |
| No OpenClaw estimate | Check the [gateway Mac and command](openclaw.md#troubleshooting), then select **Today** or **Last 30 days**. Telegram Desktop alone can’t supply a usage report. |

<details>
<summary>Which Codex sign-in is checked?</summary>

ChatGPT Cost Lens uses the first executable it finds in this order. It doesn’t try the next one if the first is signed out.

1. ChatGPT for Mac in `/Applications`, if it includes Codex
2. Codex for Mac in `/Applications`
3. `/opt/homebrew/bin/codex`
4. `/usr/local/bin/codex`

Update that client and sign in to the intended ChatGPT workspace. A standalone CLI installed elsewhere won’t be detected. [See the exact paths](../Account.swift).

</details>

## Update or uninstall

**Automatic updates** are on by default. Click the version below **Local scan** to see what’s installed and check the latest published release on GitHub. Builds still being tested won’t appear as updates. To install an available update, close the menu and dashboard and leave the app running. Once sync is idle, the app verifies the download, developer signature and Apple notarization, then restarts.

These instructions apply to the signed download. For a [community build](../README.md#build-from-source), pull the source and rebuild. Keep the [reset history companion](../reset-history/README.md#install-or-update-locally) up to date separately.

Starting with v0.15.1, the signed app checks GitHub directly shortly after launch, daily and when you open update settings. No GitHub account is needed. Turn off **Automatic updates** to check only when you click **Check for Updates** and install updates manually. Each Mac needs its own copy in a writable Applications folder. The Hermes plug-in updates separately.

Starting with v0.17.1, update checks use GitHub’s public release download links so a shared anonymous API quota does not prevent them. If an earlier version reports GitHub’s update limit, install the latest signed download once using the manual steps below.

**Manual update** — Versions 0.12.0 through 0.15.0 used a signed-in GitHub CLI for updates. If you’re on an older version without that setup, [download the latest installer](https://github.com/shimoverse/codex-cost-lens/releases/latest), click the power icon to quit ChatGPT Cost Lens, replace the app in Applications and reopen it. Your settings and Mac pairings stay in place.

**Uninstall** — If used, [stop the reset history companion](../reset-history/README.md#check-or-stop), [stop OpenClaw tracking](openclaw.md#turn-it-off) and [disable the Hermes plug-in](../hermes/README.md#privacy-and-removal). Allow a successful sync before [disconnecting this Mac](sync.md#disconnect-a-mac). With iCloud, choose **Turn off iCloud on this Mac**. With Google sync, sign out to disconnect just this Mac. To remove the shared plan and usage for **every Mac in the workspace**, choose **Delete synced data…** before signing out. Choose the power icon, then move ChatGPT Cost Lens from Applications to the Trash. Uninstalling alone leaves [local settings and data](coverage.md#privacy) and any iCloud or Firebase copies in place.

Still stuck? [Report an issue](https://github.com/shimoverse/codex-cost-lens/issues) with the macOS and ChatGPT Cost Lens versions, the steps and the symptom. Omit invoices, account details, usage files, codes and private screenshots.
