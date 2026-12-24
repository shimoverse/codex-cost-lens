"""Render a self-contained, offline report. Only aggregates enter the HTML."""
import csv
import io
import json
import datetime
from pathlib import Path
from statistics import median

from alerts import permission
from analysis import MARGIN, Reading, WEEK, changes, consistent, credit_activity, credit_clues, daily, forecast
from history import DAY, atomic, local, setting


def stamp(ts):
    return local(ts).strftime('%b %-d, %-I:%M %p') if ts else '—'


def iso(ts):
    return local(ts).isoformat(timespec='seconds') if ts else ''


def window(a, b):
    end = local(b).strftime('%-I:%M %p') if local(a).date() == local(b).date() else stamp(b)
    return f'{stamp(a)} – {end}'


def pct(value):
    if 0 < value < 100 - 99.9:
        return '<0.1%'
    if 99.9 < value < 100:
        return '>99.9%'
    return f'{value:g}%'


def duration(seconds):
    m = max(0, int(seconds // 60))
    return f'{m//1440}d {m%1440//60}h' if m >= 1440 else f'{m//60}h {m%60}m' if m >= 60 else f'{m}m'


def csv_file(path, header, rows):
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(header)
    writer.writerows(rows)
    atomic(path, out.getvalue())


def possibilities(last, events, best, periods, now):
    # A displaced deadline is a date to watch, never a new scheduled
    # reset, a training sample, an alert, or a replacement for a saved forecast.
    if not last or last.due <= now:
        return []
    items = []
    if events and events[-1].kind == 'Early':
        e = events[-1]
        if now < e.before.due <= last.due - MARGIN and abs(e.after.due - last.due) < MARGIN:
            items.append(dict(source='previous', start=e.before.due, end=e.before.due))
    if best and best[1] > now and best[0] <= last.due:
        items.append(dict(source='personal' if len(periods) >= 3 else 'weekly',
                          start=best[0], end=best[1]))
    return sorted(items, key=lambda item: item['start'])


def timeline(rows, events, now):
    # Keep hourly points for installed older apps. Each day's last reading
    # is included, even when the Pacific clock changes overnight.
    today = local(now).date()
    dates = [today - datetime.timedelta(days=i) for i in reversed(range(10))]
    first = (local(now).replace(hour=0, minute=0, second=0, microsecond=0) - datetime.timedelta(days=9)).timestamp()
    recent = [r for r in rows if first <= r.at <= now]
    hourly = {int(r.at//3600): r for r in recent}
    points = set(hourly.values())
    refilled = set()
    for e in events:
        if first <= e.after.at <= now:
            points.add(e.after)
            if e.before.at >= first:
                points.add(e.before)
            if e.refill:
                refilled.add(e.after)
    previous, segment, trend = None, 0, []
    days = {date: dict(label=date.strftime('%b %-d'), left=None, refill=False) for date in dates}
    for r in sorted(points, key=lambda r: (r.at, r.due, r.left)):
        if previous is None or r.at-previous.at > 6*3600 or abs(r.due-previous.due) >= MARGIN:
            segment += 1
        trend.append(dict(at=r.at, left=r.left, segment=segment, refill=r in refilled))
        day = days[local(r.at).date()]
        day.update(left=r.left, percent=pct(r.left), at=stamp(r.at), refill=day['refill'] or r in refilled)
        previous = r
    return dict(trend=trend, start=first, days=list(days.values()))


def event_row(e, clue=None, estimates=()):
    a, b = e.before, e.after
    detail = {
        'Early': 'At least ' + duration(a.due - b.at) + ' early',
        'Fits schedule': 'Spans the due time',
        'Timing unclear': 'Exact time unknown',
        'Date change': 'No clear refill',
        'Balance change': 'No new weekly date',
        'Plan change': 'Excluded',
        'Gap': 'At least 7 days apart',
    }[e.kind]
    estimate = next((r for r in estimates if r['at'] <= a.at and abs(r['due']-a.due) < 600), None)
    comparison = ''
    if estimate and estimate['earliest'] and e.refill:
        if b.at < estimate['earliest']:
            comparison = 'Before estimate'
        elif a.at > estimate['latest']:
            comparison = 'After estimate'
        else:
            comparison = 'Overlaps estimate'
    return [e.kind, stamp(a.due), window(a.at, b.at), f'{pct(a.left)} → {pct(b.left)}',
            stamp(b.due), detail, clue, comparison]


def daily_table(items, estimates=None):
    table = []
    for day, a, b, note, saved, n, good, total in items:
        if not a and not total:
            if table and table[-1][1] == 'No readings':
                table[-1][0] = day + ' – ' + table[-1][0].split(' – ')[-1]
            else:
                table.append([day, 'No readings', '—', '—', '—', '—', '—'])
            continue
        deadlines = stamp(b.due) if b else '—'
        if a and abs(a.due-b.due) >= 600:
            deadlines = stamp(a.due) + ' → ' + deadlines
        f = (estimates or {}).get(day)
        prediction = window(f['earliest'], f['latest']) if f and f['earliest'] else '—'
        table.append([day, f'{pct(a.left)} → {pct(b.left)}' if a else 'Unavailable', deadlines,
                      prediction, note or '—', str(saved) if saved is not None else '—',
                      f'{good}/{total} live' if total else f'{n:,} local'])
    return table


def write_last_reset(folder, scope, event, clue):
    # Private summary for the native menu and dashboard. Keep the pin out
    # of the HTML and never infer a timestamp from the upcoming deadline.
    dest = folder / 'last-reset.json'
    if not scope or not event:
        dest.unlink(missing_ok=True)
        return
    a, b = event.before, event.after
    data = {'scope': scope, 'before': a.at, 'after': b.at, 'from': a.left,
            'to': b.left, 'due': a.due, 'kind': event.kind, 'redeemed': clue == 'Use reported'}
    atomic(dest, json.dumps(data, allow_nan=False))


def imported_reset_activity(folder, scope, now):
    path = folder / 'reset-activity.csv'
    if not scope or not path.is_file():
        return set()
    events = set()
    try:
        with path.open(encoding='utf-8', newline='') as file:
            for row in csv.DictReader(file):
                event = row.get('event')
                if row.get('scope') != scope or event not in ('received', 'used'):
                    continue
                try:
                    date = datetime.datetime.fromisoformat(row.get('at_PT') or '')
                    if date.utcoffset() is None:
                        continue
                    at = date.timestamp()
                except (ValueError, OverflowError, OSError):
                    continue
                if 0 < at <= now:
                    events.add((at, event))
    except (OSError, UnicodeError, csv.Error):
        return set()
    return events


def saved_activity(grants, deltas, notices, imported):
    def when(at):
        return local(at).strftime('%b %-d, %Y · %-I:%M %p')

    received = {at // 60 for at, kind in imported if kind == 'received'}
    used = sorted(at for at, kind in imported if kind == 'used')
    grant_minutes = {c['issued'] // 60 for c in grants if c['issued']}
    rows = [(at, 'Reset used' if kind == 'used' else 'Reset received', when(at), 'Imported from ChatGPT')
            for at, kind in imported if kind == 'used' or at // 60 not in grant_minutes]
    for grant in grants:
        at = grant['issued'] or grant['at']
        source = 'Account and ChatGPT history' if grant['issued'] and at // 60 in received else 'Account'
        if grant['expires']:
            source += ' · Scheduled expiry ' + stamp(grant['expires'])
        rows.append((at, 'Reset received' if grant['issued'] else 'Reset first seen', when(at), source))
        if grant['state'] == 'redeemed':
            rows.append((grant['at'], 'Reset used', 'By ' + when(grant['at']), 'Reported by account'))
        elif grant['state'] == 'redeeming':
            rows.append((grant['at'], 'Use pending', when(grant['at']), 'Reported by account'))
    rows.extend((at, 'Grant notice', when(at), 'Email') for at in notices)
    for before, after, reason in deltas:
        previous, current = before['saved'], after['saved']
        recorded_uses = sum(before['at'] < at <= after['at'] for at in used)
        if reason in ('Use reported', 'Possible use with refill') and recorded_uses == previous - current:
            continue
        if reason == 'Use reported':
            reason = 'Available count decreased'
        start, end = before['at'], after['at']
        observed = (when(start) + ' – ' + local(end).strftime('%-I:%M %p')
                    if local(start).date() == local(end).date() else when(start) + ' – ' + when(end))
        rows.append((after['at'], reason, observed,
                     f'{previous} → {current} available'))
    return [list(row[1:]) for row in sorted(rows, reverse=True)]


def publish(db, folder, now, capture=False):
    folder = folder.resolve()
    samples = [Reading(*r) for r in db.execute('SELECT * FROM samples ORDER BY at,due,remaining')]
    rows = consistent([r for r in samples if r.source != 'Older Mac'])
    old = consistent([r for r in samples if r.source == 'Older Mac' and (not rows or r.at < rows[0].at)])
    events, older = changes(rows), changes(old)
    checks = list(db.execute('SELECT * FROM checks ORDER BY at'))
    credits = list(db.execute('SELECT * FROM credits ORDER BY at'))
    grants, deltas = credit_activity(checks, credits, events)
    clues = credit_clues(events, checks, grants)
    days = list(daily(rows, checks, events, now))
    past_days = list(daily(old, [], older, old[-1].at)) if old else []
    best, periods = forecast(rows, events, clues)
    last = rows[-1] if rows else None
    refills = [e for e in events if e.refill]
    latest = refills[-1] if refills else None
    alert_log = list(db.execute('SELECT * FROM alerts ORDER BY at DESC'))
    early = [e for e in refills if e.kind == 'Early']
    twice = sum(b.after.at - a.before.at < WEEK for a,b in zip(refills,refills[1:]))
    count = sum(1 for d in days if d[1])
    last_check = checks[-1] if checks else {}
    balance = next((r for r in reversed(checks) if r['saved'] is not None), None)
    state = last_check['status'] if checks else 'No live checks'
    # Never invent historical predictions from data learned later. Freeze
    # the first forecast per Pacific day and advertised deadline.
    if capture and last and state == 'Checked' and last.at == last_check['at']:
        with db:
            db.execute('INSERT OR IGNORE INTO forecasts VALUES (?,?,?,?,?,?)',
                       (str(local(last.at).date()), last.at, last.due, *(best or (None,None)), len(periods)))
    estimates = list(db.execute('SELECT * FROM forecasts ORDER BY at DESC'))
    opening = {r['day']: r for r in estimates}
    if last and now >= last.due:
        state = 'Awaiting a new weekly reading'
    if best:
        prediction = window(*best)
        reason = (f'Median of {len(periods)} intervals ({median(periods)/DAY:.1f} days).'
                  if len(periods) >= 3 else 'Seven days after the last closely observed refill.')
        if best[1] < now:
            reason = 'This estimate has passed. Waiting for fresh refill evidence.'
    else:
        prediction = 'Still learning'
        reason = 'Waiting for a refill bracketed by readings less than a day apart.'
    if len(periods) < 3:
        reason += f' {len(periods)} of 3 intervals for a personal estimate.'
    record = []
    notices = []
    scope = setting(db, 'account')
    imported = imported_reset_activity(folder, scope, now)
    current = {c['key'] for c in credits if balance and c['at'] == balance['at']}
    for item in grants:
        if item['state'] == 'redeemed':
            label = 'Reported used by ' + stamp(item['at'])
        elif item['state'] == 'redeeming':
            label = 'Use pending at ' + stamp(item['at'])
        elif item['expires'] and item['expires'] <= now:
            label = 'Past expiry · use unknown'
        elif item['key'] in current:
            label = 'Available at last check'
        else:
            label = 'No longer listed · use unknown'
        record.append((item['issued'] or item['at'], [stamp(item['issued']), stamp(item['expires']), label, 'Account']))
    # Optional independent evidence, e.g. a dated grant notice. It never
    # increments the live balance or counts as a weekly refill.
    if (folder / 'notices.csv').is_file():
        with (folder / 'notices.csv').open() as f:
            for row in csv.DictReader(f):
                when = int(row['notice_epoch'])
                notices.append(when)
                record.append((when, [stamp(when), '—', 'Grant notice · use unknown', 'Email']))
    info = dict(
        alertMode=setting(db, 'alerts') or 'off', permission=permission(folder),
        alerts=[[stamp(r['at']), r['body'], stamp(r['public_at']), r['result']] for r in alert_log],
        now=now, state=state, updated=stamp(last.at) if last else '—',
        at=last.at if last else 0, left=last.left if last else None,
        due=last.due if last else 0,
        expected=local(last.due).strftime('%a, %b %-d · %-I:%M %p') if last else '—',
        expired=state != 'Checked' or not last or now >= last.due,
        saved=balance['saved'] if balance else None, savedAt=balance['at'] if balance else 0,
        expiry=min((c['expires'] for c in grants if c['key'] in current and c['state']=='available'
                    and c['expires']), default=None),
        prediction=prediction, reason=reason, count=count, total=len(days),
        outlook=possibilities(last, events, best, periods, now),
        start=local(rows[0].at).strftime('%b %-d, %Y') if rows else '—',
        early=len(early), fits=sum(e.kind=='Fits schedule' for e in refills), refills=len(refills),
        twice=twice, oldEarly=sum(e.kind=='Early' for e in older), oldCount=sum(bool(d[1]) for d in past_days),
        events=[event_row(e, clues.get(e), estimates) for e in reversed(events)],
        older=[event_row(e) for e in reversed(older)],
        daily=daily_table(days, opening), past=daily_table(past_days),
        credits=[r[1] for r in sorted(record, reverse=True)],
        deltas=[[window(a['at'], b['at']), f"{a['saved']} → {b['saved']}", reason]
                for a,b,reason in reversed(deltas)],
        chart=timeline(rows, events, now), note=setting(db, 'import_note') or '',
    )
    csv_file(folder / 'Daily.csv', ['date_PT','source','first_PT','first_left_pct','original_due_PT',
             'last_PT','last_left_pct','last_due_PT','change','saved_at_last_report','readings','live_ok','attempts',
             'forecast_made_PT','estimate_start_PT','estimate_end_PT','intervals_used'],
             ([day, origin, iso(a.at) if a else '', a.left if a else '', iso(a.due) if a else '',
               iso(b.at) if b else '', b.left if b else '', iso(b.due) if b else '', note, n, num, good, total,
               iso(f['at']) if f else '', iso(f['earliest']) if f else '', iso(f['latest']) if f else '',
               f['intervals'] if f and f['intervals'] >= 3 else '']
              for origin, entries in [('Account',days),('Unverified',past_days)]
              for day,a,b,note,n,num,good,total in entries for f in [opening.get(day)]))
    csv_file(folder / 'Changes.csv', ['source','kind','expected_PT','last_before_PT','first_after_PT',
             'before_left_pct','after_left_pct','next_due_PT','saved_reset_evidence','vs_estimate'],
             ([source,e.kind,iso(e.before.due),iso(e.before.at),iso(e.after.at),e.before.left,e.after.left,iso(e.after.due),
               clues.get(e,''),event_row(e, estimates=estimates)[7]]
              for source,items in [('Account',events),('Unverified',older)] for e in items))
    csv_file(folder / 'Saved resets.csv', ['at_PT','event','expires_PT','previous_count','new_count'],
             [[iso(item['issued'] or item['at']), 'Grant' if item['issued'] else 'First seen', iso(item['expires']), '', '']
              for item in grants] +
             [[iso(item['at']), 'Reported used by', '', '', ''] for item in grants if item['state']=='redeemed'] +
             [[iso(b['at']),reason,'',a['saved'],b['saved']] for a,b,reason in deltas] +
             [[iso(t),'Email grant notice','','',''] for t in notices] +
             [[iso(at), f'ChatGPT history: {kind}', '', '', ''] for at, kind in sorted(imported)])
    # Native dashboard reads data only, without loading local scripts or URLs.
    # The account pin is never included in the standalone HTML.
    native = dict(info, scope=scope, trend=info['chart'].pop('trend'),
                  trendStart=info['chart'].pop('start'),
                  savedActivity=saved_activity(grants, deltas, notices, imported))
    del native['chart']
    atomic(folder / 'reset-history.json', json.dumps(native, allow_nan=False, separators=(',', ':')))
    info['csv'] = [(folder / name).as_uri() for name in ['Daily.csv','Changes.csv','Saved resets.csv']]
    page = Path(__file__).with_name('dashboard.html').read_text()
    payload = json.dumps(info, allow_nan=False, separators=(',', ':')).replace('<', r'\u003c')
    atomic(folder / 'Weekly Resets.html', page.replace('/*DATA*/null', payload))
    write_last_reset(folder, setting(db, 'account'), latest, clues.get(latest))
    atomic(folder / 'account', scope or '')
