# Ask an agent to install ChatGPT Cost Lens

Use ChatGPT, Cowork, Hermes, OpenClaw or another agent with permission to operate your Mac. Browser-only agents can guide you through [manual setup](setup.md). None of these options imports ordinary ChatGPT conversations.

## Copy this request

```text
Install or update ChatGPT Cost Lens on this Mac using
https://github.com/shimoverse/codex-cost-lens/blob/main/docs/agent-install.md
Verify the signed release and preserve my settings. On first launch, use this Mac only,
enable weekly checks and use the last 30 days. Leave sign-in and system prompts to me.
Only change sync or analytics if I ask. Ask before enabling Hermes or OpenClaw tracking
or sharing their usage unless I have already requested it. Check the menu bar and tell me
what works and what’s pending.
```

Add the lines that apply. Choose one sync method and replace device and profile names with yours.

- **iCloud** — Install the signed app on both Macs. Verify iCloud Drive, the same Apple Account and ChatGPT workspace, and a combined Mac count. Preserve any existing sync choices.
- **Local network** — Also install on my Mac mini and pair it by code with this Mac as primary. Verify a fresh sync on both.
- **Google sync** — Also install on my Mac mini. I want Google sync on both Macs and understand the switch is one-way after each Mac’s first successful sync. Leave Google sign-in to me. Verify a fresh sync on both.
- **Hermes** — Enable ChatGPT Cost Lens tracking in the default Hermes profile on my Mac mini. It uses only this subscription. Restart Hermes when idle and include its usage in sync.
- **OpenClaw on Telegram** — Install or update ChatGPT Cost Lens on my Mac mini running the local OpenClaw gateway. Enable Telegram usage tracking there. Verify it with existing usage. Leave OpenClaw and Telegram unchanged.
- **Share OpenClaw estimates** — Also share the mini’s daily OpenClaw dates, token counts and estimated dollars with my already connected Macs. Check the same day on both Macs. Leave tracking off on the viewing Mac.

## Instructions for the agent

