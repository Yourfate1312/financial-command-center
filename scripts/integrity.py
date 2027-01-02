#!/usr/bin/env python3
"""Dashboard — daily integrity check (run by the 20:40 IST scheduled task). Read-only; prints one line per check.

Checks: Net Worth = ledger's latest nw_after · Stake tax provision = pct × Stake balance · FDs accrued to today ·
cards match their latest statement · Stake updates unreconciled / P&L on hold > 7 days · gambling month vs limit ·
today's portfolio marks present (weekdays) · Groww MTM adjustment matches the latest mark.
Secret key comes from the network proxy (none in this file). Exit 1 if any check FAILS.
Usage: python3 -I scripts/integrity.py
"""
import datetime as dt, json, os, ssl, sys, urllib.request

URL = "https://adcgzaiovsmztipkshws.supabase.co/rest/v1"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))


def get(path):
    req = urllib.request.Request(URL + path, headers={"apikey": "sb_secret_placeholder"})
    with urllib.request.urlopen(req, context=CTX, timeout=60) as r:
        return json.loads(r.read().decode())


def f(n):
    s, (w, d) = ("−" if n < 0 else ""), f"{abs(n):.2f}".split(".")
    head, tail = w[:-3], w[-3:]
    grp = ",".join([head[max(0, i - 2):i] for i in range(len(head), 0, -2)][::-1]) if head else ""
    return f"{s}₹{grp + ',' if grp else ''}{tail}.{d}"


