// This Google tag belongs to the Cost Lens Firebase web data stream.
const production = 'https://getcostlens.vercel.app';
const measurementId = 'G-7LBSB2P13T';
const installer = 'https://github.com/shimoverse/codex-cost-lens/releases/latest/download/Cost-Lens.dmg';
const preferenceKey = 'cost-lens.analytics.v1';
const placements = new Set(['navigation', 'hero', 'footer', 'demo', 'features', 'faq', 'contact', 'end', 'guide']);
const actions = new Set(['app_tour', 'compare', 'documentation', 'faq', 'contact', 'github',
  'releases', 'installation_guide', 'demo_dashboard', 'email_contact', 'privacy', 'feature_guide']);
const advertisingDenied = { ad_storage: 'denied', ad_user_data: 'denied', ad_personalization: 'denied' };

export function pageLocation(canonical, current) {
  const page = new URL(canonical);
  page.search = '';
  page.hash = '';
  // Keep short campaign codes for acquisition reporting. Do not transmit other query values.
  for (const field of ['utm_source', 'utm_medium', 'utm_campaign']) {
    const value = new URL(current).searchParams.get(field);
    if (value && /^[a-z0-9_-]{1,64}$/i.test(value)) page.searchParams.set(field, value);
  }
  return page.href;
}

export function pageReferrer(referrer) {
  try {
    const url = new URL(referrer);
    return url.protocol === 'https:' || url.protocol === 'http:' ? url.origin + '/' : '';
  } catch { return ''; }
}

export function actionFor(element) {
  const { clDownload, clCta, clPlace } = element.dataset;
  if (!placements.has(clPlace)) return null;
  if (clDownload === 'dmg' && element.href === installer) {
    return ['cl_download_click', { placement: clPlace, file_name: 'Cost-Lens.dmg' }];
  }
  if (actions.has(clCta)) return ['cl_cta_click', { cta_name: clCta, placement: clPlace }];
  return null;
}

export function installAnalytics(win, doc) {
  // Preview deployments, localhost and source builds never send production events.
  if (win.location.origin !== production) return;
  const panel = doc.querySelector('#analytics-choice');
  const settings = doc.querySelector('#analytics-settings');
  const allow = panel.querySelector('[data-analytics-choice="allow"]');
  const decline = panel.querySelector('[data-analytics-choice="decline"]');
  const canonical = doc.querySelector('link[rel="canonical"]').href;
  let preference = null;
  try { preference = win.localStorage.getItem(preferenceKey); } catch { /* choice works for this page */ }
  let enabled = false;
  let loaded = false;
  let openedFromSettings = false;
  let tag;
  const page = {
    page_location: pageLocation(canonical, win.location.href),
    page_referrer: pageReferrer(doc.referrer),
    page_title: doc.title,
  };
  if (new URL(win.location.href).searchParams.get('analytics_debug') === '1') page.debug_mode = true;
  const collection = {
    ...page, send_page_view: false, allow_google_signals: false, allow_ad_personalization_signals: false,
  };
  const allowed = { ...advertisingDenied, analytics_storage: 'granted' };

  function track(event, parameters = {}) {
    if (enabled) tag('event', event, { ...page, ...parameters, send_to: measurementId });
  }

  function enable() {
    if (enabled) return;
    win['ga-disable-' + measurementId] = false;
    if (!loaded) {
      win.dataLayer = win.dataLayer || [];
      win.gtag = function gtag() { win.dataLayer.push(arguments); };
      tag = win.gtag;
      // Basic consent: the tag is only initialized after an affirmative choice.
      tag('consent', 'default', allowed);
      // Set these before config, including for automatic engagement events.
      tag('set', collection);
      tag('js', new Date());
    } else {
      tag('consent', 'update', allowed);
    }
    tag('config', measurementId, collection);
    enabled = true;
    track('page_view');
    if (!loaded) {
      const script = doc.createElement('script');
      script.async = true;
      script.src = 'https://www.googletagmanager.com/gtag/js?id=' + measurementId;
      doc.head.append(script);
      loaded = true;
    }
  }

  function disable() {
    enabled = false;
    win['ga-disable-' + measurementId] = true;
    if (loaded) tag('consent', 'update', { ...advertisingDenied, analytics_storage: 'denied' });
    // Remove the first-party cookies used by this specific Analytics stream.
    for (const name of ['_ga', '_ga_' + measurementId.slice(2)]) {
      doc.cookie = `${name}=; Max-Age=0; Path=/; Secure; SameSite=Lax`;
      doc.cookie = `${name}=; Max-Age=0; Path=/; Domain=${win.location.hostname}; Secure; SameSite=Lax`;
    }
  }

  function choose(value) {
    try { win.localStorage.setItem(preferenceKey, value); } catch { /* do not block the site */ }
    if (value === 'allow') enable(); else disable();
    panel.hidden = true;
    settings.setAttribute('aria-expanded', 'false');
    if (openedFromSettings) settings.focus({ preventScroll: true });
    openedFromSettings = false;
  }

  settings.hidden = false;
  settings.addEventListener('click', () => {
    panel.hidden = !panel.hidden;
    settings.setAttribute('aria-expanded', String(!panel.hidden));
    openedFromSettings = !panel.hidden;
    if (openedFromSettings) allow.focus();
  });
  allow.addEventListener('click', () => choose('allow'));
  decline.addEventListener('click', () => choose('decline'));
  if (preference === 'allow') enable();
  else if (preference !== 'decline') {
    panel.hidden = false;
    settings.setAttribute('aria-expanded', 'true');
  }

  function trackAction(event) {
    if (!enabled || event.isTrusted === false || (event.type === 'auxclick' && event.button !== 1)) return;
    const target = event.target.closest?.('[data-cl-download], [data-cl-cta]');
    const action = target && actionFor(target);
    if (action) track(...action);
  }
  // Allow navigation and download to proceed even if the tag is unavailable.
  doc.addEventListener('click', trackAction, true);
  doc.addEventListener('auxclick', trackAction, true);
  doc.addEventListener('costlens:contact-sent', () => track('cl_contact_sent'));
}

if (typeof window !== 'undefined' && typeof document !== 'undefined') installAnalytics(window, document);
