# Codex Cost Lens

See your **remaining weekly ChatGPT Work and Codex allowance** beside the `>_` chat bubble in the macOS menu bar. Click the bubble or percentage to compare your subscription fee with estimated API costs, check resets and connect your other Macs.

[![Download Cost Lens for Mac](docs/download.svg)](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg)

Apple silicon · macOS 26 or newer · [SHA-256](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg.sha256)

Open **Cost-Lens.dmg**, drag **Cost Lens** into **Applications**, then open it from there.

For live weekly limits, sign in to Codex with ChatGPT. Cost Lens looks for Codex inside ChatGPT for Mac or Codex for Mac, then checks for a standalone Codex CLI. No API key is required.

<p align="center"><img src="docs/menu.png" alt="Cost Lens showing a billing cycle separate from the last 30 days and the weekly Codex allowance" width="368"></p>

The example uses synthetic data. Cost Lens is an independent project and is unaffiliated with OpenAI.

## First launch

1. **Set your monthly renewal day and fee in USD.** Choose **Read invoice PDF…** to fill in the day from your current ChatGPT invoice, or select it yourself. Check the dates before you save. **Use last 30 days** works without a date or fee.
2. **Choose whether to check account limits.** This uses your existing Codex sign-in. You can turn off online checks at any time.
3. **Click the percentage in the menu bar.** Compare the current cycle, three previous cycles, today and the last 30 days. Select **Edit plan** to change your settings. A dash means online checks are off, the reading expired or the account has no weekly reading. An ellipsis means a check is in progress.

### Sync Macs with a six-digit code

Use the same ChatGPT sign-in and workspace in Codex on each Mac. Turn on the weekly check. Connect both Macs to the same local network over Wi-Fi or Ethernet. Different Apple Accounts work.

1. On the Mac with your billing settings, click the percentage, then **Sync Macs → Show code**. This is your primary Mac.
2. On another Mac, choose **Sync Macs → Enter code** or **Enter sync code** during setup. Enter the six digits and click **Connect**. Allow Local Network access if macOS asks. Each code works once and expires after five minutes or five failed attempts.
3. Keep Cost Lens running on the primary Mac. Linked Macs check in about once a minute while awake. Select the Mac count to see each last update, sync a secondary Mac now or disconnect. To revoke a device, remove it on the primary Mac.

Each primary can link up to five other Macs. The primary supplies the fee, renewal day and billing time zone. It distributes each Mac’s latest contribution to the others. Copied requests with matching identifiers count once. The local account provides weekly limits and available resets independently. Manual reset logs stay on their original Mac.

Away from the network, the last synced contribution remains visible with its age while the account can be verified. An unavailable or different sign-in pauses sync and shows local data. Reconnect to the same network for updates. There is no iCloud sync or relay. Guest networks, VPNs and firewalls may block discovery. Check **System Settings → Privacy & Security → Local Network**, allow incoming connections for Cost Lens and keep both Macs awake.

### Optional Hermes support

On the Mac running Hermes, open **Sync Macs → Hermes on this Mac**. Copy the bundled plug-in to the default profile, enable it and restart Hermes. For synced estimates, also turn on **Include this Mac’s Hermes usage in sync** on that Mac. Only do this for a profile using the same subscription. Hermes does not report an authenticated ChatGPT account identifier. See the [setup and coverage guide](hermes/README.md).

### Finding your renewal day

