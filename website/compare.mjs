import { icon } from './icons.mjs'

const bar = 'https://github.com/steipete/CodexBar/blob/v0.87.0'
const usage = 'https://github.com/ccusage/ccusage/blob/v20.1.3/docs/guide'
const burn = 'https://github.com/getagentseal/codeburn/blob/desktop-v0.9.29'
const products = [
  {
    name: 'Cost Lens',
    note: 'Compare your plan fee with estimated API costs since renewal. See costs for identifiable local projects and price the same requests at both speeds side by side. ChatGPT export estimates cover visible text. Sync up to six Macs by code or through Firebase with Google sign-in.',
    links: [
      ['v0.16.3', 'https://github.com/shimoverse/codex-cost-lens/releases/tag/v0.16.3'],
      ['Dashboard', '/docs/dashboard/'], ['Estimates', '/docs/estimates/'], ['Mac sync', '/docs/sync/']
    ]
  },
  {
    name: 'ChatGPT', scope: 'Personal plans',
    note: 'On personal plans, Top chats can show lifetime credits for recent chats on this device, plus model, effort and speed when available. You can also request a data export.',
    links: [
      ['Personal plan usage and Top chats', 'https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan'],
      ['Chat exports', 'https://help.openai.com/en/articles/7260999-exporting-your-chatgpt-history-and-data']
    ]
  },
  {
    name: 'CodexBar',
    note: 'See project costs, performance by effort and a cost breakdown by the speeds used. Share usage snapshots through iCloud or compare Macs over SSH.',
    links: [
      ['v0.87.0 · Codex', `${bar}/docs/codex.md`], ['Project reports and SSH', `${bar}/docs/cli.md`],
      ['Effort', `${bar}/Sources/CodexBar/SpendDashboard/SpendSessionPerformanceView.swift#L136-L174`],
      ['Speed breakdown', `${bar}/Sources/CodexBar/Menu/CostHistoryChartMenuView.swift#L1009-L1020`],
      ['iCloud sync', `${bar}/docs/configuration.md#icloud-sync`]
    ]
  },
  {
    name: 'ccusage',
    note: 'Run two reports on the same Codex logs, one at Standard rates and one at Fast rates. Codex reports group costs by date or session. The project grouping option applies to Claude Code.',
    links: [
      ['v20.1.3 · Codex reports', `${usage}/codex/index.md`], ['Speed pricing', `${usage}/codex/index.md#speed-pricing`],
      ['Project options', `${usage}/cli-options.md#claude-project-options`]
    ]
  },
  {
    name: 'CodeBurn',
    note: 'Set a custom monthly plan and reset day to compare the fee with estimated API costs. See project costs and each session’s recorded effort. Pair devices locally by PIN or send usage to a team server.',
    links: [
      ['Desktop v0.9.29', 'https://github.com/getagentseal/codeburn/tree/desktop-v0.9.29'],
      ['Plans', `${burn}/docs/plans-and-quota.md`], ['Billing cycle', `${burn}/src/plan-usage.ts#L217-L269`],
      ['Projects', `${burn}/docs/how-it-works.md#per-tool-data-locations-and-parsing`],
      ['Effort', `${burn}/docs/providers/codex.md#recorded-effort`],
      ['Local pairing', `${burn}/docs/web.md#combine-usage-across-your-devices`], ['Team sync', `${burn}/docs/sync/README.md`]
    ]
  }
]

// Each cell records evidence for the exact task. Unknown never means unsupported.
const yes = 'Verified'
const unknown = 'Unconfirmed'
const features = [
  ['Plan fee vs. estimated API cost this cycle', [yes, unknown, unknown, unknown, yes]],
  ['Average request cost by reasoning effort',   [yes, unknown, unknown, unknown, unknown]],
  ['Codex cost by project',                      [yes, unknown, yes,     unknown, yes]],
  ['Standard vs. Fast for the same work',        [yes, unknown, unknown, yes,     unknown]],
  ['Cost estimates from ChatGPT exports',        [yes, unknown, unknown, unknown, unknown]],
  ['Local Mac pairing by code',                  [yes, unknown, unknown, unknown, yes]],
  ['Sync Macs across networks with Google',      [yes, unknown, unknown, unknown, unknown]]
]
for (const [label, cells] of features) {
  if (cells.length !== products.length || cells[0] !== yes || !cells.includes(unknown) ||
      Array.from(cells).some(value => value !== yes && value !== unknown)) {
    throw new Error(`Check comparison row: ${label}`)
  }
}

function mark(status) {
  return `<span class="verdict" role="img" aria-label="${status}" title="${status}">${status === yes ? icon('check') : '—'}</span>`
}

export const comparison = `<section class="wrap section comparison" id="compare" aria-labelledby="compare-title">
  <h2 id="compare-title">Why choose Cost&nbsp;Lens?</h2>
  <label class="compare-picker">Compare with
    <select aria-controls="compare-table">
      ${products.slice(1).map(({name}) => `<option>${name}</option>`).join('')}
    </select>
  </label>
  <div class="compare-scroll">
    <table id="compare-table" aria-labelledby="compare-title">
      <thead><tr>
        <th scope="col">Codex features</th>
        ${products.map(({name, scope}, n) => `<th scope="col">${n === 0 ? icon('orbit') : ''}${name}${scope ? `<small>${scope}</small>` : ''}</th>`).join('')}
      </tr></thead>
      <tbody>
        ${features.map(([label, cells]) => `<tr>
          <th scope="row">${label}</th>
          ${cells.map(value => `<td>${mark(value)}</td>`).join('')}
        </tr>`).join('')}
      </tbody>
    </table>
  </div>
  <details>
    <summary>Sources and scope ${icon('plus')}</summary>
    <p>Reviewed <time datetime="2026-12-19">December 19, 2026</time>. This comparison covers the specific tasks we could verify in OpenAI’s personal plan guides and the linked releases. Other versions and plans may differ.</p>
    <dl>${products.map(({name, note, links}) => `<div>
      <dt>${name}</dt>
      <dd><p>${note}</p>${links.map(([label, url]) => `<a href="${url}">${label}</a>`).join('')}</dd>
    </div>`).join('')}</dl>
  </details>
</section>`
