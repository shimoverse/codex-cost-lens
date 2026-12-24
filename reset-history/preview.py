"""Synthetic journal for the native and offline dashboard previews."""
import datetime
import sqlite3
import sys
from pathlib import Path

from dashboard import publish
from history import PT, init, record


def sample(folder):
    folder.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(':memory:') as db:
        init(db)
        def reading(day, hour, left, due, saved=2):
            def epoch(d, h):
                return int(datetime.datetime(2026, 12, d, h, tzinfo=PT).timestamp())
            at = epoch(day, hour)
            row = dict(scope='a' * 64, at=at, left=left, due=epoch(due, 12), saved=saved, plan='pro')
            record(db, row, at, enroll=True)
            return at

        for day, left in [(3, 96), (4, 79), (5, 60), (6, 34)]:
            reading(day, 16, left, 8)
        reading(7, 11, 23, 8)
        reading(7, 12, 100, 14)
        reading(7, 20, 88, 14)
        reading(8, 18, 70, 14)
        reading(10, 16, 42, 14)
        reading(11, 11, 31, 14)
        reading(11, 12, 100, 18)
        reading(11, 19, 93, 18)
        now = reading(12, 14, 76, 18, saved=0)
        (folder / 'reset-activity.csv').write_text(
            'scope,event,at_PT\n'
            f'{"a" * 64},received,2026-12-08T09:00:00-08:00\n'
            f'{"a" * 64},used,2026-12-12T10:30:00-08:00\n'
            f'{"a" * 64},used,2026-12-11T22:45:00-08:00\n'
        )
        publish(db, folder, now, capture=True)


if __name__ == '__main__':
    sample(Path(sys.argv[1]))