def main():
    today = dt.datetime.now(IST).date()
    res = []   # (status, text)
    acc = get("/accounts?select=*")
    loans = get("/loans?select=*")
    led = get("/balance_ledger?select=id,nw_after&order=id.desc&limit=1")
    prof = get("/profiles?select=id,books_start,gambling_monthly_limit")
    by_id = {a["id"]: a for a in acc}
    nw = sum((-(float(a["balance"]) + float(a.get("emi_liability") or 0)) if a["type"] == "credit_card"
              else float(a["balance"]) + float(a.get("mtm_adjust") or 0)) for a in acc if a["include_in_net_worth"])
    nw += sum((float(l["balance"]) if l["type"] == "debtor" else -float(l["balance"])) for l in loans if not l["is_closed"])
    lnw = float(led[0]["nw_after"]) if led else None
    res.append(("OK" if lnw is not None and abs(nw - lnw) < 0.01 else "FAIL", f"Net Worth {f(nw)} vs ledger {f(lnw or 0)}"))
    # tax provision
    for a in acc:
        pct = float(a.get("tax_provision_pct") or 0)
        if pct and a.get("tax_provision_loan_id") and not a.get("closed_on"):
            l = next((x for x in loans if x["id"] == a["tax_provision_loan_id"]), None)
            want = round(max(float(a["balance"]), 0) * pct / 100, 2)
            have = (-float(l["balance"]) if l["type"] == "debtor" else float(l["balance"])) if l else None
            res.append(("OK" if have is not None and abs(have - want) < 0.01 else "FAIL", f"{a['name']} tax provision {f(have or 0)} vs {pct:g}% = {f(want)}"))
    # FDs
    for a in acc:
        if a["tmpl"] == "fd" and not a.get("closed_on"):
            if not a.get("fd_principal"):
                res.append(("WARN", f"{a['name']}: no FD terms — not accruing")); continue
            s, m = dt.date.fromisoformat(a["fd_start"]), dt.date.fromisoformat(a["maturity_date"])
            P, A = float(a["fd_principal"]), float(a["maturity_amount"])
            want = round(P + (A - P) * max(0, (min(today, m) - s).days) / (m - s).days, 2)
            gap = float(a["balance"]) - want
            if abs(gap) >= 0.01:
                res.append(("WARN", f"{a['name']} {f(float(a['balance']))} vs accrued-to-today {f(want)} (opens Dashboard → accrues)"))
            if 0 <= (m - today).days <= 7:
                res.append(("WARN", f"{a['name']} matures {m:%d %b %Y} (auto-renewal: record the renewal in Dashboard Transactions)"))
            elif m < today:
                res.append(("FAIL", f"{a['name']} matured {m:%d %b %Y} — record renewal/closure"))
    # cards vs latest statement
    st = get("/cc_statements?select=account_id,statement_date,non_emi_balance,emi_liability&order=statement_date.desc")
    for a in acc:
        if a["type"] == "credit_card" and not a.get("closed_on"):
            s = next((x for x in st if x["account_id"] == a["id"]), None)
            if s and (abs(float(s["non_emi_balance"]) - float(a["balance"])) >= 0.01 or abs(float(s["emi_liability"]) - float(a.get("emi_liability") or 0)) >= 0.01):
                res.append(("WARN", f"{a['name']} balance differs from its {s['statement_date']} statement (payments since then?)"))
    # Stake sessions
    ss = get("/stake_sessions?select=session_date,status,implied_pnl,noted_pnl,difference")
    old = [x for x in ss if x["status"] != "reconciled" and (today - dt.date.fromisoformat(x["session_date"])).days > 7]
    open_ = [x for x in ss if x["status"] != "reconciled"]
    if old:
        res.append(("WARN", f"{len(old)} Stake update(s) unreconciled or P&L on hold for > 7 days"))
    elif open_:
        res.append(("OK", f"{len(open_)} Stake update(s) open (≤ 7 days)"))
    # gambling month vs limit
    lim = float(prof[0]["gambling_monthly_limit"]) if prof and prof[0].get("gambling_monthly_limit") else None
    mon = today.strftime("%Y-%m")
    gs = get(f"/game_sessions?select=result&session_date=gte.{mon}-01")
    bets = get(f"/bets?select=stake,odds,outcome&bet_date=gte.{mon}-01")
    tot = sum(float(x["result"]) for x in gs)
    tot += sum(float(x["noted_pnl"] if x["noted_pnl"] is not None else x["implied_pnl"]) for x in ss if x["session_date"] >= f"{mon}-01")
    tot += sum((float(b["stake"]) * float(b["odds"]) - float(b["stake"])) if b["outcome"] == "win" else (-float(b["stake"]) if b["outcome"] == "loss" else 0) for b in bets)
    if lim:
        used = max(0, -tot) / lim
        res.append(("FAIL" if used >= 1 else "WARN" if used >= 0.75 else "OK", f"Gambling this month {f(tot)} vs loss limit {f(lim)} ({used * 100:.0f}% used)"))
    else:
        res.append(("OK", f"Gambling this month {f(tot)} (no limit set)"))
    # briefs in Dashboard (tables only; nothing is in the repo). Evening is expected from 20:30 IST.
    now = dt.datetime.now(IST)
    have = {(b["kind"], b["brief_id"]) for b in get(f"/briefs?select=kind,brief_id&brief_id=gte.{today}")}
    due = ([("sports", f"{today}")] if (now.hour, now.minute) >= (9, 10) else [])
    if today.weekday() < 5:
        due += ([("market", f"{today}")] if (now.hour, now.minute) >= (8, 40) else []) + ([("market", f"{today}-pm")] if (now.hour, now.minute) >= (20, 30) else [])
    miss = [f"{k} {'evening' if b.endswith('-pm') else 'morning' if k == 'market' else 'today'}" for k, b in due if (k, b) not in have]
    res.append(("WARN" if miss else "OK", "Briefs today: " + ("missing " + ", ".join(miss) if miss else "all in")))
    # portfolio marks + Groww MTM
    if today.weekday() < 5:
        mk = get(f"/portfolio_marks?select=session,holdings&mark_date=eq.{today}")
        sess = sorted(x["session"] for x in mk)
        need = ["am", "pm"] if dt.datetime.now(IST).hour >= 20 else ["am"]
        miss = [s for s in need if s not in sess]
        res.append(("WARN" if miss else "OK", f"Portfolio marks today: {', '.join(sess) or 'none'}" + (f" (missing {', '.join(miss)})" if miss else "")))
    linked = [a for a in acc if a.get("mtm_source")]
    if linked:
        last = get("/portfolio_marks?select=mark_date,session,holdings&order=mark_date.desc,as_of.desc&limit=1")
        if last:
            for a in linked:
                us = a["mtm_source"] == "us"
                mvh = sum(float(h["value"]) if h.get("value") is not None else float(h["cost"]) for h in last[0]["holdings"]
                          if (h.get("cat") or "").lower() != "crypto" and (h.get("cat") or "").lower().startswith("us") == us)
                want = round(mvh + float(a.get("mtm_cash") or 0) - float(a["balance"]), 2)   # market (holdings + cash) − money put in
                ok = abs(float(a.get("mtm_adjust") or 0) - want) < 0.01
                res.append(("OK" if ok else "WARN", f"{a['name']} MTM adjustment {f(float(a.get('mtm_adjust') or 0))} vs latest mark {f(want)}"))
    for s, t in res:
        print(f"{'✓' if s == 'OK' else '⚠' if s == 'WARN' else '✗'} {t}")
    sys.exit(1 if any(s == "FAIL" for s, _ in res) else 0)


if __name__ == "__main__":
    main()
