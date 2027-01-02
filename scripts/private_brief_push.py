#!/usr/bin/env python3
"""Dashboard — save one private brief page to Supabase (owner-only; shown in Dashboard -> Brief -> Private).

The page text comes from a file OUTSIDE this repo and is never printed. Re-running the same date + session + kind
replaces that page. No key here: the session proxy injects it. The table refuses text that looks like a PAN,
an account / card number (9+ digits in a row; write big figures with commas) or an OTP / CVV / password.

Usage: python3 -I scripts/private_brief_push.py --date 2026-12-31 --session pm --kind holdings_news --title "Holdings news" --file /path/page.md
  session: am | pm | adhoc      kind: holdings_news | positions | holdings_review | impact
"""
import argparse, datetime as dt, json, os, ssl, sys, urllib.request, urllib.error

URL = "https://adcgzaiovsmztipkshws.supabase.co/rest/v1"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)
REPO = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))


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
        try:
            msg = json.loads(e.read().decode()).get("message", "")   # not "details": that echoes the row
        except ValueError:
            msg = ""
        if "private_briefs_no_secrets" in msg:
            sys.exit("REFUSED: the page has something that looks like a PAN, account/card number, OTP or password. Remove it and retry.")
        sys.exit(f"Not saved: HTTP {e.code} {msg[:200]}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--date", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--session", required=True, choices=["am", "pm", "adhoc"])
    ap.add_argument("--kind", required=True, choices=["holdings_news", "positions", "holdings_review", "impact"])
    ap.add_argument("--title", required=True)
    ap.add_argument("--file", required=True)
    a = ap.parse_args()
    if os.path.realpath(a.file).startswith(REPO + os.sep):
        sys.exit("REFUSED: keep private pages outside the repo folder (the repo is public).")
    with open(a.file, encoding="utf-8") as f:
        md = f.read().strip()
    if not md:
        sys.exit("Not saved: the page is empty.")
    owners = {r["user_id"] for r in call("GET", "/accounts?select=user_id")}
    if len(owners) != 1:
        sys.exit(f"Not saved: expected one owner, found {len(owners)}.")
    call("POST", "/private_briefs?on_conflict=user_id,brief_date,session,kind",
         {"user_id": owners.pop(), "brief_date": str(a.date), "session": a.session, "kind": a.kind, "title": a.title.strip(),
          "markdown": md, "updated_at": dt.datetime.now(dt.timezone.utc).isoformat()}, "resolution=merge-duplicates,return=minimal")
    print(f"Saved privately: {a.date} {a.session} {a.kind} ({len(md):,} characters)")


if __name__ == "__main__":
    main()
