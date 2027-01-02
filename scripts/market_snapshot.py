#!/usr/bin/env python3
"""Write briefs/market.json: exact market figures for the daily briefs (public market data only).

Sources (free, no keys):
  * Yahoo Finance chart API - Indian indices, India VIX, USD/INR, crude, gold, silver, DXY, US 10Y, US & Asian indices.
  * NSE - provisional FII/DII cash-market figures (best effort; NSE sometimes blocks cloud IPs).
Each figure carries its source and timestamp; anything that fails is recorded under "unavailable",
so a brief can say "not confirmed" instead of guessing.
Standard library only.
"""
import datetime as dt, http.cookiejar, json, os, sys, time, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'briefs', 'market.json')
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36'

YAHOO = {  # key: (symbol, label, decimals)
    'nifty50': ('^NSEI', 'Nifty 50', 2),
    'sensex': ('^BSESN', 'Sensex (Yahoo; can differ from the BSE official close - verify)', 2),
    'banknifty': ('^NSEBANK', 'Bank Nifty', 2),
    'finnifty': ('NIFTY_FIN_SERVICE.NS', 'Fin Nifty', 2),
    'midcap150': ('NIFTYMIDCAP150.NS', 'Nifty Midcap 150', 2),
    'smallcap250': ('NIFTYSMLCAP250.NS', 'Nifty Smallcap 250', 2),
    'indiavix': ('^INDIAVIX', 'India VIX', 2),
    'usdinr': ('INR=X', 'USD/INR (market rate, not RBI reference)', 4),
    'brent': ('BZ=F', 'Brent crude ($/bbl, front month)', 2),
    'wti': ('CL=F', 'WTI crude ($/bbl, front month)', 2),
    'gold': ('GC=F', 'Gold ($/oz, COMEX front month)', 2),
    'silver': ('SI=F', 'Silver ($/oz, COMEX front month)', 3),
    'dxy': ('DX-Y.NYB', 'US Dollar Index (DXY)', 3),
    'us10y': ('^TNX', 'US 10Y yield (%)', 3),
    'sp500': ('^GSPC', 'S&P 500', 2),
    'nasdaq': ('^IXIC', 'Nasdaq Composite', 2),
    'dow': ('^DJI', 'Dow Jones', 2),
    'sp500_fut': ('ES=F', 'S&P 500 futures (front month; % change can include a contract roll)', 2),
    'nikkei': ('^N225', 'Nikkei 225', 2),
    'hangseng': ('^HSI', 'Hang Seng', 2),
    'kospi': ('^KS11', 'Kospi', 2),
}


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def get_json(url, opener=None, headers=None, tries=3):
    h = {'User-Agent': UA, 'Accept': 'application/json,text/plain,*/*', 'Accept-Language': 'en-US,en;q=0.9'}
    h.update(headers or {})
    last = None
    for i in range(tries):
        try:
            req = urllib.request.Request(url, headers=h)
            with (opener.open(req, timeout=25) if opener else urllib.request.urlopen(req, timeout=25)) as r:
                return json.loads(r.read().decode('utf-8'))
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(2 + 2 * i)
    raise RuntimeError(str(last))


def yahoo(sym):
    q = urllib.parse.quote(sym, safe='')
    j = get_json(f'https://query1.finance.yahoo.com/v8/finance/chart/{q}?range=7d&interval=1d')
    res = j['chart']['result'][0]
    meta = res.get('meta', {})
    ts = res.get('timestamp') or []
    closes = res['indicators']['quote'][0]['close']
    pts = [(t, c) for t, c in zip(ts, closes) if c is not None]
    if not pts:
        raise RuntimeError('no data')
    price = meta.get('regularMarketPrice') or pts[-1][1]
    t_last = meta.get('regularMarketTime') or pts[-1][0]
    # previous session close = last daily close dated before the day of the latest price
    # (Yahoo sometimes has today's live price before today's daily bar exists)
    last_day = max(dt.datetime.fromtimestamp(pts[-1][0], IST).date(), dt.datetime.fromtimestamp(t_last, IST).date())
    prev = [c for t, c in pts if dt.datetime.fromtimestamp(t, IST).date() < last_day]
    prev_close = prev[-1] if prev else meta.get('chartPreviousClose')
    recent = [[dt.datetime.fromtimestamp(t, IST).strftime('%Y-%m-%d'), round(c, 4)] for t, c in pts[-3:]]
    return price, prev_close, t_last, recent


