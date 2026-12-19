# Include Hermes Agent usage in ChatGPT Cost Lens

The optional plug-in adds **new direct Hermes requests** through your ChatGPT subscription to the API cost estimate. In **All chats**, Hermes appears as a separate dollar total. The plug-in does not import chat titles, prompts or replies. The app reads the weekly percentage separately from Codex. You can [ask an agent to install ChatGPT Cost Lens](../docs/agent-install.md) without enabling tracking.

**Using OpenClaw on Telegram?** Follow the [OpenClaw setup guide](../docs/openclaw.md). ChatGPT Cost Lens 0.14.0 and later can read the local gateway’s usage reports without a plug-in. The OpenClaw estimate stays separate because some usage may already appear in Codex. This [Python plug-in](cost-lens/__init__.py) uses [Hermes request hooks](https://hermesagent.com/docs/developer-guide/observer-hooks) declared in [plugin.yaml](cost-lens/plugin.yaml) and runs only in Hermes.

Use this only on a Mac where Hermes and [ChatGPT Cost Lens](../docs/setup.md) run under the same macOS login. **Use one ChatGPT subscription per login.** Hermes reports the provider but cannot confirm the account. All enabled profiles under that login write to the same folder.

## Set up the default profile

On the Mac running Hermes, click the C-shaped gauge in the menu bar and choose **Open dashboard → Hermes & OpenClaw**. In version 0.14.0 and later, you’ll find **Hermes on this Mac** below the OpenClaw controls. Leave Telegram tracking off if you only use Hermes.

You can also reach the same controls from the menu bar.

| Your setup | Where to look |
| --- | --- |
| One Mac | **Sync Macs → Connect with a code**. Skip both code buttons. |
| Paired by code | Click the Mac count, such as **2 Macs**. |
| Google sync | Open **Google sync** on the connected Mac. |

<p align="center"><img src="../docs/hermes-local.png" alt="On one Mac, expand Hermes on this Mac below the pairing controls to find Copy plug-in to Hermes." width="410"></p>

1. Expand **Hermes on this Mac**.
2. Click **Copy plug-in to Hermes…**. This copies the bundled files to `~/.hermes/plugins/cost-lens`. If the folder already exists, the app leaves it unchanged. Check that the files match the trusted app bundle before enabling them.
3. In Terminal, run the following command.

   ```sh
   hermes plugins enable cost-lens
   ```

4. Let active tasks finish, then restart Hermes and any running Hermes gateway.
5. **Only for [connected Macs](../docs/sync.md)** — To include these records in the combined estimate, turn on **Include this Mac’s Hermes usage in sync** on the Mac running Hermes. With code pairing, the records go directly to your Macs. With Google sync, they go to Firebase. Review this switch again after moving to Google or signing out. Leave it off if the subscription is uncertain.

<p align="center"><img src="../docs/hermes.png" alt="Hermes on this Mac expanded, with the copy button, Terminal command and optional sync switch" width="430"></p>

<details>
<summary>Using a different Hermes profile?</summary>

Skip the copy button. In Finder, right-click the verified **ChatGPT Cost Lens** and choose **Show Package Contents**. Copy `Contents/Resources/cost-lens` into the `plugins` directory of your [Hermes profile](https://hermesagent.com/docs/user-guide/profiles). Review any existing files first. For a profile named `coder`, run `hermes --profile=coder plugins enable cost-lens`. Restart that profile and its gateway. Use the same profile for all later commands.

</details>

## Check it worked

After the next successful direct request, refresh ChatGPT Cost Lens and select a range that includes the request. Choose **Open dashboard → Hermes & OpenClaw** to see the Hermes amount included in the main estimate. You can also find **Hermes** under **All chats → Including other activity**. A small request may leave the rounded dollar amount unchanged.

<p align="center"><img src="../docs/projects.png" alt="All chats with a separate Hermes row under Including other activity. The sample has $0.58 of Hermes requests." width="840"></p>

If the row is missing, press **Shift–Command–G** in Finder and open this folder.

```text
~/Library/Application Support/Cost Lens/Hermes/
```

Look for a new or updated `usage-YYYY-MM-DD.jsonl` file. The date uses UTC. If there’s no file, check [which requests qualify](#coverage).

For connected Macs, check **Include this Mac’s Hermes usage in sync** on the Mac running Hermes. With code pairing choose **Sync now** on the linked Mac and check **Last update** on both Macs. With Google, choose **Google sync → Sync now** on the Hermes Mac and then on the other Mac. Check **Last synced**.

## Coverage

- Plug-in 1.2 records Fast when Hermes provides `fast` or `priority` in the returned response’s `service_tier`. OpenAI can [serve a Fast request at Standard speed](https://developers.openai.com/api/docs/guides/fast-mode). The estimate uses Standard pricing for a downgrade, missing speed or conflicting evidence. Selecting Fast alone won’t change a recorded price.
- Since plug-in 1.1, recognized `reasoning_effort` and valid `usage.reasoning_tokens` counts are recorded when Hermes supplies them. Older records and requests without an effort label appear under **Other**. They still contribute their full price when the model and counts are supported.
- Updating the app leaves installed plug-ins alone. To update an unmodified plug-in, back up its folder outside the plug-ins directory, replace it with the bundled `Contents/Resources/cost-lens` folder, then restart Hermes and its gateway when idle. Preserve any local edits. The new fields apply to future requests.

- The plug-in uses Hermes [request events](https://hermesagent.com/docs/developer-guide/observer-hooks) and [auxiliary events](https://hermesagent.com/docs/user-guide/features/hooks). It requires `openai-codex` with `codex_responses` at `https://chatgpt.com/backend-api/codex`, a request ID, an end time and a complete token breakdown.
- If no file appears, check that the correct profile and gateway restarted, then confirm that your Hermes version provides those events. Older activity, failed requests, incomplete or combined counts, API-key providers and proxies are excluded.
- Codex app-server work uses the regular Codex session reader. Unknown models remain unpriced and are skipped during sync. A subscription request can have a positive API estimate even when Hermes shows no charge.

## Privacy and removal

[Hermes plug-ins](https://hermesagent.com/docs/user-guide/features/plugins) run inside Hermes. This one makes no network requests. It saves request time, model category, token counts, optional effort and speed labels, and a hash of the request ID. Prompts, response content, credentials, account details and original request IDs stay out of these files. The app reads up to 135 days. Files remain until removed.

To stop sharing, turn off **Include this Mac’s Hermes usage in sync**. To stop new records, run `hermes plugins disable cost-lens` and restart Hermes and its gateway. To erase local history, delete only the usage files in the folder above. Other Macs and Firebase may retain earlier copies. [Delete synced data](../docs/sync.md#disconnect-a-mac) in Google sync removes the shared plan and **all** shared usage for this workspace.
