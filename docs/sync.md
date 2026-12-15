# Combine usage from your Macs

Keep one estimate across a laptop and a Mac mini, even with different Apple Accounts. The Macs exchange supported usage over your local network. Each reads the same account’s weekly balance independently. Pairing never adds two percentages together.

[Install Cost Lens](setup.md) on each Mac first. Choose a **primary Mac** that stays awake most often. It supplies the billing plan and time zone and can link up to five other Macs.

## Pair two Macs

1. On each Mac, sign in to Codex with **the same ChatGPT account and workspace**. Enable the weekly check. Keep both Macs awake with Cost Lens running on the same local Wi-Fi or Ethernet network. Allow **Local Network** access if macOS asks.
2. On the primary, click the menu bar bubble, then **Sync Macs → Show code**. Keep the code private.

<p align="center"><img src="sync.png" width="430" alt="Sync Macs window with Show code for the primary and Enter code for a second Mac"></p>

3. On the second Mac, choose **Sync Macs → Enter code** or **Enter sync code** during first launch. Type the six digits shown on the primary and click **Connect**. The zeros below mark the empty field. A code works once and expires after five minutes or five failed attempts.

<p align="center"><img src="enter-code.png" width="430" alt="Empty six-digit entry field with Connect and Cancel on the second Mac"></p>

4. Once the combined estimate appears, click **2 Macs** on either Mac. Look for **Primary** and **Linked** and check **Last update**. On the linked Mac, click **Sync now** to request a fresh update. Verify the same billing period on both Macs.

<p align="center"><img src="linked.png" width="430" alt="Example linked Mac showing the primary Mac, Sync now, a recent update and Disconnect"></p>

For each additional Mac, open the Mac count on the primary and choose **Show code for another Mac**. Each needs its own code. To include [Hermes records](../hermes/README.md), also turn on **Include this Mac’s Hermes usage in sync** on the Mac running Hermes.

## What to expect

- Linked Macs check in about once a minute while awake. The primary distributes the latest contribution from each Mac. There’s no cloud relay, iCloud requirement or Bluetooth pairing.
- Update each Mac to version 0.7.0 or later for **Models and pricing → By effort**. Existing pairings keep working. Older Macs still contribute priced usage, grouped under **Unreported** when effort is missing. An update can recover details from existing Codex records on that Mac.
- A matching request identifier counts once. Only supported records with matching account and workspace information qualify for Codex sync. An estimate can shrink after pairing if local files mix accounts or lack ownership details. [How records are selected](coverage.md#api-estimates).
- Away from the network, the last known contributions can stay visible with their age. When Cost Lens can’t verify the account, it pauses sync and shows local data. Return to the original sign-in and network for updates.
- The [manual reset log](coverage.md#resets) stays on the Mac where you entered it. Chats, invoices and sign-in credentials stay off the sync connection. [See what is shared](coverage.md#privacy).

## Troubleshooting

| Problem | What to check |
| --- | --- |
| No **Show code** | Enable weekly checks and click **Check again** if offered. Only the primary can add devices. An existing connection opens under the Mac count. |
| Code fails | Clear the entire field before entering a fresh code. Only the first six digits are kept. Verify that both clients use the same account and workspace. |
| Macs can’t find each other | Check **System Settings → Privacy & Security → Local Network** on both Macs. Confirm incoming connections for Cost Lens are permitted. Guest networks, VPNs and firewalls can isolate devices. |
| Old totals | Wake the primary, reopen Cost Lens on both Macs, refresh the local scans, then click **Sync now** on the linked Mac. Check **Last update** again. |

## Disconnect a Mac

To revoke access, open the Mac count on the primary. Click **Remove** beside the Mac and confirm **Disconnect**. On a linked Mac, **Disconnect** leaves the group locally. Remove the old entry on the primary too. Earlier copies can remain on other Macs. Reconnecting requires a new code.

[Back to Cost Lens](../README.md) · [Install with an agent](agent-install.md)