def nse_fii_dii():
    cj = http.cookiejar.CookieJar()
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
    home = urllib.request.Request('https://www.nseindia.com/', headers={'User-Agent': UA, 'Accept-Language': 'en-US,en;q=0.9', 'Accept': 'text/html'})
    op.open(home, timeout=25).read()
    time.sleep(1.5)
    rows = get_json('https://www.nseindia.com/api/fiidiiTradeReact', opener=op,
                    headers={'Referer': 'https://www.nseindia.com/reports/fii-dii'})
    out = {}
    for r in rows:
        cat = str(r.get('category', '')).upper()
        key = 'fii' if 'FII' in cat or 'FPI' in cat else 'dii' if 'DII' in cat else None
        if key:
            out[key] = {'date': r.get('date'), 'buy_cr': float(r.get('buyValue')), 'sell_cr': float(r.get('sellValue')),
                        'net_cr': float(r.get('netValue'))}
    if not out:
        raise RuntimeError('unexpected response')
    return out


def main():
    now = dt.datetime.now(IST)
    snap = {'generated_ist': now.strftime('%Y-%m-%d %H:%M'), 'note': 'Public market data for Dashboard briefs. Not investment advice.',
            'quotes': {}, 'unavailable': {}}
    for k, (sym, label, nd) in YAHOO.items():
        try:
            price, prev, t, recent = yahoo(sym)
            chg = None if not prev else (price / prev - 1) * 100
            snap['quotes'][k] = {'label': label, 'value': round(price, nd), 'prev_close': round(prev, nd) if prev else None,
                                 'change_pct': None if chg is None else round(chg, 2),
                                 'as_of_ist': dt.datetime.fromtimestamp(t, IST).strftime('%Y-%m-%d %H:%M'),
                                 'recent_daily_closes': recent, 'source': f'Yahoo Finance ({sym})'}
        except Exception as e:  # noqa: BLE001
            snap['unavailable'][k] = f'Yahoo {sym}: {e}'[:200]
        time.sleep(0.3)
    g, s = snap['quotes'].get('gold'), snap['quotes'].get('silver')
    if g and s and s['value']:
        snap['gold_silver_ratio'] = {'value': round(g['value'] / s['value'], 2), 'basis': 'COMEX front-month gold / silver (computed)'}
    try:  # official BSE Sensex (Yahoo's ^BSESN can lag)
        b = get_json('https://api.bseindia.com/BseIndiaAPI/api/GetSensexData/w?code=16',
                     headers={'Referer': 'https://www.bseindia.com/', 'Origin': 'https://www.bseindia.com'})
        b0 = b[0] if isinstance(b, list) else b
        snap['quotes']['sensex_bse'] = {'label': 'Sensex (BSE official)', 'value': float(str(b0.get('ltp')).replace(',', '')),
                                        'change_pct': float(str(b0.get('perchg')).replace(',', '')),
                                        'as_of_ist': str(b0.get('dttm') or ''), 'source': 'BSE API (GetSensexData)', 'raw': b0}
    except Exception as e:  # noqa: BLE001
        snap['unavailable']['sensex_bse'] = f'BSE: {e}'[:200]
    try:
        snap['fii_dii'] = nse_fii_dii()
        snap['fii_dii']['source'] = 'NSE provisional (fiidiiTradeReact)'
    except Exception as e:  # noqa: BLE001
        snap['unavailable']['fii_dii'] = f'NSE: {e}'[:200]
    for k in ('gift_nifty', 'mcx_gold', 'mcx_silver'):
        snap['unavailable'].setdefault(k, 'No free official API wired; use a dated news source or write "not confirmed".')
    # Dashboard universe breadth (from the Sector Radar data, if present)
    try:
        d = json.load(open(os.path.join(ROOT, 'sectors', 'data.json')))
        snap['breadth'] = {'asof': d['asof'], 'advances': d['adv'], 'declines': d['dec'], 'stocks': d['n'],
                               'source': 'Dashboard Sector Radar (sectors/data.json)'}
    except Exception as e:  # noqa: BLE001
        snap['unavailable']['breadth'] = str(e)[:200]
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'w') as f:
        json.dump(snap, f, indent=1, ensure_ascii=False)
    print(f"Wrote {OUT}: {len(snap['quotes'])} quotes, FII/DII {'ok' if 'fii_dii' in snap else 'unavailable'}, "
          f"unavailable: {sorted(snap['unavailable'])}")
    if len(snap['quotes']) < len(YAHOO) // 2:
        raise SystemExit('Too few quotes fetched; check Yahoo access.')


if __name__ == '__main__':
    main()
