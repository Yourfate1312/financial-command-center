#!/usr/bin/env python3
"""Rebuild sectors/data.json for Sector Radar-J from Yahoo Finance end-of-day prices.

Public market data only. Standard library only (no installs).

Method (as stated on the radar's Method page, artifact version of 11 Dec 2026):
  * Universe: NSE mainboard stocks in scripts/sector_radar_universe.json (each in exactly one sector).
    At each refresh a stock must trade >= minAdtvCr (Rs cr) a day on average over 60 sessions.
  * Each sector = market-cap-weighted basket (shares x previous close), any single stock capped at
    capWeight (20%), chained from daily adjusted closes; single-day stock moves capped at +/-25%.
    Shares come from the artifact (mcap / price at shares_ref_date), adjusted for later splits/bonuses.
    Benchmark: Nifty 500.
  * Weekly closes (last trading day of each week). RS = 100 * basket / Nifty 500.
  * R = EMA10(RS) / EMA30(RS) - 1 ; M = R(t) - R(t-4 weeks).
  * Each divided by its own 2-year RMS and centred on 100: 100 + 2 * x / sigma.
  * Score = 10 * (0.6 zR + 0.4 zM), z = (value - 100) / 2 capped at +/-3.

Usage:
  python3 scripts/sector_radar.py                       # build and write sectors/data.json
  python3 scripts/sector_radar.py --asof 2026-12-11 --check sectors/reference/artifact-data.json
                                                        # rebuild as of a past date and compare, write nothing
  python3 scripts/sector_radar.py --fixture DIR         # read <symbol>.json chart files from DIR (offline test)
"""
import argparse, concurrent.futures as cf, datetime as dt, json, math, os, sys, time, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UNIVERSE = os.path.join(ROOT, 'scripts', 'sector_radar_universe.json')
OUT = os.path.join(ROOT, 'sectors', 'data.json')
IST = dt.timedelta(hours=5, minutes=30)
CAP = 0.25
WEEKS_SHOWN = 52
RMS_WEEKS = 104
PERIODS = {'d1': 1, 'w1': 5, 'm1': 21, 'm3': 63, 'm6': 126, 'y1': 252}
WORKERS = 4


def log(*a):
    print(*a, file=sys.stderr, flush=True)


# ---------------- data ----------------
def fetch_chart(sym, fixture=None):
    """Return (rows, splits): rows = [(date, close, adjclose, volume)] sorted; splits = [(date, factor)]."""
    if fixture:
        p = os.path.join(fixture, sym.replace('^', '_') + '.json')
        if not os.path.exists(p):
            return None, []
        raw = json.load(open(p))
    else:
        raw = None
        q = urllib.parse.quote(sym, safe='')
        for attempt in range(4):
            host = 'query1' if attempt % 2 == 0 else 'query2'
            url = (f'https://{host}.finance.yahoo.com/v8/finance/chart/{q}'
                   '?range=5y&interval=1d&events=div%2Csplit&includeAdjustedClose=true')
            try:
                req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64)', 'Accept': 'application/json'})
                with urllib.request.urlopen(req, timeout=30) as r:
                    raw = json.load(r)
                break
            except urllib.error.HTTPError as e:
                if e.code == 404:
                    return None, []
                log(f'  {sym}: attempt {attempt + 1} failed: {e}')
            except Exception as e:  # noqa: BLE001
                log(f'  {sym}: attempt {attempt + 1} failed: {e}')
            time.sleep(2 + 3 * attempt)
        if raw is None:
            return None, []
    try:
        res = raw['chart']['result'][0]
        ts = res['timestamp']
        q0 = res['indicators']['quote'][0]
        close = q0['close']
        vol = q0.get('volume') or [None] * len(close)
        adj = (res['indicators'].get('adjclose') or [{}])[0].get('adjclose') or close
    except (KeyError, IndexError, TypeError):
        return None, []
    rows = {}
    for t, c, a, v in zip(ts, close, adj, vol):
        if c is None or a is None or c <= 0 or a <= 0:
            continue
        d = (dt.datetime.utcfromtimestamp(t) + IST).date()
        rows[d] = (c, a, v or 0)  # last bar of a date wins
    splits = []
    for s in ((res.get('events') or {}).get('splits') or {}).values():
        try:
            f = s['numerator'] / s['denominator']
            if f > 0 and f != 1:
                splits.append(((dt.datetime.utcfromtimestamp(s['date']) + IST).date(), f))
        except (KeyError, TypeError, ZeroDivisionError):
            pass
    out = sorted((d, c, a, v) for d, (c, a, v) in rows.items())
    return (out or None), splits


