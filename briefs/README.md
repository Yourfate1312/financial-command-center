# Daily market briefs

Written every morning by a scheduled Claude task and shown in FCC → Brief.

- `YYYY-MM-DD.md` — one brief per day (markdown; morning 11 sections, evening 14 sections (from 28 Dec 2026; catastrophes, rumours and political tracker merged into one "Macro & Risk Watch"), including a promoter-buying radar and a lock-in expiry watch, an F&O dashboard and defined-risk setups; source links).
- `index.json` — `{ "dates": [...] }`, newest last; FCC reads it to list briefs.

Market information only — no personal or financial details of the FCC user go in these files (the repository is public).

Evening briefs (~19:40 IST) are saved as `YYYY-MM-DD-pm.md` and listed in `index.json` as `YYYY-MM-DD-pm`.
- `fii_dii.json` — running log of provisional FII/DII cash flows (NSE, ₹ cr) used for the running tally in each brief.
- `fo_setups.json` — log of illustrative defined-risk F&O setups from the briefs, with their review status.
- `promoter_buys.json` — log of promoter / promoter-group open-market purchases (≥ ₹50 lakh, inter-se transfers excluded) from the evening brief's Promoter Buying Radar.
- `lockins.json` — IPO lock-in expiry log (anchor 30/90-day, pre-IPO 6-month, promoter 18-month/3-year unlocks; mainboard and SME) with what holders did after each unlock (bulk/block deals, price vs Nifty), from the evening brief's Lock-in Expiry Watch.
- `pdf/<id>.pdf` — print version of each brief (same id as the Markdown file, e.g. `2026-12-25-pm.pdf`), rendered by `tools/brief-pdf`. Market information only.
- `money_trends.json` — log of topics covered in "Where Money Is Going" (date, session, topic), so topics are not repeated within 14 days.
- `unlisted.json` — unlisted (pre-IPO) share price quotes {date, company, price, source}, logged each morning to track moves.
