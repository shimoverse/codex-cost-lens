# Cost Lens

**See how much of your weekly Codex allowance is left.** Cost Lens is an independent Mac menu bar app. Click the percentage to check when your allowance resets and compare your ChatGPT plan with estimated costs at OpenAI API rates.

[![Download Cost Lens for Mac](docs/download.svg)](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg)

**Apple silicon · macOS 26 or newer** · [Setup with screenshots](docs/setup.md) · [Install with an agent](docs/agent-install.md) · [SHA-256](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg.sha256)

**Cost Lens provides best-effort estimates for informational purposes only.** It uses available usage records and published API rates. For actual charges, check your provider’s billing statement. [How estimates work](docs/methodology.md) · [Privacy](docs/coverage.md#privacy)

Google sync requires the official DMG version 0.9.0 or later. [Check the latest published version](https://github.com/shimoverse/codex-cost-lens/releases/latest).

## Will it count my usage?

Cost Lens runs on a Mac. You can keep using ChatGPT on your phone or in a browser. **The percentage and the dollars come from different places.**

| What you see | What counts |
| --- | --- |
| **Weekly % left** | The balance your signed-in Codex account reports. On plans with [shared limits](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits), eligible phone, web and other device activity can lower it. |
| **API estimate in USD** | Recorded Codex and ChatGPT Work requests on this Mac, [connected Macs](docs/sync.md) and optionally [Hermes](hermes/README.md). **≈** means the estimate also includes [account history](docs/methodology.md#account-history) for past days. |
| **[Daily costs](docs/coverage.md#daily-costs)** | Compare estimated dollars and token counts by day. |
| **[Projects and chats](docs/coverage.md#projects-and-chats)** | See the estimated API cost of each project and chat Cost Lens can identify on this Mac. |
| **[Account activity](docs/coverage.md#account-activity)** | See the total tokens OpenAI reported for your account and a breakdown by day. |
| **[Compare API costs](docs/coverage.md#compare-api-costs)** | Compare Standard with Fast and try search, voice and image costs. Estimate visible chat text separately from a ChatGPT export. |

For example, generating an image on your iPhone can lower a shared allowance while the estimate stays the same. Cost Lens checks the balance while it runs. Opening ChatGPT on the web doesn’t import earlier chats or trigger a refresh.

**Nothing to install on your phone.** With account checks enabled, the Mac checks daily totals about every 15 minutes while awake and catches up when it reconnects. Your phone can be anywhere. [Saved chats can sync in ChatGPT](https://help.openai.com/en/articles/20001723-using-the-new-experience-in-the-chatgpt-mobile-app) without providing itemized usage to Cost Lens. For a browser-only or phone-only balance check, open [ChatGPT → Settings → Usage](https://chatgpt.com/settings/usage).

## Start on one Mac

1. Open **Cost-Lens.dmg**, drag **Cost Lens** into **Applications**, then open it from there.
2. Choose **Use this Mac only**. For the percentage, sign in to **Codex with ChatGPT** and leave **Show weekly allowance left in the menu bar** on. The [supported Mac apps or Codex CLI](docs/setup.md#before-you-start) can provide this connection. No API key is needed.
3. Choose **Use last 30 days** to start immediately, **or** enter your renewal day and monthly fee in USD and choose **Save plan** for a monthly comparison.
4. Click the `>_` bubble in the menu bar to see your weekly balance and estimated API cost. Choose **Open dashboard → Models and pricing** for the breakdown.

<p align="center"><img src="docs/menu-bar.png" width="150" alt="Cost Lens chat bubble with 65% remaining in light and dark menu bars"></p>
<p align="center"><img src="docs/menu.png" width="346" alt="Light mode with the weekly Codex allowance, ChatGPT usage link and estimate at OpenAI API rates"> <img src="docs/menu-dark.png" width="346" alt="Cost Lens menu in dark mode showing the same sample allowance and API estimate"></p>

*Screenshots use sample data.* A dash means a reading is missing or switched off. A separate five-hour limit can still apply when weekly allowance remains. [Troubleshoot a missing or different balance](docs/setup.md#troubleshooting).

**What did another period cost?** Choose **Today** or **Last 30 days** below the weekly balance. With a saved plan, choose **This cycle** or a past cycle and choose **Open dashboard → Models and pricing** to see your monthly fee alongside the estimate. The weekly balance stays the same as you switch dates.

**Does refreshing use AI tokens?** No. Cost Lens scans existing records about once a minute and calculates prices on your Mac. Online checks read your account balance and usage history without starting an AI request. [How often each number updates](docs/coverage.md#api-estimates).

## Which days cost the most?

Choose **Last 30 days → Open dashboard**. The dashboard opens on **Daily costs**. Hover over a bar to see that day’s dollar estimate, token count and priced requests. Click to keep a day selected. Use the arrows to step through dates. The small power icon in the menu quits Cost Lens.

<p align="center"><img src="docs/daily-costs.png" width="840" alt="Daily API cost chart with recorded usage, estimated account history, total tokens and daily average"></p>

The bars use the [same estimate](docs/coverage.md#daily-costs) as the menu. Choose **Account activity** to see daily token counts reported by OpenAI. Counts use **K** for thousands, **M** for millions and **B** for billions.

## Which project or chat cost the most?

Choose **Open dashboard**. The sidebar lists local projects by estimated API cost. Select a project for its chats or search **All chats** across folders. Choose **All available** to look back up to 135 days.

<p align="center"><img src="docs/projects.png" width="840" alt="Example dashboard with a project sidebar, searchable chat costs and a separate total including other activity"></p>

Click a linked chat to [open it in the Mac app](docs/coverage.md#projects-and-chats). **Open folder** takes you to the project in Finder. The [project view](docs/project-chats.png) includes agent work under the chat that started it. Names and titles stay local. Your monthly subscription fee stays separate.

Click the small version number beside the power icon to check for [automatic updates](docs/setup.md#update-or-uninstall).

## Using more than one Mac?

[Connect your Macs](docs/sync.md) to combine their recorded requests. Each Mac calculates its own estimate. Use the same ChatGPT account and workspace in Codex on each Mac. Different Apple Accounts work.

| Choose | Best for |
| --- | --- |
| **Use this Mac only** | Start now and decide about sync later. |
| **Connect with a code** | Keep sync on your local network. Your primary Mac needs to be awake for updates. |
| **Continue with Google** | Sync over the internet, even when your Macs are online at different times. The official download uses Firebase to store your shared plan and usage records. |

**Google sync is a one-way switch on each Mac** after its first successful sync. You can pause it, sign out or delete the shared data. [Product analytics](docs/coverage.md#optional-analytics) is off by default in builds that include it. Sync works either way.

## Can I check the math?

Choose a period and choose **Open dashboard → Models and pricing**. If you see **≈**, you’ll find a split between priced requests and account history. With weekly checks on and enough recent records, Cost Lens uses your average cost per million tokens to estimate additional tokens reported on completed days. Different models or cache use can change the result. [How account history works](docs/methodology.md#account-history).

For recorded requests, **By model** shows token counts and rates. **By effort** shows total and average cost per request, plus the reasoning cost already included. One prompt can make several requests. [See a worked example](docs/methodology.md#what-does-higher-effort-cost).

<p align="center"><img src="docs/effort.png" width="760" alt="Sample costs by reasoning effort, with totals, averages and included reasoning tokens"></p>

[Weekly price checks](https://github.com/shimoverse/codex-cost-lens/actions/workflows/prices.yml) compare the bundled Standard, Fast, search, voice and image output rates with OpenAI’s published prices. The Mac uses the table shipped with your version.

In the dashboard, choose **Compare API costs** for a side-by-side estimate. Try service speeds, change the extras, or switch to **Chat text** to open an optional export on this Mac. The comparison leaves the tracked total unchanged.

<p align="center"><img src="docs/comparison.png" width="760" alt="Comparing the same recorded work at Standard and Fast prices"></p>

[See the Chat text example](docs/chat-text.png)

## Ask an agent to install it

Copy this into ChatGPT, Cowork, Hermes or another agent with permission to operate your Mac. A browser-only assistant can guide you through the steps.

```text
Install or update Cost Lens on this Mac using
https://github.com/shimoverse/codex-cost-lens/blob/main/docs/agent-install.md
Verify the signed release and preserve my settings. On first launch, use this Mac only,
enable weekly checks and use the last 30 days. Leave sign-in and system prompts to me.
Only change sync, analytics or Hermes tracking if I ask. Check the menu bar and tell me
what works and what’s pending.
```

[Add a second Mac or enable Hermes with an agent](docs/agent-install.md#copy-this-request). Installing through an agent doesn’t give Cost Lens access to that agent’s chat history.

## Get more from Cost Lens

| I want to… | Where to start |
| --- | --- |
| Compare my subscription with API rates | [Find my renewal day](docs/setup.md#find-your-renewal-day) or read a current invoice PDF on this Mac. Estimates can be incomplete and don’t determine your bill. |
| Combine activity on my Macs | [Sign in with Google](docs/sync.md#google-sync) or [pair with a six-digit code](docs/sync.md#pair-two-macs). |
| Include new direct Hermes requests | [Enable the optional plug-in](hermes/README.md) on the Mac running Hermes. |
| Check resets and understand the numbers | [Read the coverage guide](docs/coverage.md). Cost Lens automatically shows the saved reset balance and earliest expiry when Codex reports them. |
| Understand what leaves my Mac | [Review privacy and local storage](docs/coverage.md#privacy). Sync excludes prompts, replies, invoice files and Codex credentials. |
| Get help | [Troubleshoot, update or uninstall](docs/setup.md#troubleshooting) or [report an issue](https://github.com/shimoverse/codex-cost-lens/issues). Keep private logs, invoices, pairing codes and personal screenshots out of public reports. |

## Build from source

The [signed download](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg) includes its dependencies. To build locally, use an Apple silicon Mac with macOS 26 or later, Xcode Command Line Tools and Homebrew.

```sh
brew install zstd openssl@3
git clone https://github.com/shimoverse/codex-cost-lens.git
cd codex-cost-lens
bash build.sh
open ".build/Cost Lens.app"
```

The default community build uses a local signature and separate preferences and pairing storage. It supports one Mac and code pairing. It has no Google sync configuration or Analytics SDK. Both builds can read the same local Codex and Hermes records.

The official DMG uses the same source. Its release process adds Firebase client settings and signs the app. Client settings are visible in the distributed app. Signing credentials and backend admin keys stay out of the app and source tree. Set `ZSTD_ROOT` and `OPENSSL_ROOT` for custom Homebrew prefixes. [Build or publish a signed installer](packaging/README.md).

Run `bash test.sh` with Python 3.9 or newer for documentation checks and generated tests covering pricing, invoices, account limits, reset balances and expiry, Hermes, pairing and three simulated Macs. `bash preview.sh` renders the sample screens and installer illustration in `.build/` without using a real account.

[MIT license](LICENSE) · Independent project, unaffiliated with OpenAI. Builds include Zstandard and OpenSSL license texts in Contents/Resources.
