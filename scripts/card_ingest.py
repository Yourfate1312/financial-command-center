#!/usr/bin/env python3
"""Dashboard — write one audited credit-card statement to Supabase (Credit Card Auditor chat).

Same effect as Dashboard → Update → Credit cards — statement: inserts a cc_statements row; the
cc_statements_apply trigger sets accounts.balance (non-EMI) and accounts.emi_liability
(future EMI principal + interest + GST), and the ledger trigger records the change.

The Supabase secret key is NOT in this file or the repo: the session's network proxy adds the
`apikey` header for the Dashboard Supabase host. No statement figures are stored in this repo.

Usage:
  python3 -I scripts/card_ingest.py --list
  python3 -I scripts/card_ingest.py --card kotak --date 2026-12-05 --non-emi 7338.44 \
      --emi 12045.34 --note "Auto: Card Auditor, reconciled ₹0.00" [--dry-run]
"""
import argparse, json, os, ssl, sys, urllib.request, urllib.error
from datetime import date, datetime, timedelta, timezone

URL = "https://adcgzaiovsmztipkshws.supabase.co/rest/v1"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)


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


def cards():
    return call("GET", "/accounts?type=eq.credit_card&closed_on=is.null"
                       "&select=id,user_id,name,balance,emi_liability,statement_day,due_day")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--list", action="store_true")
    p.add_argument("--card"); p.add_argument("--date")
    p.add_argument("--non-emi", type=float); p.add_argument("--emi", type=float)
    p.add_argument("--note", default="Auto: Credit Card Auditor")
    p.add_argument("--dry-run", action="store_true")
    a = p.parse_args()

    cs = cards()
    if a.list:
        for c in cs:
            last = call("GET", f"/cc_statements?account_id=eq.{c['id']}&order=statement_date.desc&limit=1"
                               "&select=statement_date,non_emi_balance,emi_liability")
            print(json.dumps({**{k: c[k] for k in ('name', 'balance', 'emi_liability')},
                              "last_statement": last[0] if last else None}, ensure_ascii=False))
        return

    if None in (a.card, a.date, a.non_emi, a.emi):
        sys.exit("Need --card, --date, --non-emi and --emi.")
    if a.non_emi < 0 or a.emi < 0:
        sys.exit("Card figures must be ₹0 or more.")
    match = [c for c in cs if a.card.lower() in c["name"].lower()]
    if len(match) != 1:
        sys.exit(f"Card '{a.card}' matched {len(match)} open cards: {[c['name'] for c in cs]}")
    c = match[0]
    d = date.fromisoformat(a.date)
    today_ist = (datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)).date()
    if d > today_ist:
        sys.exit(f"Statement date {d} is in the future.")
    prof = call("GET", f"/profiles?id=eq.{c['user_id']}&select=books_start")
    bs = prof[0].get("books_start") if prof else None
    if bs and d < date.fromisoformat(bs):
        sys.exit(f"Statement date {d} is before books start {bs}.")
    later = call("GET", f"/cc_statements?account_id=eq.{c['id']}&statement_date=gt.{d}&select=statement_date")
    if later:
        sys.exit(f"A later statement ({later[0]['statement_date']}) already exists — not written.")

    before = (float(c["balance"]), float(c["emi_liability"] or 0))
    print(f"{c['name']}: {before[0]:,.2f} + EMI {before[1]:,.2f} → {a.non_emi:,.2f} + EMI {a.emi:,.2f} "
          f"(statement {d}); Net Worth effect {-(a.non_emi + a.emi) + sum(before):+,.2f}")
    if a.dry_run:
        print("Dry run — nothing written."); return

    # Same as the app: a same-date statement is replaced (statements cannot be edited)
    call("DELETE", f"/cc_statements?account_id=eq.{c['id']}&statement_date=eq.{d}")
    call("POST", "/cc_statements", {"user_id": c["user_id"], "account_id": c["id"], "statement_date": str(d),
                                    "non_emi_balance": round(a.non_emi, 2), "emi_liability": round(a.emi, 2),
                                    "note": a.note}, prefer="return=minimal")
    after = call("GET", f"/accounts?id=eq.{c['id']}&select=balance,emi_liability")[0]
    ok = abs(float(after["balance"]) - a.non_emi) < 0.005 and abs(float(after["emi_liability"]) - a.emi) < 0.005
    print(("Written and verified ✅ " if ok else "WRITTEN BUT CHECK FAILED ❌ ") + json.dumps(after))
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
