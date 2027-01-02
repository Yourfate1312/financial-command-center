#!/usr/bin/env python3
"""Dashboard — daily cost + mark-to-market of Portfolio holdings (runs with the market-brief schedule).

Reads holdings (investments, investment_lots, investment_sales) from Supabase, prices each one on
Yahoo Finance (NSE `.NS`, then BSE `.BO`; category 'US Stocks' = US ticker converted at USD/INR; category
'Crypto' = CoinGecko live INR price, day change = 24h),
and upserts one row per (date, session) into `portfolio_marks`, then re-values the linked Groww accounts
(fcc_portfolio_mtm_apply) so Net Worth carries them at MTM, with cost alongside. Four figures (owner, 21 Dec):
Portfolio (cost) = money put in (at-cost account balances); Portfolio (MTM) = holdings at market + wallet cash
(owner, 22 Dec; nothing written off); To recover = cost + MTF loan owed − MTM;
Shares (cost) = lot cost of the holdings; Shares (MTM) = their market value.

--updates FILE.json merges per-stock notes into that mark: {"SYM": {"text": "...", "source": "url", "date": "YYYY-MM-DD"}}
(written by the scheduled run after researching each holding; stocks with nothing new are left out).

The Supabase secret key is NOT in this file or the repo: the session's network proxy adds the
`apikey` header for the Dashboard Supabase host. No holdings or figures are stored in this repo.

Usage:
  python3 -I scripts/portfolio_mtm.py --session am|pm|adhoc [--dry-run]
  python3 -I scripts/portfolio_mtm.py --session pm --updates /path/updates.json   (notes only, no re-pricing)
Prints a summary (private chat only). Exit 1 if nothing could be priced.
"""
import argparse, datetime as dt, json, os, re, ssl, sys, time, urllib.parse, urllib.request, urllib.error

URL = "https://adcgzaiovsmztipkshws.supabase.co/rest/v1"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36"


def call(method, path, body=None, prefer=None):
    h = {"apikey": "sb_secret_placeholder", "Content-Type": "application/json"}  # proxy replaces
    if prefer:
        h["Prefer"] = prefer
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(URL + path, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, context=CTX, timeout=30) as r:
            txt = r.read().decode()
            return json.loads(txt) if txt else None
    except urllib.error.HTTPError as e:
        sys.exit(f"Supabase {method} {path} → HTTP {e.code}: {e.read().decode()[:400]}")


def yahoo(sym):
    q = urllib.parse.quote(sym, safe="")
    last = None
    for i in range(3):
        try:
            req = urllib.request.Request(f"https://query1.finance.yahoo.com/v8/finance/chart/{q}?range=7d&interval=1d",
                                         headers={"User-Agent": UA, "Accept": "application/json"})
            with urllib.request.urlopen(req, context=CTX, timeout=25) as r:
                j = json.loads(r.read().decode())
            res = j["chart"]["result"][0]
            meta, ts = res.get("meta", {}), res.get("timestamp") or []
            pts = [(t, c) for t, c in zip(ts, res["indicators"]["quote"][0]["close"]) if c is not None]
            if not pts:
                raise RuntimeError("no data")
            price = meta.get("regularMarketPrice") or pts[-1][1]
            t_last = meta.get("regularMarketTime") or pts[-1][0]
            day = max(dt.datetime.fromtimestamp(pts[-1][0], IST).date(), dt.datetime.fromtimestamp(t_last, IST).date())
            prev = [c for t, c in pts if dt.datetime.fromtimestamp(t, IST).date() < day]
            return float(price), float(prev[-1] if prev else meta.get("chartPreviousClose") or price), t_last
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(2 + 2 * i)
    raise RuntimeError(str(last))


def crypto_inr(sym):
    """Live INR price and 24h-ago price of a coin from CoinGecko (free, no key); the biggest coin with that symbol."""
    try:
        q = get_json(f"https://api.coingecko.com/api/v3/search?query={urllib.parse.quote(sym)}")
        ids = [c["id"] for c in q.get("coins", []) if c.get("symbol", "").upper() == sym.upper()]
        if not ids:
            return None
        j = get_json(f"https://api.coingecko.com/api/v3/simple/price?ids={ids[0]}&vs_currencies=inr&include_24hr_change=true")[ids[0]]
        p, chg = float(j["inr"]), float(j.get("inr_24h_change") or 0)
        return p, p / (1 + chg / 100)
    except Exception:  # noqa: BLE001
        return None


