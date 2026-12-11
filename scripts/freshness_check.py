#!/usr/bin/env python3
"""Fail (so GitHub emails the owner) if anything FCC shows is more than a day behind its source.

Checks, in IST:
  * sectors/data.json  — 'asof' must not be more than 1 weekday behind today (one market holiday allowed).
  * briefs/index.json  — today's morning and evening briefs must be listed (run after 21:00 IST).
Public files only; no secrets.
"""
import datetime as dt, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
today = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=5, minutes=30)).date()
BRIEF_CHECKS_FROM = {'morning': dt.date(2026, 12, 12), 'evening': dt.date(2026, 12, 11)}  # first scheduled runs
problems = []


def weekdays_between(a, b):
    """Weekdays after a, up to and including b."""
    n, d = 0, a
    while d < b:
        d += dt.timedelta(days=1)
        n += d.weekday() < 5
    return n


try:
    asof = dt.date.fromisoformat(json.load(open(os.path.join(ROOT, 'sectors', 'data.json')))['asof'])
    lag = weekdays_between(asof, today)
    print(f'Sectors data as of {asof} ({lag} weekday(s) behind {today})')
    if lag > 1:
        problems.append(f'Sector Radar data is {lag} trading days old (as of {asof}). Check Actions → Sector Radar refresh.')
except Exception as e:  # noqa: BLE001
    problems.append(f'Could not read sectors/data.json: {e}')

try:
    dates = set(json.load(open(os.path.join(ROOT, 'briefs', 'index.json'))).get('dates', []))
    for key, label, kind in ((today.isoformat(), 'morning (7:40 IST)', 'morning'), (today.isoformat() + '-pm', 'evening (19:40 IST)', 'evening')):
        if today < BRIEF_CHECKS_FROM[kind]:
            continue
        ok = key in dates
        print(f'Brief {label}: {"present" if ok else "MISSING"}')
        if not ok:
            problems.append(f"Today's {label} market brief is missing. Check the FCC chat in the Claude app (it runs the brief tasks).")
except Exception as e:  # noqa: BLE001
    problems.append(f'Could not read briefs/index.json: {e}')

for p in problems:
    print('::error title=FCC data is stale::' + p)
sys.exit(1 if problems else 0)
