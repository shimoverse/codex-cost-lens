import { icon } from './icons.mjs'

// Each product supplies its own column, in the order of the row headings below.
const headings = ['Best for', 'Weekly usage', 'Projects &amp; chats', 'Plan &amp; costs', 'Model insights', 'Multiple devices']
const products = [
  {
    name: 'Cost Lens',
    cells: [
      'Tracking Codex costs by billing cycle on Mac',
      'Menu bar balance, next reset and saved resets',
      'Local projects and chats ranked by cost for the selected period',
      'Monthly fee vs. estimated API cost since renewal',
      'Standard and Fast prices side by side for the same work',
      'One estimate across up to six paired Macs'
    ],
    links: [['Dashboard', '/docs/dashboard/'], ['Estimates', '/docs/estimates/'], ['Mac pairing', '/docs/sync/']]
  },
  {
    name: 'ChatGPT',
    cells: [
      'Checking official usage and credits',
      'Remaining allowance and reset times in Settings',
      'Top chats by lifetime credits, when available',
      'Credit balance and history by product',
      'Usage by model, with effort and speed on eligible chats',
      'Shared allowance across devices. Top chats on this device'
    ],
    links: [['Personal plan usage and Top chats', 'https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan']]
  },
  {
    name: 'CodexBar',
    cells: [
      'Monitoring several providers in the Mac menu bar',
      'Session and weekly balances with reset times',
      'Local project, chat and session costs',
      'Daily cost charts and plan usage history',
      'Token and cost totals by model',
      'Device snapshots via iCloud or comparisons over SSH'
    ],
    links: [['v0.87.0 · Codex', 'https://github.com/steipete/CodexBar/blob/v0.87.0/docs/codex.md'],
      ['iCloud sync', 'https://github.com/steipete/CodexBar/blob/v0.87.0/docs/configuration.md#icloud-sync']]
  },
  {
    name: 'ccusage',
    cells: [
      'Automating reports in the terminal',
      'Weekly totals for tokens and estimated cost',
      'Token and cost reports by session',
      'Date-based cost reports with JSON export',
      'Per-model totals with Standard or Fast pricing',
      'Reads multiple log folders on one machine'
    ],
    links: [['v20.1.3 · Codex reports', 'https://github.com/ccusage/ccusage/blob/v20.1.3/docs/guide/codex/index.md']]
  },
  {
    name: 'CodeBurn',
    cells: [
      'Finding costly tasks across coding tools',
      'Quota used and time to reset by provider',
      'Costs by project, branch, session and turn',
      'Custom monthly plans and overage tracking',
      'Compare models by cost per call and retry rate',
      'Optional uploads to a team server'
    ],
    links: [['Desktop v0.9.29', 'https://github.com/getagentseal/codeburn/tree/desktop-v0.9.29'],
      ['Plans and quotas', 'https://github.com/getagentseal/codeburn/blob/desktop-v0.9.29/docs/plans-and-quota.md'],
      ['Team sync', 'https://github.com/getagentseal/codeburn/blob/desktop-v0.9.29/docs/sync/README.md']]
  }
]
for (const product of products) {
  if (product.cells.length !== headings.length || !product.cells.every(Boolean) || !product.links.length) {
    throw new Error(`Incomplete comparison for ${product.name}`)
  }
}

export const comparison = `<section class="wrap section comparison" id="compare" aria-labelledby="compare-title">
  <h2 id="compare-title">How Cost&nbsp;Lens compares</h2>
  <p class="compare-intro">What would your work cost at API rates? Compare the estimate with your monthly fee and see which local chats contributed most.</p>
  <label class="compare-picker">Compare with
    <select aria-controls="compare-table">
      ${products.slice(1).map(({name}) => `<option>${name}</option>`).join('')}
    </select>
  </label>
  <div class="compare-scroll">
    <table id="compare-table" role="table" aria-labelledby="compare-title">
      <thead role="rowgroup"><tr role="row">
        <th scope="col" role="columnheader">Codex insights</th>
        ${products.map(({name}, n) => `<th scope="col" role="columnheader">${n === 0 ? icon('orbit') : ''}${name}</th>`).join('')}
      </tr></thead>
      <tbody role="rowgroup">
        ${headings.map((heading, index) => `<tr role="row">
          <th scope="row" role="rowheader">${heading}</th>
          ${products.map(({cells}) => `<td role="cell">${cells[index]}</td>`).join('')}
        </tr>`).join('')}
      </tbody>
    </table>
  </div>
  <p class="compare-note">The ChatGPT column covers personal plans. Limits vary by account. Cost Lens shows estimated API costs. Your actual bill may differ.</p>
  <details>
    <summary>Sources and scope ${icon('plus')}</summary>
    <p>Reviewed <time datetime="2026-12-19">December 19, 2026</time>. We compared Codex features in ChatGPT and three open-source trackers with over 10,000 GitHub stars each. The table highlights selected features from each tool’s documentation.</p>
    <p>Cost Lens combines eligible usage across Macs. Project names and chat titles stay on each Mac. ChatGPT’s Top chats shows lifetime totals for recent chats on this device, even when you select a shorter period.</p>
    <dl>${products.map(({name, links}) => `<div><dt>${name}</dt><dd>${links.map(([label, url]) => `<a href="${url}">${label}</a>`).join('')}</dd></div>`).join('')}</dl>
  </details>
</section>`
