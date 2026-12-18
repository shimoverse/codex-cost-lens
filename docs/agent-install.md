# Ask an agent to install Cost Lens

Use ChatGPT, Cowork, Hermes or another agent with permission to operate your Mac. Browser-only agents can guide you through [manual setup](setup.md). None of these options imports ordinary ChatGPT conversations.

## Copy this request

```text
Install or update Cost Lens on this Mac using
https://github.com/shimoverse/codex-cost-lens/blob/main/docs/agent-install.md
Verify the signed release and preserve my settings. On first launch, use this Mac only,
enable weekly checks and use the last 30 days. Leave sign-in and system prompts to me.
Only change sync, analytics or Hermes tracking if I ask. Check the menu bar and tell me
what works and what’s pending.
```

Add the lines that apply. Choose one sync method and replace device and profile names with yours.

- **Local network** — Also install on my Mac mini and pair it by code with this Mac as primary. Verify a fresh sync on both.
- **Google sync** — Also install on my Mac mini. I want Google sync on both Macs and understand the switch is one-way after each Mac’s first successful sync. Leave Google sign-in to me. Verify a fresh sync on both.
- **Hermes** — Enable Cost Lens tracking in the default Hermes profile on my Mac mini. It uses only this subscription. Restart Hermes when idle and include its usage in sync.

## Instructions for the agent

Work only on approved Macs you can already reach. Keep credentials, invoices, session files, pairing codes and screenshots out of chat and reports. Never bypass macOS protections.

### Install on each Mac

1. Check for Apple silicon and macOS 26 or newer. If a verified copy is up to date, open it and skip to the menu bar check. Avoid downgrading a newer install. Preserve settings and pairings.
2. Download `Cost-Lens.dmg` and `Cost-Lens.dmg.sha256` from the same [stable release](https://github.com/shimoverse/codex-cost-lens/releases/latest) into a fresh folder. Verify the image before mounting it read-only. Compare the computed SHA-256 with the downloaded checksum.
3. Verify the app before copying. Expect bundle ID `local.costlens.CodexMeter` and the tag without its initial `v` as the app version (for example, `v0.5.3` → `0.5.3`). **Stop on any mismatch or failed check.**
4. Quit and back up any older copy. Copy **Cost Lens.app** to **Applications**, eject the image and open the installed copy.

<details>
<summary>Verification commands for macOS</summary>

In the download folder, compare the 64-character hash with the one published for `Cost-Lens.dmg`.

```sh
shasum -a 256 Cost-Lens.dmg
cat Cost-Lens.dmg.sha256
codesign --verify --strict Cost-Lens.dmg
spctl --assess --type open --context context:primary-signature Cost-Lens.dmg
```

After mounting, run these from the root of the newly mounted image. Confirm that Gatekeeper accepts the notarized Developer ID app.

```sh
codesign --verify --deep --strict "Cost Lens.app"
spctl --assess --type execute --verbose=2 "Cost Lens.app"
plutil -extract CFBundleIdentifier raw "Cost Lens.app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "Cost Lens.app/Contents/Info.plist"
```

</details>

### Check the menu bar

On first launch choose **Use this Mac only** unless the owner requested sync. If available, leave **Share app usage** off unless requested. Preserve existing analytics preferences when updating. For local setup, select **Show weekly allowance left in the menu bar** for online checks. Choose **Use last 30 days** or **Save plan** with a confirmed renewal day and monthly USD fee.

Click the `>_` bubble and check the weekly reading. `…` means checking. `—` means off or unavailable. If needed, let the owner sign in to Codex with ChatGPT.

Choose **Open dashboard** and verify that **Daily costs** opens for the selected dates. A new installation may have no priced records yet. Close the dashboard to leave the app running. The power icon quits Cost Lens.

### Google sync only when requested

1. Verify that the owner wants [Google sync on each named Mac](sync.md#google-sync). After the first successful sync, that Mac can’t switch back to local or code mode. If moving a code group, check which Mac is primary. Switching it stops code sync for the rest of the group. Move linked Macs first.
2. Use the same ChatGPT account and workspace in Codex on each Mac. Enable weekly checks. Choose **Continue with Google** at setup or in **Sync Macs**. For paired Macs, open the Mac count and choose **Switch to Google sync**.
3. Let the owner review the disclosure and sign in to the same Google account on each Mac. Check **Connected**, then **Google sync → Sync now** and verify the Mac count, recent **Last synced** time and billing period. Keep email addresses out of the report.

### Pair only when requested

1. Keep both Macs awake on the same local network. Leave any existing groups intact. Use the same ChatGPT account and workspace in Codex with weekly checks enabled. Different Apple Accounts work. Let the owner approve Local Network access if prompted.
2. Choose **Connect with a code** at setup or under **Sync Macs**. Select **Enter code** on the secondary Mac and **Show code** on the primary. For additional Macs, click the Mac count → **Show code for another Mac**.
3. Enter all six digits directly on the secondary Mac or let the owner type them. Click **Connect**. A single-use code expires after five minutes or five failed attempts.
4. Choose **Sync now** on the linked Mac. Verify the **Primary** and **Linked** roles and a recent **Last update** on both. The primary supplies the plan and billing time zone. See [sync help](sync.md).

### Finish

Follow the [Hermes steps](../hermes/README.md) only with separate permission for that profile. Sharing Hermes records requires its own switch. Verify tracking after the next normal request.

Report each Mac's installed version, launch, weekly reading status, sync result and any requested Hermes check. Mark untested items as pending and give the smallest next step.
