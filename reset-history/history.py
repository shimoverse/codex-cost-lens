"""Local, account-pinned weekly quota journal. Uses only the standard library."""
import argparse
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parent
HOME = Path.home()
DATA = HOME / 'Library/Application Support/Cost Lens/Reset History'
PT = ZoneInfo('America/Los_Angeles')
DAY = 86400


def local(ts):
    return dt.datetime.fromtimestamp(ts, PT)


def atomic(path, data):
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False, encoding='utf-8') as f:
        f.write(data)
    os.replace(f.name, path)


def init(db):
    db.row_factory = sqlite3.Row
    db.executescript("""
        CREATE TABLE IF NOT EXISTS settings (name TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE IF NOT EXISTS samples (
            at REAL, remaining REAL, due INTEGER, source TEXT, plan TEXT,
            PRIMARY KEY(at,remaining,due,source));
        CREATE TABLE IF NOT EXISTS checks (at REAL PRIMARY KEY, status TEXT, saved INTEGER);
        CREATE TABLE IF NOT EXISTS credits (
            at REAL, key TEXT, state TEXT, issued INTEGER, expires INTEGER, PRIMARY KEY(at,key));
        CREATE TABLE IF NOT EXISTS files (key TEXT PRIMARY KEY, stamp TEXT);
        CREATE TABLE IF NOT EXISTS alerts (
            at REAL, due INTEGER PRIMARY KEY, body TEXT, public_at REAL, result TEXT);
        CREATE TABLE IF NOT EXISTS forecasts (
            day TEXT, at REAL, due INTEGER, earliest REAL, latest REAL, intervals INTEGER,
            PRIMARY KEY(day,due));
    """)


def setting(db, name):
    row = db.execute('SELECT value FROM settings WHERE name=?', (name,)).fetchone()
    return row[0] if row else None


def set_value(db, name, value):
    db.execute('INSERT OR REPLACE INTO settings VALUES (?,?)', (name, value))


def save(db, row, source, now):
    at, left, due = row.get('at'), row.get('left'), row.get('due')
    if (at is None or left is None or due is None or not 0 < at <= now
            or not 0 <= left <= 100 or not at < due <= at + 8*DAY):
        return False
    plan = row.get('plan') or ''
    if not re.fullmatch('[a-z0-9_]{0,48}', plan):
        plan = ''
    db.execute('INSERT OR IGNORE INTO samples VALUES (?,?,?,?,?)', (at, left, due, source, plan))
    return True


def record(db, report, now, enroll=False):
    scope = report.get('scope', '')
    if not re.fullmatch('[a-f0-9]{64}', scope):
        return 'Unavailable'
    if not setting(db, 'account') and enroll:
        set_value(db, 'account', scope)
    if setting(db, 'account') != scope:
        return 'Different account'
    at = report['at']
    status = 'Checked' if save(db, report, 'Live', now) else 'No weekly reading'
    db.execute('INSERT OR REPLACE INTO checks VALUES (?,?,?)', (at, status, report.get('saved')))
    for c in report.get('grants', []):
        if re.fullmatch('[a-f0-9]{64}', c['key']) and c['status'] in ('available', 'redeeming', 'redeemed'):
            db.execute('INSERT OR IGNORE INTO credits VALUES (?,?,?,?,?)',
                       (at, c['key'], c['status'], c.get('grantedAt'), c.get('expiresAt')))
    return status


def changed_files(db, legacy):
    base = HOME / '.codex'
    if base.is_symlink():
        return
    for folder in ('sessions', 'archived_sessions'):
        directory = base / folder
        if directory.is_symlink():
            continue
        for root, _, names in os.walk(directory):
            for name in names:
                if not name.startswith('rollout-') or not name.endswith(('.jsonl', '.jsonl.zst')):
                    continue
                path = Path(root) / name
                if '\n' in str(path) or '\r' in str(path) or path.is_symlink() or not path.is_file():
                    continue
                try:
                    st = path.stat()
                except OSError:
                    continue
                key = hashlib.sha256(os.fsencode(path)).hexdigest()
                stamp = f'{st.st_size}-{st.st_mtime_ns}'
                if legacy or not db.execute('SELECT 1 FROM files WHERE key=? AND stamp=?', (key, stamp)).fetchone():
                    yield key, stamp, path


