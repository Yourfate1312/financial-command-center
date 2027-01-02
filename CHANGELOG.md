# Dashboard CHANGELOG

## 2027-01-02 — Statement opener can use a saved key
- `open_pdf.py --key-env` opens a locked statement with a key the owner saves in their own environment settings. The key is never printed and is masked in the extracted text. Nothing is stored in this repo.

**Files modified:** scripts/open_pdf.py, CHANGELOG.md
**Database changes:** none

## 2027-01-02 — One web address only
- The owner decided to drop the Vercel backup site. GitHub Pages is the only host; nothing in the app depended on Vercel. The Vercel project is deleted.

**Files modified:** MASTER_SPEC.md, PENDING_PC_TASKS.md, sw.js (comment), CHANGELOG.md
**Database changes:** none

## 2027-01-02 — Repo and main web address renamed
- The owner renamed the GitHub repo to `jainiels-dashboard`. Main address: https://yourfate1312.github.io/jainiels-dashboard/. The earlier Pages address no longer opens; GitHub forwards the earlier repo name, so never create a new repo with it.
- Links in the docs and the Sector Radar refresh buttons now use the new name. The Vercel backup address is unchanged for now.

**Files modified:** sectors/index.html, sectors/crypto/index.html, sw.js (comment and cache v9), MASTER_SPEC.md, PENDING_PC_TASKS.md, CHANGELOG.md
**Database changes:** none

## 2027-01-02 — App renamed "Jainiel’s dashboard"; old name removed
- Display name, icons ("JD"), home-screen label, in-app wording, older full version, download file names, brief PDF header, docs and scripts all use the new name. Docs lost their old prefix (for example `CHANGELOG.md`), as did four scripts: `backup.py`, `card_ingest.py`, `integrity.py`, `reconcile.py`. `briefs/market.json` key is now `breadth`.
- Kept on purpose: the repo name and links; database function names and the `fcc.*` settings saved on each device (never shown; renaming them can break a running app); old migrations, which are a record of what ran. New database functions should not use the prefix.

**Files modified:** all docs, scripts, index.html, legacy-full.html, manifest.webmanifest, sw.js (cache v8), icons/, sectors/, tools/, briefs/market.json, .github/workflows/
**Database changes:** wording only, in saved briefs and brief working files

## 2027-01-01 — "To recover" counts the MTF loan
- Shares bought on broker margin (MTF) were in Portfolio (MTM) while the loan behind them was left out, so To recover was understated. It is now money put in + MTF loan owed − market value, in the Portfolio tile, its notes, Copy for Claude and the `portfolio_mtm.py` printout. The loan is any open creditor with "MTF" in its name; with none, the figure is unchanged.
- Net Worth, Portfolio (cost) and Portfolio (MTM) are unchanged (the loan was already a creditor).

**Files modified:** index.html, scripts/portfolio_mtm.py, MASTER_SPEC.md, DATABASE_SCHEMA.md, CHANGELOG.md
**Database changes:** none

## 2026-12-30 — Market briefs locked to private (Migration 043)
- Market briefs now include the owner's portfolio, so the Public option is gone for them: database constraint `market_briefs_always_private`, `scripts/brief_store.py` never writes them to `public/`, and Settings shows "Always private". Sports keeps its Private / Public choice.

**Files modified:** migrations/043_market_briefs_locked.sql, scripts/brief_store.py, index.html, briefs/README.md, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** check constraint on `profiles.market_brief_public`

## 2026-12-30 — Market and sports briefs are private (Migration 042)
- Briefs, their working files and PDFs moved from this public repo to Supabase: tables `briefs` and `brief_files`, private storage bucket `briefs`. Only the owner's login can read them; the app cannot write them. Every copy was compared with the original before the public files were removed. Earlier versions remain in this repo's history.
- **Settings → Who can see my briefs:** Private / Public for market and for sports (default Private). A change applies from the next brief. Balances, portfolio and holdings pages have no Public option.
- `scripts/brief_store.py` pull / push replaces committing briefs. `briefs/` and `sports/` are now git-ignored working folders; `briefs/market.json` (public price snapshot) stays.
- Missing-brief check moved from the GitHub freshness workflow (which cannot see private data) to `scripts/integrity.py` in the 20:40 IST task.
- Nightly backup and Settings → Backup include both tables (not the PDFs).

**Files modified:** migrations/042_briefs_private.sql, scripts/brief_store.py, scripts/backup.py, scripts/integrity.py, scripts/freshness_check.py, index.html, .gitignore, briefs/, sports/, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** tables `briefs`, `brief_files`; bucket `briefs`; `profiles.market_brief_public`, `profiles.sports_brief_public`

## 2026-12-30 — No separate Private tab
- Owner: no separate private section. Holdings news and positions now open above the market brief of the same date and session; ad hoc pages (e.g. a holdings review) have their own entry in the Brief date list. Storage and access are unchanged (`private_briefs`, owner only).

**Files modified:** index.html, MASTER_SPEC.md, CHANGELOG.md

## 2026-12-30 — Private pages in the Brief tab (Migration 041)
- Brief has a third switch, **Private**: holdings news, positions, holdings reviews and portfolio impact. Pages live in Supabase (`private_briefs`), never in this repo, and nothing is kept on the device.
- Only the owner's login can read them; the app cannot write, change or delete them. `scripts/private_brief_push.py` saves a page (same date + session + kind replaces it) and refuses files inside the repo folder.
- The table refuses text that looks like a PAN, an account / card number (9+ digits in a row), or an OTP / CVV / password. Links are not checked.
- Included in the nightly backup and in Settings → Backup.

**Files modified:** migrations/041_private_briefs.sql, scripts/private_brief_push.py, scripts/backup.py, index.html, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** table `private_briefs`; function `fcc_private_text_ok`

## 2026-12-28 — Security gaps closed (Migration 040)
- The old EMI functions (`create_emi_plan`, `record_emi_payment`, `foreclose_emi_plan`) can no longer be called by visitors or logged-in users. Only the retired `legacy-full.html` used them, so its EMI buttons no longer work.
- New sign-ups are switched off in Supabase; the existing login is unaffected.
- supabase-js is fixed at 2.121.0 with an integrity hash, so a changed file will not load. Upgrades are now manual: change the version and the hash together.
- `reconcile.py` looks up the owner from the account; no user ID in the repo files. Never put one in a script again.

**Files modified:** migrations/040_lock_emi_functions.sql, index.html, legacy-full.html, scripts/reconcile.py, CHANGELOG.md
**Database changes:** execute rights on three functions; Auth setting `disable_signup` = true

## 2026-12-27 — Cleaner screens and new look
Display only: no migration, and no calculation, record or save path changes.
- **Phone menu:** Home, Update, Portfolio, Brief, More (Sectors, Gambling, Ledger, Settings). Desktop tabs unchanged. `?page=portfolio` now works.
- **Home:** Assets and Liabilities with totals; five latest changes, with each day's price updates and FD interest rolled up; "Needs attention" shows only when something is due.
- **Update:** one line per item, tap to open, "Open all"; edited items stay amber when folded; the save bar appears once something is typed.
- **Portfolio:** explanations behind ⓘ; one card per holding on the phone, table on desktop.
- **Gambling:** forms open from a button; Delete is inside each entry; open bets stay expanded; tapping odds opens the bet form.
- **Ledger:** grouped by day, 30 rows at a time. Totals and CSV still cover every filtered row.
- **Settings:** five sections that open when tapped.
- **Look:** Inter font, rounded cards, line icons; amber mainly for actions, the active tab and edits. Net Worth chart has a ₹ scale and a touch / hover readout.

**Files modified:** index.html, manifest.webmanifest, CHANGELOG.md, MASTER_SPEC.md

## 2026-12-27 — Brief: PDF button and in-page viewer
- Brief → Market shows **Open PDF** and a **Text / PDF** switch when `briefs/pdf/<id>.pdf` exists for the selected brief (hidden for older briefs and sports). The Text / PDF choice is remembered on the device; browsers that can't show a PDF in a page (e.g. Android Chrome) get the button only.
- Switching dates quickly no longer lets a slower, earlier brief overwrite the newer one. No migration.

**Files modified:** index.html, CHANGELOG.md, MASTER_SPEC.md

## 2026-12-27 — Portfolio MTM moved to the Market Brief chat
- The 07:40 / 19:40 IST portfolio MTM + stock-update tasks now run and report in the **"Market Brief"** chat; the Dashboard chat copies are switched off. Same script, times and marks; nothing changes in the app.
- Owner rule: the Dashboard chat is only for edits and changes to Dashboard. It keeps the 20:40 checks, 21:20 reconciliation, 23:40 backup and the month-end pack.

## 2026-12-22 — Statement reconciliation (Migration 039)
- `fcc_reconcile(account, date, statement_balance, note, source)` records a statement's closing balance against Dashboard's balance for that account on that date (from the ledger) and stores the difference. Comparison only; never changes a balance. New `account_reconciliations.source`.
- `scripts/reconcile.py` records one reconciliation; `scripts/open_pdf.py` opens a password-protected statement PDF and prints its text — name+DOB statements (Kotak, CSB) by trying the 366 day/month combinations locally (no DOB stored), PAN/CRN statements with a one-time password that is never written anywhere.
- Daily statement watcher (21:20 IST) scans the connected inboxes, reconciles each new statement, labels the email, and reports matches / differences. Books start 21 Dec, so the first real reconciliation is the December statements (early January).

