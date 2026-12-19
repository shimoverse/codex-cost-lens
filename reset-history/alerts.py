"""One Mac notification per confirmed early refill. Only live account checks qualify."""
import datetime as dt
import email.utils
import json
import subprocess
import time
from xml.etree import ElementTree

from analysis import MARGIN, Reading, changes
from history import DATA, DAY, ROOT, atomic, setting, set_value

APP = ROOT / 'Cost Lens Alerts.app'
FEED = 'https://gpt-resets.com/rss.xml'
STATUS = 'notification-status'


def permission(folder):
    try:
        return (folder / STATUS).read_text().strip()
    except OSError:
        return 'unknown'


def native(action, folder=DATA, message=None):
    # Launch the bundle so macOS uses Cost Lens Alerts' own permission.
    # The prompt is asynchronous and only requested on explicit opt-in.
    payload = folder / 'notification.json'
    try:
        if message:
            atomic(payload, json.dumps(dict(message, expires=time.time()+60)))
        wait = action != 'request'
        atomic(folder / STATUS, 'unknown' if wait else 'pending')
        subprocess.run(['/usr/bin/open', '-n', *(['-g', '-W'] if wait else []),
                        APP, '--args', '--'+action], check=True, timeout=12,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return permission(folder)
    except (OSError, subprocess.SubprocessError):
        return 'failed'
    finally:
        if message:
            payload.unlink(missing_ok=True)


def configure(db, mode, now):
    if mode == 'test':
        if setting(db, 'alerts') not in ('on', 'local'):
            return 'Alerts are off'
        return native('send', message=dict(identifier='test', title='Cost Lens alert test',
                      body='Weekly reset alerts are on. Click to open your reset history.'))
    if mode == 'off':
        set_value(db, 'alerts', 'off')
        set_value(db, 'confirm_from', '')
        return 'Alerts off'
    if setting(db, 'alerts') not in ('on', 'local'):
        set_value(db, 'alerts_since', str(now))
    set_value(db, 'alerts', mode)
    status = native('status')
    return native('request') if status == 'pending' else status


def public_report(data, event, now):
    # Only use allowlisted event types, source and dates. No feed text or
    # supplied links appear in alerts. A banked reset is a separate event.
    if len(data) > 262144 or b'<!DOCTYPE' in data.upper():
        return None
    root = ElementTree.fromstring(data.decode('utf-8'))
    for item in root.findall('./channel/item'):
        if item.findtext('title') not in ('Codex full reset', 'Codex unannounced reset'):
            continue
        try:
            date = email.utils.parsedate_to_datetime(item.findtext('pubDate', ''))
            if not date.tzinfo:
                continue
            ts = date.timestamp()
            day = date.astimezone(dt.timezone.utc).date().isoformat()
        except (ValueError, TypeError, OverflowError, OSError):
            continue
        if (item.findtext('link') == 'https://gpt-resets.com/resets/'+day
                and event.before.at - 3600 <= ts <= min(now, event.after.at + 3600)):
            return ts
    return None


def lookup(event):
    try:
        # Fixed public URL, no account parameters, redirects or user curl config.
        data = subprocess.check_output(['/usr/bin/curl', '-q', '-fsS', '--max-time', '4',
                                        '--max-filesize', '262144', FEED],
                                       timeout=6, stderr=subprocess.DEVNULL)
        return public_report(data, event, time.time())
    except (OSError, ValueError, ElementTree.ParseError, subprocess.SubprocessError):
        return None


def candidate(db, now, prior=None):
    # Include unsuccessful checks as boundaries, except transient network errors.
    # Imports and re-rendering cannot supply either end of this comparison.
    start = max(float(setting(db, 'alerts_since') or now), now-DAY)
    rows = list(db.execute("""
        SELECT c.at, s.remaining, s.due, s.source, s.plan, c.saved, c.status
        FROM checks c LEFT JOIN samples s ON s.at=c.at AND s.source='Live'
        WHERE c.at>=? AND c.status!='Unavailable' ORDER BY c.at DESC LIMIT 2
    """, (start,)))
    if len(rows) != 2:
        return None
    b, a = rows
    if prior is not None:
        # Retry an interrupted confirmation only across uninterrupted good checks.
        if db.execute("SELECT 1 FROM checks WHERE at>? AND status NOT IN ('Checked','Unavailable') LIMIT 1",
                      (prior,)).fetchone():
            return None
        a = db.execute("""SELECT c.at,s.remaining,s.due,s.source,s.plan,c.saved,c.status
                          FROM checks c JOIN samples s USING(at)
                          WHERE c.at=? AND c.at>=? AND s.source='Live'""", (prior, start)).fetchone()
    if (not a or a['status'] != 'Checked' or b['status'] != 'Checked'
            or not a['plan'] or a['plan'] != b['plan'] or not 0 <= now-b['at'] <= 120
            or a['saved'] is None or b['saved'] is None or b['saved'] < a['saved']):
        return None
    events = changes([Reading(*a[:5]), Reading(*b[:5])])
    if not events or events[0].kind != 'Early':
        return None
    if db.execute('SELECT 1 FROM alerts WHERE abs(due-?) < ?', (b['due'], MARGIN)).fetchone():
        return None
    # A saved reset may be spent and replaced between checks. Also suppress
    # explicit in-progress or newly reported redemptions with a steady count.
    if db.execute("""
        SELECT 1 FROM credits c WHERE c.at BETWEEN ? AND ? AND
        (state='redeeming' OR (state='redeemed' AND NOT EXISTS (
            SELECT 1 FROM credits old WHERE old.key=c.key AND old.at<=? AND old.state='redeemed'
        ))) LIMIT 1
    """, (a['at'], b['at'], a['at'])).fetchone():
        return None
    return events[0]


def message(event, public_at):
    a, b = event.before, event.after
    minutes = int((a.due-b.at)//60)
    lead = (f'{minutes//1440}d {minutes%1440//60}h' if minutes >= 1440 else
            f'{minutes//60}h {minutes%60}m' if minutes >= 60 else f'{minutes}m')
    body = f'Weekly balance rose from {a.left:g}% to {b.left:g}%, at least {lead} early.'
    if public_at is not None:
        body += ' GPT Resets reported a similar reset.'
    return dict(identifier=f'weekly-{int(b.due)}', title='Unexpected weekly reset', body=body)


def check(db, poll):
    mode = setting(db, 'alerts')
    if mode not in ('on', 'local'):
        return 'Checked'
    pending = setting(db, 'confirm_from')
    event = candidate(db, time.time(), float(pending) if pending else None)
    with db:
        set_value(db, 'confirm_from', '')
    if not event:
        return 'Checked'
    # A single inconsistent response should not cause a banner. Re-read only
    # on a candidate. A network failure leaves the comparison for the next poll.
    status = poll(db)
    if status == 'Unavailable':
        with db:
            set_value(db, 'confirm_from', str(event.before.at))
        return status
    if status != 'Checked':
        return status
    confirmed = candidate(db, time.time(), event.before.at)
    if (not confirmed or confirmed.after.at <= event.after.at
            or abs(confirmed.after.due-event.after.due) >= MARGIN
            or confirmed.after.left < event.after.left-5):
        return status
    public_at = lookup(event) if mode == 'on' else None
    msg = message(event, public_at)
    # Claim the new deadline durably before contacting Notification Center.
    # A restart, stale replay, or denied permission never queues old banners.
    with db:
        db.execute('INSERT INTO alerts VALUES (?,?,?,?,?)',
                   (event.after.at, event.after.due, msg['body'], public_at, 'recorded'))
    result = native('send', message=msg)
    with db:
        db.execute('UPDATE alerts SET result=? WHERE due=?', (result, event.after.due))
    return status
