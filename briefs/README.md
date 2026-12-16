# Daily market briefs

Written every morning by a scheduled Claude task and shown in FCC → Brief.

- `YYYY-MM-DD.md` — one brief per day (markdown; morning 11 sections, evening 12 sections; source links).
- `index.json` — `{ "dates": [...] }`, newest last; FCC reads it to list briefs.

Market information only — no personal or financial details of the FCC user go in these files (the repository is public).

Evening briefs (~19:40 IST) are saved as `YYYY-MM-DD-pm.md` and listed in `index.json` as `YYYY-MM-DD-pm`.
- `fii_dii.json` — running log of provisional FII/DII cash flows (NSE, ₹ cr) used for the running tally in each brief.
