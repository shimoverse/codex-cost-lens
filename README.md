<img align="right" src="docs/app-icon.png" width="104" height="104" alt="ChatGPT Cost Lens app icon, a blue and teal Orbit gauge">

# ChatGPT Cost Lens

**Check your weekly Codex allowance in the Mac menu bar. Open the dashboard to see what each day, project and chat would cost at OpenAI API rates.**

[![Download ChatGPT Cost Lens for Mac](docs/download.svg)](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg)

**Apple silicon · macOS 26 or newer** · [Setup guide](docs/setup.md) · [Install with an agent](docs/agent-install.md) · [Latest release](https://github.com/shimoverse/codex-cost-lens/releases/latest) · [SHA-256](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg.sha256)

The signed download works without a GitHub account, developer tools or an API key. Starting with 0.17.0, fresh installs with iCloud Drive can [connect your Macs automatically](docs/sync.md#icloud-sync). For a live weekly balance, sign in to a [supported Codex client](docs/setup.md#before-you-start) with your own ChatGPT account. A browser login alone won’t supply that reading.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/daily-dark.png">
    <img src="docs/daily-costs.png" width="900" alt="Daily costs for a sample billing cycle. The dashboard shows an estimated $42.60, local messages and 9.13 million tokens.">
  </picture>
</p>

*Screenshots use sample data.* The weekly percentage comes from your signed-in account. Dollar amounts are best-effort estimates for informational purposes only. Check your provider’s billing statement for actual charges. [How estimates work](docs/methodology.md) · [Privacy](docs/coverage.md#privacy)

## What you can see

| Feature | What you can do |
| --- | --- |
| [Menu bar](docs/setup.md#4-check-the-menu-bar) | Check your weekly balance, next reset, saved resets and earliest expiry when available. |
| [Reset history](reset-history/README.md) | Compare a possible early reset with ChatGPT’s schedule and see [daily balances and refill days](docs/reset-history.png). Install the optional companion on each Mac you want to track. |
| [Daily costs](docs/coverage.md#daily-costs) | See the daily estimate, [cost by model](docs/daily-models.png) or [prompts and replies on this Mac](docs/daily-messages.png). Click a bar to keep that day selected. |
| [Projects and chats](#projects-and-chats) | Rank local projects by cost, search chats, open a conversation in ChatGPT or Codex, or reveal a folder in Finder. |
| [Models and pricing](#compare-costs) | Compare your monthly fee with API rates. Inspect input, cache and output costs by model or see averages by reasoning effort. |
| [Compare API costs](docs/coverage.md#compare-api-costs) | Compare Standard and Fast pricing, add search, voice or image costs, or estimate the text in a ChatGPT export. |
| [Account activity](docs/coverage.md#account-activity) | See daily token counts reported by OpenAI, including the latest date available. |
| [Mac sync](#use-more-than-one-mac) | Combine eligible usage across up to six Macs using iCloud Drive, a local code or Google sync. |
| [Hermes plug-in](#hermes-plug-in) | Add new direct Hermes requests to the estimate and choose whether to share them with your other Macs. |
| [OpenClaw · Telegram](docs/openclaw.md) | See daily OpenAI token counts and estimated cost on the gateway Mac or a synced Mac. No extra plug-in required. |

## Start on one Mac

1. Open **Cost-Lens.dmg**, drag **ChatGPT Cost Lens** to **Applications**, eject the disk image and launch the installed app.
2. If you see **iCloud sync**, choose **Done** to stay connected or **Turn off iCloud on this Mac** for other options. For local use choose **Use this Mac only**. Leave weekly checks on for account readings, or turn them off to use local records only.
3. Choose **Use last 30 days** or enter your [renewal day and monthly fee](docs/setup.md#find-your-renewal-day) and choose **Save plan**.
4. Click the C-shaped gauge beside your percentage in the menu bar. The Orbit icon uses Aurora colors in Finder and the menu header, and a single color in the Mac menu bar. Pick a date range, then **Open dashboard** for **Daily costs**.

<p align="center"><img src="docs/menu-bar.png" width="150" alt="The C-shaped gauge in the menu bar with 65% of the weekly allowance left"></p>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/menu-dark.png">
    <img src="docs/menu.png" width="390" alt="The menu shows 65% left, two saved resets, a cycle estimate, Open dashboard, the version and a power button.">
  </picture>
</p>

Choose **Today** or **Last 30 days** anytime. Saving a plan adds **This cycle** and three past cycles. Changing dates leaves the weekly percentage unchanged. Close the dashboard to keep the menu running. The power icon quits ChatGPT Cost Lens.

**Already using Cost Lens?** Since version 0.14.2, Finder shows **ChatGPT Cost Lens**. Your plan, paired Macs and saved data stay in place.

**Starting with an empty dashboard?** Estimates need supported usage records. Try a normal Codex session, then refresh. A dash in the menu bar means there’s no current weekly reading. [Troubleshoot setup](docs/setup.md#troubleshooting)

**Updates** — Click the version under **Local scan** to compare your installed version with the latest published release. Starting with v0.15.1, updates work without a GitHub account or extra tools. [Update settings and manual installation](docs/setup.md#update-or-uninstall)

## Projects and chats

Choose **All chats** or a project in the sidebar. [Search by title, project or date](docs/chat-search.png) and sort by **Highest cost** or **Most recent**. If a project shows only one chat, try **All available** to look back up to 135 days.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/project-chats-dark.png">
    <img src="docs/project-chats.png" width="860" alt="A project with four chats. The top chat includes four agents, three chats have links and one has no link.">
  </picture>
</p>

Click a linked chat to open it in the installed ChatGPT or Codex Mac app. **Open folder** opens the local project in Finder. Agent work is included in the parent chat. Names, paths and titles stay on this Mac.

**Why is the total higher than All chats?** In the [sample breakdown](docs/projects.png), local chats account for $30.73 of the $42.60 estimate. Expand **Including other activity** to see the rest, including Hermes, requests without a matching local chat and estimated account history. [How chats are grouped](docs/coverage.md#projects-and-chats)

## Hermes & OpenClaw

Open **Dashboard → Hermes & OpenClaw** to set up either integration. Both are optional. Sharing with other Macs is a separate choice for each.

### OpenClaw on Telegram

On the Mac running your OpenClaw gateway, turn on **Track Telegram usage on this Mac**. Choose **Today** to check a new exchange or **Last 30 days** to compare daily estimates. OpenRouter tokens are excluded, even for OpenAI models. It shows this estimate separately because some usage may already appear in Codex. [Manual setup and troubleshooting](docs/openclaw.md) · [Agent instructions](docs/agent-install.md#openclaw-on-telegram)

<p align="center"><img src="docs/openclaw.png" width="860" alt="Sample OpenClaw Telegram estimates from a synced Mac, including daily dollar and token values and a separate Hermes amount"></p>

### Hermes plug-in

The optional **Hermes Agent** plug-in records new requests made directly through the `openai-codex` provider with a ChatGPT subscription. The app shows the amount under **All chats → Including other activity → Hermes**. The plug-in saves request totals and leaves out prompts, replies and chat titles.

Choose **Hermes on this Mac** in the dashboard. The plug-in is specific to Hermes. [Set up Hermes and verify a request](hermes/README.md)

## Compare costs

Open **Models and pricing** to see which models contributed most. Expand a model for its token costs. **Other usage** covers [account history](docs/methodology.md#account-history) without a model name. The **≈** symbol marks estimates that include this amount.

<p align="center"><img src="docs/pricing.png" width="830" alt="Two models ranked by cost with their shares of the estimate, other usage and the monthly plan fee."></p>

- Under [By effort](docs/effort.png), expand a level for its average cost per request and any reported reasoning cost. A single prompt can produce several requests.
- [Model requests](docs/comparison.png) compares the same requests at Standard and Fast rates. Adjust extras without changing your tracked total.
- [Chat text](docs/chat-text.png) estimates visible prompts and replies from an export you select on this Mac. [How to use a ChatGPT export](docs/coverage.md#estimate-chats-from-your-phone-or-browser)
- [Weekly price checks](https://github.com/shimoverse/codex-cost-lens/actions/workflows/prices.yml) compare bundled rates with OpenAI’s published prices. The app uses the rates shipped with your version.

## Use more than one Mac

Use the same ChatGPT account and workspace in Codex on each Mac. With iCloud Drive enabled on the same Apple Account, fresh installations connect automatically. Existing setups keep their sync choice. Use a code or Google for different Apple Accounts. Sync shares eligible usage records and plan settings. The app excludes project names, chat titles, prompts, replies, invoices and Codex credentials from sync.

| Method | When to use it |
| --- | --- |
| [iCloud Drive](docs/sync.md#icloud-sync) | Your Macs use the same Apple Account. Open Cost Lens on each Mac and set your plan once. |
| [Connect with a code](docs/sync.md#pair-two-macs) | Your Macs share a local network and the primary Mac can stay awake for sync. |
| [Continue with Google](docs/sync.md#google-sync) | Your Macs use different networks or come online at different times. The official download uses the project’s shared Firebase service. |

**Google sync is a one-way switch on each Mac** after its first successful sync. You can pause, sign out or delete shared data. [Optional analytics](docs/coverage.md#optional-analytics) defaults to off for European Mac regions and on elsewhere, including unknown regions. To turn it off, click the shield below the version in the dashboard.

## Common questions

**Do I need to install anything on my phone?** No. On eligible plans, [phone and browser activity](docs/coverage.md#phone-and-browser) can lower the weekly balance. Account totals can include those tokens without identifying a chat or device. **View in ChatGPT** opens the [usage page](https://chatgpt.com/settings/usage) in your browser.

**Does refreshing use AI tokens?** No. The app scans local records at launch, about once a minute while awake and each time you open the menu or dashboard. With weekly checks on, the balance refreshes when you open either view and about every two minutes in the background. The app checks [daily account totals](docs/activity.png) about every 15 minutes.

**Why is the percentage missing?** A dash means checks are off or the reading is unavailable. [Check sign-in, limits and other common issues](docs/setup.md#troubleshooting)

## Ask an agent to install it

Use an agent with permission to operate your Mac. [Add a second Mac or request Hermes or OpenClaw tracking](docs/agent-install.md#copy-this-request) separately.

```text
Install or update ChatGPT Cost Lens on this Mac using
https://github.com/shimoverse/codex-cost-lens/blob/main/docs/agent-install.md
Verify the signed release and preserve my settings. On first launch, use this Mac only,
enable weekly checks and use the last 30 days. Leave sign-in and system prompts to me.
Only change sync or analytics if I ask. Ask before enabling Hermes or OpenClaw tracking
or sharing their usage unless I have already requested it. Check the menu bar and tell me
what works and what’s pending.
```

## Build from source

The default build needs no signing credentials, GitHub login or Firebase project. Use an Apple silicon Mac with macOS 26 or later, Xcode 26 or its Command Line Tools, and Homebrew. Run these commands in Terminal.

```sh
brew install zstd openssl@3
git clone https://github.com/shimoverse/codex-cost-lens.git
cd codex-cost-lens
bash build.sh
open ".build/Cost Lens.app"
```

| Feature | [Signed download](https://github.com/shimoverse/codex-cost-lens/releases/latest) | Default source build |
| --- | --- | --- |
| Local estimates, weekly checks and code pairing | Yes | Yes |
| iCloud Drive | Automatic on eligible new installs | Unavailable |
| Google sync | Optional, uses the project’s Firebase service | Unavailable |
| Updates | Signed releases from GitHub | Pull the latest code and rebuild |
| [Reset history companion](reset-history/README.md) | Separate install | Requires the signed app |

<details>
<summary>What the community build looks like on first launch</summary>

<p align="center"><img src="docs/community.png" width="404" alt="Community setup with Connect with a code and Use this Mac only"></p>

The community build uses a local signature and separate preferences and pairing storage. Both builds can read the same local Codex and Hermes records. Quit one before running the other to avoid two menu bar icons. To update a community build, quit it, run `git pull --ff-only` and `bash build.sh` in the repository, then reopen `.build/Cost Lens.app`.

</details>

Set `ZSTD_ROOT` and `OPENSSL_ROOT` for custom Homebrew prefixes. The release process adds Firebase client settings and signs the app. The community build omits those settings and the Analytics SDK. See [what connects to the internet](docs/coverage.md#privacy) and [what to change for a fork](packaging/README.md#distribute-a-fork).

Run `bash test.sh` with Python 3.9 or newer for documentation checks and generated tests covering pricing, invoices, account limits, reset balances and expiry, Hermes, OpenClaw, pairing and three simulated Macs. `bash preview.sh` renders the sample screens and installer illustration in `.build/` without using a real account.

To report a problem, [open an issue](https://github.com/shimoverse/codex-cost-lens/issues) with the app version, macOS version and steps to reproduce it. Use sample data and keep personal screenshots, logs, invoices and pairing codes private.

[Contributing](CONTRIBUTING.md) · [MIT license](LICENSE) · Independent project, unaffiliated with OpenAI. Builds include Zstandard and OpenSSL license texts in Contents/Resources.
