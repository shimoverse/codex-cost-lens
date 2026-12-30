# Combine usage from your Macs

Combine recorded usage across up to six Macs, with the same Apple Account or, using Google or a code, with different Apple Accounts. [Install ChatGPT Cost Lens](setup.md) on each Mac, sign in to Codex with **the same ChatGPT account and workspace** and enable weekly checks. Each Mac checks the balance independently. ChatGPT Cost Lens never adds percentages together.

| Choose | How updates work | Where the shared records go |
| --- | --- | --- |
| [iCloud sync](#icloud-sync) (iCloud-enabled builds only) | Eligible new installations connect automatically, even on different networks. | The app’s private container in your iCloud Drive. |
| [Continue with Google](#google-sync) | The Macs can be on different networks and awake at different times. | Firebase, under the Google account you use on all the Macs. |
| [Connect with a code](#pair-two-macs) | A primary Mac and a linked Mac need to be awake on the same local network. | Directly between your Macs. |

If you’re unsure, choose **Use this Mac only**. You can add sync later from the menu bar. No phone app is required. [What leaves your Mac](coverage.md#privacy).

## iCloud sync

**Availability** — Use the official Mac download, version 0.17.0 or later. The default source build doesn’t include iCloud sync.

On each Mac, turn on iCloud Drive for the same Apple Account and use the same ChatGPT account and workspace in Codex. On a fresh install, open Cost Lens. Weekly checks start automatically so the app can verify your workspace. There’s no code to enter or primary Mac to choose.

Open **iCloud sync** to see how many Macs have contributed. Set the plan once on either Mac. The most recent edit supplies the renewal day, monthly fee and time zone. The app checks about once a minute while awake. You can also choose **Sync now**. Allow time for iCloud Drive to transfer files, especially after working offline. Check iCloud storage if updates stop.

<p align="center"><img src="icloud.png" width="404" alt="Sample iCloud sync panel showing usage from two Macs, Sync now and Turn off iCloud on this Mac"></p>

An upgrade keeps your existing setup. From local mode, enable weekly checks and choose **Sync Macs → Sync with iCloud**. A shared plan takes priority over a local plan. Disconnect code pairing before switching. A Mac that has completed Google sync stays in Google mode.

Changing Apple Accounts, changing workspaces or losing verification pauses sharing. Return to the original accounts to resume. To stop sharing, choose **iCloud sync → Turn off iCloud on this Mac**. Existing copies stay in iCloud. [What sync shares](coverage.md#what-sync-shares).

## Google sync

The official download connects to a Firebase project operated by the Cost Lens maintainers. You sign in with your own Google account. The shared data lives in that project, outside your personal Google Drive. Availability depends on the project and its quotas. [What gets stored](coverage.md#privacy)

For direct Mac-to-Mac transfers without this service, [connect with a code](#pair-two-macs). This also works in a default source build.

**Read this before connecting.** After the first successful sync, this Mac can’t return to local or code mode. You can pause, sign out or delete the shared data. Those actions leave the Google sync choice in place. Cancelling sign-in before the first sync keeps your previous setup.

1. Use the official DMG on each Mac. Choose **Continue with Google** during setup or under **Sync Macs**. If you’re already paired, open the Mac count, such as **2 Macs**, and choose **Switch to Google sync**.
2. Review what will be shared. If asked, choose **Enable weekly checks** and verify the Codex account. Choose **Sign in with Google** and complete sign-in in your browser. Google identifies the sync group. Codex still supplies the allowance and verifies the workspace.

<p align="center"><img src="google.png" width="430" alt="Google sync review with shared data, the one-way switch and the Google sign-in button"></p>

3. Wait for **This Mac is ready**. Sign in on the other Mac with the same Google account and look for **Connected**. An existing shared plan takes priority. Otherwise ChatGPT Cost Lens can use your current plan and billing time zone. Choose **Set up plan** if you need to add one.
4. Open **Google sync** on the first Mac and choose **Sync now**. Check the Mac count and **Last synced** time. While awake and connected, ChatGPT Cost Lens normally checks about every 15 minutes. No primary Mac is needed.

<p align="center"><img src="google-connected.png" width="430" alt="Connected Google account with Mac count, last sync time, Sync now, Pause, Sign out and Delete synced data"></p>

### Moving from code pairing

Each Mac uploads its **own** qualifying history. Copies from other Macs don’t transfer with it. To keep the existing code group working while you move, switch the linked Macs first and the primary last. Switching a linked Mac takes only that Mac out of the group. Switching the primary stops code updates for everyone in that group. Totals can be lower until each Mac connects.

If a connection drops during setup, a copy may already be in Firebase. Retry with the same account on that Mac. The app reuses its device ID to prevent duplicate registrations.

After switching, review [Hermes sharing](../hermes/README.md) and [OpenClaw sharing](#share-openclaw-estimates) on the Macs running those agents. Each starts off in the new sync group. If available, you can change **Share app usage** separately on each Mac using the shield below the version in the dashboard sidebar.

## Pair two Macs

1. Choose a **primary Mac** that’s often awake. It supplies the billing plan and time zone. Keep both Macs awake with ChatGPT Cost Lens running on the same Wi-Fi or Ethernet network. Allow **Local Network** access if macOS asks.
2. On each Mac, choose **Connect with a code** during setup or under **Sync Macs**. On the primary, click **Show code**. Keep the code private.

<p align="center"><img src="sync.png" width="430" alt="Code pairing screen with Show code for the primary and Enter code for a second Mac"></p>

3. On the second Mac, choose **Enter code**. Type the six digits shown on the primary and click **Connect**. The zeros below mark the empty field. A code works once and expires after five minutes or five failed attempts.

<p align="center"><img src="enter-code.png" width="430" alt="Empty six-digit entry field with Connect and Cancel on the second Mac"></p>

4. Once the combined estimate appears, click **2 Macs** on either Mac. Look for **Primary** and **Linked** and check **Last update**. On the linked Mac, click **Sync now** to request a fresh update. Verify the same billing period on both Macs.

<p align="center"><img src="linked.png" width="430" alt="Example linked Mac showing the primary Mac, Sync now, a recent update and Disconnect"></p>

For each additional Mac, open the Mac count on the primary and choose **Show code for another Mac**. Each needs its own code. To include [Hermes records](../hermes/README.md), also turn on **Include this Mac’s Hermes usage in sync** on the Mac running Hermes.

## Share OpenClaw estimates

Code pairing and Google sync can share **OpenClaw · Telegram**. Update all participating Macs to 0.14.0 or later, including the primary Mac for code pairing.

1. On the Mac running the gateway, [turn on tracking](openclaw.md) and check a day with usage. Open **Dashboard → Hermes & OpenClaw** and turn on **Share this Mac’s OpenClaw estimates in sync**. Use one reporting Mac per gateway. Leave tracking off on Macs used only for viewing.
2. With code pairing, choose **Sync now** on the linked Mac. If another linked Mac will display the report, sync that one next. With Google, choose **Google sync → Sync now** on the gateway Mac first, then on the viewing Mac.
3. Compare the same day under **Hermes & OpenClaw** on both Macs. Multiple reporting Macs contribute to the same daily bars. Repeated syncs replace each Mac’s contribution. The menu estimate stays separate because some of this work may already appear in Codex.

This switch shares only the date, token count and estimated USD for each reported day. It covers all eligible Telegram sessions on the gateway, which can include multiple accounts. To stop sharing, turn the switch off and sync again. Offline Macs and cloud storage may retain earlier copies. [Stop local tracking](openclaw.md#turn-it-off) separately if desired.

## What to expect

- With code pairing, linked Macs check in about once a minute while awake. The primary distributes the latest contribution from each Mac over the local network.
- Use version 0.10.2 or later for [account history estimates](methodology.md#account-history). Each Mac calculates its own estimate after combining recorded requests. Totals can differ if one Mac has newer or more complete daily reports. Daily OpenAI account totals, estimates derived from them, optional chat exports and comparison inputs stay on each Mac.
- Use version 0.9.0 or later on all participating Macs for confirmed Fast and detected search and image counts. Older versions can still share the underlying token records.
- Update each Mac to version 0.7.0 or later for **Models and pricing → By effort**. Existing pairings keep working. Older Macs still contribute priced usage, grouped under **Other** when effort is missing. An update can recover details from existing Codex records on that Mac.
- A matching request identifier counts once. Only supported records with matching account and workspace information qualify for Codex sync. An estimate can shrink after pairing if local files mix accounts or lack ownership details. [How records are selected](coverage.md#api-estimates).
- A recent update confirms that the Macs exchanged data. A report can still be partial if the source couldn’t read a file, match a record to this workspace or price a model. The weekly percentage comes from the account separately.
- Away from the network, the last known contributions can stay visible with their age. When ChatGPT Cost Lens can’t verify the account, it pauses sync and hides account-specific records. Return to the original sign-in and network for updates.
- Chats, invoices and sign-in credentials stay off the sync connection. [See what is shared](coverage.md#privacy).

## Troubleshooting

| Problem | What to check |
| --- | --- |
| iCloud shows only one Mac | Use 0.17.0 or later on both Macs. Confirm iCloud Drive, the Apple Account and ChatGPT workspace on each. Allow time for downloads, then choose **Sync now**. Existing pairings keep their original mode. |
| No **Continue with Google** | Check that you’re running the official DMG version. If already paired, look for **Switch to Google sync**. If already connected, open **Google sync**. |
| Google sync is paused or totals look old | Check the Google account, Codex account and workspace on each Mac. Enable weekly checks, choose **Resume** if paused and use **Sync now** on the Mac with new records, then on the other Mac. |
| No **Show code** | Choose **Connect with a code**, enable weekly checks and click **Check again** if offered. In an existing group, only the primary can add devices. Google sync has no pairing codes. |
| Code fails | Clear the entire field before entering a fresh code. Only the first six digits are kept. Verify that both clients use the same account and workspace. |
| Macs can’t find each other | Check **System Settings → Privacy & Security → Local Network** on both Macs. Confirm incoming connections for ChatGPT Cost Lens are permitted. Guest networks, VPNs and firewalls can isolate devices. |
| Old totals with code pairing | Wake the primary, reopen ChatGPT Cost Lens on both Macs, refresh the local scans, then click **Sync now** on the linked Mac. Check **Last update** again. |
| OpenClaw data is missing | Verify [local tracking on the gateway Mac](openclaw.md#troubleshooting), check its sharing switch, then [sync in order](#share-openclaw-estimates). Select a date in the last 30 days. |

## Disconnect a Mac

**With Google**, open **Google sync**.

- **Pause** stops updates on this Mac until you choose **Resume**.
- **Sign out** disconnects this Mac and leaves the shared records in Firebase. To reconnect, use your original Google account and ChatGPT workspace.
- **Delete synced data…** permanently removes the shared plan and usage for this workspace from Firebase. Confirm only if you want syncing to stop for **all Macs** in this workspace. Each Mac keeps its local records. Other Macs may show older data until their next check. A deletion marker prevents an old Mac from silently recreating the group. To resume, sign in and confirm **Start again**. On a replacement Mac, sign in again with the same account if prompted. It will upload its local history again. Reconnect other Macs separately.

**With code pairing**, open the Mac count on the primary. Click **Remove** beside the Mac and confirm **Disconnect**. On a linked Mac, **Disconnect** leaves the group locally. Remove the old entry on the primary too. Earlier copies can remain on other Macs. Reconnecting requires a new code.

[Back to ChatGPT Cost Lens](../README.md) · [Install with an agent](agent-install.md)
