import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { icon as i } from './icons.mjs'
import { guides } from './guides.mjs'
import { comparison } from './compare.mjs'
import { inbox, site as origin, messageLimit } from './contact.mjs'

process.chdir(fileURLToPath(new URL('.', import.meta.url)))
const repo = 'https://github.com/shimoverse/codex-cost-lens'
const release = repo + '/releases/latest'
const dmg = release + '/download/Cost-Lens.dmg'
const routes = []
const escape = str => str.replaceAll('&', '&amp;').replaceAll('"','&quot;').replaceAll('<','&lt;')
const brand = `<a class="brand" href="/"><img width="46" height="46" src="/assets/icon.png" alt="">Cost Lens</a>`
const download = placement => `<a class="primary" href="${dmg}" data-cl-download="dmg" data-cl-place="${placement}">${i('apple')}Download for Mac</a>`
const nav = `<header class="wrap">
  ${brand}
  <nav aria-label="Main" id="nav">
    <a href="/#tour" data-cl-cta="app_tour" data-cl-place="navigation">App tour</a><a href="/#compare" data-cl-cta="compare" data-cl-place="navigation">Compare</a><a href="/docs/" data-cl-cta="documentation" data-cl-place="navigation">Docs</a><a href="/#faq" data-cl-cta="faq" data-cl-place="navigation">FAQ</a><a href="/#contact" data-cl-cta="contact" data-cl-place="navigation">Contact</a>
    <a href="${repo}" data-cl-cta="github" data-cl-place="navigation">GitHub ${i('external')}</a>
  </nav>
  <a class="small-download" href="${dmg}" data-cl-download="dmg" data-cl-place="navigation">${i('download')}Download</a>
  <button id="menu" aria-label="Navigation" aria-expanded="false" aria-controls="nav">${i('menu')}${i('close')}</button>
</header>`
const footer = `<footer class="wrap">
  <div>${brand}<p>Independent, open-source software. Unaffiliated with OpenAI.</p></div>
  <nav aria-label="More"><a href="/docs/" data-cl-cta="documentation" data-cl-place="footer">Documentation</a><a href="/docs/privacy/" data-cl-cta="privacy" data-cl-place="footer">Privacy</a>
  <a href="${release}" data-cl-cta="releases" data-cl-place="footer">Releases</a><a href="/#contact" data-cl-cta="contact" data-cl-place="footer">Contact us</a><a href="${repo}" data-cl-cta="github" data-cl-place="footer">GitHub ${i('external')}</a>
  <button id="analytics-settings" aria-controls="analytics-choice" aria-expanded="false" hidden>Analytics settings</button></nav>
</footer>
<section id="analytics-choice" aria-label="Optional website analytics" hidden>
  <p>Help improve Cost Lens by sharing website visits and clicks with Google Analytics. <a href="/docs/privacy/#website-analytics">Privacy details</a></p>
  <div><button type="button" data-analytics-choice="decline">No thanks</button><button type="button" data-analytics-choice="allow">Allow analytics</button></div>
</section>
<dialog aria-label="Screenshot viewer">
  <form method="dialog"><button type="button" class="scale">Zoom in</button><button aria-label="Close screenshot">${i('close')}</button></form>
  <div class="viewport"><button class="large-shot" aria-label="Zoom screenshot" aria-pressed="false"><img src="/assets/icon.png" alt=""></button></div>
  <p></p>
</dialog>`

function page(path, title, description, content) {
  const url = origin + path
  routes.push(url)
  const home = path === '/'
  mkdirSync('public' + path, { recursive: true })
  writeFileSync('public' + path + 'index.html', `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${escape(title)}</title>
  <meta name="description" content="${escape(description)}">
  <meta name="theme-color" content="#050e23">
  <link rel="canonical" href="${url}">
  <meta property="og:type" content="website">
  <meta property="og:title" content="${escape(title)}">
  <meta property="og:description" content="${escape(description)}">
  <meta property="og:image" content="${origin}/assets/share.jpg">
  <meta property="og:url" content="${url}">
  <meta name="twitter:card" content="summary_large_image">
  <link rel="icon" href="/assets/icon.png">
  <link rel="apple-touch-icon" href="/assets/icon.png">
  <link rel="preload" href="/assets/inter.woff2" as="font" type="font/woff2" crossorigin>
  ${home ? '<link rel="preload" href="/assets/aurora.webp" as="image">' : ''}
  <link rel="stylesheet" href="/assets/site.css">
  <script src="/assets/site.js" defer></script>
  <script src="/assets/analytics.mjs" type="module"></script>
</head>
<body class="${home?'home':'manual'}">
<a class="skip" href="#main">Skip to content</a>
${nav}
<main id="main">${content}</main>
${footer}
</body>
</html>
`)
}

