// node check.mjs [https://production-host/]
import { inbox, messageLimit } from './contact.mjs';
import { readFileSync, readdirSync, statSync } from 'node:fs';

const root = new URL('./public/', import.meta.url);
const origin = new URL(process.argv[2] || 'https://local.invalid').origin;
const installer = 'https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg';
const files = new Map();
const pages = new Map();
const errors = new Set();
const links = [];
let downloads = 0;

for (const path of readdirSync(root, { recursive: true })) {
  const file = new URL(path, root);
  if (path.startsWith('.') || !statSync(file).isFile()) continue;
  const name = '/' + path;
  const content = readFileSync(file);
  files.set(name, content);
  if (name.endsWith('.html')) {
    const html = content.toString().replace(/<!--[\s\S]*?-->/g, '');
    const ids = new Set();
    pages.set(name, ids);
    if (!/<title>[^<]*\S[^<]*<\/title>/i.test(html)) errors.add(`${name} missing title`);
    if (!html.includes('src="/assets/analytics.mjs"') || !html.includes('id="analytics-choice"') ||
        !html.includes('id="analytics-settings"')) errors.add(`${name} missing website analytics choices`);
    let description;
    for (const [, tag, raw] of html.matchAll(/<([a-z][\w-]*)\b((?:"[^"]*"|'[^']*'|[^'">])*)>/gi)) {
      const attrs = Object.fromEntries(Array.from(raw.matchAll(/([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g),
        ([, key, a, b, c]) => [key.toLowerCase(), a ?? b ?? c]));
      if (attrs.id) ids.add(attrs.id);
      if (tag === 'meta' && attrs.name === 'description') description = attrs.content;
      if (tag === 'img' && (!attrs.src || attrs.alt == null)) errors.add(`${name} image missing src or alt`);
      if (attrs.href === installer && (attrs['data-cl-download'] !== 'dmg' || !attrs['data-cl-place'])) {
        errors.add(`${name} missing installer click tracking`);
      }
      for (const attr of ['href', 'src', 'poster']) {
        if (attr in attrs) links.push([name, attrs[attr]]);
      }
      if (attrs.srcset) {
        for (const item of attrs.srcset.split(',')) links.push([name, item.trim().split(/\s/)[0]]);
      }
    }
    if (!description?.trim()) errors.add(`${name} missing description`);
  } else if (name.endsWith('.css')) {
    for (const [, url] of content.toString().matchAll(/url\(\s*['"]?([^'")\s]+)['"]?\s*\)/g)) {
      if (!url.startsWith('#')) links.push([name, url]);
    }
  }
}

if (!pages.has('/index.html')) errors.add('Missing public/index.html');
const home = files.get('/index.html')?.toString() ?? '';
const hero = home.match(/<section class="hero">[\s\S]*?<\/section>/)?.[0] ?? '';
if (!/monthly fee/.test(hero) || !/OpenAI API/.test(hero)) errors.add('Missing plan vs. API comparison');
if (!home.includes('Is Cost Lens completely local?') || !home.includes('Past cycles')) errors.add('Missing privacy or billing FAQ');
if (!home.includes(`href="mailto:${inbox}"`) || !home.includes('action="/api/contact/" method="post"') ||
    !home.includes(`maxlength="${messageLimit}"`)) errors.add('Missing contact address or form');
for (const [path, content] of files) {
  if (content.includes('COST_LENS_CONTACT_KEY') || content.includes('api.agentmail.to')) {
    errors.add(`${path} contains server-only contact code`);
  }
}
const comparison = home.match(/<section [^>]*id="compare"[^>]*>[\s\S]*?<\/section>/)?.[0];
if (!comparison?.includes('Combine usage automatically with iCloud Drive') ||
    !files.get('/docs/sync/index.html')?.toString().includes('/screens/icloud.webp') ||
    !files.get('/docs/privacy/index.html')?.toString().includes('Earlier copies stay in iCloud')) {
  errors.add('Missing iCloud comparison, sample panel or retention guidance');
}
if (!comparison?.includes('id="compare-table"')) errors.add('Missing homepage comparison');
else {
  if (/compare-key|Not documented|i-close|A cross means/i.test(comparison)) errors.add('Remove comparison legend and negative claims');
  for (const [, cell] of comparison.matchAll(/<td>([\s\S]*?)<\/td>/g)) {
    if (!(cell.includes('aria-label="Verified"') && cell.includes('i-check')) &&
        !(cell.includes('aria-label="Unconfirmed"') && cell.includes('—'))) errors.add('Missing comparison evidence label');
  }
}
for (const [name, link] of links) {
  const url = new URL(link, origin + name);
  if (url.href === installer) downloads++;
  else if (/\.dmg$/i.test(url.pathname)) errors.add(`${name} must link to ${installer}`);
  if (url.origin !== origin) continue;
  const path = decodeURIComponent(url.pathname);
  const file = files.has(path) ? path : path.replace(/\/?$/, '/index.html');
  if (!files.has(file) || !link || link === '#') errors.add(`${name} broken link: ${link}`);
  else if (url.hash && pages.has(file) && !pages.get(file).has(decodeURIComponent(url.hash.slice(1)))) {
    errors.add(`${name} missing target: ${link}`);
  }
}
if (!downloads) errors.add('Missing link to latest Cost Lens installer');

if (process.argv[2] && !errors.size) {
  for (const [name, expected] of files) {
    const url = origin + name.replace(/\/index\.html$/, '/');
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(15000) });
      if (!response.ok) errors.add(`${url} HTTP ${response.status}`);
      else if (!expected.equals(Buffer.from(await response.arrayBuffer()))) errors.add(`${url} differs from local build`);
    } catch (error) {
      errors.add(`${url} ${error.message}`);
    }
  }
}

if (errors.size) {
  console.error([...errors].join('\n'));
  process.exitCode = 1;
} else {
  console.log(`Verified ${pages.size} pages, ${links.length} links and ${files.size} files` +
    (process.argv[2] ? ` against ${origin}` : ' locally'));
}
