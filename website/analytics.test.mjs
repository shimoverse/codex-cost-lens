import test from 'node:test';
import assert from 'node:assert/strict';
import { actionFor, installAnalytics, pageLocation, pageReferrer } from './public/assets/analytics.mjs';

const origin = 'https://getcostlens.vercel.app';
const dmg = 'https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg';
const download = { href: dmg, dataset: { clDownload: 'dmg', clPlace: 'hero' } };
const compare = { dataset: { clCta: 'compare', clPlace: 'navigation' } };

function setup(url = origin + '/', preference) {
  const handlers = new Map();
  function control() {
    return { hidden: true, addEventListener(name, fn) { this[name] = fn; },
      setAttribute() {}, focus() {} };
  }
  const settings = control();
  const allow = control();
  const decline = control();
  const panel = { hidden: true, querySelector(selector) { return selector.includes('"allow"') ? allow : decline; } };
  const scripts = [];
  const cookies = [];
  const store = new Map();
  if (preference) store.set('cost-lens.analytics.v1', preference);
  const win = { location: new URL(url), localStorage: { getItem: key => store.get(key), setItem: (key, value) => store.set(key, value) } };
  const doc = { title: 'Cost Lens', referrer: 'https://example.org/path?private=value',
    querySelector(selector) {
      if (selector === '#analytics-choice') return panel;
      if (selector === '#analytics-settings') return settings;
      if (selector === 'link[rel="canonical"]') return { href: origin + '/' };
    },
    createElement() { return {}; }, head: { append: script => scripts.push(script) },
    set cookie(value) { cookies.push(value); },
    addEventListener(name, handler) { handlers.set(name, handler); },
  };
  installAnalytics(win, doc);
  return { win, panel, settings, allow, decline, scripts, cookies, store,
    commands: () => (win.dataLayer ?? []).map(args => [...args]),
    trigger(name, target, extras) { handlers.get(name)?.({ type: name, button: 0,
      isTrusted: true, target: { closest: () => target }, ...extras }); },
  };
}

test('production analytics requires affirmative consent and does not block clicks', () => {
  const site = setup();
  assert.equal(site.panel.hidden, false);
  assert.equal(site.scripts.length, 0);
  site.trigger('click', download);
  site.trigger('costlens:contact-sent');
  assert.deepEqual(site.commands(), []);
  site.allow.click();
  assert.equal(site.scripts.length, 1);
  assert.equal(site.panel.hidden, true);
  assert.deepEqual(site.commands()[0].slice(0, 2), ['consent', 'default']);
  assert.equal(site.commands()[0][2].analytics_storage, 'granted');
  assert.equal(site.commands()[1][0], 'set');
  assert.equal(site.commands()[1][1].send_page_view, false);
  const config = site.commands().find(command => command[0] === 'config')[2];
  assert.equal(config.send_page_view, false);
  assert.equal(config.allow_google_signals, false);
  assert.equal(config.allow_ad_personalization_signals, false);
  assert.equal(config.page_referrer, 'https://example.org/');
  site.trigger('click', download);
  site.trigger('auxclick', compare, { button: 1 });
  site.trigger('click', download, { isTrusted: false });
  site.trigger('costlens:contact-sent');
  assert.deepEqual(site.commands().filter(command => command[0] === 'event').map(command => command[1]),
    ['page_view', 'cl_download_click', 'cl_cta_click', 'cl_contact_sent']);
  assert.equal(site.commands().find(command => command[1] === 'cl_download_click')[2].page_location, origin + '/');
  site.settings.click();
  site.decline.click();
  assert.equal(site.win['ga-disable-G-7LBSB2P13T'], true);
  assert.equal(site.cookies.length, 4);
  site.trigger('click', download);
  assert.equal(site.commands().filter(command => command[0] === 'event').length, 4);
});

test('remembered choice, debug mode, and non-production isolation', () => {
  const preview = setup('https://preview.vercel.app/', 'allow');
  assert.equal(preview.scripts.length, 0);
  assert.equal(preview.settings.hidden, true);
  const declined = setup(origin, 'decline');
  assert.equal(declined.panel.hidden, true);
  assert.equal(declined.scripts.length, 0);
  const allowed = setup(origin + '/?analytics_debug=1', 'allow');
  assert.equal(allowed.scripts.length, 1);
  const config = allowed.commands().find(command => command[0] === 'config')[2];
  assert.equal(config.debug_mode, true);
  assert.equal(config.page_location, origin + '/');
  const pageEvent = allowed.commands().find(command => command[0] === 'event');
  assert.equal(pageEvent[2].debug_mode, true);
  assert.equal(pageEvent[2].page_location, origin + '/');
});

test('only allowlisted action and campaign parameters enter Analytics', () => {
  assert.deepEqual(actionFor(download), ['cl_download_click', { placement: 'hero', file_name: 'Cost-Lens.dmg' }]);
  assert.equal(actionFor({ ...download, href: 'https://example.org/private' }), null);
  assert.equal(actionFor({ dataset: { clCta: 'private@example.org', clPlace: 'navigation' } }), null);
  assert.equal(actionFor({ dataset: { clCta: 'github', clPlace: 'private' } }), null);
  assert.equal(pageLocation(origin + '/docs/', origin + '/docs/?utm_source=ben_s_bites&utm_medium=email&utm_campaign=private%40example.org&email=private#anything'),
    origin + '/docs/?utm_source=ben_s_bites&utm_medium=email');
  assert.equal(pageReferrer('https://example.org/a?email=private'), 'https://example.org/');
  assert.equal(pageReferrer('invalid'), '');
});
