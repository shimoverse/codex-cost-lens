# What Cost Lens counts

**Weekly allowance** tells you how much of a limit your account has left. **API estimate** prices detailed records using published token rates. **Account activity** compares separate daily totals with those records. There’s no fixed conversion from the weekly percentage to dollars.

## Phone and browser

You need [Cost Lens on a Mac](setup.md) to use the menu bar. You can check your balance without installing anything in [ChatGPT → Settings → Usage](https://chatgpt.com/settings/usage).

| Where you work | Can the weekly percentage change? | Is it included in the estimate? |
| --- | --- | --- |
| ChatGPT on iPhone, Android, web or desktop | Yes, when the activity draws on the same shared allowance. | Only steps with supported local records, such as a handoff to Codex. Ordinary chats generally lack the details needed for pricing. |
| Codex or ChatGPT Work on this Mac | Yes, for work billed to that allowance. | Yes, for supported local records. |
| Another Mac using the same account | Yes, even without pairing. | [Pair the Macs](sync.md) to include matching local records. |
| A task that runs entirely in the cloud | Yes, if it uses the allowance. | No, unless a supported local record becomes available. |
| Direct Hermes requests | Yes, if routed through the same subscription. | New supported requests with the [optional plug-in](../hermes/README.md). |

[OpenAI’s shared usage guide](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits) explains which activities count on eligible plans. For example, advanced reasoning, Voice or image generation can draw down a shared allowance. Instant text chats are excluded. Your plan and workspace determine which limits apply.

**When does it catch up?** With checks enabled and the Mac awake, Cost Lens asks the signed-in [Codex client](https://developers.openai.com/codex/app-server/) for an updated balance about every two minutes. Opening the panel requests a fresh check. If the Mac was asleep or the app was closed, the next successful check can reflect intervening usage. Opening a browser tab doesn’t start this process. The balance doesn’t identify the device, request or cost.

The app displays the weekly Codex window only. A five-hour or feature-specific limit can apply separately. Look for **Codex at** and the next reset time. A reading expires after five minutes or at its reset, whichever comes first. **Last local record** is an older observation from a session file. It won’t replace a missing live percentage in the menu bar.

## Account activity

With online checks enabled, select a period in the panel, then click **Account activity → Compare tokens**. Start with **Last 30 days** because the daily report often arrives after the weekly balance changes.

<p align="center"><img src="activity.png" width="368" alt="Sample account report covering 19 days with a separate rough estimate for the difference between account and recorded tokens"></p>

- **Account tokens** come from the [Codex account activity report](https://learn.chatgpt.com/docs/app-server). Cost Lens checks about every 15 minutes while running and on manual refresh. Some plans or clients may omit the report. A missing day stays unknown.
- **Matched tokens** are input plus output from priced records on those same dates. On a standalone Mac the comparison requires the matching user and workspace. A paired setup uses its combined, deduplicated records, including Hermes if you enabled sharing.
- **Difference** compares the totals across the reported dates. OpenAI doesn’t identify individual chats or devices in this report. It may cover different activity or use different day boundaries. Delays, offline Macs, missing files or unsupported models can all affect the difference.
- **Matched share** divides matched tokens by account tokens when the two totals are comparable. A high ratio alone cannot prove that the same requests were counted.
- **Rough estimate** asks what a positive difference would cost at the average API price per token of your matched records. For example, if a million matched tokens cost $5, another 200,000 at that mix would cost about $1. The app skips this calculation when the scan is flagged as partial, matching data is incomplete or less than half the tokens match. The amount stays out of the main estimate, subscription comparison and sync records.

## API estimates

Cost Lens scans supported session files about once a minute while running. It can include existing local history. Select **Models and pricing** to see which models contributed to a period.

- **This cycle** starts on your saved [renewal day](setup.md#find-your-renewal-day). It compares usage so far against the full monthly fee. You can also review the previous three cycles.
- **Last 30 days** means today plus the previous 29 calendar days. It moves daily even if the subscription renews mid-month. **Today** starts at midnight. Paired Macs use the primary’s billing time zone.
- **No priced records** means the app found nothing it could price in that period. An asterisk or **Partial estimate** warns of missing or unreadable data. Even an estimate without a warning can exclude unrecorded activity.

### Which records qualify?

Cost Lens reads recent `rollout-*.jsonl` and `rollout-*.jsonl.zst` files in `~/.codex/sessions` and `~/.codex/archived_sessions`. It looks back up to 135 days, skipping duplicate records and repeated counters.

**On one Mac**, the estimate can mix accounts and billing methods if they share these folders. Switching the Codex sign-in changes the live balance without separating old local activity.

**When paired**, supported OpenAI sessions must match the active user and workspace. Older sessions that predate the account-scoping flag can qualify if both identifiers match. An explicit false value, invalid flag or missing identity excludes the record. Matching ownership cannot prove the payment method of every request. Hermes sharing is a separate opt-in because its plug-in can’t verify which ChatGPT account was used.

### How pricing works

The [rate table](../Meter.swift) uses a December 14, 2026 snapshot of [OpenAI Standard pricing](https://developers.openai.com/api/docs/pricing). The same rates apply to earlier records. A different API client might send more context or reuse fewer cached tokens. [See the calculation, a worked example and the weekly rate check](methodology.md).

The estimate prices uncached input, cached input and output separately. Reported cache writes carry a 25% input premium. Output includes reasoning. For requests over 272,000 input tokens the calculation doubles input and cache rates and multiplies output rates by 1.5. It excludes unsupported models, built-in auto-review, extra tools, speed premiums and taxes.

## Resets

- **Weekly reset** is the account’s next scheduled refresh. Your monthly renewal date is separate.
- **Saved resets** shows the available balance and earliest expiry when Codex reports them. A dash means the balance is unknown. Cost Lens cannot buy or spend resets.
- **Used · last 30 days** is a manual, per-account log on this Mac. Adding entries requires online checks and a signed-in account. Open **ChatGPT Desktop → Settings → Usage & billing → Usage limit resets → History**. For each actual use, click **Used · last 30 days** in Cost Lens, choose the date and click **Add entry**. Skip expirations and scheduled refreshes. [OpenAI’s reset guide](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex).

## Privacy

- **Local use** — The session index lives in memory. Plan settings and manual reset dates stay in local preferences. Selecting an invoice reads that PDF locally without keeping a copy of the file or text. Cost Lens doesn’t search your email, browser or downloads.
- **Online checks** — The installed Codex client handles authentication and requests limits, identity and daily token totals from OpenAI. Daily totals stay in memory on that Mac. Cost Lens needs no API key. Turning off checks clears the in-memory report and pauses Mac sync.
- **Mac sync** — Pair only devices you trust. Macs exchange the plan, time zone, device identifiers and usage records containing a hashed request identifier, time, model number, source flag, token counts and, when available, a numeric effort level and reasoning token count. Original logs, prompts, replies, paths, email addresses, invoices and authentication credentials stay off that connection.
- **Local storage** — Pairing secrets and cached contributions live under `~/Library/Application Support/Cost Lens/Local Sync`. Other processes running as the same macOS user can access them. Disconnecting stops future exchanges. Other Macs may retain earlier copies. The optional [Hermes plug-in stores its own records](../hermes/README.md#privacy-and-removal).

Pairing uses Bonjour discovery and local TCP. Discovery advertises a random device identifier. A short-lived code establishes a per-device secret with [SPAKE2](https://www.rfc-editor.org/rfc/rfc9382.html). Reconnects use fresh challenges and AES-GCM.

[Back to Cost Lens](../README.md) · [Troubleshooting](setup.md#troubleshooting)
