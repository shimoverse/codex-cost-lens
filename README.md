# Codex Cost Lens

A native macOS menu bar app that compares your ChatGPT subscription fee with the estimated API cost of **Codex and ChatGPT Work requests recorded on this Mac**.

<p align="center"><img src="docs/menu.png" alt="Cost Lens showing a billing cycle separate from the last 30 days and the weekly Codex allowance" width="368"></p>

The example uses synthetic data. Cost Lens is an independent project and is unaffiliated with OpenAI.

## Get started

Build on an Apple silicon Mac with macOS 26, Xcode Command Line Tools and [Homebrew Zstandard](https://formulae.brew.sh/formula/zstd).

```sh
brew install zstd
git clone https://github.com/shimoverse/codex-cost-lens.git
cd codex-cost-lens
bash build.sh
open ".build/Cost Lens.app"
```

The build is signed locally. To keep the app, copy it from the hidden `.build` folder to Applications. It does not register a login item. If your Zstandard installation is elsewhere, set `ZSTD_ROOT` to its prefix.

1. **Set your monthly renewal day and fee in USD.** Choose **Read invoice PDF…** to fill in the day from your current ChatGPT invoice, or select it yourself. Check the dates before you save. **Use last 30 days** works without a date or fee.
2. **Choose whether to check account limits.** This uses the locally installed Codex CLI and its existing sign-in. You can turn off online checks. No API key is required.
3. **Click the amount in the menu bar.** Compare the current cycle, three previous cycles, today and the last 30 days. Select **Edit plan** to change your settings.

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

- The app scans recent `rollout-*.jsonl` and `.jsonl.zst` files in `~/.codex/sessions` and `~/.codex/archived_sessions`. It skips repeated counters and duplicate records. The estimate combines accounts and billing methods sharing these folders.
- Regular ChatGPT chats, Hermes, cloud work and other devices contribute to the dollar estimate only if supported records are present on this Mac. There is no device sync. [Connected apps](https://learn.chatgpt.com/docs/sign-in-with-chatgpt) can affect the allowance independently.
- Pricing is a fixed December 2026 snapshot in `Meter.swift`. The same rates apply to earlier activity. Unsupported or unreadable records may leave gaps. Separate tools, speed premiums, built-in auto-review and taxes are excluded.
- Input, cache reads and output are priced separately. Reported cache writes use the 30-minute premium. Reasoning is included in output. For supported requests over 272,000 input tokens the estimate doubles input and cache rates and multiplies output rates by 1.5.
- See [ChatGPT usage](https://chatgpt.com/settings/usage) for the account view. Your invoice determines the actual charge.

### Privacy

Cost Lens reads only the invoice you select, on your Mac. It never uploads or keeps a copy of the PDF or its text. It does not search your inbox, downloads or browser for billing details.

Local usage is processed in memory. Cost Lens saves plan preferences and manual reset dates on the Mac. Manual logs are separated using a local hash of the account identifier when available. Cost Lens does not upload chats, logs or settings or read your API keys. Optional online checks ask the signed-in Codex CLI to read account limits at launch, periodically, and when the menu opens or you refresh. The CLI communicates with OpenAI using its existing authentication.

### Development

`bash test.sh` runs the parser, billing, allowance and reset tests using generated data. Python 3 is required. `bash preview.sh` produces a demonstration image in `.build/panel.png` with synthetic data. Do not attach personal session files, authentication data or unredacted screenshots to bug reports.

[MIT license](LICENSE). Builds include Zstandard's BSD license under Contents/Resources.
