# Sector Radar-J

Sector rotation and Relative Rotation Graph (RRG) dashboard for 34 NSE sector baskets covering ~1,300 liquid mainboard stocks (market cap above Rs 1,000 cr, 60-day average traded value above Rs 1 cr), benchmarked to the Nifty 500. Baskets are market-cap weighted with a 20% cap per stock.

- `index.html`: the whole site (vanilla HTML/CSS/JS, no build step)
- `data.json`: end-of-day dataset (Yahoo Finance EOD), as of the date inside the file

Method: weekly RS = sector / Nifty 500; RS-Ratio from EMA10/EMA30 of RS, RS-Momentum = 4-week change, each scaled by its own 2-year RMS and centred on 100. Rotation score = 10 × (0.6·zR + 0.4·zM), capped at ±30. Full details are on the site under "Method".

Personal research tool. Not investment advice; not SEBI-registered research.

## Refreshing data
`pipeline/refresh-browser.js` rebuilds `data.json` from Yahoo Finance end-of-day prices for the stocks in `pipeline/universe.json`, using names and share counts from `pipeline/meta.json`. Run it in a browser tab on query1.finance.yahoo.com, save the output as `sectors/data.json`, commit and push; GitHub Pages redeploys within a minute. Dashboard shows it under the Sectors tab.

### Automatic and one-click refresh
Since 11 Dec 2026 this folder lives inside the Dashboard repo (merged from the former `sector-radar-j` repo with full history). `.github/workflows/sector-radar.yml` (repo root) runs `sectors/pipeline/refresh-node.mjs` at 18:45 IST Mon–Fri, with a 20:15 IST catch-up, and on demand (Actions → Sector Radar refresh → Run workflow, or the ↻ button on the site). It only commits `data.json` when the new dataset passes sanity checks and is newer than the current one.
