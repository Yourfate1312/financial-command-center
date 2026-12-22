#!/usr/bin/env python3
"""FCC — record a statement reconciliation (comparison only; never changes a balance).

Calls fcc_reconcile(account, date, statement_balance) via the Supabase REST RPC with the proxy-injected
secret key (no key here). Prints the result: FCC balance on that date, the statement balance, and the
difference. Used by the daily statement watcher after it reads a statement.

Usage: python3 -I scripts/fcc_reconcile.py --account "Kotak Bank" --date 2026-12-31 --statement 12345.67 [--note "..."] [--source statement]
Accounts are matched case-insensitively by name. Exit 1 if it could not record.
"""
import argparse, json, os, ssl, sys, urllib.request, urllib.error

URL = "https://adcgzaiovsmztipkshws.supabase.co/rest/v1"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)


def call(method, path, body=None, prefer=None):
    h = {"apikey": "sb_secret_placeholder", "Content-Type": "application/json"}
    if prefer:
        h["Prefer"] = prefer
    req = urllib.request.Request(URL + path, data=json.dumps(body).encode() if body is not None else None, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, context=CTX, timeout=30) as r:
            t = r.read().decode()
            return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        sys.exit(f"Supabase {method} {path} -> HTTP {e.code}: {e.read().decode()[:300]}")


def f(n):
    n = float(n)
    s, (w, d) = ("-" if n < 0 else ""), f"{abs(n):.2f}".split(".")
    head, tail = w[:-3], w[-3:]
    grp = ",".join([head[max(0, i - 2):i] for i in range(len(head), 0, -2)][::-1]) if head else ""
    return f"{s}Rs {grp + ',' if grp else ''}{tail}.{d}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--account", required=True)
    ap.add_argument("--date", required=True)
    ap.add_argument("--statement", required=True, type=float)
    ap.add_argument("--note")
    ap.add_argument("--source", default="statement")
    ap.add_argument("--uid", default="f3cac867-ed84-4f53-b0fd-6cf30e1a654e")
    a = ap.parse_args()
    accs = call("GET", "/accounts?select=id,name")
    m = [x for x in accs if x["name"].lower() == a.account.lower()]
    if not m:
        sys.exit(f"No FCC account named '{a.account}'. Have: " + ", ".join(x["name"] for x in accs))
    r = call("POST", "/rpc/fcc_reconcile", {"p_account": m[0]["id"], "p_date": a.date,
             "p_statement": a.statement, "p_note": a.note, "p_source": a.source, "p_uid": a.uid})
    tick = "MATCH" if r["matches"] else f"DIFF {f(r['difference'])}"
    print(f"{r['account']} {r['date']}: statement {f(r['statement'])} vs FCC {f(r['fcc'])} -> {tick}")
    if not r["matches"]:
        print("  Difference = FCC - statement. If FCC is higher, FCC is missing money out (a spend/withdrawal "
              "not yet posted); if lower, FCC is missing money in (a credit/deposit not yet posted).")


if __name__ == "__main__":
    main()
