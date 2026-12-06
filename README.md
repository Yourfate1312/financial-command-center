# Sector Radar-J

Sector rotation and Relative Rotation Graph (RRG) dashboard for 42 NSE sector baskets (308 stocks), benchmarked to the Nifty 500.

- `index.html`: the whole site (vanilla HTML/CSS/JS, no build step)
- `data.json`: end-of-day dataset (Yahoo Finance EOD), as of the date inside the file

Method: weekly RS = sector / Nifty 500; RS-Ratio from EMA10/EMA30 of RS, RS-Momentum = 4-week change, each scaled by its own 2-year RMS and centred on 100. Rotation score = 10 × (0.6·zR + 0.4·zM), capped at ±30. Full details are on the site under "Method".

Personal research tool. Not investment advice; not SEBI-registered research.