const demo = `<div class="demo" role="group" aria-label="Interactive menu bar preview with sample data">
  <div class="menubar">
    <button id="toggle" aria-expanded="true" aria-controls="panel" aria-label="Toggle menu bar preview, 65% left">${i('orbit')}65%</button>
    ${i('battery')}${i('wifi')}${i('controls')}<span>Sat Dec 12 &nbsp; 2:20 PM</span>
  </div>
  <div id="panel">
    <div class="app-head"><strong>${i('orbit')}ChatGPT Cost Lens</strong>
      <a href="/docs/sync/">Sync Macs</a><a href="/docs/setup/#plan">Edit plan</a>
    </div>
    <div class="quota">
      <div><strong>${i('calendar')}Weekly Codex allowance</strong><b>65% left</b></div>
      <div class="meter"></div>
      <div><span>Resets Dec 15 at 2:20 PM</span><a href="https://chatgpt.com/settings/usage">View in ChatGPT ${i('external')}</a></div>
      <div class="saved"><strong>${i('history')}Saved resets</strong><span>2 available</span></div>
      <small>Next expiry Dec 22 at 2:20 PM</small>
    </div>
    <div class="period" role="group" aria-label="Sample cost period">
      <button aria-pressed="true" data-range="Nov 22 – Dec 12" data-cost="≈$42.60">This cycle</button>
      <button aria-pressed="false" data-range="Dec 12" data-cost="$1.06">Today</button>
      <button aria-pressed="false" data-range="Nov 13 – Dec 12" data-cost="≈$54.24">Last 30 days</button>
    </div>
    <div class="total" aria-live="polite" aria-atomic="true">
      <div><strong>Estimate at OpenAI API rates</strong><span>Nov 22 – Dec 12</span></div>
      <b>≈$42.60</b>
    </div>
    <a class="open" href="#tour" data-cl-cta="demo_dashboard" data-cl-place="demo">${i('chart')}Open dashboard ${i('arrow')}</a>
  </div>
  <span class="demo-label">Interactive preview &nbsp;·&nbsp; Sample data</span>
</div>`

const screens = [
  ['chart','Daily costs','daily-models','Daily costs by model with a spike on December 7', 'Pick a day to see which models drove the spike, how many tokens you used and what that work would cost at API rates.','dashboard'],
  ['chats','Projects & chats','project-chats-dark','Four chats in the Menu Bar project ranked by estimated cost','Find your most expensive local chats, including work by their agents. Reopen a linked chat in ChatGPT or Codex.','dashboard'],
  ['chip','Models & pricing','pricing','Model shares, estimated API costs and the saved plan fee','See which models account for the most usage. Compare the estimate for your billing cycle with the monthly fee you entered.','estimates'],
  ['history','Reset history','reset-history-dark','Daily balances with two observed refills and the next scheduled reset','Compare scheduled resets with observed refills. This view and early alerts need the optional companion on each Mac.','integrations/#resets']
]
const tour = `<section id="tour" class="wrap section">
  <h2>Inside Cost Lens</h2>
  <div class="choices" role="group" aria-label="Dashboard views">
    ${screens.map(([glyph,name],n)=>`<button aria-pressed="${n===0}" aria-controls="screen-${n}">${i(glyph)}${name}</button>`).join('')}
  </div>
  <div aria-live="polite">
  ${screens.map(([,name,file,alt,caption,guide],n)=>`<figure id="screen-${n}" ${n?'hidden':''}>
    <figcaption>${caption} <a href="/docs/${guide}${guide.includes('#')?'':'/'}">Read guide ${i('arrow')}</a></figcaption>
    <a class="shot" href="/screens/${file}.webp" aria-label="Enlarge ${escape(name)} screenshot">
      <img loading="lazy" width="1960" height="1300" src="/screens/${file}.webp" alt="${escape(alt)}">
      <span>${i('zoom')}</span>
    </a>
  </figure>`).join('')}
  </div>
  <p class="sample">Mac app screenshots with sample data</p>
</section>`