Work only on approved Macs you can already reach. Keep credentials, invoices, session files, pairing codes and screenshots out of chat and reports. Never bypass macOS protections. Use the [public release page](https://github.com/shimoverse/codex-cost-lens/releases/latest) without signing in. If the installer is missing, stop and report the issue.

### Install on each Mac

1. Check for Apple silicon and macOS 26 or newer. Check both `/Applications` and `~/Applications`, including the running app’s path. If a verified copy is up to date, open it and skip to the menu bar check. Avoid downgrading a newer install. Preserve settings and pairings.
2. Download `Cost-Lens.dmg` and `Cost-Lens.dmg.sha256` from the same [stable release](https://github.com/shimoverse/codex-cost-lens/releases/latest) into a fresh folder. Verify the image before mounting it read-only. If checking the stapled notarization ticket, check the new DMG. This release attaches the ticket to the disk image. Compare the computed SHA-256 with the downloaded checksum.
3. Verify the app before copying. Expect Developer ID team `T7Y3Y5NAVD`, bundle ID `local.costlens.CodexMeter` and the tag without its initial `v` as the app version. **Stop on any mismatch or failed check.**
4. Quit and back up any older copy and its local state. Replace the verified app in its existing folder. For a new installation use `/Applications` or the user’s `~/Applications` if needed. Compare the copied executable to the mounted executable. The published checksum is for the whole DMG. Eject the image, launch the installed copy and verify its version.

<details>
<summary>Verification commands for macOS</summary>

Finder shows **ChatGPT Cost Lens** starting in 0.14.2. The file remains `Cost Lens.app` so older versions can update in place. Use the path below and avoid installing a second copy.

In the download folder, compare the 64-character hash with the one published for `Cost-Lens.dmg`.

```sh
shasum -a 256 -c Cost-Lens.dmg.sha256
codesign --verify --strict Cost-Lens.dmg
spctl --assess --type open --context context:primary-signature Cost-Lens.dmg
```

After mounting, run these from the root of the newly mounted image. Confirm that Gatekeeper accepts the notarized Developer ID app.

```sh
codesign --verify --deep --strict "Cost Lens.app"
codesign -dv --verbose=2 "Cost Lens.app" 2>&1 | grep '^TeamIdentifier='
spctl --assess --type execute --verbose=2 "Cost Lens.app"
plutil -extract CFBundleIdentifier raw "Cost Lens.app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "Cost Lens.app/Contents/Info.plist"
```

</details>

### Check the menu bar

Fresh installs with iCloud Drive can begin syncing automatically after account verification. For a local setup, select **Turn off iCloud on this Mac** if shown, then **Use this Mac only**. Earlier copies can remain in iCloud. On new installations, **Share app usage** defaults to off for European Mac regions and on elsewhere, including unknown regions when available. For local-only setup, turn it off during setup or use the shield below the version in the dashboard. Preserve existing analytics preferences when updating. For local setup, select **Show weekly allowance left in the menu bar** for online checks. Choose **Use last 30 days** or **Save plan** with a confirmed renewal day and monthly USD fee.

Click the C-shaped gauge in the menu bar and check the weekly reading. In 0.14.1 or later, check the version under **Local scan** and confirm that opening the menu starts a fresh scan. `…` means checking. `—` means off or unavailable. If needed, let the owner sign in to Codex with ChatGPT.

Choose **Open dashboard** and verify that **Daily costs** opens for the selected dates. A new installation may have no priced records yet. Close the dashboard to leave the app running. The power icon quits ChatGPT Cost Lens.

### Check iCloud sync

On fresh 0.17.0 or later installs using iCloud Drive, open **iCloud sync** on each Mac. Check the same ChatGPT workspace, weekly checks and Mac count. Allow time for transfer, then use **Sync now**. Existing local, code and Google setups keep their choices. See [iCloud sync](sync.md#icloud-sync) before switching.

### Google sync only when requested

1. Verify that the owner wants [Google sync on each named Mac](sync.md#google-sync). After the first successful sync, that Mac can’t switch back to local or code mode. If moving a code group, check which Mac is primary. Switching it stops code sync for the rest of the group. Move linked Macs first.
2. Use the same ChatGPT account and workspace in Codex on each Mac. Enable weekly checks. Choose **Continue with Google** at setup or in **Sync Macs**. For paired Macs, open the Mac count and choose **Switch to Google sync**.
3. Let the owner review the disclosure and sign in to the same Google account on each Mac. Check **Connected**, then **Google sync → Sync now** and verify the Mac count, recent **Last synced** time and billing period. Keep email addresses out of the report.

### Pair only when requested

1. Keep both Macs awake on the same local network. Leave any existing groups intact. Use the same ChatGPT account and workspace in Codex with weekly checks enabled. Different Apple Accounts work. Let the owner approve Local Network access if prompted.
2. Choose **Connect with a code** at setup or under **Sync Macs**. Select **Enter code** on the secondary Mac and **Show code** on the primary. For additional Macs, click the Mac count → **Show code for another Mac**.
3. Enter all six digits directly on the secondary Mac or let the owner type them. Click **Connect**. A single-use code expires after five minutes or five failed attempts.
4. Choose **Sync now** on the linked Mac. Verify the **Primary** and **Linked** roles and a recent **Last update** on both. The primary supplies the plan and billing time zone. See [sync help](sync.md).

### OpenClaw on Telegram

1. Enable [OpenClaw tracking](openclaw.md) only on an approved gateway Mac. Use ChatGPT Cost Lens 0.14.0 or later and the macOS login that runs the local gateway. The default profile must already use local mode on port 18789. Keep OpenClaw settings, plug-ins, permissions and credentials unchanged.
2. Choose **Open dashboard → Hermes & OpenClaw → Today**. Turn on **Track Telegram usage on this Mac**. If the command is missing, check `command -v openclaw` locally. For a trusted executable named `openclaw`, click **Choose command…**, press **Shift–Command–G** and enter its absolute path. Leave aliases and unfamiliar files alone.
3. Choose **Refresh today** and check **Last check**. An updated time confirms a report was read. Look for a day with tokens and an estimate under **OpenClaw · Telegram**. Try **Last 30 days** as earlier days load. Use existing activity or the owner’s next normal exchange. Don’t send messages, run a model, inspect chat logs or paste raw reports into chat. If no matching usage appears, mark the usage check pending.
4. Only if separately requested, enable **Share this Mac’s OpenClaw estimates in sync** on one Mac per gateway. Verify [sync](sync.md#share-openclaw-estimates) on the requested Macs for the same dates. The separate estimate can overlap existing Codex activity. A change in the menu total cannot verify this integration.

#### Gateway Mac without dashboard access

For an authorized install, launch the **verified** copy once under the gateway user’s macOS login while ChatGPT Cost Lens is quit. Use this instead of the ordinary launch step. For a per-user install, substitute `"$HOME/Applications/Cost Lens.app"` in the command. The normal dashboard controls stay available.

```sh
open -a "/Applications/Cost Lens.app" --args --track-openclaw
```

Only with permission to share, append `--share-openclaw` to that same command. This option requires an existing **code pairing** and a successful account match at startup. It cannot create a pairing or turn on Google sync. For Google sync, use the dashboard switch. Check **Hermes & OpenClaw** on the receiving Mac after a fresh sync. A running process by itself does not confirm usage.

### Finish

Follow the [Hermes steps](../hermes/README.md) only with separate permission for that profile. Sharing Hermes records requires its own switch. Verify tracking after the next normal request.

Report each Mac’s installed version, launch, weekly reading status and sync result. For each requested integration, report local tracking and sharing separately. Mark untested items as pending and give the smallest next step.
