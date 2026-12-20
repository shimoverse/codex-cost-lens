import { icon } from './icons.mjs'

const bar = 'https://github.com/steipete/CodexBar/blob/v0.87.0'
const burn = 'https://github.com/getagentseal/codeburn/blob/desktop-v0.9.29'
const products = [
  { name: 'Cost Lens', links: [
    ['Dashboard', '/docs/dashboard/'], ['Estimates', '/docs/estimates/'], ['Mac pairing', '/docs/sync/']
  ] },
  { name: 'ChatGPT', links: [
    ['Personal plan usage and Top chats', 'https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan'],
    ['Chat exports', 'https://help.openai.com/en/articles/7260999-exporting-your-chatgpt-history-and-data']
  ] },
  { name: 'CodexBar', links: [
    ['v0.87.0 · Codex', `${bar}/docs/codex.md`], ['Reporting periods', `${bar}/docs/cost-reporting-periods.md`],
    ['iCloud sync', `${bar}/docs/configuration.md#icloud-sync`]
  ] },
  { name: 'ccusage', links: [
    ['v20.1.3 · Codex reports', 'https://github.com/ccusage/ccusage/blob/v20.1.3/docs/guide/codex/index.md']
  ] },
  { name: 'CodeBurn', links: [
    ['Desktop v0.9.29', 'https://github.com/getagentseal/codeburn/tree/desktop-v0.9.29'],
    ['Plans', `${burn}/docs/plans-and-quota.md`], ['Codex', `${burn}/docs/providers/codex.md`],
    ['Paired devices', `${burn}/README.md#L492-L494`]
  ] }
]

// Explicit verdicts keep a missing entry from silently turning into a cross.
const features = [
  ['Plan fee vs. API cost this billing cycle', [true, false, false, false, true]],
  ['Average cost by reasoning effort',         [true, false, false, false, false]],
  ['Cost by project',                          [true, false, true,  false, true]],
  ['Standard vs. Fast for the same work',      [true, false, false, true,  false]],
  ['Cost estimates from ChatGPT exports',      [true, false, false, false, false]],
  ['Local Mac pairing by code',                [true, false, false, false, true]],
  ['Google sync across networks',              [true, false, false, false, false]]
]
for (const [label, cells] of features) {
  if (cells.length !== products.length || !cells[0] || cells.every(Boolean) ||
      Array.from(cells).some(value => typeof value !== 'boolean')) {
    throw new Error(`Check comparison row: ${label}`)
  }
}

function mark(supported) {
  const status = supported ? 'Supported' : 'Not documented'
  return `<span class="verdict" role="img" aria-label="${status}">${icon(supported ? 'check' : 'close')}</span>`
}

export const comparison = `<section class="wrap section comparison" id="compare" aria-labelledby="compare-title">
  <h2 id="compare-title">Why choose Cost&nbsp;Lens?</h2>
  <label class="compare-picker">Compare with
    <select aria-controls="compare-table">
      ${products.slice(1).map(({name}) => `<option>${name}</option>`).join('')}
    </select>
  </label>
  <div class="compare-scroll">
    <table id="compare-table" aria-labelledby="compare-title" aria-describedby="compare-key">
      <thead><tr>
        <th scope="col">Features</th>
        ${products.map(({name}, n) => `<th scope="col">${n === 0 ? icon('orbit') : ''}${name}</th>`).join('')}
      </tr></thead>
      <tbody>
        ${features.map(([label, cells]) => `<tr>
          <th scope="row">${label}</th>
          ${cells.map(value => `<td>${mark(value)}</td>`).join('')}
        </tr>`).join('')}
      </tbody>
    </table>
  </div>
  <p class="compare-key" id="compare-key">
    <span>${icon('check')} Supported</span><span>${icon('close')} Not documented</span>
  </p>
  <details>
    <summary>Sources and scope ${icon('plus')}</summary>
    <p>Reviewed <time datetime="2026-12-19">December 19, 2026</time>. We compared selected Cost Lens features with ChatGPT personal plans and three open-source Codex trackers with over 10,000 GitHub stars each. A cross means we found no documented way to do that specific task in the version reviewed.</p>
    <p>Cost Lens uses your saved fee and renewal day to compare your plan with estimated API costs. Your bill may differ. Export estimates cover visible chat text. Standard vs. Fast compares the same recorded work at both rates.</p>
    <p>Combine eligible usage from up to six Macs, even with different Apple Accounts. Pair nearby Macs with a code or sign in to Google on each Mac to sync through Firebase. Project names and chat titles stay local.</p>
    <p>ChatGPT’s Top chats shows lifetime credits where available. CodexBar supports iCloud snapshots and comparisons over SSH. CodeBurn supports custom plans and paired devices. ccusage can price the same work at Standard and Fast rates in separate reports.</p>
    <dl>${products.map(({name, links}) => `<div><dt>${name}</dt><dd>${links.map(([label, url]) => `<a href="${url}">${label}</a>`).join('')}</dd></div>`).join('')}</dl>
  </details>
</section>`