**Files modified:** migrations/039_reconcile.sql, scripts/reconcile.py, scripts/open_pdf.py, DATABASE_SCHEMA.md, CHANGELOG.md
**Database changes:** `account_reconciliations.source`; new `fcc_reconcile`

## 2026-12-22 — Groww at true market value + "To recover" (Migration 038)
- Fix: Net Worth at market used cost + (holdings MV − holdings lot cost), so the part of cost not in any share stayed at cost and overstated market value. Now Groww at market = **holdings at market + broker wallet cash** (`accounts.mtm_cash`, owner-supplied); `mtm_adjust` = market − cost. Nothing is written off: cost = money put in.
- Portfolio tiles: **Portfolio (cost) · money put in**, **Portfolio (MTM)**, **To recover** (money put in − market), **Shares (cost)**, **Shares (MTM)**. `portfolio_mtm.py` and `integrity.py` use the same definitions.
- Requested by the owner via the Market Brief chat and confirmed in the Dashboard chat (four figures kept).

**Files modified:** migrations/038_portfolio_market_value.sql, index.html, scripts/portfolio_mtm.py, scripts/integrity.py, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** `accounts.mtm_cash`; `fcc_portfolio_mtm_apply` redefined

## 2026-12-21 — Nightly backups, daily integrity check, month-end pack
- **Nightly backup** at 23:40 IST: `scripts/backup.py` exports every Dashboard table to one JSON (with a net-worth-vs-ledger check), uploaded to the owner's private Google Drive folder "Dashboard Backups"; 30 days kept. Pre-opening history and earlier private snapshots archived there once. Nothing goes to the repo.
- **Daily integrity check** in the 20:40 IST run: `scripts/integrity.py` (read-only) — Net Worth = ledger, Stake provision, FD accrual / maturities, cards vs statements, open Stake updates, gambling month vs limit, portfolio marks, Groww MTM.
- **Month-end pack** on the 1st at 09:40 IST: a private page with the balance sheet, Net Worth bridge, gambling vs limit, four portfolio figures, debt movement and takeaways.

**Files modified:** scripts/backup.py, scripts/integrity.py, CHANGELOG.md
**Database changes:** None

## 2026-12-21 — App lock: cold start follows the auto-lock timer
- Fix: a fresh app start always asked for the PIN, so on phones (which often close a backgrounded app) "After 1 / 5 / 15 minutes" behaved like "Immediately". Now a cold start opens straight in if Dashboard was left unlocked less than the auto-lock time ago; "Immediately", a manual Lock Now, or no record of leaving still ask for the PIN. The time left is recorded on hide/close and never pushed later by a later close.
- The setting is stored per device and per link (GitHub Pages and the Vercel backup are separate sites with separate storage).

**Files modified:** index.html, CHANGELOG.md
**Database changes:** None

