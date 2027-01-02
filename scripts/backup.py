#!/usr/bin/env python3
"""Dashboard — full data export for the nightly backup (private; never commit the output).

Reads every Dashboard table through the Supabase REST API with the secret key that the session's network proxy
adds (no key in this file or the repo) and writes ONE JSON file:
  {"exported_at", "project", "tables": {table: [rows...]}, "counts": {table: n}, "net_worth", "ledger_nw"}
The scheduled backup task uploads it to the owner's Google Drive (folder "Dashboard Backups") and keeps 30 days.

Usage: python3 -I scripts/backup.py OUT_DIR      → prints the file path and a one-line summary
"""
import datetime as dt, json, os, ssl, sys, urllib.request, urllib.error

URL = "https://adcgzaiovsmztipkshws.supabase.co/rest/v1"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
TABLES = ["profiles", "accounts", "loans", "loan_entries", "balance_ledger", "cc_statements", "account_reconciliations",
          "game_sessions", "stake_sessions", "bets", "investments", "investment_lots", "investment_sales",
          "portfolio_marks", "pool_positions", "opening_resets", "opening_reset_lines", "net_worth_snapshots",
          "private_briefs", "briefs", "brief_files"]


def get(path):
    out, start = [], 0
    while True:
        req = urllib.request.Request(URL + path, headers={"apikey": "sb_secret_placeholder", "Range": f"{start}-{start + 999}"})
        try:
            with urllib.request.urlopen(req, context=CTX, timeout=60) as r:
                rows = json.loads(r.read().decode())
        except urllib.error.HTTPError as e:
            if e.code in (404, 416):   # table not present / past the end
                return out if e.code == 416 else None
            raise
        out += rows
        if len(rows) < 1000:
            return out
        start += 1000


def main():
    od = sys.argv[1]
    os.makedirs(od, exist_ok=True)
    now = dt.datetime.now(IST)
    data, counts = {}, {}
    for t in TABLES:
        rows = get(f"/{t}?select=*")
        if rows is None:
            continue
        data[t], counts[t] = rows, len(rows)
    acc = data.get("accounts", [])
    nw = sum((-(float(a["balance"]) + float(a.get("emi_liability") or 0)) if a["type"] == "credit_card"
              else float(a["balance"]) + float(a.get("mtm_adjust") or 0)) for a in acc if a["include_in_net_worth"])
    nw += sum((float(l["balance"]) if l["type"] == "debtor" else -float(l["balance"])) for l in data.get("loans", []) if not l["is_closed"])
    led = max(data.get("balance_ledger", []), key=lambda r: r["id"], default=None)
    doc = {"exported_at": now.isoformat(), "project": "adcgzaiovsmztipkshws", "tables": data, "counts": counts,
           "net_worth": round(nw, 2), "ledger_nw": float(led["nw_after"]) if led else None}
    path = os.path.join(od, f"dashboard-backup-{now:%Y-%m-%d}.json")
    with open(path, "w") as f:
        json.dump(doc, f, separators=(",", ":"))
    os.chmod(path, 0o600)
    ok = doc["ledger_nw"] is not None and abs(doc["net_worth"] - doc["ledger_nw"]) < 0.01
    print(path)
    print(f"{sum(counts.values())} rows in {len(counts)} tables · {os.path.getsize(path) // 1024} KB · "
          f"net worth ties to ledger: {'yes' if ok else 'NO'}")


if __name__ == "__main__":
    main()