const features = [
  ['lock', 'Calculated on your Mac', 'Cost Lens never syncs your prompts, replies or project names. You can turn off usage sharing in the dashboard.', 'privacy','Privacy details'],
  ['sync', 'Up to six Macs', 'Open Cost Lens on each Mac to combine usage automatically with iCloud Drive. For different Apple Accounts, use a code or Google.', 'sync','Compare sync options'],
  ['chip', 'Track agent usage', 'Include direct Hermes requests with a plug-in. See OpenClaw usage from Telegram separately.', 'integrations','Set up integrations']
]
const faq = [
  ['Is Cost Lens free?', `Yes. It’s free and <a href="${repo}">open source</a>. You don’t need an API key or a GitHub account. Your ChatGPT subscription is separate.`],
  ['How do I know if my subscription is worth keeping?', `<a href="/docs/setup/#plan">Enter your monthly fee and renewal day</a>, then choose a full month under <strong>Past cycles</strong>. If the API estimate is $42.60 and your plan costs $20, your fee is $22.60 lower for that month. If the estimate is lower, consider how much you use the other features in your plan before switching.`],
  ['Will I be charged for the usage I see?', `Cost Lens doesn’t bill you or run your work again. It uses OpenAI API rates to estimate the cost of your recorded work. Missing records can affect the total. <a href="/docs/estimates/">How estimates work</a>`],
  ['Is Cost Lens completely local?', `Cost estimates run on your Mac. The live weekly balance connects to OpenAI, and update checks connect to GitHub. On a new Mac with iCloud Drive, eligible usage syncs automatically. To work offline, turn off iCloud sync in Cost Lens, choose <strong>Use this Mac only</strong> during setup, turn off weekly checks and automatic updates, turn off <strong>Share app usage</strong> if available, and leave sync and integrations off. <a href="/docs/privacy/">Privacy settings</a>`],
  ['How do I connect a second Mac?', 'Open Cost Lens on both Macs with iCloud Drive enabled, using the same Apple Account and ChatGPT workspace in Codex. Fresh installs connect automatically. Existing setups keep their sync choice. <a href="/docs/sync/#icloud">Check your connection</a>'],
  ['Which Macs can run Cost Lens?', `You need Apple silicon and macOS 26 or later. For a live weekly balance, sign in to <a href="/docs/setup/">Codex on your Mac</a> with a ChatGPT account that reports a weekly limit.`],
  ['Does it include ChatGPT on my phone or in a browser?', `That activity can count toward your weekly balance and daily account totals. Those totals don’t identify individual chats. You can <a href="/docs/estimates/#exports">estimate the visible text in a ChatGPT export</a> separately on your Mac.`]
]

const contact = `<section id="contact" class="wrap contact" aria-labelledby="contact-heading">
  <div>
    <h2 id="contact-heading">Contact us</h2>
    <p>Ask a question, report a bug or suggest a feature.</p>
    <a class="email" href="mailto:${inbox}" data-cl-cta="email_contact" data-cl-place="contact">${inbox}</a>
  </div>
  <form id="contact-form" action="/api/contact/" method="post" hidden>
    <label for="reply-email">Your email</label>
    <input id="reply-email" name="email" type="email" autocomplete="email" maxlength="254" required>
    <label for="message">Message</label>
    <textarea id="message" name="message" rows="4" maxlength="${messageLimit}" aria-describedby="contact-help" required></textarea>
    <div hidden><label>Leave this field empty<input name="website" autocomplete="off" tabindex="-1"></label></div>
    <p id="contact-help">Please leave out chat logs, invoices, keys and pairing codes. <a href="/docs/privacy/#contact-data">How we handle your message</a></p>
    <div class="send"><button class="primary" type="submit">Send message ${i('arrow')}</button>
      <p role="status" aria-live="polite"></p>
    </div>
  </form>
</section>`

