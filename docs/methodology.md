# How ChatGPT Cost Lens estimates API cost

**ChatGPT Cost Lens provides best-effort estimates for informational purposes only.** It uses the available usage records and published rates to estimate what the same work might cost through the API. For actual charges, check your provider’s billing statement.

ChatGPT Cost Lens prices recorded requests at Fast when confirmed and Standard otherwise. **≈** marks a total that also includes estimated account history.

[OpenAI rates](https://developers.openai.com/api/docs/pricing) · [Latest rate checks](https://github.com/shimoverse/codex-cost-lens/actions/workflows/prices.yml) · [Recorded pricing](../Meter.swift) · [History calculation](../HistoryEstimate.swift)

## Check your own estimate

Choose a period and choose **Open dashboard → Models and pricing** for the split between recorded requests and any estimate from account history. **By model** groups recorded requests by model and context tier. Each card shows token counts, rates per million tokens and costs. **Active days** counts dates with at least one priced request. Hover over a value for more precision. Screenshots use sample data.

<p align="center"><img src="pricing.png" width="760" alt="Sample receipt showing active days, request count and prices for regular input, cache reads and output"></p>

## Account history

With weekly checks on, ChatGPT Cost Lens compares OpenAI’s daily token totals with the requests on your Macs. For completed days, it can estimate the cost of additional tokens. **Today** uses recorded requests only.

1. **Find your recent rate.** ChatGPT Cost Lens looks at the last 30 completed days in your billing time zone. It uses supported requests for the same ChatGPT account and workspace on dates with a positive account token total. It needs at least 100 requests and 1M tokens across at least three such dates. Hermes requests are excluded from this rate. If the sample is too small, only recorded costs appear.
2. **Calculate cost per million tokens.** Divide the total cost of those requests by their total input plus output tokens, then multiply by 1M. Input already includes cached tokens. Output already includes reasoning.
3. **Find additional tokens.** Match the daily report against recorded input and output tokens, including Hermes, on the same date first. To allow for different midnight boundaries, ChatGPT Cost Lens can adjust matches across neighboring dates. Each recorded token counts once.
4. **Estimate the remaining cost.** Multiply the remaining positive token count in the selected period by your rate per million and divide by 1M. Add this amount to the recorded cost. Request counts, model and effort breakdowns, and **Compare API costs → Recorded work** still use recorded requests only.

For example, if 200 supported requests over five qualifying days cost $12 for 4M tokens, your rate is $3 per million. If an earlier day has 2M reported tokens and 500K are already accounted for, the remaining 1.5M add about **$4.50**. If another Mac contributes more records, ChatGPT Cost Lens recalculates the remaining portion.

The daily report doesn’t say which models ran or how much input was cached. If your earlier work differed from your recent work, the estimate can be high or low. A new report, corrected counts or a change in your recent rate can change earlier estimates. Each Mac calculates this locally. Daily account totals and history estimates stay on that Mac.

## OpenClaw on Telegram

The [optional OpenClaw estimate](openclaw.md) appears in **Hermes & OpenClaw**. OpenClaw’s summaries can overlap recorded Codex work or account history. The app keeps them out of the main estimate and the recent rate used for account history.

1. Request one day in the billing time zone. For sessions marked Telegram across the local gateway’s agents, use the reported provider and model for each group of calls. Include supported `openai` and `openai-codex` groups. Skip other providers, including OpenRouter, even when the session’s default model is from OpenAI.
2. Add uncached input, cache reads, cache writes and output. In this report, input already excludes both cache categories. Check that the four counts add up to the reported token total.
3. Multiply each count by its [Standard rate](../Meter.swift) per million tokens and divide by 1,000,000. Cache writes use 1.25 times the input rate. The summary can combine many requests, so ChatGPT Cost Lens makes no Fast or long-context adjustment. For example, 300,000 input tokens spread across several calls do not establish that any individual call exceeded 272,000.
4. Sum the unrounded costs for the day. A successful recheck replaces that day’s estimate. If the report is incomplete, ChatGPT Cost Lens keeps the last successful reading and retries. [How the report loads](openclaw.md#on-the-mac-running-openclaw)

## What does higher effort cost?

Choose **By effort** to see how recorded costs break down. For each level, ChatGPT Cost Lens adds up the full prices of its requests and divides by the request count to show an average. Both views use the same recorded requests.

<p align="center"><img src="effort.png" width="368" alt="Sample effort groups with full cost, request count, average and included reasoning cost"></p>

[OpenAI bills reasoning tokens at the output rate](https://developers.openai.com/api/docs/guides/reasoning). The [GPT-6.3 Astra model page](https://developers.openai.com/api/docs/models/gpt-6.3-astra) lists effort settings and token rates. Higher effort can change the number of tokens or requests used. ChatGPT Cost Lens prices those changes directly. It never adds a second fee for the effort label.

**Why a fixed multiplier would mislead.** In a [community comparison of 26 GPT-5.5 coding tasks](https://www.reddit.com/r/codex/comments/1t7dqnc/gpt55_low_vs_medium_vs_high_vs_xhigh_the/), average cost per task rose from $4.49 on High to $9.77 on Extra High. The median went from $3.99 to $6.39. Even within that test, the ratio depends on which statistic you use. Those results reflect a particular model and workload. Your requests can differ in model, task, context and cache use. An average per request cannot predict the savings from switching a task to Low.

**What gets counted.** An explicit request setting takes precedence over its turn’s effort. The app groups missing or unknown settings under **Other**. A reported setting of **None** stays separate. The reasoning line uses only valid `reasoning_output_tokens` within the recorded output, at the request’s own output rate. The app shows the reasoning line when every request in the group supplies a valid count. The full output cost always stays in the total.

## What happens after one prompt?

A single prompt may lead to several model requests. Each request can include earlier messages, file contents or tool results. Counting the words you typed would miss that context.

1. For supported local Codex and Work sessions, the [reader](../Read.c) looks for session metadata, turn context and token-count events. It does not estimate tokens from conversation text. The [optional Hermes plug-in](../hermes/README.md) supplies normalized counts for supported direct requests.
2. The app reads the model from the event or its turn context. It prices the latest request counts (`last_token_usage`). The cumulative counter (`total_token_usage`) helps detect repeats and gaps. Adding cumulative totals would count earlier work again.
3. It separates regular input, cached reads, reported cache writes and output. [Reasoning tokens are included in output](https://developers.openai.com/api/docs/guides/reasoning). Higher effort may increase tokens or calls. There is no independent effort surcharge in this Standard-rate calculation.
4. It applies the rates **to each request** before grouping by model or effort. It sums unrounded costs for the selected dates and rounds the displayed total. With [code pairing or Google sync](sync.md), each Mac contributes its own eligible records. Matching request identifiers count once. The shared plan and time zone set the billing period.

## A worked example

Consider one [GPT-6.3 Astra](https://developers.openai.com/api/docs/models/gpt-6.3-astra) request with 10,000 input tokens. Of those, 6,000 were cache reads and 1,000 were cache writes. The 750 output tokens already include 550 reasoning tokens.

| Category | Tokens | Standard USD per million | Cost |
| --- | ---: | ---: | ---: |
| Regular input | 3,000 | $8.00 | $0.0240 |
| Cache reads | 6,000 | $0.40 | $0.0024 |
| 30-minute cache writes | 1,000 | $10.00 | $0.0100 |
| Output including reasoning | 750 | $40.00 | $0.0300 |
| **Request total** | **10,750** | | **$0.0664** |

Each line costs `tokens × rate ÷ 1,000,000`. Regular input is `10,000 − 6,000 − 1,000 = 3,000`. A cache write replaces the regular charge on that token. [OpenAI explains cache pricing](https://developers.openai.com/api/docs/guides/prompt-caching).

If the request ran on High, **High** receives $0.0664. Of that amount, `550 × $40 ÷ 1,000,000 = $0.022` went to reasoning. The other 200 output tokens cost $0.008. Together they account for the $0.030 output line. See the [OpenAI Developer Community billing discussion](https://community.openai.com/t/how-are-reasoning-tokens-cached-tokens-input-tokens-and-output-tokens-counted-for-billing/1386849) for another example.

At [GPT-6.2 Sol rates](https://developers.openai.com/api/docs/models/gpt-6.2-sol), the same counts cost **$0.0166**. Both examples are tested with hand-calculated expected values.

For the supported models, **more than 272,000 input tokens in one request** doubles the input and cache rates and multiplies output rates by 1.5 for the entire request. The limit is tested at both 272,000 and 272,001 tokens. A session with multiple smaller requests can exceed 272,000 total tokens without triggering that tier.

## Speed and extras

ChatGPT Cost Lens uses [separate price tables](../Meter.swift) for Standard and Fast. A setting can request Fast and still [receive Standard](https://developers.openai.com/api/docs/guides/fast-mode). For supported records, an explicit served tier or a response with service tier "fast" or "priority" qualifies. A downgrade, missing tier or conflicting delivery record uses Standard. Reasoning effort and a thread’s default speed never trigger a premium.

In the example above, Fast costs $0.1328 instead of $0.0664. Add two comparable hosted web searches and the **Compare API costs** totals are $0.1528 and $0.0864, respectively. The $0.02 search fee stays the same. The comparison never modifies the tracked total.

| Optional comparison | What the calculator includes |
| --- | --- |
| [Web search](https://developers.openai.com/api/docs/guides/tools-web-search) | $0.01 per non-preview hosted search. Assume retrieved content is already in the model inputs. Ignore page opens and in-page finds. |
| [Voice](https://developers.openai.com/api/docs/models/gpt-live-1.1) | $0.05 per active GPT-Live-1.1 minute. This covers the live connection. Standby, dictation, other audio models and tasks have different charges. |
| [Image generation](https://developers.openai.com/api/docs/guides/image-generation) | $0.03 per 1,000 billable GPT-Image-2.6 output tokens. Input charges are separate. There is no fixed per-image assumption. |
| [Chat text](coverage.md#estimate-chats-from-your-phone-or-browser) | A user-selected model applied to visible input and reply tokens. The calculator assumes fresh input and short requests. Combining many messages in a single file never triggers the long-context premium. |

## How reliable is the number?

| Check | What it establishes | What remains uncertain |
| --- | --- | --- |
| Published rates | The weekly check compares 8 rates per model for each speed against [OpenAI’s tables](https://developers.openai.com/api/docs/pricing.md), plus search, live voice and image output. | A release keeps its bundled prices until updated. Historical periods use the same table. |
| Calculation | Tests cover independent examples, all supported effort settings, missing details, repeat counters, cache arithmetic, long requests and rounding. | An API client might send different context, get different cache hits or make more calls. |
| Coverage | **Account activity** shows the reported daily totals. **Models and pricing** identifies the amount estimated from that history. | OpenAI can omit days, use different day boundaries or count different products. |

**Assumptions.** The calculation assumes 30-minute retention for reported cache writes. Missing write counts are treated as zero. Different retention, unreported speeds, other service tiers, tools, media charges, automatic reviews and taxes can change actual costs.

**Missing records.** A jump in a cumulative counter never creates a request. Unsupported models, invalid counts or incomplete sessions can affect the result. Turning off checks removes account history and can include multiple accounts sharing the same local session folders. Online and synced estimates require matching identities for Codex sessions.

## Verify it independently

Run the first command with Python 3 and curl to check the rates. The second uses the [Mac build prerequisites](../README.md#build-from-source) and synthetic records to test [request pricing](../PricingTests.swift), [OpenClaw estimates](../OpenClawTests.swift) and [account history](../HistoryEstimateTests.swift). Neither command needs a ChatGPT login or a paid API request.

```sh
python3 tests/check_prices.py
bash test.sh
```

The [weekly GitHub check](../.github/workflows/prices.yml) runs on Mondays and when the pricing code changes. It checks input, cached input, 30-minute writes and output at both context lengths. Changed prices, missing rows and unreadable tables fail the check. The checker sends no user activity. Maintainers review any discrepancy, update the table and examples, rerun the checks and publish a signed release. A weekly check doesn’t overwrite prices on your Mac.

[Back to ChatGPT Cost Lens](../README.md) · [Coverage and privacy](coverage.md)