# ---------------- maths ----------------
def ema(xs, n):
    k = 2 / (n + 1)
    out, e = [], None
    for x in xs:
        e = x if e is None else e + k * (x - e)
        out.append(e)
    return out


def pct(a, b):
    return None if a is None or b is None or b == 0 else (a / b - 1) * 100


def r1(x, nd=1):
    return None if x is None else round(x, nd)


def clamp(x, lo, hi):
    return max(lo, min(hi, x))


def capped_weights(caps, cap):
    """Market-cap weights with any single weight capped; excess redistributed pro rata."""
    n = len(caps)
    tot = sum(caps)
    if n == 0:
        return []
    if tot <= 0 or n * cap <= 1:
        return [1 / n] * n
    w = [c / tot for c in caps]
    fixed = [False] * n
    for _ in range(n):
        over = [i for i in range(n) if not fixed[i] and w[i] > cap + 1e-12]
        if not over:
            break
        for i in over:
            fixed[i] = True
        rest = 1 - cap * sum(fixed)
        free = sum(caps[i] for i in range(n) if not fixed[i])
        w = [cap if fixed[i] else (caps[i] / free * rest if free > 0 else 0) for i in range(n)]
    return w


def week_ends(dates):
    """Indexes of the last trading day of each ISO week."""
    idx = []
    for i, d in enumerate(dates):
        if i + 1 == len(dates) or dates[i + 1].isocalendar()[:2] != d.isocalendar()[:2]:
            idx.append(i)
    return idx


def quad(p):
    return ('L' if p[1] >= 100 else 'W') if p[0] >= 100 else ('I' if p[1] >= 100 else 'G')