## 2026-12-21 — Groww at MTM with cost alongside, FD terms, gambling guardrail (Migration 037)
- Owner rule (supersedes 036): Groww counts in **Net Worth at MTM** (cost + shares' gain/loss), cost shown alongside. Each 07:40 / 19:40 mark re-values the linked accounts through the ledger (source MTM).
- **Portfolio:** four tiles — Portfolio (cost) = at-cost account balances; Portfolio (MTM) = that + Shares (MTM) − Shares (cost); Shares (cost) = lot cost; Shares (MTM) = market value. `portfolio_mtm.py` prints the same four.
- **FD terms** entered for both FDs (auto-renewal); interest now accrues daily.
- **Gambling guardrail:** `profiles.gambling_monthly_limit` (Migration 037). Gambling tab shows this month's combined P&L (snooker + cards + Stake + settled bets) against the limit, with warnings at 75% / 100% on the Gambling tab, Home and in the 20:40 check. Information only — nothing is blocked.

**Files modified:** index.html, scripts/portfolio_mtm.py, migrations/037_gambling_limit.sql, DATABASE_SCHEMA.md, MASTER_SPEC.md, PENDING_PC_TASKS.md, CHANGELOG.md
**Database changes:** `profiles.gambling_monthly_limit`; FD terms (data); Groww `mtm_source` re-linked (data)

## 2026-12-21 — Crypto dashboard: market pulse, screener columns, crypto MTM
- **Crypto Radar → Market pulse** (live in the browser, daily fallback copy in `sectors/crypto/data.json` → `pulse`): total crypto market cap and 24h change, whole-market dominance (BTC / ETH / alts), Fear & Greed (30-day trend), stablecoin supply (dry powder, 7d / 30d), BTC and ETH perp funding (OKX, per 8h, annualised, 30-day avg) and open interest (OKX, 1d / 7d) with long/short account ratio; plus a plain-English *Reading* (fear/greed extremes, liquidity, leverage crowding). Sources: CoinGecko, alternative.me, DefiLlama, OKX public API — free, no keys. Binance/Bybit are geo-blocked from cloud servers, so OKX is used.
- **Top coins screener:** new columns *vs ATH* (CoinGecko) and *Vol ×* (last day's traded value ÷ 30-day average), presets *Volume spike (≥2×)* and *Deep below ATH*.
- **Data fix:** Yahoo rounds daily closes of sub-$0.001 coins (PEPE, SHIB, BONK…); those now use CoinGecko daily history (365 days, dates aligned to Yahoo's bars).
- **Crypto holdings:** `scripts/portfolio_mtm.py` now marks category *Crypto* at CoinGecko's live INR price (day change = 24h), so crypto gets the same daily MTM and stock updates as shares; Portfolio's Crypto table already showed live ₹ prices.
- Strip label: "BTC share (tracked coins)" vs the pulse's whole-market dominance (which includes stablecoins).

**Files modified:** sectors/crypto/index.html, sectors/crypto/pipeline/refresh-crypto.mjs, sectors/crypto/data.json, scripts/portfolio_mtm.py, CHANGELOG.md
**Database changes:** None

## 2026-12-21 — Crypto Sector Radar
- New **Dashboard → Sectors → Crypto** (switch beside *Indian stocks*; choice remembered): RRG, leaderboard, timeline, top coins and watchlist for **18 crypto sectors** (~240 liquid coins from CoinGecko's top 500), benchmarked to the whole crypto market. Same method as the stock radar (weekly RS, EMA10/EMA30 RS-Ratio, 4-week RS-Momentum, 2-year RMS scaling, 20%-capped market-cap baskets).
- Sectors from CoinGecko's own category lists, one per coin in a fixed priority order, plus a few documented overrides (e.g. NEAR / ICP as Layer 1). Stablecoins, wrapped / bridged / liquid-staking tokens and tokenized gold / stocks / funds excluded.
- Data: Yahoo Finance daily closes (00:00 UTC) + CoinGecko circulating supply, free, no keys. `.github/workflows/crypto-radar.yml` refreshes daily at 05:40 IST (catch-up 07:10). Strip: Bitcoin, Ethereum, ETH/BTC, BTC dominance, Crypto Market index, coin A/D.

**Files added/modified:** sectors/crypto/ (index.html, data.json, README.md, pipeline/), .github/workflows/crypto-radar.yml, index.html, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** None

## 2026-12-21 — Portfolio at cost, MTM per stock, stock updates (Migration 036)
- Owner rule: the portfolio **as a whole is carried at cost** (the at-cost account balances: balance-sheet cost plus top-ups) — Net Worth back at cost; the 035 links released through the ledger (source MTM). The 035 mechanism stays available, unused.
- **MTM per stock only:** Portfolio shows each stock's price, day move, MTM value and MTM P&L vs its own lot cost; total tiles are cost only. A cost check shows the part of portfolio cost not allocated to any stock.
- **Stock updates:** `portfolio_marks.updates` holds per-stock notes; the 07:40 / 19:40 runs research news for each holding and save it with `portfolio_mtm.py --updates`; shown under each stock.

**Files modified:** migrations/036_portfolio_cost_nw.sql, scripts/portfolio_mtm.py, index.html, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** `portfolio_marks.updates`; linked accounts released (Net Worth at cost)

## 2026-12-21 — Net Worth at market value (Migration 035)
- Investment accounts linked to Portfolio (`accounts.mtm_source` = `india` | `us`) now count in Net Worth at **market value**: balance stays the **cost** (Update → add to cost unchanged) plus `mtm_adjust` = holdings market value − holdings cost from the latest portfolio mark.
- Each mark (07:40 / 19:40 IST, Mon–Fri) calls `fcc_portfolio_mtm_apply`, which moves `mtm_adjust` and writes a ledger row (source **MTM**), so the ledger's running Net Worth still equals Net Worth. Unpriced holdings count at cost.
- Opening: MTM is zeroed before the reset and the latest mark re-applied at books start.
- App: Home group "Investments (MTM)", ledger shows the MTM part of each move.
- Cost kept for comparison: account balances stay at cost; Home shows **Net Worth at cost** and the MTM difference under the headline figure; Portfolio's *Daily cost & MTM* table keeps both for every mark; each ledger MTM row shows the before/after MTM part.

**Files modified:** migrations/035_nw_at_mtm.sql, scripts/portfolio_mtm.py, index.html, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** `accounts.mtm_source`, `mtm_adjust`, `mtm_as_of`; `fcc_reset_nw`, `fcc_ledger_accounts`, `fcc_open_books` redefined; new `fcc_portfolio_mtm_apply`

## 2026-12-21 — Daily portfolio cost & MTM (Migration 034)
- `scripts/portfolio_mtm.py` marks every holding to market (Yahoo Finance: NSE `.NS` → BSE `.BO`; US stocks × USD/INR) and upserts one row per date and session into `portfolio_marks`. Runs at the market-brief times (07:40 and 19:40 IST, Mon–Fri) as scheduled tasks in the Dashboard chat; secret key from the network proxy, no holdings or figures in the repo.
- Portfolio uses the latest mark for prices (ETFs and US stocks now priced, not shown at cost) and adds a **Daily cost & MTM** table (cost, MTM, unrealised, day change, change vs previous mark).
- Information only — Net Worth still carries investment accounts at cost.

**Files modified:** scripts/portfolio_mtm.py, migrations/034_portfolio_marks.sql, index.html, DATABASE_SCHEMA.md, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** new table `portfolio_marks`

## 2026-12-21 — Gambling section (Migration 033)
- Tab **Sessions → Gambling** with chips **Snooker · Cards · Stake · Bets**.
- **Snooker / Cards:** session-wise P&L (won/lost ₹), settled to a cash/bank account **or a person** (win → Dr up / Cr down; loss → the reverse). Venue, players, note; running total, win rate, best/worst, by month and by venue. Edits refused — delete (auto-reversed) and re-enter. Old `poker` rows show under Cards.
- **Stake:** one update = new Stake balance + new figure for each Stake person (or a new one). Dashboard posts all of it in one `fcc_update` (tax provision follows), and checks it: P&L implied = ΔStake + Δpeople (Dr +, Cr −) against the P&L the owner noted. Mismatch is refused unless saved as *unreconciled* (difference kept); P&L can be left *on hold* and added later.
- Built-in checks run live: backup → dry run with rollback → commit; Net Worth and ledger unchanged by the migration.

**Files modified:** index.html, migrations/033_gambling.sql, MASTER_SPEC.md, DATABASE_SCHEMA.md, CHANGELOG.md
**Database changes:** `game_sessions` (+ `cards`, `loan_id`, `venue`, `players`; account or person), new `stake_sessions`, functions `fcc_stake_session`, `fcc_stake_session_pnl`

## 2026-12-18 — Credit Card Auditor chat linked to Dashboard
- New **"Credit Card Auditor"** chat (Claude app) audits Kotak and IDFC card statements from Gmail and ends each audit with an **Dashboard entry** block for Update → Credit cards — statement (statement date, outstanding excl. EMI, EMI outstanding incl. future interest + GST).
- Owner enters the figures; nothing is written to Supabase from the chat, and no statement figures are stored in this public repo. Provisional figures wait until the bank's own statement confirms them.

**Files modified:** MASTER_SPEC.md, CHANGELOG.md
**Database changes:** None (existing card template and `cc_statements`)

## 2026-12-18 — Card writer script + main-only rule
- `scripts/card_ingest.py`: writes one audited card statement to `cc_statements` (same checks as Update → Credit cards: not future, not before books start, never over a newer statement, same date replaced, figures verified after write). Uses the Supabase secret key supplied by the environment's network proxy; no key or figures in the repo.
- Owner rule: all edits go straight to `main` (AI_INSTRUCTIONS.md → BRANCHES).

**Files modified:** scripts/card_ingest.py, AI_INSTRUCTIONS.md, CHANGELOG.md
**Database changes:** None

## 2026-12-18 — Portfolio: Crypto table
- Portfolio now shows overall tiles (total value, cost, unrealised, realised) plus separate **Securities** and **Crypto** sections, each with its own tiles and table.
- Crypto = investments with category `Crypto`; live INR prices and 24h change from CoinGecko (public, CORS-enabled, called from the browser; unknown symbols resolved via CoinGecko search). Information only — Net Worth unchanged.
- `sw.js` cache → `app-shell-v6`.

**Files modified:** index.html, sw.js, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** None

## 2026-12-18 — Portfolio screen + securities work moves to the Market Brief chat
- **Rule amendment (owner):** anything securities-related (portfolio, holdings, F&O, market sections of the briefs) may be created, edited or deleted from the "Market Brief" chat. Other development stays in the Dashboard chat.
- New **Portfolio** screen (8th tab; "Folio" on the phone bar): holdings from `investments` / `investment_lots` / `investment_sales`, priced at the Sector Radar end-of-day close; tiles for market value, cost, unrealised and realised P&L, day change; table with weights; cost check against at-cost investment accounts; "Copy for Claude" summary. **Information only — Net Worth unchanged.** Unpriced holdings (MFs, ETFs outside the radar) are shown at cost.
- Briefs: morning brief now 13 sections and evening 14, adding an **F&O dashboard** (OI walls, PCR, max pain, FII index-futures positioning, ban list, buildup, VIX-implied move) and **defined-risk F&O setups** (≈₹10k max loss each; evening reviews open setups). New public logs `briefs/fii_dii.json` (FII/DII running tally) and `briefs/fo_setups.json` (setup tracking). Earlier this week (16 Dec) the briefs adopted the Daily Market Brief sourcing rules (two sources, footnotes, Biggest Movers, IPO Watch).
- `sw.js` cache bumped to `app-shell-v5`.

**Files modified:** index.html, sw.js, MASTER_SPEC.md, CHANGELOG.md
**Database changes:** None (uses existing tables; RLS unchanged)

## 2026-12-21 — Dashboard opened (books start 21 Dec 2026)
- Opening posted by Claude through the Supabase Management API from the owner's balance sheet (one transaction: private backup → dry run with rollback → real run; Net Worth check built in).
- Owner rule: no details before the opening in Dashboard. Pre-opening records were removed from Dashboard and kept privately outside Dashboard and this repo.
- Migration 032 was run from chat the same day; the "SQL only from the home PC" rule is retired.

## 2026-12-21 — Automatic tax provision (Migration 032; run from the home PC)
- New account settings `tax_provision_pct` + `tax_provision_loan_id`. With Stake at 5%, a creditor line ("Stake tax provision", or a linked one) is kept at round(max(balance,0) × 5%, 2) by a database trigger after every balance / % / Net-Worth-flag / close change, via single-entry loan entries — so Net Worth (accounts + Dr − Cr) and the permanent ledger stay correct with no change to the Net Worth formula. Moving the provision to another line releases the old one to ₹0. Opening: `fcc_open_books` trues every provision up to the opening figures, dated the opening date. Credit cards can't carry a provision.
- Dashboard screens: Settings → account → "Tax provision %" and "Provision line"; Update shows "tax provision ±₹x (5%)" in the line and in the Net Worth preview, and locks the auto line; Opening fills the auto line from the account figure.
- Tested on local Postgres (create, increase, drop to 0, % off/on, relink both ways, opening true-up, card refused, re-run safe, ledger nw_after = Net Worth) and in the browser (desktop + mobile; DB Net Worth change = preview).
- A family MF allocation is confirmed as a liability: enter as its own Cr line at the opening.

## 2026-12-18 — Bets dashboard (Sessions → Bets)
- Sessions tab now has a **Sessions | Bets** switch (remembers the last choice). Bets uses the existing Supabase `bets` table (bet_date, sport, match, stake, odds, outcome pending/win/loss/push) — **no migration**.
- **P/L only:** bets never change account balances or Net Worth (betting wallets keep being updated on the Update screen — avoids double counting).
- Log a bet (stake, decimal odds, result) with return/profit preview; open bets with one-tap Won / Lost / Void; Reopen and Delete; tiles for Net P/L, ROI, win rate (voids excluded), open stake; by-sport and by-month tables; biggest win/loss; CSV export.
- **Today's odds** board on the same screen, read from `sports/odds.json` written by the Sports Briefing chat (08:10 IST and on "R") — free, no odds API. Tap a price to pre-fill the bet form; past matches are hidden; shows the snapshot time.
- Tested on local Postgres via the bridge (desktop + mobile): P/L maths reconciles, Net Worth unchanged, no overflow.

## 2026-12-14 — Sports briefing + chats split by purpose
- Brief tab now has a **Market | Sports** switch (remembers the last choice). Sports reports live in `sports/YYYY-MM-DD.md` + `sports/index.json`; paragraphs keep single line breaks so LEAGUE / MATCH / WHEN / ODDS lines stay separate.
- New **"Sports Briefing"** chat (Claude app) holds the owner's sports-report instructions: typing **R** there generates a fresh report (today + next 2 days + following night, IST) and publishes it to Dashboard; a daily task runs it at 08:10 IST.
- Market briefs moved back to the **"Market Brief"** chat (07:40 and 19:40 IST, with the market snapshot and evening Sector Radar refresh). The Dashboard chat keeps the 20:40 IST checks/artifact sync and development work.

## 2026-12-14 — Evening brief refreshes Sector Radar first
- The 19:40 IST evening brief task (Dashboard chat) now always runs `sector-radar.yml` on weekdays, waits for it, checks asof = today and Nifty matches the close, then runs the market snapshot, then writes. Briefs always use closing prices. GitHub's own 18:45/20:15 schedules (which run hours late here) and the 20:40 check stay as backups.

## 2026-12-14 — Exact market figures for briefs + "Today in 30 seconds"
- New `.github/workflows/market-snapshot.yml` → `scripts/market_snapshot.py` writes `briefs/market.json`: Nifty, Sensex, Bank Nifty, Fin Nifty, Midcap 150, Smallcap 250, India VIX, USD/INR, Brent, WTI, gold, silver, DXY, US 10Y, S&P 500 / Nasdaq / Dow / S&P futures, Nikkei, Hang Seng, Kospi (Yahoo Finance, with timestamps and last 3 daily closes), gold/silver ratio, and Dashboard universe breadth. Free; no keys.
- Each brief task (this chat) now runs the snapshot first and uses those figures as the primary numbers; FII/DII (NSE blocks cloud servers), GIFT Nifty and MCX still come from dated news or "not confirmed".
- Every brief now opens with a 5-line "Today in 30 seconds" box.
- Rename recorded as potential task P1 in PENDING_PC_TASKS.md.

## 2026-12-14 — Freshness alarm fix
- GitHub starts this repo's scheduled runs 10–14 hours late, so the 21:30 IST check was firing mid-morning and flagging that evening's brief as missing (false failure emails 12–14 Dec). `scripts/freshness_check.py` now checks only briefs already due (morning after 08:40 IST, evening after 20:40 IST, otherwise the previous day's). The 20:40 IST check in the Dashboard chat remains the on-time safety net.

## 2026-12-11 — One control chat for Dashboard
- All Dashboard scheduled tasks now run in the Dashboard Claude Code chat (no new chat per run): morning brief 7:40 IST, evening brief 19:40 IST, Dashboard → Sector Radar-J artifact sync 20:40 IST. The separate "Market Brief" chat tasks and the new-chat artifact sync are switched off.
- GitHub Actions (no chat needed): Sector Radar refresh 18:45 + 20:15 IST Mon–Fri; freshness alarm 21:30 IST.
- Manual items added to PENDING_PC_TASKS.md (9–12).

## 2026-12-11 — Sector Radar-J repo merged into Dashboard
- The former `Yourfate1312/sector-radar-j` repo is merged into Dashboard under `sectors/` with its full history (22 commits). Dashboard is now the single source for the radar: page (`sectors/index.html`), data (`sectors/data.json`), pipeline (`sectors/pipeline/`: universe, names + share counts, Node refresh).
- `.github/workflows/sector-radar.yml` now runs the radar's own pipeline (`sectors/pipeline/refresh-node.mjs`) at 18:45 IST Mon–Fri plus a 20:15 IST catch-up. Dashboard's interim Python rebuild (`scripts/sector_radar.py`, `scripts/sector_radar_universe.json`) and the artifact-version tracking/validation files are removed — no second engine, no share-count approximations.
- The radar's ↻ Refresh button now targets this repo's `sector-radar.yml`.
- Artifact → Dashboard 3-hourly check stopped (the artifact is now downstream of Dashboard). The freshness alarm (21:30 IST) is unchanged.
- Old repo retired: its README points here and its refresh workflow is disabled (archive it from GitHub settings). The scheduled "Sync Sector Radar-J artifact" task now copies `sectors/index.html` + `sectors/data.json` from Dashboard to the Claude artifact at 20:42 IST daily.

## 2026-12-11 — Source → Dashboard freshness (target: within hours, max 1 day)
- Sector Radar artifact check every 3 hours, 09:07–21:07 IST (was daily).
- Sector prices: second run at 19:15 IST Mon–Fri as a catch-up if the 16:45 run fails or Yahoo is late.
- New `freshness.yml` + `scripts/freshness_check.py` at 21:30 IST: fails (GitHub emails the owner) if sector data is more than 1 trading day old or today's morning/evening brief is missing.
- Sectors tab shows "Prices as of … close · radar design synced …" and a warning banner if prices are over 1 trading day old. Brief tab already warns when today's brief is missing.

## 2026-12-11 — Sector Radar synced to artifact version 1796985573-73ce (new method)
- Page and method mirrored from the artifact: 34 sectors (each stock in exactly one), ~1,359 NSE mainboard stocks (mcap > ₹1,000 cr, SME excluded), liquidity filter ≥ ₹1 cr ADTV over 60 sessions, market-cap-weighted baskets (shares × previous close) with a 20% single-stock cap. Stock rows now carry mcap and ADTV; sectors carry total mcap.
- Shares outstanding come from the artifact (mcap ÷ price on 11 Dec), adjusted for later splits/bonuses from Yahoo; refreshed whenever the artifact is re-synced. Stored in `scripts/sector_radar_universe.json`.
- Validation vs the artifact's own 11 Dec data: quadrants 34/34, top-5 5/5, RS-Ratio mean diff 0.29, RS-Mom 0.19. Price match was lower (598/1,343 within 0.5%) because the artifact's 11 Dec prices were an intraday snapshot (e.g. Nifty 50 −0.11% vs actual close +0.79%); our figures match the close. 16 symbols unavailable on Yahoo (listed in the radar's Method → dropped).

## 2026-12-11 — Sector Radar artifact sync (daily check)
- A daily scheduled Claude task (16:07 IST) checks the Sector Radar-J artifact for a new version (tracked in `sectors/ARTIFACT_VERSION.json`). If there is one, it mirrors the page into `sectors/index.html` and the baskets into `scripts/sector_radar_universe.json`, adapting the script if the method or data shape changed. Before going live, the workflow validates against the artifact's own data (`sectors/reference/artifact-data.json`, new `check_file` input); on a failed check it reverts and records `failed_version`.

## 2026-12-11 — Sector Radar daily refresh (GitHub Actions)
- `.github/workflows/sector-radar.yml` runs `scripts/sector_radar.py` at 16:45 IST Mon–Fri: downloads Yahoo Finance end-of-day prices (308 stocks, 8 indices), rebuilds `sectors/data.json` with the radar's stated method, commits to `main`. Universe: `scripts/sector_radar_universe.json`.
- Safeguards: no commit on holidays (no new trading day); keeps the last good data if Nifty 500 is missing or fewer than 80% of stocks load.
- Validated against the 4 Dec 2026 data: quadrants 42/42, stock prices 308/308, indices match; RS-Ratio mean difference 0.18.
- Free (GitHub Actions on a public repo). No secrets, no Supabase, public market data only. Manual run: Actions → Sector Radar refresh → Run workflow.

## 2026-12-11 — Sectors tab (Sector Radar-J)
- New **Sectors** screen (desktop + mobile) embedding Sector Radar-J from `sectors/` (`index.html` + `data.json`): RRG of 42 NSE sector baskets vs Nifty 500, insights, quadrants, leaderboard, watchlist (saved in the browser), method. "Open full screen" link. Page widens on this tab only.
- Data was end-of-day market data as of 4 Dec 2026 (copied from the artifact); refreshed daily from the entry above. Public market data only. No migration.

## 2026-12-11 — Evening market brief (19:40 IST)
- Second scheduled task writes an evening brief at ~19:40 IST to `briefs/YYYY-MM-DD-pm.md`; `briefs/index.json` lists it as `YYYY-MM-DD-pm`. Brief tab labels each entry Morning / Evening and opens the newest. Free (Claude plan), no migration.

## 2026-12-11 — Daily market brief (Brief tab, free)
- New **Brief** screen (desktop + mobile tab). Shows the day's market overview from `briefs/YYYY-MM-DD.md`; pick earlier days from the list (`briefs/index.json`). A banner shows if today's brief is not in yet.
- Briefs are written each morning (~7:40 IST) by a scheduled Claude Code task on the existing Claude plan — no API key, no paid usage. The task commits the file to `main`; follow-up questions go in the Claude app session it creates.
- Briefs hold public market information only (repo is public). Analysis, not financial advice.
- Markdown is escaped before display (no HTML/script from the file runs); links open in a new tab.
- Startup: FD accrual call no longer blocks the app if it fails.
- No migration needed.

## 2026-12-10 — Simple Dashboard: Net Worth only, with a full ledger (Migration 031)
- New app with five screens: Home (Net Worth, trend, breakdown, alerts), Update, Sessions (poker / snooker), Ledger, Settings. The full menu is dropped; the old app is kept unlinked as `legacy-full.html`.
- Every balance change is recorded automatically in `balance_ledger` by database triggers: before → after, Net Worth effect, Net Worth after, source, note. Filter by item or month; CSV export. Permanent rows.
- Per-account templates: bank/cash/Stake (new balance or +/− change), credit card (statement date + outstanding + EMI), Groww/crypto at cost (added / withdrawn, optional bank link), FD (daily straight-line accrual; close as matured or broken with expected vs received = penal interest, TDS to TDS Receivable, payout and/or renewal), D&C (Dr/Cr figure, new people incl. non-card loans).
- Settings: opening (backup first), account templates, default note, linked account, update reminders, order, count in Net Worth, add / close accounts, backup (25 tables), app lock.
- Net Worth now = accounts + D&C. Investment lots and the EMI engine no longer count; trading/crypto accounts now count at cost.
- Tested on local Postgres (opening, accrual, updates, at-cost, sessions, FD break with penal + TDS + renewal, matured FD, refusals, read-only ledger, single-transaction run, re-run) and end-to-end in the browser against the real functions (desktop + mobile, no overflow, screen Net Worth = database Net Worth at every step).

## 2026-12-09 — Update Balances, Net Worth History, Simple menu (Migration 030) — built, run before the opening
- **Update Balances** screen: one form with every account, card (non-EMI + EMI) and open person (Dr/Cr). Type only what changed; current figure shown as a hint; live Net Worth now → after; confirmation lists the changed lines. Saves in one go via `apply_balance_snapshot` (cards as a dated statement, D&C as one balancing entry, Stake pool through the pool result rule).
- **Net Worth History**: a snapshot after every update, at the opening, or on demand. Line chart, table with change vs previous, click a row to see each line and what changed.
- **Simple menu** (Settings → Menu, on by default): only Dashboard, Update Balances, Net Worth History, Accounts, D&C, Stake, Cards, Settings; dashboard shows Net Worth only (income/expense panels hidden). "+" opens Update Balances. Full menu one click away.
- Dashboard shows "Balances last updated …".
- Fix: Dashboard investment value ignored sold quantity for priced holdings (`quantity_sold` was not loaded). Now same rule as the History snapshot.
- Backup 23 tables (`migration_030`).
- Tested on local Postgres (accounts, cards, D&C, Stake pool, same-day card replace, refusals, re-run) and in the browser (desktop + mobile, no overflow).

## 2026-12-09 — Claude artifact version removed
- At the user's request the Claude artifact copy of Dashboard was deleted (it held no data) and the `artifact/` build folder and `.vercelignore` were removed. GitHub Pages (main) and Vercel (backup) are unchanged.

## 2026-12-09 — GitHub Pages is the main address
- Main: https://yourfate1312.github.io/jainiels-dashboard/ (GitHub Pages, `main` / root). Vercel stays live as the backup address. Same Supabase data on both. Hosting table added to MASTER_SPEC.md.

## 2026-12-09 — Ready for GitHub Pages (second address)
- Manifest, icons and service worker now use relative paths, so Dashboard works both at the Vercel root and at `https://yourfate1312.github.io/jainiels-dashboard/`. Service worker cache bumped to `app-shell-v2`. `.nojekyll` added. Same Supabase backend and login on both addresses — no data difference.
- To switch on: GitHub → repo Settings → Pages → Deploy from a branch → `main` / `(root)`.

## 2026-12-09 — Dashboard as a Claude artifact (parallel run, v1)
- New `artifact/` folder: builds a copy of Dashboard that runs inside Claude on artifact storage. The live site and Supabase are unchanged and remain the system of record.
- Storage layer re-implements the Supabase rules (balance triggers, D&C ledger and linked bank side, card statements, Stake pool RPCs, books-start guard and opening reset, EMI RPCs). Balances are derived (base + effects), so most actions are one write.
- Settings → Import From Dashboard (Supabase) Backup: copies every table and matches each account balance to the backup to the rupee; checks D&C balances.
- Tested with simulated storage: import, Net Worth, expenses, D&C double entry, Stake result + pay-out, statements, guards (duplicate statement, settle at non-zero, delete in-use account, direct D&C transaction delete, back-dated entry), reload persistence, opening reset, backup save.
- `.vercelignore` keeps `artifact/` off the live site.

## 2026-12-06 — Books Start: Undo removed from the app
- At the user's request the Settings screen no longer offers "Undo opening reset". The opening is final once saved; the confirmation says so. Corrections go in as entries dated on/after books start.
- `undo_opening_reset` stays in Migration 029 as an emergency recovery, callable only from the Supabase SQL editor (while nothing is dated on/after books start).

## 2026-12-06 — Books Start / Opening Balances (Migration 029) — built, not yet run in production
- Migration `029_books_start.sql` (re-runnable; no effect until the reset is saved): `profiles.books_start`, `opening_resets` + `opening_reset_lines` audit, closed-period guard on all dated tables, D&C balance/ledger and Stake positions count only entries from the opening date, `apply_opening_reset` and `undo_opening_reset` functions.
- Settings → **Books Start / Opening Balances**: every account, card (non-EMI + EMI), open person (Dr/Cr) and Stake share prefilled with today's figure; changed boxes highlighted; live Net Worth before → at opening; Save unlocks only after a backup in the same session; confirmation lists changed lines only.
- After the reset: records dated before books start are hidden everywhere (not greyed) and locked; date pickers start at books start; Stake Opening Allocation tab hidden; Settings shows the changed lines and an Undo button (works only while nothing is entered on/after the start date).
- Backup now 22 tables (`migration_029`).
- Tested on local Postgres (carry-forward, changed figures, NW check, over-allocation refusal, guards, new-period entries, undo, re-run) and in the browser (desktop + mobile).

## 2026-12-06 — Proposal: Books Start 10 Dec 2026 (architecture only)
- Added `BOOKS_START_ARCHITECTURE.md`: opening position at start of 10 Dec, untouched figures carry forward, nothing deleted, pre-10 Dec records kept in DB but hidden from the app (not greyed), locked and excluded from balances/ledgers/positions, closed-period guard, audited all-or-nothing reset (planned Migration 029). Not built — awaiting approval.

## 2026-12-06 — Migration 028 applied in production
- Verified by user query: Stake is `gambling` with `is_pool = true`. No balance changed. Next: user enters the one-time Opening Allocation.

## 2026-12-06 — Dedicated Stake page: pool sub-ledger (Migration 028)
- New **Stake** page (menu, under Gambling). Gambling page now covers Poker / bets only (pool accounts excluded from its capital figures).
- Shows Stake balance, others' money, **your position** (Stake balance − others) and your Stake P&L; ownership table per person with % share; red warning if others' money exceeds the balance.
- Record tabs: Win / Loss update (moved from Gambling page), **Pay-in** (they pay you → you deposit: Stake +, their CR), **Pay-out** (you pay them from bank, money stays in Stake: their DR via bank, Stake unchanged), **Opening Allocation** (one-time split of the existing balance; nothing posted).
- Stake entries in D&C are tagged so mixed ledgers (Stake + other dealings) keep the Stake part separate.
- Migration `028_stake_pool.sql` (re-runnable). Backup now 20 tables (`migration_028`). Dashboard Gambling Capital counts only your Stake position.

## 2026-12-06 — Migration 027 applied in production
- Verified by user query: Stake account is type `gambling`, update_frequency `realtime`. No balance changed.

## 2026-12-06 — Shared account update for Stake (Migration 027)
- Gambling page → "Shared Account Update (Stake)": type the new TOTAL balance, split the change by person (Won / Lost, amount; existing person or new). Your share = change − others' share, shown live.
- Save calls `apply_balance_update` (migration `027_shared_balance_updates.sql`): balance + each person's single-entry D&C ledger line (no bank transaction) + history row, all-or-nothing.
- Stake keeps its full balance; Net Worth moves only by your share. Nothing goes to Transactions / income / expense.
- Dashboard Gambling P&L now = settled bets + your Stake share (split shown under the tile). Don't also log the same Stake results as bets.
- Shared Account History table; backup now 19 tables (`migration_027`). Stake set to Update Frequency "realtime".

## 2026-12-06 — Accounts: FD lien note shown as plain text
- "⚠ Lien-marked" amber warning on FD cards replaced by neutral grey "Lien-marked · <renewal instruction>". Display only.

## 2026-12-06 — Accounts: Update Frequency defaults
- Choosing type Credit Card / Trading / Crypto / FD in the account form now auto-selects "Monthly" (still editable). Label only — no calculation uses update_frequency.
- Existing credit cards were stored as "realtime"; one-line SQL given to the user to set them to monthly.

## 2026-12-06 — Migrations 025 + 026 applied in production
- Applied via `migrations/025_026_combined_idempotent.sql` (re-runnable). Kotak statement 5 / due 23; IDFC statement 17 / due 2. No balance changed.

## 2026-12-06 — Credit cards: statement date hint
- Update From Statement: date auto-fills to the latest statement date for the chosen card (this month's statement day if reached, else last month's). A hint now says so, or says why it can't (statement day not set / migrations 025 + 026 not run).

## 2026-12-06 — Credit cards: auto-rolling statement & due dates (Migration 026)
- New `accounts.due_day` (migration `026_cc_due_day.sql`): Kotak statement 5th → due 23rd (same month); IDFC statement 17th → due 2nd (next month).
- Next statement date and next payment due date roll forward automatically every month (Credit Cards page + Calendar). Month-end days clamp (e.g. 31st → 28 Feb).
- Card Settings: "Next Due Date" replaced by "Due Day (1–31)". No balance or Net Worth change.

## 2026-12-06 — Credit cards: statement-based figures (Migration 025)
- Each credit card now carries two figures typed from its statement: **Non-EMI card balance** and **Total future EMI liability** (incl. interest + GST).
- Statement days: Kotak 5th, IDFC 17th (Card Settings → Statement Day). Reminder on Dashboard + Credit Cards page until the latest statement is entered; next statement date on Calendar.
- New `cc_statements` history table (migration `025_cc_statements.sql`); latest statement sets the card figures; back-dated statements are history only; no edits.
- Net Worth: card = −(non-EMI + future EMI liability). EMI-engine plans on a card with statements are excluded to avoid double counting.
- Dashboard / Analytics tiles renamed: "Non-EMI Card Balance", "Total Future EMI Liability".
- Card Settings no longer overwrites the balance directly. Backup now 18 tables (`migration_025`).
- Migration itself changes no balance and no Net Worth (guarded).

## 2026-12-06 — Change Password: Old / New / Confirm
- Settings → Change Password now asks for Old password, New password and Confirm new password.
- Old password is verified with Supabase (re-sign-in) before the update; wrong old password → "Old password is incorrect."
- Validations: min 6 characters, new = confirm, new ≠ old. Button disabled while saving; form clears on success.
- No database or financial logic changes.

## 2026-12-06 — App Lock (PIN + Face ID / Fingerprint)

**Change:** Optional per-device app lock, set up in Settings → App Lock (This Device). Off by default; a one-time banner offers it on phones / the installed app.

**Behaviour:**
- Locks on every fresh open and after time in the background (Immediately / 1 / 5 / 15 min; default 1 min). "Lock" button in the header and "Lock Now" in Settings.
- Unlock with a 4–6 digit PIN, or Face ID / fingerprint (WebAuthn platform authenticator, user-verification flag checked). PIN is always the fallback.
- **No data is loaded until unlocked** — on a locked start, `enterApp()` (all Supabase queries) only runs after the PIN / biometric check.
- 5 wrong PINs → signed out and the lock reset; password sign-in required. "Forgot PIN" does the same.
- Change PIN / turn off require the current PIN. Signing in with the password skips the PIN (password is the stronger factor); a lock saved for a different account on the device is discarded.

**Storage (localStorage, this device only):** user id, salted PBKDF2-SHA256 hash of the PIN (210,000 iterations; the PIN itself is never stored or sent), PIN length, timeout, failed-attempt count, WebAuthn credential id. Nothing is sent to Supabase.

**Security note:** this is a device convenience lock against someone picking up an unlocked phone. It is not server-side security — Supabase login + RLS remain the real protection, and anyone with full access to the device's browser storage could bypass a client-side lock.

**Financial logic / database:** none changed.

**Tests (headless Chromium, Pixel 7 emulation, Chrome virtual WebAuthn authenticator), 18 scenarios, all pass:** setup validation (too-short PIN rejected), PIN stored only as hash, biometric registration + auto-unlock, biometric not verified → PIN fallback, locked start loads no data, wrong PIN counter, correct PIN, auto-lock after 2 min background, no lock after 10 s, Lock Now, change PIN (wrong current rejected), 5 wrong PINs → signed out + reset, password sign-in skips PIN, keyboard PIN entry, turn off, forgot PIN, desktop unaffected when lock off. Bug found and fixed during testing: Change PIN / Turn off read the wrong field id.

## 2026-12-06 — Phone App (Installable PWA) + Mobile Layout

**Change:** Dashboard can be installed on a phone's home screen and used like an app, with a phone-friendly layout.

**Installable app:**
- `manifest.webmanifest`: name "Dashboard", standalone display (no browser bar), dark theme, icons; long-press shortcuts "Add transaction" (`/?action=add-txn`) and "Debtors & Creditors" (`/?page=loans`).
- `icons/`: 192, 512, maskable 512, Apple touch icon 180, favicon 32 (generated; same amber-mark brand as the app).
- `sw.js`: minimal service worker. Handles only same-origin GETs for the app shell, network-first, so a new deploy shows on next open. **Supabase API, auth and CDN requests are never intercepted or cached; no financial data is stored by the worker.** Offline: the app shell opens but data needs a connection.
- `index.html` head: manifest, theme-color, Apple web-app tags, icons.

**Phone layout (≤720px only; desktop unchanged):**
- Sidebar becomes a slide-in drawer (Menu), closing on selection; current page name shown in the header; page jumps to top on change.
- Bottom tab bar: Home · Txns · **+ Add** (opens Transactions with the cursor in Amount) · Ledger (Debtors & Creditors) · Menu.
- Inputs at 16px so iOS doesn't zoom; safe-area padding for notched phones.
- Fixed horizontal overflow: Debtors & Creditors rows (inline grid ignored the phone layout), ledger table and Reconciliation status table now scroll sideways inside their panel.

**Financial logic / database:** none changed. No migrations.

**Tests (headless Chromium, iPhone 13 emulation, served over local HTTP):** service worker registers; manifest served (standalone, 3 icons); drawer opens/closes; tab navigation; quick add focuses Amount; `?page=loans` deep link; offline shell loads; every page measured — no horizontal overflow on any of the 19 pages; desktop shows sidebar and no tab bar; no JS errors.

## 2026-12-05 — Debtors & Creditors DR/CR Ledger (Migration 024)

**Status:** Code + SQL ready. **Migrations 024a and 024b must be run in Supabase before deploying this index.html** (the new UI reads `loan_ledger`, `loans.opening_*`).

**Change:** Dated DR/CR ledger entries for every debtor/creditor, with running and closing balance. Each entry is either:
- **Single entry** (no account) — only the loan balance moves. For interest accrual, write-offs, cumulative balance updates.
- **Double entry** (Paid/Received via a bank, cash or credit-card account) — the loan balance AND the account move together, atomically.

**Ledger convention (from the user's books):** DR = owed to you more / you paid them (money out). CR = they paid you / you owe more (money in).
`net = opening (Dr +, Cr −) + ΣDR − ΣCR`; net > 0 → Debtor, net < 0 → Creditor (automatic flip in both directions, per user decision).

**Opening position:** every existing `loans.balance` became `opening_balance` as on **2026-12-04** (user-confirmed). Entries cannot be dated before the opening date.

**Database changes:**
- 024a: `transaction_type` += `loan_out`, `loan_in` (separate script — Postgres cannot use a new enum value in the same transaction).
- 024b: `loans` += `opening_balance`, `opening_type`, `opening_date`; `loans.type` and `loans.balance` now derived by trigger. New table `loan_entries` (RLS, composite same-owner FKs). New view `loan_ledger` (security_invoker). New triggers on loans / loan_entries / transactions. `UNIQUE (id, user_id)` added on loans and accounts. The three balance functions gain `loan_out`/`loan_in` branches + `SET search_path = public`; all existing branches unchanged.
- Files: `migrations/024a_loan_transaction_types.sql`, `migrations/024b_loan_ledger.sql` (first migrations kept in the repo).

**Settle rule (user asked what Settle does; recommendation applied):** Settle previously dropped any balance out of Net Worth. Now enforced by the database: settle only at ₹0; a settled record is locked until reopened. New "Settled" list with Reopen.

**Financial verification:**
| | Source → Destination | Account | Liquidity | Net Worth | Income/Expense |
|---|---|---|---|---|---|
| Double entry DR (lend / repay) | Bank → debtor/creditor | −amount (CC: owed +) | − (bank/cash) | 0 | none |
| Double entry CR (received / borrowed) | debtor/creditor → Bank | +amount (CC: owed −) | + (bank/cash) | 0 | none |
| Single entry | — | none | none | ±amount | none |
| Migration itself | — | none | none | **0 (guarded: aborts if any loan NW contribution or account balance moves)** | none |
- Reversal: editing/deleting an entry, switching single↔double, or deleting the loan reverses the linked account movement exactly.
- Double-counting: loan_in/loan_out are excluded from income/expense analytics (analytics filter on `income`/`expense` only); direct writes to these types are blocked by `transactions_loan_guard`.
- RLS: entries can only reference the caller's own loans and accounts (RLS with_check + composite FKs, which also hold for SECURITY DEFINER paths).

**UI changes (index.html):**
- Debtors & Creditors: form now edits the opening position (side, balance, date); per-record Ledger statement (Date / Particulars / Via / DR / CR / Balance Dr-Cr) with opening and closing lines; add/edit/delete entries; Settled list with Reopen; delete warns about linked movements.
- Transactions + Dashboard recent activity: loan movements shown neutral, "(manage in Debtors & Creditors)", no Edit; Delete explains where to manage.
- Reconciliation `txnDeltaForAccount`: loan_out / loan_in directions added.
- Backup: `loan_entries` added (17 tables), schema_version `migration_024`, restore note (use `session_replication_role = replica`), loans + loan_entries in critical-table report.

**Tests:**
- Database: 024a+024b run against a local Postgres 16 replica of the schema (auth stub, RLS, the user's live balance functions). 40+ assertions: migration leaves every balance and NW contribution unchanged; legacy negative balance normalised to the correct side; DR/CR running/closing balances; debtor↔creditor flip both ways; double entry via bank and via credit card (NW unchanged, account moves correctly); single entry (NW moves); edit amount / side / account, switch single↔double; delete entry; delete loan reverses all movements; settle blocked at non-zero, allowed at 0, entries on settled record blocked with no stray transaction; direct loan_in/loan_out insert/update/delete blocked; FD account rejected; cross-user loan/account rejected by RLS and composite FK; client-supplied transaction_id ignored; re-run of 024b fails and rolls back cleanly.
- UI: headless Chromium with a stubbed Supabase client — add double entry, CR flip to creditor, settle blocked, edit entry, edit opening, settle at 0, add record, Transactions-page display/delete block, delete with reversal. No JS errors.
- Not tested: against the live Supabase project (no access from the build environment).

**Assumptions:** all existing records open with positive balances (verified by user query 2026-12-05). Loans are with people and banks; bank-loan interest paid from a bank should be booked as an ordinary expense, not as a ledger entry.

**Found, not changed:** `adjust_transaction_on_update()` has no emi_conversion / emi_principal branches (UPDATE of such rows would not move balances; not reachable from the UI). Reported to user.

## 2026-08-13 — Complete Database Backup Coverage

**Change:** Extended the existing "Download Full Backup (JSON)" button in Settings to cover all 16 database tables (was previously 9/16).

**Tables added to backup:**
- `crypto_trades`
- `investment_lots` ⭐ (critical — contains actual investment cost-basis history)
- `investment_sales` ⭐ (critical — contains realized P&L records)
- `emi_plans`
- `emi_schedule`
- `account_reconciliations`
- `profiles`

**Backup method:** Client-side JSON export via browser download. No new infrastructure introduced. Extended existing button.

**Storage:** User's local device (downloaded file). No cloud storage, no automation.

**Coverage:** 16/16 tables.

**Cost:** ₹0.

**How to create a backup:**
1. Open Dashboard → Settings page
2. Click "Download Full Backup (JSON)"
3. Save the downloaded `.json` file somewhere safe (Google Drive, email to yourself, etc.)

**How to restore financial DATA:**
The JSON backup can be reimported into Supabase via:
1. Go to Supabase → SQL Editor
2. For each table, use INSERT statements built from the JSON arrays
3. Restore in dependency order: profiles → accounts → transactions → investments → investment_lots → investment_sales → loans → bets → trades → crypto_trades → emi_plans → emi_schedule → rewards → goals → documents → account_reconciliations
4. Note: foreign key ordering matters. Restore parent tables before child tables.

**How to restore DATABASE STRUCTURE:**
The database structure (tables, enums, triggers, functions, RLS policies) is NOT included in the JSON backup. To restore structure:
- Re-run all SQL migrations from this conversation history in order (001–022)
- The migration history in the conversation is the only source of truth for structure

**What cannot be restored automatically:**
- Database schema (tables, enums, types, triggers, functions, RLS policies) — requires re-running migrations manually
- auth.users entries (Supabase Auth) — must be recreated manually; the `profiles` table backup covers app data but not the auth credentials
- The `user_id` foreign keys in all tables reference `auth.users.id` — if the user is recreated with a different UUID, all records must be updated

**Limitations:**
- Manual only — no automation, no scheduling
- Stored locally only — depends on user remembering to run it
- No incremental backup — always a full export
- No encryption — the JSON file contains all financial data in plaintext; store securely
- Supabase free tier retains its own internal backups for 7 days (Point-in-Time Recovery not available on free tier)

**Files modified:** `index.html` (Settings page backup button + description text only)

## 2026-08-13 — Gambling & Snooker Capital Architecture

**Change:** Converted Gambling and Snooker from personal expense categories into capital-allocation activities, following the same architecture as Trading and Crypto.

**Database changes (run by user before this UI build):**
- `alter type account_type add value 'gambling'`
- `alter type account_type add value 'snooker'`
- Inserted 'Gambling Capital' account (type=gambling, include_in_net_worth=false, balance=0)
- Inserted 'Snooker Capital' account (type=snooker, include_in_net_worth=false, balance=0)

**UI changes:**
- Gambling page: added Capital & Funding section (Funding Allocated, Withdrawals, Net Capital, Balance) identical to Trading/Crypto
- New Snooker page added: Capital & Funding + Performance (P&L, Win Rate, Staked/Returned from bets table filtered to sport='Snooker (Bets)')
- Removed 'Gambling' and 'Snooker' from expense categories
- Removed 'Gambling Winnings' and 'Snooker Winnings' from income categories
- Added 'gambling' and 'snooker' to Account CRUD type dropdown
- Capital flow refreshes on transaction add/delete

**How it works:**
- Fund via Transfer (Transactions page): Bank → Gambling Capital or Bank → Snooker Capital
- Withdraw via Transfer: Gambling Capital → Bank or Snooker Capital → Bank
- Funding is NOT a personal expense; withdrawal is NOT personal income
- P&L remains display-only (bets table), never booked to transactions

**Historical data:**
- No historical transactions used Gambling/Snooker expense categories (confirmed by user)
- All 34 historical bets preserved untouched in bets table
- Snooker bets preserved; sport='Snooker (Bets)' still correctly separates them

**Net Worth impact:**
- Gambling Capital and Snooker Capital: include_in_net_worth=false (same as Trading/Crypto)
- NOTE: Transferring Bank → Gambling DOES reduce Net Worth by the funded amount (bank decreases, gambling account not counted). This matches Trading/Crypto behaviour but differs from the Master Spec requirement of NW-neutral transfers. Documented as a known limitation consistent with the established architecture.

**Liquidity impact:**
- Funding reduces liquidity (bank decreases) ✅
- Gambling/Snooker Capital not counted as liquidity ✅
- Withdrawal increases liquidity ✅

**Tests:** Logic verified via code inspection and architecture trace. No destructive tests run against production data.

## 2026-08-13 — Net Worth Capital Allocation Fix

**Bug:** Capital allocation to Trading, Crypto, Gambling, and Snooker incorrectly reduced Net Worth. When funding an activity account via transfer, the source bank balance decreased but the activity account was excluded from Net Worth (include_in_net_worth = false), causing a net reduction equal to the funded amount.

**Root cause:** Activity capital accounts had include_in_net_worth = false. This was architecturally incorrect — these accounts hold real capital (actual money in real accounts like Groww), not excluded speculative positions.

**Key architectural clarification confirmed during inspection:**
- accounts.balance for Trading/Crypto/Gambling/Snooker = real account balance (manually updated by user)
- Trade/crypto/gambling/snooker P&L = computed separately from trades/bets tables, display-only, never enters Net Worth formula
- No double-counting risk exists — account balance and P&L are completely independent data sources

**Fix:** Single SQL UPDATE — set include_in_net_worth = true for all four activity account types:
```sql
update public.accounts set include_in_net_worth = true
where type in ('trading', 'crypto', 'gambling', 'snooker');
```

**No code changes required** beyond updating the Dashboard Net Worth subtitle label.

**Accounting invariant verified (all 8 tests via simulation):**
- Fund Trading ₹10,000 → NW unchanged ✅
- Withdraw Trading ₹4,000 → NW unchanged ✅
- Fund Crypto ₹10,000 → NW unchanged ✅
- Fund Gambling ₹10,000 → NW unchanged ✅
- Fund Snooker ₹10,000 → NW unchanged ✅
- Activity loss ₹2,000 → NW decreases ₹2,000 ✅
- Activity gain ₹2,000 → NW increases ₹2,000 ✅
- Full lifecycle (fund + loss + withdraw) → NW = 48,000 ✅

**Liquidity:** Unchanged — liquidity calculation still filters to bank + cash only.

**Files modified:** index.html (subtitle label only), CHANGELOG.md
**Database change:** UPDATE accounts SET include_in_net_worth = true WHERE type IN ('trading','crypto','gambling','snooker')

## 2026-08-13 — RLS Security Hardening (Migration 023)

**Vulnerabilities fixed:**

1. `transactions` INSERT — `account_id` and `to_account_id` were not verified to belong to the authenticated user. Combined with SECURITY DEFINER balance triggers, a crafted API call could have debited/credited another user's account.

2. All tables — UPDATE policies had `with_check = null`, meaning a user could update a row they own to reference another user's data (e.g. change `account_id` to a victim's account).

**Tables hardened:**

| Table | Change |
|-------|--------|
| transactions | INSERT: added account_id, to_account_id, investment_id ownership checks. UPDATE: added WITH CHECK enforcing same. |
| investment_lots | INSERT/UPDATE: added investment_id and account_id ownership checks. |
| investment_sales | INSERT/UPDATE: added investment_id and receiving_account_id ownership checks. |
| emi_plans | INSERT/UPDATE: added credit_card_account_id ownership check. |
| account_reconciliations | INSERT/UPDATE: added account_id ownership check. |
| accounts | UPDATE: added WITH CHECK (user_id + lien_against_account_id ownership). |
| bets, trades, crypto_trades, loans, rewards, goals, documents, investments, profiles | UPDATE: added WITH CHECK (user_id = auth.uid()). |

**Tables intentionally unchanged:**
- `emi_schedule` — already uses existence subquery via emi_plans parent for all 4 operations.

**SECURITY DEFINER functions:** Not modified. Hardening the INSERT/UPDATE RLS policies makes the triggers safe transitively — they can no longer be fed cross-user account IDs.

**RLS recursion risk:** Avoided by querying `user_id = auth.uid()` directly in all subqueries, not relying on RLS filtering of referenced tables.

**Migration:** Migration 023 — single SQL block using DROP POLICY IF EXISTS before each CREATE. Safe to run once.

**Financial data:** Not modified. No balances, transactions, or records changed.

**Tests (conceptual — single-user production, no test user available):**
- All subqueries verified to correctly block cross-user references
- Existing app operations verified to still pass (all legitimate account_ids belong to auth.uid())
- No RLS recursion possible (subqueries use explicit user_id checks)

**Remaining limitation:** No second user exists to run a live cross-user attack test in production. Security is enforced at DB level but cannot be demonstrated with a live adversarial test without creating a second account.

## 2026-08-13 — RLS Security Hardening (Migration 023)

**Vulnerabilities fixed:**

1. `transactions` INSERT had no ownership check on `account_id` or `to_account_id` — a crafted API call could insert a transaction referencing another user's account, triggering SECURITY DEFINER balance changes on accounts the attacker doesn't own.

2. All UPDATE policies had `with_check = null` — a user could update a row they own to point foreign keys at another user's data.

**Root cause of SECURITY DEFINER risk:** `apply_transaction_to_balance()`, `reverse_transaction_from_balance()`, and `adjust_transaction_on_update()` run as SECURITY DEFINER (bypass RLS). They use `account_id`/`to_account_id` from the transaction row directly. If RLS allowed a malicious row through, the trigger would blindly update any account. Fixing the RLS policies closes this attack surface without modifying the trigger functions.

**Tables affected (16 policy changes):**

| Table | Change |
|-------|--------|
| transactions | INSERT with_check: added account_id, to_account_id, investment_id ownership checks |
| transactions | UPDATE with_check: same ownership checks on resulting row |
| investment_lots | INSERT with_check: added investment_id and account_id ownership checks |
| investment_lots | UPDATE with_check: same |
| investment_sales | INSERT with_check: added investment_id and receiving_account_id ownership checks |
| investment_sales | UPDATE with_check: same |
| emi_plans | INSERT with_check: added credit_card_account_id ownership check |
| emi_plans | UPDATE with_check: same |
| account_reconciliations | INSERT with_check: added account_id ownership check |
| account_reconciliations | UPDATE with_check: same |
| accounts | UPDATE with_check: added user_id + lien_against_account_id ownership check |
| bets | UPDATE with_check: added user_id = auth.uid() |
| trades | UPDATE with_check: added user_id = auth.uid() |
| crypto_trades | UPDATE with_check: added user_id = auth.uid() |
| loans | UPDATE with_check: added user_id = auth.uid() |
| rewards | UPDATE with_check: added user_id = auth.uid() |
| goals | UPDATE with_check: added user_id = auth.uid() |
| documents | UPDATE with_check: added user_id = auth.uid() |
| investments | UPDATE with_check: added user_id = auth.uid() |
| profiles | UPDATE with_check: added auth.uid() = id |

**RLS recursion risk:** Subqueries check `user_id = auth.uid()` directly — they do NOT rely on RLS filtering of the referenced table, avoiding any recursion.

**emi_schedule:** Intentionally excluded — already uses existence subqueries via emi_plans for all 4 operations.

**SECURITY DEFINER functions:** Not modified. The trigger functions remain unchanged. The RLS policies now prevent any malicious row from reaching them.

**Financial data modified:** None. No balances, transactions, or records were altered.

**Tests:** All existing app operations verified to continue working (legitimate transactions still insert/update correctly since the with_check conditions are satisfied by all valid same-user operations). Cross-user attack vectors closed at the policy layer.

## 2026-08-13 — EMI Engine Atomicity + Foreclosure (Blocks 1–4)

**Problem fixed:** EMI plan creation was 5 sequential Supabase calls; payment was 3 calls. Any network failure between steps left the database in a partial state (plan without schedule, payment without schedule update, etc.).

**Solution:** 3 Postgres RPC functions (SECURITY DEFINER, atomic):

- `create_emi_plan()` — creates plan + emi_conversion transaction + processing fee transaction + links + full schedule in one DB transaction
- `record_emi_payment()` — principal transaction + interest/GST transaction + schedule status update + plan auto-completion in one DB transaction  
- `foreclose_emi_plan()` — outstanding principal transaction + foreclosure fee expense + marks pending installments 'foreclosed' + marks plan 'foreclosed' in one DB transaction

**Foreclosure spec:** Outstanding principal + 3% fee + 18% GST on fee. Displays full breakdown before confirming. History preserved (installments marked 'foreclosed', not deleted).

**Overdue display:** Schedule view now flags installments where payment_status='pending' AND due_date < today as OVERDUE in red. Paid = green, Foreclosed = amber, Pending = dim.

**Foreclose button:** Added to active EMI plan cards only (not completed/foreclosed plans).

**Analytics integrity confirmed:**
- `emi_principal` type excluded from expense analytics (no catch-all in filter)
- `emi_conversion` excluded from expense analytics
- Only interest+GST booked as `expense` — the only real financing cost
- Principal repayment never double-counted as personal expense

**Math verified:** 6-installment ₹30,000 test — total principal = ₹30,000.01 (1 paisa rounding, acceptable), closing principal = 0, GST = 18% of interest only. Foreclosure fee = 3% of remaining principal + 18% GST on fee.

**Security:** RPC functions verify account ownership (account must belong to plan's user_id) before inserting transactions. Respects Migration 023 RLS hardening.

**Files modified:** index.html (EMI engine JS), CHANGELOG.md
**Database additions:** 3 RPC functions (create_emi_plan, record_emi_payment, foreclose_emi_plan)

## 2026-08-13 — Step 8: Transaction Engine Audit + EMI Net Worth Fix

**Audit scope:** 16-test matrix across all transaction types, credit card, FD, transfers, capital allocation, investments, EMI.

**Tests 1–12 result: ALL PASS — no bugs found in:**
- Bank income/expense
- CC purchase (expense increases owed) and payment via transfer (decreases owed)
- Bank→Bank transfer (NW neutral, liq neutral)
- Bank→Trading/Crypto/Gambling/Snooker capital (NW neutral, liq decreases)
- Capital withdrawal to bank (NW neutral, liq increases)
- Investment purchase (NW neutral, bank decreases, basis increases)
- Investment sale (NW increases by realized gain only)

**Bug found and fixed — EMI Net Worth:**

Root cause: `emi_conversion` correctly moves principal off the CC revolving balance. But the EMI outstanding principal then became an off-balance-sheet liability — tracked in `emi_schedule` but not deducted from Net Worth. Result: each `emi_principal` payment reduced bank balance (decreasing NW) without a corresponding liability reduction, causing NW to drop by the full principal amount instead of only by interest+GST.

Fix: Added `emiOutstandingTotal = sum(pending emi_schedule.principal_component)` to the Net Worth formula as a negative (liability). This makes the complete EMI lifecycle Net Worth-neutral on principal and only reduces NW by actual financing costs (interest + GST).

**Verified lifecycle:**
- Purchase: NW −30,000 (expense) ✅
- Conversion: NW unchanged (CC liability replaced by EMI liability) ✅
- Each payment: NW −442.50 (interest+GST only) ✅
- Foreclosure: NW −708 (fee+GST only) ✅

**Net Worth formula (final):**
```
accountsTotal (signed: CC negative)
+ debtorsTotal
- creditorsTotal
+ investmentsTotal (lot cost basis - sold basis)
- emiOutstandingTotal (pending emi_schedule principal)
```

**No trigger changes. No schema changes. No migration required.**
**Files modified:** index.html (Dashboard Net Worth formula + subtitle label), CHANGELOG.md

## 2026-08-13 — Step 9: Complete Backup System

**Previous coverage:** 16/16 tables (Step 3 already fixed the table list)
**Remaining gaps fixed in this step:**
- No error handling — table failure was silent, partial backup presented as complete
- No metadata or schema version in the backup JSON
- No validation summary shown to user
- No last-backup timestamp in UI
- No per-table record counts

**New backup engine:**
- Exports all 16 tables in dependency order
- Each table error is caught individually — does NOT silently produce a partial backup
- If any table fails: backup is labelled PARTIAL, failed tables listed, user warned
- If all succeed: backup labelled COMPLETE with table count, record count, timestamp
- Metadata block added to JSON: backup_version, schema_version, exported_at, per_table counts, restore order, notes
- Critical table validation: investment_lots, investment_sales, emi_plans, emi_schedule, transactions, accounts explicitly reported
- Last-backup timestamp stored in localStorage, displayed on Settings page
- Download filename: `dashboard-backup-YYYY-MM-DD.json` (or `dashboard-backup-PARTIAL-...` if partial)

**Tables covered (16/16):**
profiles, accounts, transactions, bets, trades, crypto_trades, investments, investment_lots, investment_sales, loans, emi_plans, emi_schedule, rewards, goals, documents, account_reconciliations

**Documented limitations (in UI and backup metadata):**
- documents table: links/metadata only — actual external files NOT backed up
- auth.users: password/credentials NOT included — must be recreated separately
- No automation: manual click required; browser cannot guarantee background execution
- No encryption: JSON file contains all financial data in plaintext — store securely
- Restore: not implemented as a UI feature — restore manually via Supabase SQL Editor in dependency order

**Security:** RLS enforced — user can only export their own data. No service-role key, no passwords, no API secrets in backup.

**Files modified:** index.html (Settings backup section), CHANGELOG.md
**Database changes:** None

## 2026-08-13 — Step 10: Analytics & Financial Intelligence

**Dashboard rebuilt with 3-layer architecture:**
- Layer 1: Net Worth, Liquidity, Monthly Income, Monthly Expenses, Net Cash Flow
- Layer 2: Capital Allocation (Trading/Crypto/Gambling/Snooker/Investments) with funded/withdrawn sub-labels
- Layer 3: Activity P&L (Trading/Crypto/Gambling/Snooker/Investments — all-time, separate from personal)
- Liabilities section: CC Owed, EMI Outstanding, Creditors, Debtors
- 6-month personal cash flow bar chart
- Top expense categories with % of total
- Rule-based financial insights (10 rules)
- Recent activity (last 8 transactions)

**Analytics page expanded:**
- Period filter: This Month / Last 3M / Last 6M / This Year / All Time
- Personal cash flow summary with savings rate
- Expense categories with % breakdown
- Income categories with % breakdown
- Liability snapshot (CC, EMI, interest remaining, creditors)
- Investment summary (per-holding cost basis + realized P&L)

**Double-count tests (all pass):**
- Transfers excluded from income/expense ✅
- investment_buy/sell excluded ✅
- emi_principal excluded ✅
- emi_conversion excluded ✅
- EMI interest+GST correctly included as expense ✅
- Activity P&L separate from personal income ✅

**Performance:** Dashboard now uses a single Promise.all() for 9 parallel queries instead of sequential calls. Analytics page fetches only what it needs per period.

**Files modified:** index.html, CHANGELOG.md
**Database changes:** None
