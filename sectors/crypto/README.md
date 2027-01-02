# Crypto Sector Radar

Same method as the Indian Sector Radar (`../`), for crypto: 18 sector baskets (CoinGecko categories, one sector per coin) covering ~240 liquid coins from CoinGecko's top 500, benchmarked to the whole crypto market (all tracked coins, market-cap weighted). Baskets are market-cap weighted (circulating supply × price) with a 20% cap per coin. Stablecoins, wrapped / bridged / liquid-staking tokens and tokenized gold, stocks and funds are excluded.

- `index.html`: the site (copy of the stock radar's page, adapted for crypto)
- `data.json`: daily dataset, as of the UTC daily close inside the file
- `pipeline/refresh-crypto.mjs`: daily build (Yahoo Finance daily closes + CoinGecko circulating supply; free, no keys)
- `pipeline/build-universe.py`: rebuilds `universe.json` / `meta.json` from CoinGecko categories (run occasionally, e.g. monthly)

`.github/workflows/crypto-radar.yml` refreshes `data.json` every day at 05:40 IST (catch-up 07:10 IST). Dashboard shows it under Sectors → Crypto.

Personal research tool. Not investment advice.