def archive(db, now, legacy=False):
    # Reconcile changed files once per Pacific day, including after sleep.
    # Opting into unverified history is a one-time, explicit local import.
    files = list(changed_files(db, legacy))
    set_value(db, 'imported', str(local(now).date()))
    if not files:
        return 0, 0
    data = '\n'.join([setting(db, 'account'), 'legacy' if legacy else 'account',
                      *(str(f[2]) for f in files)]) + '\n'
    result = subprocess.run([ROOT / 'probe', '--archive'], input=data, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=240, check=True)
    lines = result.stdout.splitlines()
    if len(lines) != len(files):
        raise ValueError('Incomplete import')
    partial = 0
    for (key, stamp, _), line in zip(files, lines):
        batch = json.loads(line)
        for row in batch['samples']:
            if row['legacy'] and not legacy:
                continue
            save(db, row, 'Older Mac' if row['legacy'] else 'Session', now)
        if batch['complete']:
            db.execute('INSERT OR REPLACE INTO files VALUES (?,?)', (key, stamp))
        else:
            partial += 1
    return len(files), partial


def poll(db, enroll=False):
    try:
        p = subprocess.run([ROOT / 'probe'], capture_output=True, timeout=30)
        if p.returncode:
            status = 'Checks off' if p.returncode == 2 else 'Unavailable'
        else:
            status = record(db, json.loads(p.stdout), time.time(), enroll)
    except (ValueError, OSError, subprocess.SubprocessError):
        status = 'Unavailable'
    if status not in ('Checked', 'No weekly reading'):
        db.execute('INSERT INTO checks VALUES (?,?,NULL)', (time.time(), status))
    db.commit()
    return status


def tick(db, enroll=False, legacy=False):
    status = poll(db, enroll)
    if not setting(db, 'account'):
        raise SystemExit('Enable Cost Lens weekly checks and confirm Codex sign-in before setup.')
    if status == 'Checked' and not enroll:
        import alerts
        status = alerts.check(db, poll)
    if status in ('Checked', 'No weekly reading'):
        now = time.time()
        if enroll or setting(db, 'imported') != str(local(now).date()):
            if not enroll and setting(db, 'alerts') in ('on', 'local'):
                import alerts
                alerts.native('status')
            try:
                with db:
                    count, partial = archive(db, now, legacy)
                    set_value(db, 'import_note', f'{partial} files need another pass.' if partial else '')
                print(f'{count} files checked, {partial} partial')
            except (OSError, ValueError, subprocess.SubprocessError):
                with db:
                    set_value(db, 'import_note', 'Archive import will retry on the next check.')
    return status


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--enroll', action='store_true')
    parser.add_argument('--include-legacy', action='store_true')
    parser.add_argument('--render', action='store_true')
    parser.add_argument('--alerts', choices=['on', 'local', 'off', 'test'])
    args = parser.parse_args()
    if args.include_legacy and not args.enroll:
        parser.error('--include-legacy requires initial enrollment')
    os.umask(0o077)
    DATA.mkdir(mode=0o700, parents=True, exist_ok=True)
    if DATA.is_symlink() or DATA.stat().st_uid != os.getuid() or DATA.stat().st_mode & 0o077:
        raise SystemExit('A private local history folder is required.')
    with (DATA / '.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        db = sqlite3.connect(DATA / 'journal.sqlite')
        init(db)
        if args.alerts:
            import alerts
            with db:
                print(alerts.configure(db, args.alerts, time.time()))
        if not args.render and (args.enroll or not args.alerts):
            status = tick(db, args.enroll, args.include_legacy)
            print(status)
            if args.enroll and status != 'Checked':
                raise SystemExit(1)
        from dashboard import publish
        publish(db, DATA, time.time(), capture=not args.render and (args.enroll or not args.alerts))
        db.close()


if __name__ == '__main__':
    # Use one definition of the journal helpers when executed as a script.
    sys.modules['history'] = sys.modules[__name__]
    main()
