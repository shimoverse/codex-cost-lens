const repo = 'https://github.com/shimoverse/codex-cost-lens'
const source = `${repo}/blob/main`

function screen(name, alt, caption, width = 1960, height = 1300) {
  return `<figure>
    <img loading="lazy" width="${width}" height="${height}" src="/screens/${name}.webp" alt="${alt}">
    <figcaption>${caption}</figcaption>
  </figure>`
}

export const guides = [
  {
    slug: 'setup',
    title: 'Get started',
    intro: 'Install Cost Lens on an Apple silicon Mac running macOS 26 or later. You can start without an API key, a GitHub account or a subscription invoice.',
    body: `
      <h2>Install the app</h2>
      <ol>
        <li>Check your chip and macOS version in <strong>Apple menu → About This Mac</strong>.</li>
        <li><a href="${repo}/releases/latest/download/Cost-Lens.dmg" data-cl-download="dmg" data-cl-place="guide">Download the signed Mac installer</a> and open <strong>Cost-Lens.dmg</strong>. Drag <strong>ChatGPT Cost Lens</strong> into <strong>Applications</strong>.</li>
        <li>Eject the disk image. Open the app from Applications. With iCloud Drive enabled, a fresh install can <a href="/docs/sync/#icloud">connect automatically</a>. Choose <strong>Done</strong> to stay connected. For local use, choose <strong>Turn off iCloud on this Mac</strong> if shown, then <strong>Use this Mac only</strong>.</li>
      </ol>
      ${screen('install', 'A drag arrow leads from the Cost Lens icon to the Applications folder.', 'Open the copy in Applications after installation.', 1240, 700)}
      ${screen('onboarding', 'Welcome screen with options for using one Mac, connecting by code or signing in with Google.', 'These choices appear when iCloud sync is off. This example uses the US region.', 808, 914)}

      <h2>Connect your weekly balance</h2>
      <p>Sign in with ChatGPT in a supported Codex client on your Mac. Cost Lens looks for Codex inside ChatGPT for Mac first, then Codex for Mac, then the Codex command-line app. Sign in to the first one installed. A browser session alone won’t supply the reading.</p>
      <p>Keep <strong>Show weekly allowance left in the menu bar</strong> selected if your account reports a weekly limit. For estimates from local records alone, turn it off.</p>

      <h2 id="plan">Pick a date range</h2>
      <p>Choose <strong>Use last 30 days</strong> to start right away. To compare usage with a subscription, enter the renewal day and monthly fee in US dollars and choose <strong>Save plan</strong>. You can add a plan later under <strong>Set up plan</strong> or change one under <strong>Edit plan</strong>.</p>
      ${screen('setup', 'Plan settings with a renewal day, monthly fee, weekly allowance switch and a 30-day option.', 'Sample plan. If you renew on the 18th, each cycle runs from the 18th through the 17th of the next month.', 808, 954)}
      <p>Find the C-shaped gauge near the clock. Click it and choose <strong>Open dashboard</strong> to <a href="/docs/dashboard/">explore your usage</a>.</p>

      <h2 id="troubleshooting">Troubleshooting</h2>
      <ul>
        <li><strong>No Dock icon?</strong> Cost Lens lives in the menu bar. Reopen it from Applications to bring up its panel.</li>
        <li><strong>A dash instead of a percentage?</strong> The reading is unavailable, expired or switched off. Check your Codex account, workspace and weekly setting, then click the circular refresh arrow. A dash doesn’t mean you’ve used your allowance.</li>
        <li><strong>Empty chart?</strong> Choose <strong>Last 30 days</strong>. After a normal Codex session on this Mac, refresh. With weekly checks on, Cost Lens needs to verify your workspace before showing its records.</li>
      </ul>
      <p><a href="${source}/docs/setup.md#troubleshooting">See more fixes</a> or <a href="${repo}/issues">report a problem</a> with your app version, macOS version and steps to reproduce it. Keep logs, codes, invoices and private screenshots out of public issues.</p>

      <h2>Update or uninstall</h2>
      <p>Click the version below <strong>Local scan</strong> to check for updates. The signed app updates automatically by default. Close the panel and dashboard and leave Cost Lens running while it verifies and installs the update. Update optional plug-ins separately.</p>
      <p>Before removing the app, <a href="${source}/docs/setup.md#update-or-uninstall">disconnect sync and stop any add-ons</a>. Quit with the power button, then move the app to the Trash. Local settings and synced data can remain after removal.</p>
    `,
  },
  {
    slug: 'dashboard',
    title: 'Menu bar and dashboard',
    intro: 'Check how much of your week remains, then follow a busy day back to the project or conversation that drove the estimate.',
    body: `
      <h2>Read the menu bar</h2>
      <p>The percentage beside the gauge is your remaining weekly Codex allowance. Click it for the next scheduled reset and any saved resets. Hover over the percentage in the panel to see when Codex checked it. Choose <strong>View in ChatGPT</strong> to compare the same account and workspace.</p>
      ${screen('menu', 'The menu shows 65% of the weekly allowance left, two saved resets and an estimated API cost of $42.60.', 'Sample account. Changing the dates updates the dollar estimate while the weekly balance stays the same.', 808, 832)}
      <p><strong>Today</strong> starts at midnight. <strong>Last 30 days</strong> includes today. With a <a href="/docs/setup/#plan">saved plan</a>, choose <strong>This cycle</strong> for the period since renewal or <strong>Past cycles</strong> for the three previous periods.</p>

      <h2>Find a busy day</h2>
      <ol>
        <li>Choose <strong>Open dashboard → Daily costs</strong>. Hover over a bar to inspect a day, then click to keep it selected.</li>
        <li>Choose <strong>By model</strong> and click the model name below the chart for the day’s breakdown.</li>
        <li>When available, <strong>Messages</strong> shows local prompts and final replies. One prompt can trigger several model requests.</li>
      </ol>
      ${screen('daily-models', 'Stacked bars split each day’s estimated cost by model.', 'Sample daily costs. Use the arrows under the chart to step through neighboring days.')}

      <h2>Find a project or chat</h2>
      <p>Choose a project in the sidebar, or search <strong>All chats</strong> by title, project or date. Sort by <strong>Highest cost</strong> or <strong>Most recent</strong>. Choose <strong>Show all available</strong> to look back up to 135 days.</p>
      ${screen('project-chats', 'Four conversations in the Menu Bar project, with agent counts and links on eligible rows.', 'Sample project. Work by agents counts toward the parent conversation.')}
      <p>Click a linked chat to reopen it in ChatGPT or Codex for Mac. <strong>Open folder</strong> reveals the project in Finder.</p>

      <h2>Why is the total higher than All chats?</h2>
      <p>Open <strong>All chats → Including other activity</strong>. Requests from another Mac without a local match, Hermes requests and <a href="/docs/estimates/">estimated account history</a> can contribute to the total without a matching conversation on this Mac.</p>
      ${screen('projects', 'The All chats subtotal and other activity are shown separately.', 'In this sample, $30.73 of the $42.60 estimate maps to chats on this Mac.')}
    `,
  },
  {
    slug: 'estimates',
    title: 'How estimates work',
    intro: 'The percentage comes from your signed-in account. Dollar amounts estimate what your work would cost at OpenAI API rates. Check your provider’s statement for actual charges.',
    body: `
      <h2>Check what contributed</h2>
      <p>Choose <strong>Open dashboard → Models and pricing</strong>. Expand a model to inspect input, cached input and output costs. Reasoning tokens count as output. Cost Lens applies the rates in your installed version to each supported request, then adds the results before rounding.</p>
      ${screen('pricing', 'Models ranked by estimated cost, with a separate Other usage amount and a monthly fee.', 'Sample comparison. Choose a billing cycle to see the monthly fee you saved alongside the estimate.')}
      <p>To see how reasoning effort affects the average cost per request, choose <strong>By effort</strong> and expand a level. One prompt can produce several requests.</p>
      <p>Fast pricing applies when the record confirms Fast delivery. Otherwise Cost Lens uses Standard. A change in model, context or caching can affect the result. <a href="${source}/docs/methodology.md">See the calculation and a worked example</a>.</p>

      <h2>What does ≈ mean?</h2>
      <p>The symbol marks a total that includes an estimate from account history. With weekly checks on, <strong>Account activity</strong> shows daily token totals reported by OpenAI. Reports can arrive late or omit days.</p>
      ${screen('activity', 'Daily token counts from the account alongside the latest reported date.', 'Sample account activity. Some dates can be missing while reports catch up.')}
      <p>For completed days, Cost Lens can price tokens beyond recorded requests using your recent average cost per million tokens. This requires enough matching requests. Expand <strong>Other usage</strong> to see that amount. <strong>Today</strong> uses recorded requests alone.</p>

      <h2>Compare different rates</h2>
      <p>In <strong>Compare API costs → Model requests</strong>, compare the same recorded work at Standard and Fast prices. Adjust searches or expand <strong>Extras</strong> for voice and image output. These comparisons leave your tracked total unchanged.</p>
      ${screen('comparison', 'Standard and Fast prices side by side for the same set of model requests.', 'Sample comparison. The calculator excludes estimated account history.')}

      <h2 id="exports">What about phone and browser chats?</h2>
      <p>Work on another device can affect the same weekly allowance. Daily account totals can include those tokens without identifying the chat or device. To price the visible text separately, use a ChatGPT export if your plan supports it.</p>
      <ol>
        <li><a href="https://help.openai.com/en/articles/7260999-exporting-your-chatgpt-history-and-data">Request an export from ChatGPT</a> and download it to your Mac.</li>
        <li>Choose dates, then <strong>Compare API costs → Chat text → Open ChatGPT export</strong>. Select the ZIP or a conversations JSON file.</li>
        <li>Pick a model for the comparison. Cost Lens estimates visible text locally. It can’t reconstruct hidden reasoning, earlier context or cache use.</li>
      </ol>
      <p>Keep this result separate from your main estimate. The same conversation may appear in both. <a href="${source}/docs/coverage.md#estimate-chats-from-your-phone-or-browser">Check export formats and limits</a>.</p>
    `,
  },
  {
    slug: 'sync',
    title: 'Sync your Macs',
    intro: 'Combine eligible usage from up to six Macs. Each Mac reads the same weekly balance independently, so the percentages never add together.',
    body: `
      <h2>Before you connect</h2>
      <p><a href="/docs/setup/">Install Cost Lens</a> on each Mac. Enable weekly checks and sign in to Codex with the same ChatGPT account and workspace. With different Apple Accounts, use code pairing or Google sync. Review <a href="/docs/privacy/">what sync shares</a> before connecting.</p>

      <h2 id="icloud">Connect automatically with iCloud Drive</h2>
      <p>Use the same Apple Account with iCloud Drive enabled on each Mac. Open the signed Cost Lens app, version 0.17.0 or later. A fresh install checks your Codex workspace and connects automatically. No code or primary Mac is needed.</p>
      <p>Set your renewal day and fee once. The most recent edit sets the plan and billing time zone on both Macs. Matching requests count once, even if both Macs recorded them.</p>
      ${screen('icloud', 'Cost Lens showing usage from two Macs with options to edit the plan, sync now or turn off iCloud.', 'Open iCloud sync to see how many Macs have contributed. Sample data shown.', 808, 756)}
      <p><strong>Upgrading?</strong> Your existing choice stays in place. For a local setup, choose <strong>Sync Macs → Sync with iCloud</strong>. Disconnect code pairing before changing methods. Macs already using Google stay in Google mode.</p>
      <p>Cost Lens checks about once a minute while awake. Allow time for iCloud to download files, then choose <strong>Sync now</strong>. Changing the Apple Account or workspace pauses sharing.</p>

      <h2>Pair nearby Macs with a code</h2>
      <p>Choose this option to send records directly between your Macs. Keep both awake on the same Wi-Fi or Ethernet network with Cost Lens running. Allow Local Network access if prompted.</p>
      <ol>
        <li>On both Macs, choose <strong>Sync Macs → Connect with a code</strong>.</li>
        <li>On the Mac that’s awake most often, click <strong>Show code</strong>. This primary Mac supplies the plan and billing time zone.</li>
        <li>On the second Mac, choose <strong>Enter code</strong>, type the six digits and click <strong>Connect</strong>. Keep the code private. It expires after five minutes.</li>
        <li>Open <strong>2 Macs</strong> and check <strong>Last update</strong>. To refresh, choose <strong>Sync now</strong> on the linked Mac.</li>
      </ol>
      ${screen('sync', 'Code pairing controls for showing a code on the primary Mac or entering one on a second Mac.', 'For each additional Mac, choose Show code for another Mac on the primary.', 808, 756)}

      <h2>Use Google across networks</h2>
      <p>This option uses the maintainers’ Firebase service and works when your Macs are awake at different times. <strong>After the first successful Google sync, that Mac can’t switch back to local use or code pairing.</strong> You can still pause, sign out or delete shared data.</p>
      <ol>
        <li>In the signed download, choose <strong>Sync Macs → Continue with Google</strong>. If already paired, <a href="${source}/docs/sync.md#moving-from-code-pairing">move linked Macs first</a>.</li>
        <li>Review the sharing details and choose <strong>Sign in with Google</strong>. Wait for <strong>This Mac is ready</strong>. Use the same Google account on your other Macs.</li>
        <li>On the first Mac, choose <strong>Google sync → Sync now</strong>. Check the Mac count and <strong>Last synced</strong>.</li>
      </ol>

      <h2>Check a missing Mac</h2>
      <p>Confirm the workspace and weekly setting on both Macs. For code pairing, wake the primary and check Local Network access. For Google, sync first on the Mac with new records, then on the other Mac. <a href="${source}/docs/sync.md#troubleshooting">Troubleshoot or disconnect a Mac</a>.</p>
    `,
  },
  {
    slug: 'integrations',
    title: 'Optional integrations',
    intro: 'Add a local record of weekly resets, track new Hermes requests or check OpenClaw usage on Telegram. Each has its own setup.',
    body: `
      <h2 id="resets">Reset history and alerts</h2>
      <p>The main app shows the scheduled reset. To keep a history, <a href="${source}/reset-history/README.md#install-or-update-locally">install the separate reset companion</a> on each Mac you want to track. It requires the signed app, weekly checks and the developer tools listed in the guide.</p>
      <p>Open <strong>Reset history</strong> from the menu or dashboard. Use <strong>Next scheduled reset</strong> for planning. <strong>Next possible reset</strong> is an unconfirmed estimate. Hover over an observed refill to see the interval between readings.</p>
      ${screen('reset-history', 'The reset dashboard distinguishes possible and scheduled dates above the weekly balance chart.', 'Sample history. Arrows mark observed refills. A dashed bar means no reading that day.')}
      <p>History stays on that Mac. Alerts start off. You can enable <a href="${source}/reset-history/README.md#early-alerts">local alerts or alerts with a public feed lookup</a> after a confirmed early refill. Cost Lens can’t buy or spend saved resets.</p>

      <h2>Hermes Agent</h2>
      <p>Use the same macOS login for Hermes and Cost Lens. The plug-in records new direct requests through the <strong>openai-codex</strong> provider. It can’t verify which ChatGPT subscription was used, so keep one subscription per login.</p>
      <ol>
        <li>Choose <strong>Open dashboard → Hermes &amp; OpenClaw → Hermes on this Mac</strong>.</li>
        <li>Follow the <a href="${source}/hermes/README.md">plug-in instructions for your Hermes profile</a> to copy and enable it. Restart Hermes and its gateway after active tasks finish.</li>
        <li>After your next eligible request, refresh and check <strong>All chats → Including other activity → Hermes</strong>. This amount contributes to the main estimate.</li>
      </ol>

      <h2>OpenClaw on Telegram</h2>
      <p>On the Mac running the OpenClaw gateway, open <strong>Hermes &amp; OpenClaw</strong> and enable <strong>Track Telegram usage on this Mac</strong>. After an exchange, select <strong>Today → Refresh today</strong>. No plug-in is required.</p>
      ${screen('openclaw', 'Daily OpenClaw token counts and estimated costs with the Hermes amount shown separately.', 'Sample Telegram usage. OpenClaw estimates stay separate because some activity may already appear in Codex.')}
      <p>OpenRouter requests are excluded. Sharing starts off for both integrations. To view estimates on another Mac, enable sharing for that integration on the Mac running it. <a href="${source}/docs/openclaw.md">Check gateway setup and troubleshooting</a>.</p>
    `,
  },
  {
    slug: 'privacy',
    title: 'Privacy and controls',
    intro: 'Cost Lens calculates estimates on your Mac. You control account checks, syncing, software updates and optional analytics separately.',
    body: `
      <h2>Work from local records</h2>
      <p>For local use, choose <strong>Turn off iCloud on this Mac</strong> if shown, then <strong>Use this Mac only</strong>. For local records alone, turn off weekly checks in plan settings and <strong>Automatic updates</strong> under the version number. Turn off <strong>Share app usage</strong> if available and leave optional integrations off.</p>
      <p>Turning off weekly checks clears local account history and pauses sync. Without account verification, usage from different accounts sharing the same Mac folders can appear together.</p>

      <h2>What stays on this Mac?</h2>
      <p>Cost Lens uses local session records to group work. It excludes project names, folder paths, chat titles, search terms, prompts and replies from sync and analytics. The app reads only the invoice or chat export you select. It processes that file locally and leaves the original in place.</p>

      <h2>What connects to the internet?</h2>
      <ul>
        <li><strong>Account checks.</strong> Your installed Codex client requests identity, limits and daily token totals from OpenAI. Each Mac keeps its own account totals and estimates derived from them.</li>
        <li><strong>Updates.</strong> The signed app checks GitHub for releases. GitHub receives connection information such as your IP address. Update requests exclude your usage records and account credentials.</li>
        <li><strong>Optional analytics.</strong> On a new installation, Cost Lens checks the Mac’s Region setting locally at launch. Sharing starts off for Europe, including the UK, Switzerland and EU regions. It starts on everywhere else, including when the region is unknown. This check uses no location services or network requests. A saved choice overrides the default even if you change regions. When enabled, Google Analytics receives feature and connection events, device details, approximate region and an app instance identifier. Change <strong>Share app usage</strong> during setup or click the shield below the version in the dashboard sidebar.</li>
      </ul>

      <h2>What changes when I sync?</h2>
      <p>All <a href="/docs/sync/">sync methods</a> share your plan, billing time zone, device identifiers and usage records. Records can include hashed request identifiers, times, model, source, token counts, speed, effort and tool categories. Codex credentials, original logs, invoices and chat exports stay out of sync.</p>
      <p>On a new installation with iCloud Drive, sharing starts automatically once your Codex workspace is verified. Each Mac saves its own records in a private Cost Lens container in iCloud. Hermes and OpenClaw records stay out of iCloud sync.</p>
      <p>Code pairing sends records directly between your Macs. Google sync stores shared records in the maintainers’ Firebase project. After your first successful Google sync, that Mac stays in Google mode. Sharing Hermes or OpenClaw usage requires a separate choice for each.</p>

      <h2>Stop sharing</h2>
      <p>Choose <strong>iCloud sync → Turn off iCloud on this Mac</strong> to stop future sharing. Earlier copies stay in iCloud. For code pairing, remove the linked Mac from the primary and disconnect on the linked Mac. For Google, <strong>Sign out</strong> disconnects this Mac and leaves the cloud copy in place. <strong>Delete synced data</strong> removes the shared plan and usage for <strong>every Mac in the workspace</strong>. Devices can retain earlier local copies.</p>
      <p>Read the <a href="${source}/docs/coverage.md#privacy">full app privacy details</a> and <a href="${source}/docs/sync.md#disconnect-a-mac">disconnection instructions</a>.</p>

      <h2 id="contact-data">When you contact us</h2>
      <p>The <a href="/#contact">website contact form</a> sends your email address and message through Vercel to our AgentMail inbox so we can reply. We keep your message in our mailbox and temporarily use your IP address to limit spam. The form doesn’t attach app data or logs. Please leave out private chat text, invoices, pairing codes and passwords.</p>

      <h2 id="website-analytics">Website analytics</h2>
      <p>Website analytics are optional and start off. If you allow them, Google Analytics for Firebase uses first-party cookies and receives information about pages viewed, visits, approximate location, device and referral source, download link clicks, navigation clicks and successful contact form submissions. We exclude form contents, email addresses, app usage records and advertising personalization. Change your choice at any time using <strong>Analytics settings</strong> in the footer. Declining analytics does not affect the website or installer.</p>
      <p>A download click records that a visitor selected an installer link. GitHub serves the DMG and separately reports release asset downloads. App launches are measured only when app usage sharing is on. See <a href="https://policies.google.com/privacy">Google’s privacy policy</a>.</p>
    `,
  },
]