def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    with urllib.request.urlopen(req, context=CTX, timeout=25) as r:
        return json.loads(r.read().decode())


def holdings():
    inv = call("GET", "/investments?select=id,user_id,name,category")
    lots = call("GET", "/investment_lots?select=investment_id,quantity,price_per_unit")
    sales = call("GET", "/investment_sales?select=investment_id,quantity_sold,cost_basis_removed")
    out = []
    for h in inv:
        L = [x for x in lots if x["investment_id"] == h["id"]]
        S = [x for x in sales if x["investment_id"] == h["id"]]
        qty = sum(float(x["quantity"]) for x in L) - sum(float(x["quantity_sold"]) for x in S)
        cost = sum(float(x["quantity"]) * float(x["price_per_unit"]) for x in L) - sum(float(x["cost_basis_removed"]) for x in S)
        if abs(qty) > 1e-9:
            out.append({"user_id": h["user_id"], "sym": (h["name"] or "").strip().upper(), "cat": h["category"] or "Stocks",
                        "qty": round(qty, 6), "cost": round(cost, 2)})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--session", choices=["am", "pm", "adhoc"], required=True)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--updates", help="JSON file of per-stock notes to merge into today's mark for this session")
    a = ap.parse_args()
    if a.updates:
        return add_updates(a.session, a.updates)
    H = holdings()
    if not H:
        print("No holdings in Dashboard — nothing to mark.")
        return
    users = {h["user_id"] for h in H}
    if len(users) != 1:
        sys.exit(f"Expected one Dashboard user, found {len(users)}")
    uid = users.pop()
    fx = None
    if any(h["cat"].lower().startswith("us") for h in H):
        fx = yahoo("INR=X")[0]
    unpriced, latest = [], 0
    for h in H:
        if h["cat"].lower() == "crypto":
            q = crypto_inr(h["sym"])
            if not q:
                unpriced.append(h["sym"]); continue
            price, prev = q
            h.update(ticker="coingecko", ccy="INR", price=round(price, 6), prev=round(prev, 6), price_inr=round(price, 6),
                     value=round(h["qty"] * price, 2), day=round(h["qty"] * (price - prev), 2))
            h["pnl"] = round(h["value"] - h["cost"], 2)
            continue
        us = h["cat"].lower().startswith("us")
        p = None
        for s in ([h["sym"]] if us else [h["sym"] + ".NS", h["sym"] + ".BO"]):
            try:
                p = yahoo(s); h["ticker"] = s; break
            except Exception:  # noqa: BLE001
                pass
        if not p:
            unpriced.append(h["sym"]); continue
        price, prev, t = p
        latest = max(latest, t)
        mult = fx if us else 1.0
        h.update(ccy="USD" if us else "INR", price=round(price, 4), prev=round(prev, 4), price_inr=round(price * mult, 4),
                 value=round(h["qty"] * price * mult, 2), day=round(h["qty"] * (price - prev) * mult, 2))
        h["pnl"] = round(h["value"] - h["cost"], 2)
    P = [h for h in H if "value" in h]
    if not P:
        sys.exit("Nothing could be priced (Yahoo unreachable?) — no mark written.")
    cost = round(sum(h["cost"] for h in H), 2)
    mv = round(sum(h.get("value", h["cost"]) for h in H), 2)  # unpriced holdings carried at cost
    row = {"user_id": uid, "mark_date": dt.datetime.now(IST).date().isoformat(), "session": a.session,
           "as_of": dt.datetime.now(dt.timezone.utc).isoformat(), "usd_inr": fx, "cost": cost, "market_value": mv,
           "unrealised": round(mv - cost, 2), "day_change": round(sum(h.get("day", 0) for h in H), 2),
           "priced": len(P), "unpriced": unpriced,
           "holdings": [{k: h.get(k) for k in ("sym", "cat", "ticker", "qty", "cost", "ccy", "price", "prev", "price_inr", "value", "pnl", "day")} for h in H]}
    if not a.dry_run:
        call("POST", "/portfolio_marks?on_conflict=user_id,mark_date,session", [row], "resolution=merge-duplicates,return=minimal")
        # Owner rule (21 Dec): Groww accounts count in Net Worth at MTM (cost + shares' MTM gain/loss), cost shown alongside.
        nw_move = call("POST", "/rpc/fcc_portfolio_mtm_apply", {"p_uid": uid, "p_date": row["mark_date"], "p_session": a.session})
    def f(n):  # Indian grouping: ₹12,34,567.89
        s, (w, d) = ("−" if n < 0 else ""), f"{abs(n):.2f}".split(".")
        head, tail = w[:-3], w[-3:]
        grp = ",".join([head[max(0, i - 2):i] for i in range(len(head), 0, -2)][::-1]) if head else ""
        return f"{s}₹{grp + ',' if grp else ''}{tail}.{d}"
    accs = call("GET", "/accounts?tmpl=eq.cost&closed_on=is.null&include_in_net_worth=is.true&select=name,balance,mtm_cash,mtm_source")
    pcost = sum(float(x["balance"]) for x in accs)
    print(f"Portfolio mark {row['mark_date']} {a.session}{' (dry run, not saved)' if a.dry_run else ''} · priced {len(P)}/{len(H)}"
          + (f" · USD/INR {fx:.4f}" if fx else "") + (f" · unpriced: {', '.join(unpriced)}" if unpriced else ""))
    scost, smtm = cost, mv
    cash = sum(float(x.get("mtm_cash") or 0) for x in accs)
    pmkt = smtm + cash + sum(float(x["balance"]) for x in accs if not x.get("mtm_source"))   # unlinked at-cost accounts stay at cost
    # Shares bought on broker margin are in the MTM figure, so the loan (open creditor named "… MTF …") is added back.
    mtf = sum(float(x["balance"]) for x in call("GET", "/loans?type=eq.creditor&is_closed=is.false&select=counterparty,balance")
              if re.search(r"\bMTF\b", x["counterparty"] or "", re.I))
    print(f"Portfolio (cost, money put in) {f(pcost)} · Portfolio (MTM) {f(pmkt)} · To recover {f(max(0, pcost + mtf - pmkt))}{f' (incl. MTF loan {f(mtf)})' if mtf else ''} · "
          f"Shares (cost) {f(scost)} · Shares (MTM) {f(smtm)} ({(smtm - scost) / scost * 100:+.2f}% vs shares' cost)")
    print("  Money put in = " + ", ".join(f"{x['name']} {f(float(x['balance']))}" for x in accs if float(x['balance']))
          + f"; Portfolio (MTM) = holdings at market + wallet cash {f(cash)}")
    if not a.dry_run:
        print(f"Net Worth carries Groww at MTM: moved {f(float(nw_move or 0))} with this mark (ledger source MTM).")
    print("Per stock (price · day · MTM vs own cost):")
    for h in sorted(P, key=lambda x: -x["value"]):
        pct = (h["price"] / h["prev"] - 1) * 100 if h["prev"] else 0
        print(f"  {h['sym']}: {h['price']:,.2f} {h['ccy']} ({pct:+.2f}%, {f(h['day'])}) · MTM {f(h['value'])} vs cost {f(h['cost'])} = {f(h['pnl'])} ({h['pnl'] / h['cost'] * 100:+.2f}%)")


def add_updates(session, path):
    upd = json.load(open(path))
    if not isinstance(upd, dict):
        sys.exit("updates file must be a JSON object {SYM: {text, source, date}}")
    today = dt.datetime.now(IST).date().isoformat()
    rows = call("GET", f"/portfolio_marks?mark_date=eq.{today}&session=eq.{session}&select=user_id,updates")
    if not rows:
        sys.exit(f"No {session} mark for {today} yet — run the mark first.")
    merged = {**(rows[0].get("updates") or {}), **{k.upper(): v for k, v in upd.items()}}
    call("PATCH", f"/portfolio_marks?mark_date=eq.{today}&session=eq.{session}&user_id=eq.{rows[0]['user_id']}",
         {"updates": merged}, "return=minimal")
    print(f"Saved {len(upd)} stock update(s) to the {today} {session} mark: {', '.join(sorted(k.upper() for k in upd))}")


if __name__ == "__main__":
    main()
