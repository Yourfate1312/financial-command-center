# Market briefs (private since 30 Dec 2026)

The briefs, their PDFs and working files are in Supabase (owner-only), not in this repo. This folder is a local working folder; git ignores everything here except this file and `market.json` (public price snapshot, rebuilt by a GitHub workflow).

1. `python3 -I scripts/brief_store.py pull market` fills it: last 45 days as `YYYY-MM-DD.md` (morning) / `YYYY-MM-DD-pm.md` (evening), `index.json`, and the logs `fii_dii`, `fo_setups`, `promoter_buys`, `lockins`, `money_trends`, `unlisted` (`.json`).
2. Write the brief and its PDF (`pdf/<id>.pdf`), update the logs.
3. `python3 -I scripts/brief_store.py push market <id>` saves them. Never `git add -f` files from here. Market briefs hold personal data and can never be made public: no setting, and the script never writes them to `public/`.
