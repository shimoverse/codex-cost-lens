"""Offline checks. All dates, owner IDs and balances are synthetic."""
import csv
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import alerts
import history as h
from analysis import Reading, changes, consistent, credit_activity, credit_clues, daily, forecast, WEEK
from dashboard import possibilities, publish, timeline

T = 1780000000
DAY = h.DAY


def live(t, left, due, saved=1):
    return dict(scope='a'*64, at=t, left=left, due=due, saved=saved, plan='pro',
                grants=[dict(key='c'*64, status='available', grantedAt=T-DAY, expiresAt=T+DAY)] if saved else [])


class JournalTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        h.init(self.db)
        self.addCleanup(self.db.close)

    def test_early_scheduled_and_missing(self):
        a = Reading(T,25,T+4*DAY)
        for b,label in [(Reading(T+600,100,T+WEEK),'Early'),
                        (Reading(T+4*DAY+60,99,a.due+WEEK),'Fits schedule'),
                        (Reading(T+5*DAY,90,a.due+WEEK+DAY),'Timing unclear'),
                        (Reading(T+8*DAY,100,T+15*DAY),'Gap'),
                        (Reading(T+200,99,a.due),'Balance change'),
                        (Reading(T+200,22,T+WEEK),'Date change')]:
            self.assertEqual(changes([a,b])[0].kind,label)
        self.assertFalse(changes([a,Reading(T+1,26,a.due+30)]))
        self.assertEqual(changes([Reading(T,30,T+DAY,plan='plus'),
                                  Reading(T+600,100,T+WEEK,plan='pro')])[0].kind,'Plan change')

    def test_replayed_conflicting_deadline(self):
        a = Reading(T,25,T+DAY)
        b = Reading(T+180,100,T+WEEK)
        c = Reading(T+240,24,a.due)
        self.assertEqual(consistent([a,b,c]), [a,c])
        direct = Reading(T,25,T+DAY,'Live')
        self.assertEqual(consistent([Reading(T,100,T+WEEK),direct]),[direct])

    def test_identity_isolation(self):
        report = live(T,25,T+DAY)
        h.record(self.db,report,T,True)
        h.record(self.db,report,T)
        self.assertEqual(h.record(self.db,dict(report,scope='b'*64,at=T+60,left=100),T+60),'Different account')
        self.assertEqual(h.record(self.db,dict(report,scope=''),T),'Unavailable')
        self.assertFalse(h.save(self.db,dict(report,due=T),'Session',T))
        for table in ('samples','checks','credits'):
            self.assertEqual(self.db.execute('select count(*) from '+table).fetchone()[0],1)

    def test_offline_and_pause(self):
        h.record(self.db,live(T,40,T+DAY),T,True)
        with patch('history.subprocess.run') as probe:
            probe.return_value.returncode = 2
            self.assertEqual(h.tick(self.db),'Checks off')
            probe.return_value.returncode = 3
            self.assertEqual(h.tick(self.db),'Unavailable')
        self.assertEqual(self.db.execute('SELECT count(*) FROM samples').fetchone()[0],1)

    def test_banked_reset_evidence(self):
        e = changes([Reading(T,25,T+DAY), Reading(T+600,100,T+WEEK)])
        checks = [dict(at=T,saved=1),dict(at=T+600,saved=0)]
        c = dict(at=T,key='x',state='available',issued=T-600,expires=T+1000)
        grants, drops = credit_activity(checks,[c],e)
        self.assertEqual(drops[0][-1],'Possible use with refill')
        self.assertEqual(credit_clues(e,checks,grants)[e[0]],'Saved balance fell')
        self.assertEqual(credit_activity(checks,[dict(c,expires=T+60)],e)[1][0][-1],'Possible expiry')
        used, drops = credit_activity(checks,[c,dict(c,at=T+600,state='redeemed')],e)
        self.assertEqual(len(used),1)
        self.assertEqual(credit_clues(e,checks,used)[e[0]],'Use reported')
        self.assertEqual(drops[0][-1],'Use reported')
        self.assertEqual(credit_activity(checks[:1],[c],[])[1],[])

    def test_saved_history_uses_imported_times_for_matching_account(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            before = live(T, 25, T+DAY)
            after = live(T+600, 100, T+WEEK, saved=0)
            h.record(self.db, before, T, True)
            h.record(self.db, after, T+600)
            with (folder / 'reset-activity.csv').open('w') as file:
                writer = csv.writer(file)
                writer.writerow(['scope', 'event', 'at_PT'])
                writer.writerows([
                    [before['scope'], 'received', h.local(T-DAY).isoformat()],
                    [before['scope'], 'used', h.local(T+120).isoformat()],
                    [before['scope'], 'used', h.local(T+120).isoformat()],
                    [before['scope'], 'used', h.local(T+720).isoformat()],
                    ['b'*64, 'used', h.local(T+180).isoformat()],
                    [before['scope'], 'used', h.local(T+240).replace(tzinfo=None).isoformat()],
                ])
            publish(self.db, folder, T+600)
            native = json.loads((folder/'reset-history.json').read_text())
            self.assertEqual(native['saved'], 0)
            activity = native['savedActivity']
            self.assertEqual([row[0] for row in activity], ['Reset used', 'Reset received'])
            self.assertIn(h.local(T+120).strftime('%-I:%M %p'), activity[0][1])
            self.assertEqual(activity[0][2], 'Imported from ChatGPT')
            self.assertEqual(native['deltas'][0][-1], 'Possible use with refill')
            self.assertEqual(sum('ChatGPT history: used' in row for row in
                                 (folder/'Saved resets.csv').read_text().splitlines()), 1)

    def test_independent_estimate_and_no_learning_from_redemption(self):
        rows = [Reading(T-600,10,T+DAY)]
        for i in range(4):
            t = T+i*5*DAY
            rows.extend(Reading(t+DAY*j,100-j*18,t+WEEK) for j in range(5))
            rows.append(Reading(t+5*DAY-600,22,t+WEEK))
        events = changes(rows)
        estimate,periods = forecast(rows,events)
        self.assertEqual(periods,[5*DAY]*3)
        self.assertEqual(estimate,(T+20*DAY-600,T+20*DAY))
        estimate,periods = forecast(rows,events,{events[-1]:'Use reported'})
        self.assertEqual(len(periods),2)
        self.assertEqual(estimate[1],T+15*DAY+WEEK)
        sparse = rows[:2]+rows[6:]
        self.assertLess(len(forecast(sparse,changes(sparse))[1]),3)

    def test_displaced_deadline_is_temporary_and_keeps_the_history_model(self):
        a = Reading(T-600, 24, T+2*DAY)
        b = Reading(T, 100, T+WEEK)
        events = changes([a, b])
        best, intervals = forecast([a, b], events)
        def choices(now, rows=events, current=b):
            return possibilities(current, rows, best, intervals, now)
        self.assertEqual(choices(T), [
            dict(source='previous', start=a.due, end=a.due),
            dict(source='weekly', start=T+WEEK-600, end=T+WEEK)])
        self.assertEqual(choices(a.due)[0]['source'], 'weekly')
        self.assertEqual(choices(b.due), [])
        shifted = Reading(T+3600, 97, T+6*DAY)
        self.assertEqual(choices(shifted.at, changes([a, b, shifted]), shifted), [])
        self.assertEqual(possibilities(b, changes([a, Reading(T,24,b.due)]), None, [], T), [])
        self.assertEqual(possibilities(b, events, (T+900, T+1200), [DAY]*3, T)[0]['source'], 'personal')

    def test_last_reading_per_pacific_day_with_refills_and_gaps(self):
        import datetime
        # Cross the spring clock change with a genuine zero and a missing day.
        now = datetime.datetime(2026,3,10,15,tzinfo=h.PT).timestamp()
        rows = [Reading(now-3*DAY, 0, now+DAY), Reading(now-3600, 100, now+WEEK-3600),
                Reading(now, 81, now+WEEK-3600)]
        chart = timeline(rows, changes(rows), now)
        self.assertEqual(len(chart['days']), 10)
        self.assertEqual([r['left'] for r in chart['days'][-4:]], [0, None, None, 81])
        self.assertEqual(chart['days'][-1]['label'], 'Mar 10')
        self.assertTrue(chart['days'][-1]['refill'])
        self.assertEqual(sum(day['refill'] for day in chart['days']), 1)
        self.assertEqual([r['refill'] for r in chart['trend']], [False, True, False])

    def test_original_forecast_survives_an_early_refill(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            a = live(T-600, 27, T+2*DAY)
            b = live(T, 100, T+WEEK)
            h.record(self.db, a, T, True)
            publish(self.db, folder, T-600, capture=True)
            h.record(self.db, b, T)
            publish(self.db, folder, T, capture=True)
            saved = self.db.execute('SELECT * FROM forecasts ORDER BY at').fetchall()
            self.assertEqual([r['due'] for r in saved], [a['due'], b['due']])
            self.assertIsNone(saved[0]['earliest'])
            self.assertEqual(saved[1]['latest'], b['due'])
            data = json.loads((folder/'reset-history.json').read_text())
            self.assertEqual(data['outlook'][0]['start'], a['due'])
            self.assertEqual(data['due'], b['due'])
            self.assertEqual(data['refills'], 1)
            self.assertEqual(data['alerts'], [])

    def test_snapshot_is_frozen_and_daily_gaps_are_visible(self):
        with tempfile.TemporaryDirectory() as root:
            p = Path(root)
            a = live(T-600,25,T+DAY)
            b = live(T,100,T+WEEK)
            for row in [a,b]:
                h.record(self.db,row,T,True)
            publish(self.db,p,T,capture=True)
            h.record(self.db,dict(b,at=T+60,left=98),T+60)
            publish(self.db,p,T+60,capture=True)
            stored = self.db.execute('SELECT * FROM forecasts').fetchall()
            self.assertEqual(len(stored),1)
            self.assertEqual(stored[0]['at'],T)
            self.assertEqual(stored[0]['earliest'],T-600+WEEK)
            self.assertEqual(stored[0]['latest'],T+WEEK)
            self.assertEqual((p/'account').read_text(),b['scope'])
            page = (p/'Weekly Resets.html').read_text()
            self.assertNotIn(b['scope'], page)
            self.assertNotIn('c'*64, page)
            data = json.loads(page.split('const d=')[1].split(';\nconst el=')[0])
            native=json.loads((p/'reset-history.json').read_text())
            self.assertEqual(native['scope'],b['scope'])
            self.assertNotIn('csv', native)
            self.assertNotIn('chart', native)
            for key in ('daily','events','older','credits','deltas','alerts'):
                self.assertEqual(native[key],data[key])
            self.assertEqual([point['left'] for point in native['trend']],[25,100,98])
            self.assertNotEqual(native['trend'][0]['segment'],native['trend'][1]['segment'])
            self.assertEqual(data['early'],1)
            self.assertEqual(data['events'][0][6],'Saved balance unchanged')
            self.assertIn('estimate_start_PT',(p/'Daily.csv').read_text())
            with (p/'Changes.csv').open() as f:
                self.assertEqual(list(csv.DictReader(f))[0]['kind'],'Early')
        days = list(daily([Reading(T,40,T+DAY)],[],[],T+2*DAY))
        self.assertEqual(len(days),3)
        self.assertIsNone(days[1][1])



class AlertTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        h.init(self.db)
        self.addCleanup(self.db.close)
        h.set_value(self.db, 'alerts', 'on')
        h.set_value(self.db, 'alerts_since', str(T-1000))
        self.before = live(T-900, 26, T+3*DAY)
        self.after = live(T, 100, T+WEEK)
        h.record(self.db, self.before, T, True)

    def run_check(self, reading, verify=None):
        def poll(db):
            if verify == 'offline':
                return 'Unavailable'
            return h.record(db,verify or dict(reading,at=reading['at']+1),reading['at']+1)
        now = reading['at']+1
        h.record(self.db, reading, now)
        with patch('alerts.time.time', return_value=now), patch('alerts.lookup', return_value=T) as lookup, \
                patch('alerts.native', return_value='submitted') as send:
            alerts.check(self.db, poll)
        return lookup, send

    def test_one_alert_per_deadline_across_poll_and_replay(self):
        lookup,send = self.run_check(self.after)
        lookup.assert_called_once()
        send.assert_called_once()
        msg = send.call_args.kwargs['message']
        self.assertEqual(msg['title'],'Unexpected weekly reset')
        self.assertIn('26% to 100%, at least 3d 0h early',msg['body'])
        self.assertIn('GPT Resets',msg['body'])
        self.run_check(dict(self.before,at=T+900))
        lookup,send = self.run_check(dict(self.after,at=T+1800,due=T+WEEK+15))
        lookup.assert_not_called()
        send.assert_not_called()
        self.assertEqual(self.db.execute('SELECT result FROM alerts').fetchall()[0][0],'submitted')
        with tempfile.TemporaryDirectory() as root:
            p=Path(root)
            publish(self.db,p,T+1801)
            page=(p/'Weekly Resets.html').read_text()
            self.assertIn(msg['body'],page)
            self.assertNotIn(self.after['scope'],page)

    def test_local_only_and_transient_recheck(self):
        h.set_value(self.db,'alerts','local')
        lookup,send=self.run_check(self.after,'offline')
        lookup.assert_not_called()
        send.assert_not_called()
        lookup,send=self.run_check(dict(self.after,at=T+900,left=97))
        send.assert_called_once()
        lookup.assert_not_called()
        self.assertNotIn('GPT Resets',send.call_args.kwargs['message']['body'])

    def test_contradicted_jump_is_not_the_last_reset(self):
        lookup,send=self.run_check(self.after,dict(self.before,at=T+1))
        lookup.assert_not_called()
        send.assert_not_called()
        with tempfile.TemporaryDirectory() as root:
            p=Path(root)
            publish(self.db,p,T+1)
            self.assertFalse((p/'last-reset.json').exists())
        self.assertEqual(self.db.execute('SELECT count(*) FROM samples').fetchone()[0],3)

    def test_off_or_newly_enrolled_no_old_alert(self):
        h.set_value(self.db,'alerts_since',str(T-10))
        self.run_check(self.after)[1].assert_not_called()
        h.set_value(self.db,'alerts','off')
        self.run_check(dict(self.before,at=T+300))
        self.run_check(dict(self.after,at=T+900))[1].assert_not_called()

    def test_false_signals_do_not_contact_public_feed(self):
        changes = [dict(plan='plus'),dict(plan=''),dict(saved=0),dict(saved=None),
                   dict(due=self.before['due']),dict(left=28),dict(at=T+3*DAY),
                   dict(at=T+DAY+60),dict(grants=[dict(key='c'*64,status='redeemed')]),
                   dict(grants=[dict(key='c'*64,status='redeeming')])]
        for change in changes:
            with self.subTest(change=change):
                lookup,send=self.run_check(dict(self.after,**change))
                lookup.assert_not_called()
                send.assert_not_called()
                for table in ['checks','samples','credits']:
                    self.db.execute('DELETE FROM '+table+' WHERE at>=?',(T,))

    def test_account_switch_or_pause_breaks_comparison(self):
        for status in ('Different account','Checks off'):
            self.db.execute('INSERT OR REPLACE INTO checks VALUES (?,?,NULL)',(T-300,status))
            self.run_check(self.after)[1].assert_not_called()

    def test_nonrefill_and_legacy_do_not_replace_last_observation(self):
        h.record(self.db,self.after,T)
        h.save(self.db,dict(self.after,at=T+1,due=T+WEEK+900),'Live',T+10)
        h.save(self.db,dict(self.before,at=T+5),'Older Mac',T+10)
        with tempfile.TemporaryDirectory() as root:
            p=Path(root)
            publish(self.db,p,T+10)
            last=json.loads((p/'last-reset.json').read_text())
            self.assertEqual((last['before'],last['after'],last['from'],last['to']),
                             (T-900,T,26,100))
            self.assertEqual(last['scope'],self.before['scope'])
            self.assertEqual(last['kind'],'Early')

    def test_public_feed_is_context_only(self):
        import datetime, email.utils
        event=changes([Reading(T-900,26,T+3*DAY), Reading(T,100,T+WEEK)])[0]
        def feed(title,t=T,host='gpt-resets.com'):
            day=datetime.datetime.fromtimestamp(t,datetime.timezone.utc).date()
            return (f'<rss><channel><item><title>{title}</title><pubDate>{email.utils.formatdate(t,usegmt=True)}</pubDate>'
                    f'<link>https://{host}/resets/{day}</link></item></channel></rss>').encode()
        for name in ('Codex full reset','Codex unannounced reset'):
            self.assertEqual(alerts.public_report(feed(name),event,T),T)
        for data in [feed('Codex banked reset'),feed('Codex limit change'),feed('Codex full reset',T+300),
                     feed('Codex full reset',T-DAY),feed('Codex full reset',host='unknown.invalid')]:
            self.assertIsNone(alerts.public_report(data,event,T))
        with patch('alerts.subprocess.check_output',return_value=b'invalid'):
            self.assertIsNone(alerts.lookup(event))


if __name__=='__main__':
    unittest.main()