# ---------------- build ----------------
def build(asof=None, fixture=None):
    U = json.load(open(UNIVERSE))
    cut = dt.date.fromisoformat(asof) if asof else None
    cap_w = U.get('capWeight', 0.20)
    min_adtv = U.get('minAdtvCr', 1)
    adtv_n = U.get('adtvSessions', 60)
    shares_ref = U.get('shares', {})
    ref_date = dt.date.fromisoformat(U['shares_ref_date']) if U.get('shares_ref_date') else None

    def get(sym):
        rows, splits = fetch_chart(sym, fixture)
        if rows and cut:
            rows = [r for r in rows if r[0] <= cut]
        if not fixture:
            time.sleep(0.15)
        return (rows or None), splits

    idx_series = {}
    for name, sym in U['indices'].items():
        s, _ = get(sym)
        if s:
            idx_series[name] = s
        else:
            log(f'WARNING index {name} ({sym}) unavailable')
    bench = idx_series.get(U['benchmark'])
    if not bench or len(bench) < 400:
        raise SystemExit('Benchmark Nifty 500 unavailable or too short; nothing written.')
    cal = [r[0] for r in bench]
    pos = {d: i for i, d in enumerate(cal)}

    tickers = sorted({m for mem in U['sectors'].values() for m in mem})
    fetched = {}
    with cf.ThreadPoolExecutor(WORKERS) as ex:
        futs = {ex.submit(get, t + '.NS'): t for t in tickers}
        for i, f in enumerate(cf.as_completed(futs)):
            fetched[futs[f]] = f.result()
            if (i + 1) % 200 == 0:
                log(f'  fetched {i + 1}/{len(tickers)}')

    stock, dropped, illiquid = {}, [], []
    for t in tickers:
        s, splits = fetched[t]
        if not s or s[-1][0] < cal[-1] - dt.timedelta(days=10) or len(s) < 60:
            dropped.append(t)
            continue
        c, a = [None] * len(cal), [None] * len(cal)
        for d, cl, ad, _v in s:
            j = pos.get(d)
            if j is not None:
                c[j], a[j] = cl, ad
        tv = [cl * v for _d, cl, _a, v in s[-adtv_n:]]
        adtv = sum(tv) / len(tv) / 1e7 if tv else 0
        if adtv < min_adtv:
            illiquid.append(t)
            continue
        sh = shares_ref.get(t)
        if sh and ref_date:
            for d, f in splits:
                if ref_date < d <= cal[-1]:
                    sh *= f
        stock[t] = {'c': c, 'a': a, 'adtv': adtv, 'sh': sh}
    if dropped:
        log(f'  dropped (no recent data): {dropped}')

    def last_valid(arr, j):
        while j >= 0 and arr[j] is None:
            j -= 1
        return j

    def ret(arr, n):
        j = last_valid(arr, len(arr) - 1)
        if j < 0:
            return None
        k = last_valid(arr, j - n)
        return pct(arr[j], arr[k]) if k >= 0 else None

    # stock row: [name, price, 1D, 1W, 1M, 3M, 1Y, above50, above200, vs52wHigh, mcap Rs cr, ADTV Rs cr]
    stocks = {}
    adv = dec = ab50 = 0
    for t, s in stock.items():
        a, c = s['a'], s['c']
        j = last_valid(a, len(a) - 1)
        hist = [x for x in a[:j + 1] if x is not None]
        sma = lambda n: sum(hist[-n:]) / n if len(hist) >= n else None  # noqa: E731
        s50, s200 = sma(50), sma(200)
        hi = max(hist[-252:])
        mcap = round(s['sh'] * c[last_valid(c, len(c) - 1)] / 1e7) if s['sh'] else None
        row = [U['names'].get(t, t), r1(c[last_valid(c, len(c) - 1)]), r1(ret(a, 1), 2), r1(ret(a, 5), 2), r1(ret(a, 21), 2), r1(ret(a, 63), 2), r1(ret(a, 252), 2),
               int(s50 is not None and a[j] > s50), int(s200 is not None and a[j] > s200), r1(pct(a[j], hi), 2), mcap, r1(s['adtv'], 1)]
        stocks[t] = row
        if row[2] is not None:
            adv += row[2] > 0
            dec += row[2] < 0
        ab50 += row[7]

    # sector baskets (market-cap weights from the previous close, capped)
    bclose = [r[1] for r in bench]
    we = week_ends(cal)
    sectors = {}
    for k, mem0 in U['sectors'].items():
        mem = [m for m in mem0 if m in stock]
        if not mem:
            log(f'WARNING sector {k} has no members with data; skipped')
            continue
        sh = [stock[m]['sh'] or 0 for m in mem]
        if not any(sh):
            sh = [None] * len(mem)  # no share data: equal weight
        lvl, L = [], 100.0
        for i in range(len(cal)):
            if i:
                live = [x for x, m in enumerate(mem) if stock[m]['a'][i] is not None and stock[m]['a'][i - 1] is not None]
                if live:
                    caps = [(sh[x] * stock[mem[x]]['a'][i - 1]) if sh[x] is not None else 1 for x in live]
                    w = capped_weights(caps, cap_w)
                    L *= 1 + sum(wi * clamp(stock[mem[x]]['a'][i] / stock[mem[x]]['a'][i - 1] - 1, -CAP, CAP) for wi, x in zip(w, live))
            lvl.append(L)
        rsw = [100 * lvl[i] / bclose[i] for i in we]
        e10, e30 = ema(rsw, 10), ema(rsw, 30)
        R = [x / y - 1 for x, y in zip(e10, e30)]
        M = [None] * 4 + [R[i] - R[i - 4] for i in range(4, len(R))]
        win = slice(max(30, len(R) - RMS_WEEKS), len(R))
        sr = math.sqrt(sum(x * x for x in R[win]) / len(R[win])) or 1e-9
        mw = [x for x in M[win] if x is not None]
        sm = math.sqrt(sum(x * x for x in mw) / len(mw)) or 1e-9
        tr = [[round(100 + 2 * R[i] / sr, 1), round(100 + 2 * M[i] / sm, 1)] for i in range(len(R) - WEEKS_SHOWN, len(R))]
        rN, mN = 100 + 2 * R[-1] / sr, 100 + 2 * M[-1] / sm
        score = 10 * (0.6 * clamp((rN - 100) / 2, -3, 3) + 0.4 * clamp((mN - 100) / 2, -3, 3))
        q = quad(tr[-1])
        wk = 0
        for p in reversed(tr):
            if quad(p) != q:
                break
            wk += 1
        base = lvl[-253] if len(lvl) > 253 else lvl[0]
        top = max(mem, key=lambda m: stocks[m][4] if stocks[m][4] is not None else -1e9)
        sectors[k] = {'t': tr, 'q': q, 'qPrev': quad(tr[-2]), 'wk': wk, 'score': round(score, 1),
                      **{p: r1(pct(lvl[-1], lvl[-1 - n]), 2) if len(lvl) > n else None for p, n in PERIODS.items()},
                      'b50': round(100 * sum(stocks[m][7] for m in mem) / len(mem)),
                      'mcap': round(sum(stocks[m][10] or 0 for m in mem)), 'top': top, 'mem': mem,
                      'sp': [round(100 * x / base, 1) for x in lvl[-30:]]}

    idx = {}
    for name, s in idx_series.items():
        cl = [r[1] for r in s if r[0] <= cal[-1]]
        nd = 2 if name == 'India VIX' else 0
        idx[name] = [r1(cl[-1], nd or 1), r1(pct(cl[-1], cl[-2]), 2), [round(x, nd) if nd else round(x) for x in cl[-30:]]]

    return {'asof': cal[-1].isoformat(), 'weeks': [cal[i].isoformat() for i in we[-WEEKS_SHOWN:]], 'idx': idx,
            'weighting': U.get('weighting', 'mcap-capped-20'), 'minAdtvCr': min_adtv,
            'adv': adv, 'dec': dec, 'ab50': ab50, 'n': len(stocks), 'universe': len(tickers), 'illiquid': len(illiquid),
            'sectors': sectors, 'stocks': stocks, 'dropped': sorted(dropped)}


