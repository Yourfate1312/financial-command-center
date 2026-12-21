#!/usr/bin/env python3
"""Crypto Sector Radar — build pipeline/universe.json + pipeline/meta.json (run occasionally, not daily).

Universe: CoinGecko top ~500 coins by market cap, minus stablecoins, wrapped/bridged/liquid-staking tokens,
tokenized gold/commodities/stocks/funds (they track another asset, not a crypto sector).
Sectors: CoinGecko's own category lists; each coin goes to the FIRST sector in PRIORITY whose categories hold it.
Yahoo ticker: SYM-USD, else Yahoo search; accepted only if Yahoo's last price is within 15% of CoinGecko's.
Usage: python3 -I build-universe.py CACHE_DIR   (CACHE_DIR gets the CoinGecko downloads; re-used if present)
Public market data only. Standard library only.
"""
import json, os, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor

UA = {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36"}
EXCLUDE = ["stablecoins", "usd-stablecoin", "wrapped-tokens", "bridged-tokens", "liquid-staking-tokens", "tokenized-gold",
           "tokenized-commodities", "tokenized-stock", "yield-bearing-stablecoins"]
PRIORITY = [  # (sector, [CoinGecko categories])
    ("Meme", ["meme-token"]),
    ("AI", ["artificial-intelligence", "ai-agents"]),
    ("Exchange Tokens", ["centralized-exchange-token-cex"]),
    ("Privacy", ["privacy-coins"]),
    ("Oracles", ["oracle"]),
    ("DePIN & Storage", ["depin", "storage"]),
    ("Gaming & Metaverse", ["gaming", "metaverse"]),
    ("RWA", ["rwa-protocol"]),
    ("Perps & Derivatives", ["decentralized-perpetuals", "decentralized-derivatives", "prediction-markets"]),
    ("Lending", ["lending-borrowing"]),
    ("DEX", ["decentralized-exchange"]),
    ("Liquid Staking & Restaking", ["liquid-staking", "restaking"]),
    ("Interoperability", ["interoperability", "cross-chain-communication"]),
    ("Bitcoin & PoW", ["proof-of-work-pow"]),
    ("Payments", ["payment-solutions"]),
    ("Layer 2 & ZK", ["layer-2", "zero-knowledge-zk"]),
    ("Layer 1", ["layer-1", "smart-contract-platform"]),
    ("Other DeFi", ["decentralized-finance-defi"]),
]
# Manual corrections where CoinGecko's tags put a coin in a less natural sector, and Yahoo tickers search cannot find.
SECTOR_OVERRIDE = {"NEAR": "Layer 1", "ICP": "Layer 1", "CAKE": "DEX", "RAY": "DEX", "GOMINING": "Bitcoin & PoW", "PENDLE": "Other DeFi"}
TICKER_OVERRIDE = {"POL": "POL28321-USD"}
MIN_SECTOR = 3  # sectors with fewer coins fold into "Other DeFi" / are dropped


def get(url, tries=4):
    for i in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30) as r:
                return json.loads(r.read().decode())
        except Exception as e:  # noqa: BLE001
            if i == tries - 1:
                raise
            time.sleep(15 if "429" in str(e) else 3)


def gecko(cache, name, url):
    p = os.path.join(cache, name + ".json")
    if os.path.exists(p):
        return json.load(open(p))
    d = get(url)
    json.dump(d, open(p, "w"))
    time.sleep(7)
    return d


def yahoo_last(t):
    try:
        j = get(f"https://query1.finance.yahoo.com/v8/finance/chart/{urllib.parse.quote(t)}?range=5d&interval=1d", tries=2)
        m = j["chart"]["result"][0]["meta"]
        return m.get("regularMarketPrice"), m.get("shortName") or ""
    except Exception:  # noqa: BLE001
        return None, ""


def resolve(c):
    sym, px = c["symbol"].upper(), c["current_price"]
    if sym in TICKER_OVERRIDE:
        return TICKER_OVERRIDE[sym]
    cands = [f"{sym}-USD"]
    p, _ = yahoo_last(cands[0])
    if p and px and abs(p / px - 1) < 0.15:
        return cands[0]
    for qs in (c["name"] + " USD", c["name"], sym):  # Yahoo search finds crypto by name; conflicts get SYMnnnn-USD tickers
        try:
            q = get(f"https://query2.finance.yahoo.com/v1/finance/search?q={urllib.parse.quote(qs)}&quotesCount=10&newsCount=0", tries=2)
            cands += [x["symbol"] for x in q.get("quotes", []) if x.get("quoteType") == "CRYPTOCURRENCY"
                      and x["symbol"].endswith("-USD") and x["symbol"] not in cands]
        except Exception:  # noqa: BLE001
            pass
    for t in cands[1:8]:
        p, _ = yahoo_last(t)
        if p and px and abs(p / px - 1) < 0.15:
            return t
    return None


def main():
    cache = sys.argv[1]
    os.makedirs(os.path.join(cache, "cat"), exist_ok=True)
    top = gecko(cache, "cg1", "https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&order=market_cap_desc&per_page=250&page=1") + \
        gecko(cache, "cg2", "https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&order=market_cap_desc&per_page=250&page=2")
    cats = {}
    for c in sorted({c for _, cs in PRIORITY for c in cs} | set(EXCLUDE)):
        cats[c] = {x["id"] for x in gecko(os.path.join(cache, "cat"), c,
                   f"https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&category={c}&order=market_cap_desc&per_page=250&page=1")}
    excl = set().union(*(cats[c] for c in EXCLUDE))
    pick, skipped = {}, []
    for c in top:
        if c["id"] in excl or not c.get("market_cap") or not c.get("circulating_supply"):
            continue
        sec = next((s for s, cs in PRIORITY if any(c["id"] in cats[x] for x in cs)), None)
        if not sec:
            skipped.append(c["symbol"].upper()); continue
        pick[c["id"]] = (sec, c)
    # Yahoo tickers
    with ThreadPoolExecutor(6) as ex:
        tick = dict(zip(pick, ex.map(lambda i: resolve(pick[i][1]), pick)))
    S, M, noy = {}, {}, []
    for i, (sec, c) in pick.items():
        if not tick[i]:
            noy.append(c["symbol"].upper()); continue
        key = c["symbol"].upper()
        if not key.isascii() or not key.isalnum() or key in M:  # duplicate symbol: keep the bigger coin
            continue
        M[key] = [c["name"], c["circulating_supply"], tick[i], i]
        S.setdefault(SECTOR_OVERRIDE.get(key, sec), []).append(key)
    for sec in [s for s in S if len(S[s]) < MIN_SECTOR]:
        S.setdefault("Other DeFi", []).extend(S.pop(sec)) if sec != "Other DeFi" else None
    order = [s for s, _ in PRIORITY if s in S]
    U = {"S": {s: S[s] for s in order}, "IDX": {}}
    here = os.path.dirname(os.path.abspath(__file__))
    json.dump(U, open(os.path.join(here, "universe.json"), "w"), indent=1)
    json.dump(M, open(os.path.join(here, "meta.json"), "w"))
    print(f"{sum(len(v) for v in S.values())} coins in {len(S)} sectors: " + ", ".join(f"{s} {len(S[s])}" for s in order))
    print(f"No sector: {len(skipped)} · no matching Yahoo ticker: {len(noy)} ({', '.join(noy[:40])})")


if __name__ == "__main__":
    main()
