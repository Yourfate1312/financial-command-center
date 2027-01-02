#!/usr/bin/env python3
"""Dashboard — keep market and sports briefs in Supabase (owner-only) instead of this public repo.

briefs/ and sports/ are only local working folders now (git ignores them, except README.md and market.json).
  python3 -I scripts/brief_store.py pull market|sports            fill the folder: last 45 days of briefs + working .json files
  python3 -I scripts/brief_store.py push market|sports BRIEF_ID   save that brief (+ briefs/pdf/ID.pdf if present) + changed .json files
Market briefs are always private (they hold the owner's portfolio) and are never written to public/.
Sports: owner's choice in Dashboard -> Settings -> Who can see my briefs (default Private). When Public, push also writes public/sports/
for you to commit; when Private, it removes public/sports/ if it is there. It prints which one applies.
No key here: the session proxy injects it. Brief text is never printed.
"""
import argparse, datetime as dt, json, os, re, shutil, ssl, sys, urllib.request, urllib.error

BASE = "https://adcgzaiovsmztipkshws.supabase.co"
CA = "/root/.ccr/ca-bundle.crt"
CTX = ssl.create_default_context(cafile=CA if os.path.exists(CA) else None)
ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
DIRS = {"market": "briefs", "sports": "sports"}
CAN_BE_PUBLIC = {"sports"}   # never add "market"
NOT_STORED = {"index", "market"}   # index is rebuilt from the table; market.json is the public price snapshot


def call(method, path, body=None, ctype="application/json", extra=None):
    h = {"apikey": "sb_secret_placeholder", "Content-Type": ctype, **(extra or {})}
    data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else None
    try:
        with urllib.request.urlopen(urllib.request.Request(BASE + path, data=data, headers=h, method=method), context=CTX, timeout=60) as r:
            t = r.read()
            return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        try:
            msg = json.loads(e.read().decode()).get("message", "")
        except ValueError:
            msg = ""
        if "briefs_no_secrets" in msg:
            sys.exit("REFUSED: the brief has something that looks like a PAN, account/card number, OTP or password. Fix the text and push again.")
        sys.exit(f"FAILED: HTTP {e.code} {msg[:200]}")


def write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def pull(kind, d, quiet=False):
    since = str(dt.date.today() - dt.timedelta(days=45))
    os.makedirs(os.path.join(d, "pdf") if kind == "market" else d, exist_ok=True)
    rows = call("GET", f"/rest/v1/briefs?select=brief_id,markdown&kind=eq.{kind}&brief_id=gte.{since}&order=brief_id.desc")
    for r in rows:
        write(os.path.join(d, r["brief_id"] + ".md"), r["markdown"])
    write(os.path.join(d, "index.json"), json.dumps({"dates": [r["brief_id"] for r in rows]}, indent=2))
    state = {}
    for r in call("GET", f"/rest/v1/brief_files?select=name,content,updated_at&kind=eq.{kind}"):
        write(os.path.join(d, r["name"] + ".json"), json.dumps(r["content"], ensure_ascii=False, indent=2))
        state[r["name"]] = r["updated_at"]
    write(os.path.join(d, ".store.json"), json.dumps(state))
    if not quiet:
        print(f"Pulled {len(rows)} {kind} briefs and {len(state)} working files into {DIRS[kind]}/")