page('/', 'Cost Lens for Mac — Track Codex usage and estimated API costs',
  'Is your ChatGPT plan worth keeping? Compare your monthly fee with estimated OpenAI API costs for your Codex work. Check your weekly balance in the Mac menu bar.',
  `<section class="hero">
  <div class="wrap hero-inner">
    <div class="pitch">
      <a class="eyebrow" href="${repo}" data-cl-cta="github" data-cl-place="hero"><span></span> Free &amp; open source</a>
      <h1>Your Codex usage,<br><em>at a glance.</em></h1>
      <p>Is your ChatGPT plan worth keeping? Compare your monthly fee with estimated OpenAI API costs. See costs by project and chat, and check your weekly balance in the Mac menu bar.</p>
      <div class="actions">${download('hero')}<a class="secondary" href="#tour" data-cl-cta="app_tour" data-cl-place="hero">Explore the app ${i('down')}</a></div>
      <p class="spec">macOS 26+ <span>·</span> Apple silicon <span>·</span> Signed &amp; notarized</p>
    </div>
    ${demo}
  </div>
</section>
${tour}
<section class="wrap features" aria-label="More features">
  ${features.map(([glyph,heading,copy,slug,label])=>`<div>${i(glyph)}<h3>${heading}</h3><p>${copy}</p><a href="/docs/${slug}/" data-cl-cta="feature_guide" data-cl-place="features">${label} ${i('arrow')}</a></div>`).join('')}
</section>
${comparison}
<section class="wrap section faq" id="faq">
  <div><h2>Common questions</h2><a href="/docs/" data-cl-cta="documentation" data-cl-place="faq">Browse the docs ${i('arrow')}</a></div>
  <div>${faq.map(([q,a])=>`<details><summary>${q}${i('plus')}</summary><p>${a}</p></details>`).join('')}</div>
</section>
${contact}
<section class="end">
  <img width="92" height="92" src="/assets/icon.png" alt="">
  <h2>Get Cost Lens for Mac</h2><p>Free for Apple silicon Macs with macOS 26 or later.</p>
  <div class="actions">${download('end')}<a class="secondary" href="/docs/setup/" data-cl-cta="installation_guide" data-cl-place="end">Installation guide ${i('arrow')}</a></div>
</section>`)

const chapters = ['mac','chart','chip','sync','plus','lock']
function guideLink(g) { return `/docs/${g.slug}/` }
page('/docs/', 'Documentation — Cost Lens for Mac', 'Install Cost Lens, read your weekly balance, understand API cost estimates and set up optional integrations.',
  `<div class="wrap library">
  <h1>Documentation</h1>
  <p class="intro">Start with one Mac, then explore your usage or connect another device.</p>
  <div class="topics">${guides.map((g,n)=>`<a href="${guideLink(g)}">${i(chapters[n])}<h2>${escape(g.title)} ${i('arrow')}</h2><p>${escape(g.intro)}</p></a>`).join('')}</div>
  <a href="${repo}/issues">Report a problem on GitHub ${i('external')}</a>
</div>`)

guides.forEach((guide,n) => {
  const next = guides[n+1]
  page(guideLink(guide), guide.title + ' — Cost Lens for Mac', guide.intro,
    `<div class="wrap handbook">
    <nav aria-label="User guides"><a href="/docs/">Documentation</a>
      ${guides.map(g=>`<a href="${guideLink(g)}" ${g===guide?'aria-current="page"':''}>${escape(g.title)}</a>`).join('')}
    </nav>
    <article>
      <a href="/docs/" class="back">← Documentation</a>
      <h1>${escape(guide.title)}</h1>
      <p class="intro">${escape(guide.intro)}</p>
      ${guide.body}
      <div class="next">${next?`<a href="${guideLink(next)}">Next · ${escape(next.title)} ${i('arrow')}</a>`:'<a href="/docs/">All guides</a>'}</div>
    </article>
  </div>`)
})
writeFileSync('public/sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${routes.map(url=>`  <url><loc>${url}</loc></url>`).join('\n')}
</urlset>\n`)
writeFileSync('public/robots.txt', `User-agent: *\nAllow: /\nSitemap: ${origin}/sitemap.xml\n`)