The [Codex account interface](https://developers.openai.com/codex/app-server/) reports your plan type and usage limits but does not provide your next charge date. Check where you bought the subscription. If it renews on March 18, choose **Day 18**. Cost Lens advances the billing cycle each month. If your subscription changes, update it in **Edit plan**.

| Purchased through | Where to look |
| --- | --- |
| ChatGPT on the web | [Settings → Billing](https://chatgpt.com/#settings/Billing). Find the renewal date or [download your current invoice](https://help.openai.com/en/articles/12356340-finding-past-chatgpt-invoices). |
| Apple App Store | iPhone Settings → your name → Subscriptions → ChatGPT |
| Google Play | Play Store → profile → Payments & subscriptions → Subscriptions → ChatGPT |

**Read invoice PDF…** looks for one current monthly ChatGPT service period in a text PDF with English dates or YYYY-MM-DD dates. It ignores payment and issue dates. For old, scanned, ambiguous or unsupported invoices, choose the day manually. It never saves a change until you select **Save plan**.

## What the numbers mean

| Display | Source and limits |
| --- | --- |
| API estimate | Local token records priced at [OpenAI Standard rates](https://developers.openai.com/api/docs/pricing). A different client may send different context or reuse fewer cached tokens. |
| Billing cycle | From the selected renewal day up to the next renewal, using local calendar days. A missing day falls on the final day of a short month. |
| Last 30 days | Today and the preceding 29 days. This window moves every day. Only billing cycles show a fee comparison. |
| Weekly allowance | The signed-in account's weekly percentage, read through the [Codex app server](https://developers.openai.com/codex/app-server/). Older local readings are labeled separately. |
| Available resets | The account's reported balance, with an expiry when available. Missing data is shown as a dash. The app cannot spend or buy a reset. |
| Used resets | A manual log of the past 30 days. Add entries from **ChatGPT Desktop → Settings → Usage & billing → Usage limit resets → History**. Expiration and scheduled refreshes do not count as uses. See [OpenAI's reset guide](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex). |

The [monthly billing date](https://help.openai.com/en/articles/8156167-invoice-dates-for-chatgpt-and-api-billing) and the weekly refresh are independent. The weekly percentage is never converted to dollars.

### Coverage

- The app scans recent `rollout-*.jsonl` and `.jsonl.zst` files in `~/.codex/sessions` and `~/.codex/archived_sessions`. It skips repeated counters and duplicate records. Standalone estimates can combine accounts and billing methods sharing these folders. A linked estimate includes only supported OpenAI sessions whose recorded creator and workspace match the active account, and any explicitly enabled Hermes source. This checks session ownership and cannot verify the billing method of every request. Missing or unsupported session metadata can reduce the linked estimate.
- Regular ChatGPT conversations, unlinked Macs and cloud-only activity lack supported records for the dollar estimate. Hermes coverage starts when its optional plug-in begins recording supported requests. [Connected apps](https://learn.chatgpt.com/docs/sign-in-with-chatgpt) can affect the allowance independently.
- Pricing is a fixed December 2026 snapshot in `Meter.swift`. The same rates apply to earlier activity. Unsupported or unreadable records may leave gaps. Separate tools, speed premiums, built-in auto-review and taxes are excluded.
- Input, cache reads and output are priced separately. Reported cache writes use the 30-minute premium. Reasoning is included in output. For supported requests over 272,000 input tokens the estimate doubles input and cache rates and multiplies output rates by 1.5.
- See [ChatGPT usage](https://chatgpt.com/settings/usage) for the account view. Your invoice determines the actual charge.

### Privacy

Cost Lens reads only the invoice you select, on your Mac. It never uploads or keeps a copy of the PDF or its text. It does not search your inbox, downloads or browser for billing details.

Without pairing, Cost Lens reads local usage in memory. It keeps preferences and manual reset dates locally. Online checks use the signed-in CLI to read OpenAI limits and match the account. The CLI handles authentication. Cost Lens never reads API keys or redeems a reset.

Sync starts only when you pair Macs. It uses Bonjour and local TCP connections. A short-lived code establishes a per-device secret via [SPAKE2](https://www.rfc-editor.org/rfc/rfc9382.html). Reconnects use fresh challenges and AES-GCM. Discovery exposes a random device identifier on the network. Paired Macs share a billing plan, time zone and compact records containing a hashed request identifier, timestamp, model number, source flag and token counts. They do not exchange original logs, prompts, responses, paths, email addresses, invoices or authentication credentials.

The local pairing secrets and cached snapshots are in the user-only `~/Library/Application Support/Cost Lens/Local Sync` folder. They are accessible to processes running as that macOS user. Disconnecting stops future transfers. Other devices may retain earlier copies. The optional Hermes plug-in writes its own local usage records. See [removal instructions](hermes/README.md#privacy-and-removal).

## Build from source

Build on an Apple silicon Mac with macOS 26, Xcode Command Line Tools and Homebrew.

```sh
brew install zstd openssl@3
git clone https://github.com/shimoverse/codex-cost-lens.git
cd codex-cost-lens
bash build.sh
open ".build/Cost Lens.app"
```

The build is signed locally. To keep the app, copy it from the hidden `.build` folder to Applications. It does not register a login item. For custom Homebrew locations, set `ZSTD_ROOT` and `OPENSSL_ROOT` to the installed prefixes.

### Development

[Build the Mac installer or publish a signed release](packaging/README.md).

`bash test.sh` uses generated data for pricing, account isolation, quota display, invoices, Hermes, pairing and three simulated Macs on loopback. Python 3 is required. `bash preview.sh` renders the panel in `.build/panel.png` and the light and dark menu bar in `.build/menu-bar.png` using synthetic data. Do not attach personal session files, authentication data or unredacted screenshots to bug reports.

[MIT license](LICENSE). Builds include Zstandard and OpenSSL license texts under Contents/Resources.
