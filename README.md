# Codex Cost Lens

**See how much of your weekly allowance is left.** Click the percentage in your Mac’s menu bar to see when it resets and what your recorded Codex and ChatGPT Work activity would cost at API rates.

[![Download Cost Lens for Mac](docs/download.svg)](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg)

**Apple silicon · macOS 26 or newer** · [Setup with screenshots](docs/setup.md) · [Install with an agent](docs/agent-install.md) · [SHA-256](https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg.sha256)

## Will it count my usage?

Cost Lens runs on a Mac. You can keep using ChatGPT on your phone or in a browser. **The percentage and the dollars come from different places.**

| What you see | What counts |
| --- | --- |
| **Weekly % left** | The balance your signed-in Codex account reports. On plans with [shared limits](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits), eligible phone, web and other device activity can lower it. |
| **API estimate in USD** | Supported usage records on this Mac, [paired Macs](docs/sync.md) and optionally [Hermes](hermes/README.md). Chats without detailed usage records are excluded. |
| **[Account activity](docs/coverage.md#account-activity)** | Compare the daily token totals OpenAI reports with matched records for the same dates. A separate rough estimate can illustrate the difference. |

For example, generating an image on your iPhone can lower a shared allowance while the estimate stays the same. Cost Lens checks the balance while it runs. Opening ChatGPT on the web doesn’t import earlier chats or trigger a refresh.

If you only use a browser or phone and want your balance, open [ChatGPT → Settings → Usage](https://chatgpt.com/settings/usage). Cost Lens has no browser or iPhone version.

## Start on one Mac

1. Open **Cost-Lens.dmg**, drag **Cost Lens** into **Applications**, then open it from there.
2. For the percentage, sign in to **Codex with ChatGPT** and leave **Show weekly allowance left in the menu bar** on. The [supported Mac apps or Codex CLI](docs/setup.md#before-you-start) can provide this connection. No API key is needed.
3. Choose **Use last 30 days** to start immediately, **or** enter your renewal day and monthly fee in USD and choose **Save plan** for a monthly comparison.
4. Find the `>_` bubble in the menu bar. Click it to open the panel. The example below shows **65% left** and **$19.17** of recorded work so far against a **$20** monthly fee.

<p align="center"><img src="docs/menu-bar.png" width="150" alt="Cost Lens chat bubble with 65% remaining in light and dark menu bars"></p>
<p align="center"><img src="docs/menu.png" width="368" alt="Example Cost Lens panel with current cycle, daily and 30-day estimates, past cycles, weekly allowance, next reset and saved resets"></p>

*Screenshots use sample data.* A dash means a reading is missing or switched off. A separate five-hour limit can still apply when weekly allowance remains. [Troubleshoot a missing or different balance](docs/setup.md#troubleshooting).

**Wondering about other activity?** Choose **Last 30 days → Account activity**. The daily report can lag. A difference can come from missing records or different day boundaries. It can’t tell you what a particular desktop, phone or browser chat cost.

## Can I check the math?

Choose a period and open **Models and pricing**. **By model** shows the token counts and rates. **By effort** shows the total and average cost per request for each recorded effort level, plus the reasoning cost already included. One prompt can make several requests. [See a worked example and the evidence behind the calculation](docs/methodology.md#what-does-higher-effort-cost).

<p align="center"><img src="docs/effort.png" width="368" alt="Sample costs by reasoning effort, with totals, averages and included reasoning tokens"></p>

[Weekly price checks](https://github.com/shimoverse/codex-cost-lens/actions/workflows/prices.yml) compare the bundled rates with OpenAI’s published Standard prices. The Mac uses the table shipped with your version. Missing activity can limit the estimate even when every rate matches.

## Ask an agent to install it

Copy this into ChatGPT, Cowork, Hermes or another agent with permission to operate your Mac. A browser-only assistant can guide you through the steps.

```text
Install or update Codex Cost Lens on this Mac using
https://github.com/shimoverse/codex-cost-lens/blob/main/docs/agent-install.md
Verify the signed release and preserve my settings. On first launch, enable weekly checks
and use the last 30 days. Leave sign-in and system prompts to me. Check the menu bar and
tell me what works and what’s pending. Only change pairing or Hermes tracking if I ask.
```

[Add a second Mac or enable Hermes with an agent](docs/agent-install.md#copy-this-request). Installing through an agent doesn’t give Cost Lens access to that agent’s chat history.

## Get more from Cost Lens

| I want to… | Where to start |
| --- | --- |
| Compare my subscription with API rates | [Find my renewal day](docs/setup.md#find-your-renewal-day) or read a current invoice PDF on this Mac. Estimates can be incomplete and don’t determine your bill. |
| Combine activity on my Macs | [Pair with a six-digit code](docs/sync.md). Use the same ChatGPT account, workspace and local network. Different Apple Accounts work. |
| Include new direct Hermes requests | [Enable the optional plug-in](hermes/README.md) on the Mac running Hermes. |
| Check resets and understand the numbers | [Read the coverage guide](docs/coverage.md). Available resets come from Codex when reported. You log used resets manually. |
| Understand what leaves my Mac | [Review privacy and local storage](docs/coverage.md#privacy). Paired Macs exchange usage records without prompts, replies or sign-in credentials. |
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

The source build uses a local signature. Set `ZSTD_ROOT` and `OPENSSL_ROOT` for custom Homebrew prefixes. [Build or publish a signed installer](packaging/README.md).

Run `bash test.sh` with Python 3.9 or newer for documentation checks and generated tests covering pricing, invoices, account limits, reset logs, Hermes, pairing and three simulated Macs. `bash preview.sh` renders the sample screens and installer illustration in `.build/` without using a real account.

[MIT license](LICENSE) · Independent project, unaffiliated with OpenAI. Builds include Zstandard and OpenSSL license texts in Contents/Resources.
