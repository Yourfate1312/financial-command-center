#!/usr/bin/env python3
"""Fail (so GitHub emails the owner) if anything Dashboard shows is more than a day behind its source.

Checks, in IST:
  * sectors/data.json  — 'asof' must not be more than 1 weekday behind today (one market holiday allowed).
Briefs are private (Supabase), so scripts/integrity.py checks them in the 20:40 IST task.
Public files only; no secrets.
"""
import datetime as dt, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
now_ist = dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=5, minutes=30)
today = now_ist.date()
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

for p in problems:
    print('::error title=Dashboard data is stale::' + p)
sys.exit(1 if problems else 0)
