"""Make conservative comparisons between observations, never fill gaps with resets."""
from dataclasses import dataclass
from itertools import groupby
from statistics import median

from history import DAY, local

WEEK = DAY * 7
MARGIN = 600  # Ignore jitter in old clients' advertised deadlines.
REFILLS = ('Early', 'Fits schedule', 'Timing unclear')


@dataclass(frozen=True)
class Reading:
    at: float
    left: float
    due: int
    source: str = 'Session'
    plan: str = ''


@dataclass(frozen=True)
class Event:
    before: Reading
    after: Reading
    kind: str

    @property
    def refill(self):
        return self.kind in REFILLS


def consistent(rows):
    # Concurrent chats sometimes replay a different deadline in the same
    # minute. Keep the live account check or skip that ambiguous minute.
    result = []
    for _, chunk in groupby(rows, key=lambda r: int(r.at // 60)):
        group = list(chunk)
        live = [r for r in group if r.source == 'Live']
        if max(r.due for r in group) - min(r.due for r in group) > MARGIN:
            result.extend(live)
        else:
            result.extend(group)
    # A confirmation can immediately undo a spurious live jump. Keep the
    # raw check, but do not promote the contradicted reading to a refill.
    live = [r for r in result if r.source == 'Live']
    reversed_jumps = {b for a,b,c in zip(live, live[1:], live[2:])
                      if c.at - b.at <= 180 and b.due - a.due >= MARGIN
                      and abs(c.due - a.due) < MARGIN and b.left - a.left >= 5
                      and c.left - a.left < 5}
    result = [r for r in result if r not in reversed_jumps]
    # A lone stale session can also straddle a minute boundary.
    return [r for i, r in enumerate(result)
            if i == 0 or i+1 == len(result) or r.source == 'Live'
            or result[i+1].at-r.at > 300
            or abs(result[i-1].due-r.due) < MARGIN
            or abs(result[i-1].due-result[i+1].due) >= MARGIN]


def changes(rows):
    events = []
    for a, b in zip(rows, rows[1:]):
        jump = b.left - a.left
        advance = b.due - a.due
        if abs(advance) < MARGIN and jump < 5:
            continue
        if a.plan and b.plan and a.plan != b.plan:
            kind = 'Plan change'
        elif b.at - a.at >= WEEK:
            kind = 'Gap'
        elif advance < MARGIN or jump < 5 or (b.left < 90 and jump < 20):
            kind = 'Balance change' if abs(advance) < MARGIN else 'Date change'
        elif b.at < a.due - MARGIN:
            kind = 'Early'
        elif b.at >= a.due and abs(advance - WEEK) <= 3600:
            kind = 'Fits schedule'
        else:
            kind = 'Timing unclear'
        events.append(Event(a, b, kind))
    return events


def credit_clues(events, checks, ledger):
    balances = [c for c in checks if c['saved'] is not None]
    clues = {}
    for event in events:
        if not event.refill:
            continue
        a, b = event.before.at, event.after.at
        prior = next((c for c in reversed(balances) if c['at'] <= a), None)
        after = next((c for c in balances if c['at'] >= b), None)
        if not prior or not after or a-prior['at'] > 1800 or after['at']-b > 1800:
            continue
        if any(c['state']=='redeemed' and prior['at'] < c['at'] <= after['at'] for c in ledger):
            clues[event] = 'Use reported'
        elif prior['saved'] > after['saved']:
            clues[event] = 'Saved balance fell'
        elif prior['saved'] == after['saved']:
            clues[event] = 'Saved balance unchanged'
        else:
            clues[event] = 'Saved balance rose'
    return clues


def forecast(rows, events, clues=None):
    # The interval runs from one bracket midpoint to the next. Only use
    # consecutive, tightly timed refills in the current plan with no long holes.
    periods = []
    anchor = None
    for event in events:
        if event.kind in ('Gap', 'Date change', 'Plan change', 'Balance change'):
            anchor = None
            if event.kind == 'Plan change':
                periods.clear()
            continue
        if event.after.at - event.before.at > DAY:
            anchor = None
            continue
        # A redemption can anchor a new week, but its timing should not
        # teach us to expect an automatic refill at the user's chosen time.
        if anchor and (clues or {}).get(event) not in ('Use reported', 'Saved balance fell'):
            points = [r.at for r in rows if anchor.after.at <= r.at <= event.before.at]
            if points and all(b-a <= DAY for a, b in zip(points, points[1:])):
                periods.append(((event.before.at-anchor.before.at) + (event.after.at-anchor.after.at))/2)
        anchor = event
    periods = periods[-12:]
    if not anchor or not rows or rows[-1].at - anchor.after.at > WEEK:
        return None, periods
    span = median(periods) if len(periods) >= 3 else WEEK
    return (anchor.before.at + span, anchor.after.at + span), periods


def daily(rows, checks, events, end):
    groups = {}
    for r in rows:
        groups.setdefault(local(r.at).date(), []).append(r)
    polls = {}
    for c in checks:
        polls.setdefault(local(c['at']).date(), []).append(c)
    notes = {}
    for e in events:
        notes.setdefault(local(e.after.at).date(), []).append(e.kind)
    if not groups and not polls:
        return
    day = local(end).date()
    first = min(set(groups) | set(polls))
    while day >= first:
        points = groups.get(day, [])
        visits = polls.get(day, [])
        saved = [v['saved'] for v in visits if v['saved'] is not None]
        yield (day.isoformat(), points[0] if points else None, points[-1] if points else None,
               ' · '.join(notes.get(day, [])), saved[-1] if saved else None,
               len(points), sum(v['status']=='Checked' for v in visits), len(visits))
        day = day.fromordinal(day.toordinal() - 1)


def credit_activity(checks, credits, events):
    # Credits can disappear because of a capped list, a redemption or expiry.
    # Only explicit redeemed status proves use. Keep ambiguous drops separate.
    ledger, changes = {}, []
    for item in credits:
        key = item['key']
        if key not in ledger:
            ledger[key] = dict(item)
        entry = ledger[key]
        for field in ('expires', 'issued'):
            if item[field] is not None:
                entry[field] = item[field]
        if item['state'] != entry['state']:
            entry['state'], entry['at'] = item['state'], item['at']
    balances = [c for c in checks if c['saved'] is not None]
    for a, b in zip(balances, balances[1:]):
        if a['saved'] == b['saved']:
            continue
        reason = 'Balance increased'
        if b['saved'] < a['saved']:
            used = any(x['state'] == 'redeemed' and a['at'] < x['at'] <= b['at'] for x in ledger.values())
            expires = any(x['expires'] and a['at'] < x['expires'] <= b['at'] for x in ledger.values())
            refilled = any(a['at'] <= e.after.at <= b['at'] and e.refill for e in events)
            reason = ('Use reported' if used else 'Possible expiry' if expires else
                      'Possible use with refill' if refilled else 'Decrease · cause unknown')
        changes.append((a, b, reason))
    return list(ledger.values()), changes