def push(kind, d, bid):
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}(-pm)?", bid or ""):
        sys.exit("FAILED: brief id must be YYYY-MM-DD or YYYY-MM-DD-pm")
    try:
        with open(os.path.join(d, bid + ".md"), encoding="utf-8") as f:
            md = f.read()
        state = json.load(open(os.path.join(d, ".store.json")))
    except FileNotFoundError as e:
        sys.exit(f"FAILED: {os.path.basename(e.filename)} is missing (run pull first, then write the brief).")
    if not md.strip():
        sys.exit("FAILED: the brief is empty.")
    # read and check every working file before anything is saved
    live = {r["name"]: r for r in call("GET", f"/rest/v1/brief_files?select=name,content,updated_at&kind=eq.{kind}")}
    files = []
    for fn in sorted(os.listdir(d)):
        name = fn[:-5]
        if not fn.endswith(".json") or fn.startswith(".") or name in NOT_STORED:
            continue
        try:
            content = json.load(open(os.path.join(d, fn), encoding="utf-8"))
        except ValueError as e:
            sys.exit(f"FAILED: {fn} is not valid JSON ({e}). Nothing saved.")
        if name in live and live[name]["content"] == content:
            continue
        if name in live and live[name]["updated_at"] != state.get(name):
            sys.exit(f"FAILED: {fn} changed in Dashboard after your last pull. Keep your copy aside, pull, add your entries again, then push. Nothing saved.")
        files.append((name, content))
    prof = call("GET", f"/rest/v1/profiles?select=id,{kind}_brief_public")
    owners = {r["user_id"] for r in call("GET", "/rest/v1/accounts?select=user_id")}
    if len(owners) != 1:
        sys.exit(f"FAILED: expected one owner, found {len(owners)}.")
    uid, now = owners.pop(), dt.datetime.now(dt.timezone.utc).isoformat()
    public = kind in CAN_BE_PUBLIC and next((p[f"{kind}_brief_public"] for p in prof if p["id"] == uid), False) is True
    up = {"Prefer": "resolution=merge-duplicates,return=minimal"}
    pdf, row = os.path.join(d, "pdf", bid + ".pdf"), {"user_id": uid, "kind": kind, "brief_id": bid, "markdown": md, "updated_at": now}
    call("POST", "/rest/v1/briefs?on_conflict=user_id,kind,brief_id", row, extra=up)
    has_pdf = os.path.exists(pdf)
    if has_pdf:
        with open(pdf, "rb") as f:
            call("POST", f"/storage/v1/object/briefs/{uid}/{kind}/{bid}.pdf", f.read(), "application/pdf", {"x-upsert": "true"})
        call("POST", "/rest/v1/briefs?on_conflict=user_id,kind,brief_id", {**row, "has_pdf": True}, extra=up)
    for name, content in files:
        call("POST", "/rest/v1/brief_files?on_conflict=user_id,kind,name",
             {"user_id": uid, "kind": kind, "name": name, "content": content, "updated_at": now}, extra=up)
    got = call("GET", f"/rest/v1/briefs?select=markdown,has_pdf&kind=eq.{kind}&brief_id=eq.{bid}")
    if len(got) != 1 or got[0]["markdown"] != md or (has_pdf and not got[0]["has_pdf"]):
        sys.exit("FAILED: the saved copy does not match the file. Push again.")
    pull(kind, d, quiet=True)
    print(f"Saved to Dashboard: {kind} {bid}{' + PDF' if has_pdf else ''}" + (f" + {', '.join(n for n, _ in files)}" if files else ""))
    pub = os.path.join(ROOT, "public", kind)
    if public:
        os.makedirs(pub, exist_ok=True)
        write(os.path.join(pub, bid + ".md"), md)
        if has_pdf:
            shutil.copyfile(pdf, os.path.join(pub, bid + ".pdf"))
        print(f"Setting: PUBLIC. Commit and push public/{kind}/ to main.")
    elif os.path.isdir(pub):
        shutil.rmtree(pub)
        print(f"Setting: PRIVATE. The old public copies were removed: commit and push the deletion of public/{kind}/ to main.")
    else:
        print("Setting: PRIVATE. Nothing to commit.")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("action", choices=["pull", "push"])
    ap.add_argument("kind", choices=list(DIRS))
    ap.add_argument("brief_id", nargs="?")
    a = ap.parse_args()
    folder = os.path.join(ROOT, DIRS[a.kind])
    pull(a.kind, folder) if a.action == "pull" else push(a.kind, folder, a.brief_id)