def compare(new, old):
    """Print a validation report (also as GitHub notices). Returns True if close enough."""
    lines = []
    common = [k for k in old['sectors'] if k in new['sectors']]
    dR = [abs(new['sectors'][k]['t'][-1][0] - old['sectors'][k]['t'][-1][0]) for k in common]
    dM = [abs(new['sectors'][k]['t'][-1][1] - old['sectors'][k]['t'][-1][1]) for k in common]
    dS = [abs(new['sectors'][k]['score'] - old['sectors'][k]['score']) for k in common]
    qm = sum(new['sectors'][k]['q'] == old['sectors'][k]['q'] for k in common)
    d1m = [abs((new['sectors'][k]['m1'] or 0) - (old['sectors'][k]['m1'] or 0)) for k in common]
    st = [t for t in old['stocks'] if t in new['stocks']]
    pm = sum(abs(new['stocks'][t][1] / old['stocks'][t][1] - 1) < 0.005 for t in st if old['stocks'][t][1])
    rk_old = sorted(common, key=lambda k: -old['sectors'][k]['score'])
    rk_new = sorted(common, key=lambda k: -new['sectors'][k]['score'])
    top5 = len(set(rk_old[:5]) & set(rk_new[:5]))
    idxm = {k: (new['idx'][k][0], old['idx'][k][0]) for k in old['idx'] if k in new['idx']}
    worst = sorted(common, key=lambda k: -abs(new['sectors'][k]['score'] - old['sectors'][k]['score']))[:5]
    lines.append(f"asof new {new['asof']} vs old {old['asof']}; weeks match: {new['weeks'] == old['weeks']}")
    lines.append(f"sectors {len(common)}/{len(old['sectors'])}; quadrant match {qm}/{len(common)}; top-5 overlap {top5}/5")
    lines.append(f"RS-Ratio |diff| mean {sum(dR) / len(dR):.2f} max {max(dR):.2f}; RS-Mom mean {sum(dM) / len(dM):.2f} max {max(dM):.2f}; score mean {sum(dS) / len(dS):.2f} max {max(dS):.2f}")
    lines.append(f"sector 1M return |diff| mean {sum(d1m) / len(d1m):.2f} pp; stock prices within 0.5%: {pm}/{len(st)}; stocks new {new['n']} old {old['n']}; illiquid new {new.get('illiquid')} old {old.get('illiquid')}; dropped new {len(new['dropped'])} {new['dropped'][:15]}")
    if len(old['stocks'][st[0]]) > 11 and len(new['stocks'][st[0]]) > 11:
        mc = sum(abs((new['stocks'][t][10] or 0) / old['stocks'][t][10] - 1) < 0.01 for t in st if old['stocks'][t][10])
        ad = sum(abs((new['stocks'][t][11] or 0) / old['stocks'][t][11] - 1) < 0.10 for t in st if old['stocks'][t][11])
        lines.append(f"mcap within 1%: {mc}/{len(st)}; ADTV within 10%: {ad}/{len(st)}")
    lines.append('indices new/old: ' + '; '.join(f'{k} {a}/{b}' for k, (a, b) in idxm.items()) + f"; missing {[k for k in old['idx'] if k not in new['idx']]}")
    lines.append('largest score gaps: ' + '; '.join(f"{k} {new['sectors'][k]['score']} vs {old['sectors'][k]['score']} ({new['sectors'][k]['q']}/{old['sectors'][k]['q']})" for k in worst))
    for ln in lines:
        print(ln)
        print('::notice title=Sector Radar check::' + ln)
    return qm >= 0.85 * len(common) and pm >= 0.9 * len(st)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--asof')
    ap.add_argument('--check')
    ap.add_argument('--fixture')
    ap.add_argument('--out', default=OUT)
    a = ap.parse_args()
    new = build(a.asof, a.fixture)
    if a.check:
        ok = compare(new, json.load(open(a.check)))
        print('CHECK', 'PASS' if ok else 'REVIEW')
        return
    if os.path.exists(a.out):
        old = json.load(open(a.out))
        if old.get('asof') == new['asof'] and old.get('universe') == new['universe'] and len(old.get('sectors', {})) == len(new['sectors']):
            print(f"No new trading day (still {new['asof']}); nothing written.")
            return
        if old.get('universe') == new['universe'] and new['n'] < 0.8 * old.get('n', 0):
            raise SystemExit(f"Only {new['n']} stocks fetched (was {old['n']}); keeping the last good data.")
    if new['n'] < 0.8 * (new['universe'] - new['illiquid']):
        raise SystemExit(f"Only {new['n']} of {new['universe']} stocks fetched; keeping the last good data.")
    with open(a.out, 'w') as f:
        json.dump(new, f, separators=(',', ':'), ensure_ascii=False)
    print(f"Wrote {a.out}: asof {new['asof']}, {new['n']} stocks, {len(new['sectors'])} sectors, illiquid {new['illiquid']}, dropped {new['dropped']}")


if __name__ == '__main__':
    main()
