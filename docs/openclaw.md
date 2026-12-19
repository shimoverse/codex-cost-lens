# Track OpenClaw usage from Telegram

[Install ChatGPT Cost Lens](setup.md) · [Set up with an agent](agent-install.md#openclaw-on-telegram) · [Sync Macs](sync.md) · [Hermes plug-in](../hermes/README.md)

Use the Mac that **runs the OpenClaw gateway**. For example, if you chat on your laptop or phone and your agent runs on a Mac mini, enable tracking on the mini. Telegram Desktop can stay closed. No Telegram login, bot token or Hermes plug-in is needed in ChatGPT Cost Lens.

## On the Mac running OpenClaw

1. Install ChatGPT Cost Lens **0.14.0 or later**. Use the macOS login with a working OpenClaw command and access to the local gateway’s usage report. The gateway must be set to local mode on port 18789. ChatGPT Cost Lens was tested with OpenClaw 2026.9.3. If this is your only Mac, **Use this Mac only** works.
2. Click the C-shaped gauge in the menu bar, then choose **Open dashboard → Hermes & OpenClaw**. Select **Today** and switch on **Track Telegram usage on this Mac**.
3. If the command isn’t detected, use **Choose command…**. In Terminal, run `command -v openclaw`. For a trusted executable named `openclaw`, press **Command-Shift-G** in the file picker and enter the full path. The app saves the location on this Mac. If you change Node versions, you may need to choose it again.
4. Check **Last check**. After your next normal Telegram exchange using a supported OpenAI model, choose **Refresh today**. If the report is still refreshing, give OpenClaw time to finish. A small estimate can appear as **<$0.01**. Hover over a row for precise values.
5. Select **Last 30 days**. Today is checked first, then past days load in the background while the app and Mac are awake. The longest bar marks the highest estimate in the selected period. Choose **Show all** to expand more than five active days.

The app checks today about every five minutes and fills in up to one previous day per minute. Starting in 0.14.1, opening the menu or dashboard also requests an update for today on the gateway Mac. It rechecks the preceding day after midnight. Initial history can take around 40 minutes or longer. A date outside the last 30 days can have no data even if Codex shows activity.

## On another Mac

[Connect the Macs](sync.md) if needed. Update every participating Mac, including the primary one for code pairing. **On the gateway Mac only**, turn on **Share this Mac’s OpenClaw estimates in sync**. Leave tracking off on the viewing Mac. After the next successful sync, open **Hermes & OpenClaw** there and compare the same period.

<p align="center"><img src="openclaw.png" width="860" alt="Example viewing Mac with tracking off. Five synced days total $4.66 for 2.33M Telegram tokens. Hermes is shown separately below."></p>

## What counts

ChatGPT Cost Lens asks the installed OpenClaw CLI for a [daily usage report](https://docs.openclaw.ai/gateway/opentelemetry/spans-and-events#model-usage). It uses Telegram-labelled sessions across all agents in the default local gateway. A shared session can mix channels, so this is a session estimate. It cannot identify individual messages, distinguish subscriptions from API keys or verify which account paid.

- The estimate uses supported models reported under `openai` and `openai-codex`. OpenRouter and other fallback providers are excluded even if an OpenAI model is selected as the default.
- ChatGPT Cost Lens shows this amount separately. Codex logs or account history may already include some of the same work. Adding the numbers yourself can double count it. [Calculation details](methodology.md#openclaw-on-telegram)
- The local command requests a usage summary. OpenClaw may include routing details. ChatGPT Cost Lens discards those, keeps daily totals and check information in local preferences, and never asks Telegram for chat content. Sharing sends only the day, token count and estimated USD for this feature. Use one reporting Mac per gateway. [Privacy](coverage.md#privacy)

## Troubleshooting

| What you see | What to check |
| --- | --- |
| OpenClaw wasn’t found | Check the Mac and login. The app looks for an executable named `openclaw` in `/opt/homebrew/bin`, `/usr/local/bin`, `~/.openclaw/bin`, `~/.local/bin`, `~/.npm-global/bin` and `~/.volta/bin`. For other locations use **Choose command…**. Shell aliases alone won’t work. |
| Can’t reach the gateway | Check that `openclaw config get gateway.mode --json` returns `"local"`. Use a running local gateway on port 18789 with an authorized CLI that supports `sessions.usage` and `operator.read`. Check `openclaw gateway status` privately. Custom ports and remote hosts aren’t supported. |
| Incomplete report | OpenClaw may be refreshing its cache. ChatGPT Cost Lens retries automatically and keeps the last successful reading. After the conversation is idle, try **Refresh today** again. Inconsistent totals, overlapping sessions or a report reaching 1,000 sessions also prevent a day from replacing a saved reading. |
| No matching usage | Check the date range, that the session is labelled Telegram, and the actual provider and model. A bot reply alone doesn’t establish priced OpenAI usage. |
| No sharing switch or missing data elsewhere | Enable tracking on the gateway Mac first. Check that Mac sync is connected and up to date. A paused or offline Mac can retain its last reading. |

## Turn it off

Turn off **Share this Mac’s OpenClaw estimates in sync** to keep tracking locally. Turn off **Track Telegram usage on this Mac** to stop future reads, clear this Mac’s saved OpenClaw history and command selection and turn off sharing. Allow the Macs to sync again to withdraw the contribution. Earlier copies can remain on offline Macs or in cloud storage. Neither switch changes OpenClaw or Telegram.
