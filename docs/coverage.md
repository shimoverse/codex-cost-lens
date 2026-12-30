# What ChatGPT Cost Lens counts

**Weekly Codex allowance** tells you how much of a limit your account has left. **API estimate** prices detailed records and can estimate additional tokens from **Account activity** for past days. There’s no fixed conversion from the weekly percentage to dollars.

## Phone and browser

You need [ChatGPT Cost Lens on a Mac](setup.md) to use the menu bar. You can check your balance without installing anything in [ChatGPT → Settings → Usage](https://chatgpt.com/settings/usage).

| Where you work | Can the weekly percentage change? | Is it included in the estimate? |
| --- | --- | --- |
| ChatGPT on iPhone, Android, web or desktop | Yes, when the activity draws on the same shared allowance. | A handoff to Codex can produce a priced record. Account history can include reported tokens but can’t identify a particular chat or device. |
| Codex or ChatGPT Work on this Mac | Yes, for work billed to that allowance. | Yes, for supported local records. |
| Another Mac using the same account | Yes, even without sync. | [Connect the Macs](sync.md) to include matching local records. |
| A task that runs entirely in the cloud | Yes, if it uses the allowance. | Only if a supported record arrives or its tokens appear in eligible account history. |
| Direct Hermes requests | Yes, if routed through the same subscription. | The [optional plug-in](../hermes/README.md) adds new supported requests to the main estimate. |
| OpenClaw on Telegram | Only if the activity uses that allowance. | [OpenClaw tracking](openclaw.md) shows a separate estimate for supported OpenAI usage. Some of that work may already appear in Codex. |

[OpenAI’s shared usage guide](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits) explains which activities count on eligible plans. For example, advanced reasoning, Voice or image generation can draw down a shared allowance. Instant text chats are excluded. Your plan and workspace determine which limits apply.

**When does it catch up?** With checks enabled and the Mac awake, ChatGPT Cost Lens asks the signed-in [Codex client](https://developers.openai.com/codex/app-server/) for an updated balance about every two minutes. Opening the panel requests a fresh check. If the Mac was asleep or the app was closed, the next successful check can reflect intervening usage. Opening a browser tab doesn’t start this process. The balance doesn’t identify the device, request or cost.

The app displays the weekly Codex window only. A five-hour or feature-specific limit can apply separately. The panel shows the next reset time. Hover over the weekly percentage to see when Codex checked it. A reading expires after five minutes or at its reset, whichever comes first. **Last local record** is an older observation from a session file. It won’t replace a missing live percentage in the menu bar.

## Daily costs

**Open dashboard** shows the estimate for the dates selected in the menu. Change dates in the dashboard to review another period. For a single day, choose **Show last 30 days** to see the trend.

- **Cost** shows one estimate per calendar day in your billing time zone. It includes priced requests from this Mac, eligible synced records, Hermes and any eligible [account history](methodology.md#account-history).
- **By model** splits the same bars by cost. Colors follow the highest-cost models for the selected period. **Other** groups any remaining models and costs without a model name. Click a day, then the model name below the chart to see every model and its share.
- **Messages** counts prompts and final replies in local Codex sessions. Each is counted on the day it occurred. A prompt can trigger many requests. Progress updates and subagent messages are excluded. Older replies without a final-answer marker and messages with large attachments can be missing. Synced costs and daily account totals don’t supply message counts. This view appears when local message records are available.
- Hover over a day to inspect it. Click to keep it selected when you move away. Use the arrows below the chart to move one day at a time. A blank bar means there is no data for that day in the selected view.
- **Tokens** counts input and output for priced requests, plus tokens in the history estimate. Cache reads and reasoning are already included. **Daily average** divides the full estimate by the number of calendar dates in the period, including days without a recorded cost.
- The dollar values estimate what the work would cost at API rates. Your subscription fee and actual charges are separate. The chart and menu use the same total before rounding.

## OpenClaw on Telegram

**Open dashboard → Hermes & OpenClaw** shows daily tokens and [estimated cost](methodology.md#openclaw-on-telegram) for up to the last 30 days. [Set this up on the gateway Mac](openclaw.md), even if you use Telegram on a phone. The app checks today about every five minutes while awake and fills in past days gradually.

ChatGPT Cost Lens counts sessions marked Telegram across all agents on that gateway. A session can mix channels. Only supported models reported under `openai` or `openai-codex` qualify. Other providers, including OpenRouter, are excluded. The report can’t identify which account or payment method was used.

These daily summaries can overlap Codex records or account history. The app keeps them out of **Daily costs**, project and chat lists, and the menu estimate. They don’t provide conversation links.

## Account activity

With online checks enabled, select a period and choose **Open dashboard → Account activity**. **Through** shows the latest day with reported usage. **Account checked** shows when ChatGPT Cost Lens last received the report. A longer bar means more tokens that day.

<p align="center"><img src="activity.png" width="760" alt="Example OpenAI account token total and daily token counts, with a bar for each reported day"></p>

- **Daily tokens** come from the [Codex account activity report](https://learn.chatgpt.com/docs/app-server). The app checks about every 15 minutes when running and awake, and on manual refresh. It catches up at the next successful check without needing another device nearby. The app keeps up to 135 days of reported totals on this Mac. Corrections replace the previous value for that date, even when it changes to zero. The report can lag and some accounts omit dates. The account check time and the latest reported day can differ.
- **Counts** use K for thousands, M for millions and B for billions. Hover over a count to see its full value. Dollar totals show the full amount, such as $1,234.56.
- **Account history** can contribute to the API estimate automatically. On completed days, ChatGPT Cost Lens checks for tokens beyond your recorded requests and estimates their cost using your recent average. This requires [enough matching records](methodology.md#account-history). The daily report can’t identify individual conversations or their prices.

## Projects and chats

Choose **Open dashboard**, then **All chats** or a project in the sidebar. Use the date picker or **Show all available** to browse up to 135 days. Closing the dashboard leaves ChatGPT Cost Lens in the menu bar.

- Select a project to see its chats. The app groups chats by their starting folder. Different paths with the same folder name get short suffixes. **No project** collects chats without a usable folder. **Open folder** appears when the selected project has a verified local folder.
- Search **All chats** by title, project or displayed date. The results have their own subtotal. Sort by **Highest cost** or **Most recent**. If a title is missing, the last activity date helps identify the chat.
- Click a linked row to open the conversation in the signed ChatGPT or Codex Mac app. The app sends the [local thread link](https://learn.chatgpt.com/docs/reference/commands#deep-links) to that app. Rows without a verified destination have no arrow. Daily web activity does not provide conversation links.

<p align="center"><img src="chat-search.png" width="820" alt="Searching All chats for store finds two Storefront conversations and shows a subtotal of $4.47."></p>

**Why only one chat?** Each chat needs a priced request in the selected dates. A single conversation can include many agent runs. The agent count shows distinct agents with recorded work in that period, included in the parent cost. A fork gets its own new work. Shared requests count once. ChatGPT Cost Lens adds [unrounded request costs](methodology.md) and rounds each displayed amount separately.

**Including other activity** explains the difference between local chat costs and the main estimate. Hermes sends request totals. Synced requests without a local match and account history estimated from daily totals have no reliable chat details. These amounts stay separate from projects. Each Mac can show different project lists for the same combined estimate. When account checks are enabled, only local chats tied to the verified workspace appear.

## Compare API costs

Choose **Open dashboard → Compare API costs** to try different quantities. Your changes stay out of the tracked estimate. **Reset** restores the selected tab. You can switch sidebar sections and keep your inputs. Closing the dashboard or changing the date range or account clears them.

- **Model requests** compares the same token counts at Standard and Fast. It excludes the estimated account history portion, so the comparison can be lower than the main estimate. The search field starts with unique completed hosted searches in supported records. Page opens, in-page finds and links are excluded. Edit the count to model a different number of calls.
- Expand **Extras** to add the same optional fees to either speed. Enter active GPT-Live-1.1 minutes for the connection cost. A task launched by voice can use additional tokens. Image output uses billable GPT-Image-2.6 tokens. The app can show completed generation counts but a count alone cannot establish output tokens. Photo uploads and images found on the web are different. See [rates and assumptions](methodology.md#speed-and-extras).
- **Chat text** estimates only the visible prompts and replies at the selected model’s short-context prices. Pick **Price as** and enter token counts or open an export. Text estimates and recorded work can overlap, so keep the two separate.

### Estimate chats from your phone or browser

1. On your Mac, follow [OpenAI’s export instructions](https://help.openai.com/en/articles/7260999-exporting-your-chatgpt-history-and-data) for the account you want to estimate. Export availability varies by plan. You can use ChatGPT on the web. There is no phone setup.
2. In ChatGPT Cost Lens choose the dates, then **Open dashboard → Compare API costs → Chat text → Open ChatGPT export**. Select the downloaded ZIP or a conversations JSON file. The comparison uses the file you choose regardless of the Mac’s current sign-in.
3. Review the prompt and reply counts and choose a model for the comparison. The app estimates one token per four visible characters, rounded up per message. [This is an English approximation](https://help.openai.com/en/articles/4936856-understanding-and-counting). Other languages and code can differ substantially.

ChatGPT Cost Lens follows the selected conversation branch and counts dated user and assistant text once per message ID. It skips hidden messages, tools and other branches. It cannot reconstruct cache use, repeated context, hidden reasoning or the model that served every request. Each import replaces the two token fields. Choose a new export to include later chats. Supported ZIPs contain conversations.json or numbered conversation JSON files, up to 64 MiB each and 256 MiB in total. Selecting an individual part estimates only that part.

## API estimates

ChatGPT Cost Lens scans supported session files about once a minute while the app is running and the Mac is awake. It calculates costs locally. With online checks enabled, it reads [existing Codex account data](https://learn.chatgpt.com/docs/app-server) for the weekly balance about every two minutes and daily activity about every 15 minutes. Opening the menu also checks the balance. The refresh arrow requests all three updates. Neither automatic nor manual checks send prompts or generate model tokens.

**≈** means the total includes an estimate from account history. Choose **Open dashboard → Models and pricing** and expand **Other usage** for details. New records or corrections can raise or lower the estimate for a past period.

- **This cycle** starts on your saved [renewal day](setup.md#find-your-renewal-day) and shows usage through the latest scan. **Edit plan** shows the full cycle and next renewal. **Past cycles** lists the previous three cycles. For any cycle with an estimate, **Models and pricing** shows your currently saved monthly fee.
- **Last 30 days** includes today and the previous 29 days. With a saved plan, the difference from **This cycle** comes from the dates that only one period includes. On day 31 of a cycle, the first day of that cycle drops out of the rolling window.
- **Today** starts at midnight and uses recorded requests only. Paired Macs use the primary’s billing time zone.
- **No estimate for these dates** or a dash beside a past cycle means there were no priced requests or eligible history estimates for those dates.

<p align="center"><img src="rolling.png" width="368" alt="ChatGPT Cost Lens without a saved plan, showing the weekly balance and the last 30 days of estimated costs"></p>

### Which records qualify?

ChatGPT Cost Lens reads recent `rollout-*.jsonl` and `rollout-*.jsonl.zst` files in `~/.codex/sessions` and `~/.codex/archived_sessions`. It looks back up to 135 days, skipping duplicate records and repeated counters.

**On one Mac**, online checks filter attributed Codex work to the verified user and workspace. If verification fails, those records stay hidden until the next successful check. Local Hermes records have no verified ChatGPT identity. With checks off, the local view can include different accounts and billing methods that use the same Mac folders.

**With either sync method**, supported Codex sessions must match the active user and workspace. Older sessions that predate the account-scoping flag can qualify if both identifiers match. An explicit false value, invalid flag or missing identity excludes the record. Matching ownership cannot prove the payment method of every request. Hermes and OpenClaw can’t verify which ChatGPT account was used. Each requires a separate choice to share usage.

### How pricing works

The [rate table](../Meter.swift) uses a December 14, 2026 snapshot of [OpenAI Standard and Fast pricing](https://developers.openai.com/api/docs/pricing). The same rates apply to earlier records. A different API client might send more context or reuse fewer cached tokens. [See the calculation, a worked example and the weekly rate check](methodology.md).

For recorded requests, ChatGPT Cost Lens prices uncached input, cached input and output separately. Reported cache writes carry a 25% input premium. Output includes reasoning. For requests over 272,000 input tokens the calculation doubles input and cache rates and multiplies output rates by 1.5. It excludes unsupported models, built-in auto-review, extra tools and taxes. Unknown or conflicting speed information uses Standard.

## Resets

The optional [local reset history companion](../reset-history/README.md) compares predicted reset times with observed balance changes and keeps a daily log. It requires a separate local install and stores its own private history outside Mac sync. Choose **Reset history** in the weekly menu or dashboard sidebar to see refills, saved resets and the daily log in the same window. The Desktop shortcut still opens a standalone copy.

- **Weekly reset** is the account’s next scheduled refresh. Your monthly renewal date is separate.
- **Saved resets** shows the available balance and earliest expiry when Codex reports them. A dash means the balance is unknown. ChatGPT Cost Lens cannot buy or spend resets. [How saved resets work](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex).

**OpenRouter** — ChatGPT Cost Lens excludes requests identified as OpenRouter, including OpenAI models served through OpenRouter. Codex logs without a provider identifier cannot establish the route.

## Privacy

**How ChatGPT Cost Lens uses your data.** ChatGPT Cost Lens uses available usage records and published API rates to calculate best-effort estimates for informational purposes only. It calculates these estimates on your Mac. For actual charges, check your provider’s billing statement. [How the estimates work](methodology.md).

**Use this Mac only** keeps usage estimates out of sync. Weekly account checks and automatic software updates have separate switches. For local records only, turn off weekly checks in plan settings and **Automatic updates** under the version number. Turn off **Share app usage** if available and leave optional integrations off. Code pairing uses the local network. Only the Google sync option sends shared usage to the maintainers’ Firebase project.

- **Local use** — The session index lives in memory. The app reads folder and thread metadata and available titles from the local Codex session index. It never uses a prompt or reply as a missing title. With account checks off, the list can include work from multiple accounts on this Mac. Message counts use event metadata. The counter keeps no prompt or reply text. Message counts, project names, paths, chat titles, thread IDs and search text stay out of sync and analytics. Plan settings stay in local preferences. Selecting an invoice reads that PDF locally without keeping a copy of the file or text. The app doesn’t search your email, browser or downloads.
- **Online checks** — The installed Codex client handles authentication and requests limits, identity and daily token totals from OpenAI. Local preferences hold the check time, a hashed account and workspace identifier and daily totals for one identity. Switching to another verified identity replaces that history. Turning off checks clears it and pauses Mac sync. ChatGPT Cost Lens needs no API key.
- **OpenClaw** — If you turn on tracking, ChatGPT Cost Lens runs the installed `openclaw` command to verify local mode and request daily usage. Reports can contain session labels, identifiers and routing details. ChatGPT Cost Lens discards those fields. It saves daily totals, check information and any selected command path in local preferences. It doesn’t request Telegram messages or credentials. [Turn off tracking and clear saved history](openclaw.md#turn-it-off).
- **App updates** — Starting with v0.15.1, the signed app checks GitHub’s public releases and downloads updates without signing in. GitHub receives the usual connection information, including the IP address. The app sends no usage records, project names, chat data or account credentials with these requests. [Turn off automatic updates](setup.md#update-or-uninstall) by clicking the version under **Local scan**.
- **Optional chat comparison** — The app reads only an export you select. It processes conversation text on this Mac, without extracting archive files to disk, saving the chat text or sending it to another device. The original file remains wherever you saved it.

### What sync shares

All sync methods share the plan (renewal day and monthly fee), billing time zone, device identifiers and usage details. Records include hashed request identifiers, times, model, source, token counts and, when available, speed, effort and reasoning tokens. Tool records include a hashed identifier, time and category. OpenAI’s daily account totals and estimates derived from them stay on each Mac. Sync excludes original logs, chats, search terms, images, audio, chat exports, comparison inputs, paths, invoice files and Codex credentials.

Sharing [Hermes records](../hermes/README.md#privacy-and-removal) and [OpenClaw estimates](sync.md#share-openclaw-estimates) starts off. If enabled, OpenClaw adds only the date, token count and estimated USD per day. Use one reporting Mac per gateway to avoid counting the same sessions twice.

- **[iCloud sync](sync.md#icloud-sync)** starts automatically on eligible fresh installations of iCloud-enabled builds. Each Mac stores its own contribution in a private iCloud Drive container under a hash of the Codex user and workspace. The local Apple Account check stays on the Mac. Hermes and OpenClaw records stay out of iCloud sync. Turning off sync or removing the app leaves earlier copies in iCloud.
- **Code pairing** sends records directly between trusted Macs. Pairing uses Bonjour discovery and local TCP. Discovery advertises a random device identifier. A short-lived code establishes a per-device secret with [SPAKE2](https://www.rfc-editor.org/rfc/rfc9382.html). Reconnects use fresh challenges and AES-GCM. Pairing secrets and saved contributions live under `~/Library/Application Support/Cost Lens/Local Sync` in the official app and `~/Library/Application Support/Cost Lens Community/Local Sync` in the default source build. Other processes running as the same macOS user can access them.
- **Google sync** uses Google sign-in and Firebase Authentication, which process your identity and email address. The app stores the session in the Mac’s Keychain. Cloud Firestore stores shared records under the Firebase user ID and a hash of the Codex user and workspace. Each Mac contributes up to 135 days of qualifying local records. The 135-day window limits what the app reads. It doesn’t guarantee when older cloud data is erased. Signing out leaves the cloud copy in place. [Delete synced data](sync.md#disconnect-a-mac) removes the shared plan and usage for that workspace. A marker remains to prevent stale uploads. Local files and other Macs’ earlier copies can remain.

### Optional analytics

In releases with analytics, change **Share app usage** during setup or click the shield below the version in the dashboard sidebar. On a new installation, Cost Lens checks the Mac’s Region setting locally at launch. Sharing starts off for Europe, including the UK, Switzerland and EU regions. It starts on everywhere else, including when the region is unknown. This check uses no location services or network requests. A saved choice overrides the default even if you change regions. Upgrading a previously configured Mac keeps its current setting. All sync options work with sharing off. Builds without the shield omit the Analytics SDK and send no product analytics.

If enabled, Google Analytics receives feature use, sync choices, connection outcomes, broad error categories and activity signals. These help us see how often people connect a second Mac and where setup fails. The SDK also processes device details, approximate region and a random app instance identifier. The app excludes chat content, costs, token counts, email addresses, account identifiers, pairing codes and raw errors from its analytics events.

Turning sharing off stops future collection on this Mac. It doesn’t erase data already received. Deleting synced data affects the shared plan and usage separately. The [default source build](../README.md#build-from-source) omits the Analytics SDK and Google sync configuration.

[Back to ChatGPT Cost Lens](../README.md) · [Troubleshooting](setup.md#troubleshooting)
