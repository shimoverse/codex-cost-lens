# Weekly reset history

With the optional companion installed, select **Reset history** in the weekly menu or the Cost Lens dashboard sidebar. Starting in 0.16.1, both open the same dashboard window. Hover over the next reset date to see the last observed balance increase. The observation window comes from two verified readings. A scheduled date alone cannot establish a refill.

Update the companion on each Mac to publish the native dashboard data. The standalone **Weekly Resets.html** shortcut on the Desktop remains available for a browser view and CSV downloads. It refreshes every 15 minutes while open.

## Reading the dashboard

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../docs/reset-history-dark.png">
    <img src="../docs/reset-history.png" width="900" alt="Reset history with sample data. The earlier Monday date is unconfirmed. ChatGPT lists Friday as the next scheduled reset. Arrows mark days with refills.">
  </picture>
</p>

- **Next possible reset** shows the earliest available estimate. After an early refill, the date ChatGPT previously showed can stay here until it passes. It’s unconfirmed. Another refill that day is uncertain. The companion also estimates a window from past refills. This comparison never triggers an alert or changes the original forecast in the daily log.
- **Next scheduled reset** comes directly from your current signed-in account. Use this date for planning. If the schedule changes, the dashboard waits for the recorder to catch up before displaying a new estimate.
- **Weekly balance left** shows the last percentage recorded each day over ten Pacific dates. Today includes the latest live reading. An arrow marks a day when a refill was first observed. An empty dashed bar means no reading. A measured zero is labeled 0%. Hover over a column for its time.
- **Last observed reset** shows the balance change. Hover for the observation window or see **Refills** for the previous schedule.

For the full 0.16.3 view, [update the companion](#install-or-update-locally) too. Each Mac keeps its own history, so estimates may differ.

## What the numbers mean

- **Refills** compares the deadline before a balance increase with the last lower and first higher readings. The actual change could have happened anywhere in that range. A date change alone, a plan switch or a gap of a week or longer cannot establish a refill. The table separates these cases.
- **Saved resets** opens on **Available**, with the current count and any grant and expiry dates the account reports. **History** shows recorded activity newest first. A use reported by the account is dated by the first observation, while an imported use shows the time from ChatGPT history. Balance changes show their observation window. See [OpenAI’s reset guide](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex).
- **Daily log** uses Pacific time and keeps the first forecast made each day. The journal also retains the first forecast for each changed deadline that day. An estimate is never backfilled from later observations. The CSV files include exact dates with UTC offsets.
- **Older Mac records** can include other plans and accounts. Only an explicit import includes these readings, which are shown separately before the first verified reading. They never train the forecast.

A likely refill requires a later weekly deadline by at least 10 minutes, a gain of at least five percentage points and either a new balance of at least 90% or a gain of at least 20 points. A new balance seen more than ten minutes before the previous deadline is early. A change spanning the old deadline with a new deadline within one hour of seven days later fits the schedule. Short conflicting readings can be filtered out. Small refills, resets while already full and changes between checks can be missed. No timing classification proves the cause.

The initial comparison adds 168 hours to the last refill bounded within a day. After three qualifying intervals the dashboard uses the median of up to 12 recent intervals between observed refill midpoints. Gaps over 24 hours, ambiguous changes and intervals ending in a known saved reset use or falling saved balance are excluded. Treat this as a planning estimate. Automatic promotional resets have no fixed schedule.

## Install or update locally

This optional companion runs separately from the DMG. Install the [signed app](../docs/setup.md) in `/Applications` or `~/Applications`, sign in to a supported Codex client and turn on weekly checks. The collector reads the signed app’s preferences. Installing the community build alone won’t enable collection.

Use Xcode 26 or its Command Line Tools, Python 3.9 or newer and Homebrew. If you don’t have the source yet, run these commands in Terminal. You can skip building the main app.

```sh
brew install zstd openssl@3
git clone https://github.com/shimoverse/codex-cost-lens.git
cd codex-cost-lens
```

For an update, run `git pull --ff-only` in the existing checkout first. Run one of the following commands from the project root. Rerun the installer to pick up companion fixes, including support for opening alerts from a per-user app installation.

```sh
bash reset-history/install.sh
# Enable Mac alerts and look up public reports after a confirmed early refill
bash reset-history/install.sh --alerts
# Enable alerts with no public lookup
bash reset-history/install.sh --local-alerts
# Disable alerts and lookups while keeping history
bash reset-history/install.sh --no-alerts
# Or include unverified older readings as a separate one-time import
bash reset-history/install.sh --include-legacy
```

The local login agent checks on load and every quarter hour while logged in and awake. On the first successful check each Pacific day it also scans changed active and archived session files, including compressed logs. It reads only the main Codex 10,080-minute window. It uses the existing read-only client. It never sends prompts or spends resets. Turning off weekly checks in the signed app pauses account reads. Switching user or workspace pauses collection for the original account. Returning to that account resumes it.

## Early alerts

Alerts are off until enabled. Updates preserve your choice. Allow **Cost Lens Alerts** when macOS asks. Manage banners and lock-screen previews in **System Settings → Notifications → Cost Lens Alerts**. A banner shows the previous and new percentages and how early the new balance appeared. Click it to open Reset history inside the installed Cost Lens dashboard for the same signed-in account. You can send a clearly labeled test with the following command.

```sh
/usr/bin/python3 -E -s "$HOME/Library/Application Support/Cost Lens/Reset History/bin/history.py" --alerts test
```

Only live observations after enabling alerts are eligible. A qualifying rise within a day on the same known plan triggers a second check. Unknown saved balances, falling balances, a reported redemption, a plan switch or a conflicting second reading can suppress an alert. A previously recorded deadline does not trigger another banner. The early alert log records submission to macOS. Focus and notification settings affect whether you see it.

With `--alerts`, this Mac requests the same [GPT Resets public feed](https://gpt-resets.com/rss.xml) only after a confirmed early refill. The site can see your IP address and request time. The request includes no account data. A full or unannounced reset reported during the observation window or up to an hour nearby adds a short note. Reports can lag, and a match does not prove why a balance rose. The alert still works if the site is unavailable.

## Local storage

The SQLite journal, dashboard, helper and CSVs stay in `~/Library/Application Support/Cost Lens/Reset History`. This folder is outside the app’s sync system. It contains timestamps, percentages, plan labels, reset details, status and hashed identifiers, without prompts or credentials. Anyone with access to the Mac login or its backups could see this history. The Desktop shortcut points to the local file. Protect the exports as personal data.

Optional independent grant notices can be recorded in a local `notices.csv` with the single heading `notice_epoch` and one Unix timestamp in seconds per email. The tracker never accesses email. A notice is evidence of a grant by that date. It does not establish a redemption time.

To include entries from ChatGPT’s reset History, put a `reset-activity.csv` file in the same folder with the headings `scope,event,at_PT`. Use the value of the local `account` file for `scope`, `received` or `used` for `event`, and an ISO 8601 timestamp with the offset shown in ChatGPT, such as `2026-12-12T10:30:00-08:00`. Copy dates from the same account and workspace. The next companion refresh includes these entries in the native History tab and Saved resets CSV.

## Check or stop

```sh
launchctl print "gui/$(id -u)/local.costlens.reset-history"
bash reset-history/install.sh --stop
```

Stopping the agent retains the journal. After stopping, remove the Desktop shortcut and the Reset History folder if you want to erase it. Run the install command again to resume. Run `bash test.sh` for the offline Swift and Python checks.
