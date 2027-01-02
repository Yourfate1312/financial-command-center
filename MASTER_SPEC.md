# JAINIEL’S DASHBOARD — MASTER SPECIFICATION

## 1. PURPOSE

Jainiel’s dashboard is a long-term personal finance app. Docs and scripts call it "the Dashboard" for short.

It is designed to provide a complete view of:

* Personal finances
* Liquidity
* Total net worth
* Capital allocation
* Investments
* Trading
* Crypto
* Gambling
* Snooker
* Credit cards
* EMIs
* Loans / debtors / creditors
* Goals
* Financial performance
* Analytics
* Reconciliation

Priority order:

1. Financial correctness
2. Data integrity
3. Security
4. Maintainability
5. Analytics
6. UX
7. Visual polish

Do not add complexity merely for the sake of adding features.

---

# 2. PRIMARY FINANCIAL METRICS

## HOSTING (2026-12-09)

| Role | Address | Deployed by |
|---|---|---|
| **Main** | https://yourfate1312.github.io/financial-command-center/ | GitHub Pages, from `main` / root (auto, ~1 min) |
| Backup | https://financial-command-center-phi.vercel.app | Vercel, from `main` (auto) |

Both websites use the same Supabase project and login, so they show the same data. Paths in index.html, manifest and sw.js are relative so the app works in the `/financial-command-center/` sub-folder.

---

## SIMPLE Dashboard (2026-12-10, Migration 031) — CURRENT APP

Dashboard tracks **Net Worth only**. The app (`index.html`) has eight screens: **Home · Update · Brief · Sectors · Portfolio · Gambling · Ledger · Settings**. The old full app (transactions, trading, EMI engine, reports, etc.) is kept unlinked as `legacy-full.html` for emergencies only.

- **Net Worth** = accounts counted in Net Worth (credit cards −(outstanding + EMI outstanding)) + open debtors − open creditors (`fcc_reset_nw`). Investment lots and the EMI engine no longer count.
- **Every balance change is written to `balance_ledger` by database triggers** (opening, updates, FD interest, FD closure, sessions, settings, direct edits). Rows are permanent; corrections are new updates.
- **Update templates (per account, Settings → Accounts):**
  - Bank / cash / gaming wallets (incl. Stake, balance only — no pool shares): new balance or change (+/−).
  - Credit card: statement date + outstanding (excl. EMI) + EMI outstanding.
  - Investments (Groww) and crypto: **at cost** — added / withdrawn, optionally from/to a bank account. Cost = Σ added − Σ withdrawn.
  - Fixed deposit: principal, start, maturity date, maturity amount. Value accrues **straight-line daily** = principal + (maturity − principal) × days elapsed ÷ total days (posted each time Dashboard opens). Close as matured / broken: should-have-received vs actually received (difference = penal interest), TDS → TDS Receivable (asset), remainder to a bank account and/or renewed into a new FD.
  - Debtors & creditors: new figure Dr / Cr; new people (incl. non-card loans) added on the Update screen.
  - Poker / snooker: sessions (put in, took out) posted to the chosen account.
- **Sectors (2026-12-11):** Sector Radar-J lives in this repo under `sectors/` (merged from the former `sector-radar-j` repo): `index.html` (page), `data.json` (end-of-day NSE data, 34 market-cap-weighted (20% cap) sector baskets of ~1,359 liquid NSE mainboard stocks vs Nifty 500), `pipeline/` (universe, share counts, Node refresh). Rebuilt by `.github/workflows/sector-radar.yml` at 18:45 IST Mon–Fri (+20:15 catch-up). Dashboard is the master copy; the Claude artifact is a downstream copy. Read-only, no database use.
- **Chats (owner, updated 2026-12-18):** "Market Brief" chat writes the market briefs (7:40 / 19:40 IST); "Sports Briefing" chat writes the sports report (08:10 IST daily and on "R"); the Dashboard chat runs the 20:40 IST checks + artifact sync and all other development. **Amendment (owner, 2026-12-18): anything securities-related (Portfolio screen, holdings, F&O, brief market sections) may be created, edited or deleted from the "Market Brief" chat.** **Amendment (owner, 2026-12-27): the Dashboard chat is only for edits and changes to Dashboard itself; any other message there gets "not an allowed message here" and a pointer to the right chat. The daily portfolio MTM + stock updates run and report in the "Market Brief" chat.** No new chat per run. Everything Dashboard lives in this repo.
- **Credit Card Auditor chat (owner, 2026-12-18):** audits each Kotak (statement 5th) and IDFC (statement 17th) credit-card statement from Gmail — reconciliation against the previous statement, every EMI schedule, future interest and GST — and ends each audit with an **"Dashboard entry"** block for **Update → Credit cards — statement**: statement date, *Outstanding (excl. EMI)* = non-EMI card balance, *EMI outstanding* = total future EMI liability (remaining EMI principal + future interest + future GST, per Migration 025). The owner types the figures in; the chat writes nothing to Supabase and no statement figures go into repo files (the repo is public). Figures marked provisional/unverified in the audit are not entered until confirmed from the bank's own statement. No code or schema change: uses the existing card template and `cc_statements`.
- **Portfolio (2026-12-18):** information-only screen for securities holdings, read from `investments` / `investment_lots` / `investment_sales` (RLS, own rows only) and priced with the Sector Radar end-of-day closes (`sectors/data.json`). Shows value, cost, unrealised/realised P&L, day change, weights and a cost check against the at-cost investment accounts. **Does not change Net Worth.** Holdings are loaded by SQL scripts prepared in the Market Brief chat and run by the owner in Supabase; lots dated before books start use the books-start date, with the original first-buy date kept on `investments.purchase_date`. Holdings never go into repo files (the repo is public). "Copy for Claude" copies a text summary for analysis. **Crypto (2026-12-18):** holdings with category `Crypto` are shown in a separate Crypto table, priced live in INR from the public CoinGecko API (called from the browser only; nothing about holdings is written to the repo). Also information only.
- **Screen design (2026-12-27):** Inter font, rounded cards, amber mainly for actions, the active tab and edits. Phone menu = Home · Update · Portfolio · Brief · More. Accounts, entries and settings are native `<details>` rows (closed by default); explanations sit behind ⓘ. New elements should follow this.
- **Briefs are private (2026-12-30, Migration 042):** market and sports briefs, PDFs and logs live in Supabase, not in the repo; `scripts/brief_store.py` pulls and saves them; Settings → *Who can see my briefs* sets Private / Public for sports; market briefs are always private (Migration 043). This replaces older notes below that say briefs are files in `briefs/` and `sports/`.
- **Private pages (2026-12-30, Migration 041):** Brief → Market shows the owner's pages from `private_briefs` above the market brief (owner only, read-only in the app; no separate tab). Personal content goes here, never into the repo.
- **Brief tab:** Market | Sports switch; sports reports in `sports/`.
- **Tax provision (2026-12-21, Migration 032):** an account can carry `tax_provision_pct` (Stake = 5%, owner rule "always 5% of the current Stake balance"); the database keeps the linked creditor line equal to that % of the balance after every change. A family member's MF allocation is a liability (separate Cr line); money moved to it is matched by the same amount off that person's loan (two lines in one Update, net zero).
- **Bets (2026-12-18):** Sessions → Bets uses table `bets` (P/L only, never touches balances/Net Worth). Odds board from `sports/odds.json` (`{generated_ist, window, matches:[{sport, league, match, when_ist "YYYY-MM-DDTHH:MM", names[], odds[]}]}`), written by the Sports Briefing chat; only real current odds, names and odds in the same order (draw in the middle).
- **Gambling (2026-12-21, Migration 033):** tab label *Gambling* (page id still `sessions`); chips Snooker · Cards · Stake · Bets. Snooker/Cards = session P&L settled to an account or a person. Stake = new balance + Stake people (names containing "Stake", provision line excluded), reconciled against the owner's noted P&L via `fcc_stake_session`; statuses reconciled / unreconciled (difference kept) / P&L on hold.
- **Daily portfolio MTM (2026-12-21, Migration 034):** `scripts/portfolio_mtm.py --session am|pm` runs at 07:40 / 19:40 IST Mon–Fri ("Market Brief" chat scheduled tasks since 2026-12-27, same times as the market briefs). Portfolio prices come from the latest `portfolio_marks` row (fallback: Sector Radar close); table *Daily cost & MTM* lists the last 30 marks.
- **Net Worth at MTM (2026-12-21, Migration 035):** accounts with `mtm_source` count at cost + MTM adjustment; every portfolio mark re-values them through the ledger (source MTM). Link an account by setting `mtm_source` (`india` / `us`) — no Settings field yet.
- **Portfolio at cost (2026-12-21, Migration 036) — CURRENT:** superseding the line above, the portfolio as a whole is at cost (Net Worth and Portfolio total); MTM per stock only; each 07:40 / 19:40 run adds per-stock news (`--updates`), shown under each stock.
- **Crypto Sector Radar (2026-12-21):** Sectors tab has *Indian stocks* | *Crypto*; crypto = `sectors/crypto/` (same RRG method, 18 CoinGecko-category baskets vs the whole crypto market; data refreshed 05:40 IST daily by `crypto-radar.yml`; universe rebuilt occasionally with `sectors/crypto/pipeline/build-universe.py`).
- **Portfolio & Net Worth (22 Dec, CURRENT — supersedes 21 Dec):** Groww in Net Worth at market = holdings at market + wallet cash (`mtm_cash`); cost = money put in, nothing written off. Portfolio tiles: Portfolio (cost · money put in), Portfolio (MTM), To recover, Shares (cost), Shares (MTM). To recover = money put in + MTF loan owed − market (1 Jan 2027); the loan is any open creditor with "MTF" in its name.
- **Gambling guardrail (21 Dec, Migration 037):** monthly loss limit on the Gambling tab; combined month P&L = snooker + cards + Stake (noted, else implied) + settled bets; warnings at 75% / 100%.
- **Freshness rule (owner, 2026-12-11):** everything Dashboard shows must reach Dashboard from its source within hours, at most 1 day late. Balances are live (Supabase); sector prices 18:45 + 20:15 IST trading days (radar code and data live in Dashboard `sectors/`); briefs 7:40 / 19:40 IST; `freshness.yml` emails the owner at 21:30 IST if anything is stale.
- **Market snapshot (2026-12-14):** `briefs/market.json` (exact public market figures, Yahoo Finance) is rebuilt on demand by `.github/workflows/market-snapshot.yml`, started by each brief task before writing; briefs open with "Today in 30 seconds". The evening brief task refreshes Sector Radar (weekdays) before the snapshot, so the 19:40 IST brief and the Sectors tab always show closing prices.
- **Brief (2026-12-11):** sixth screen showing the daily market overview from `briefs/YYYY-MM-DD.md` (list in `briefs/index.json`), morning brief written ~7:40 IST and evening brief ~19:40 IST (`briefs/YYYY-MM-DD-pm.md`, listed as `YYYY-MM-DD-pm`) by scheduled Claude tasks on the user's plan (free; no API key in the site or repo). Public market info only; no personal data in briefs. PDF version at `briefs/pdf/<id>.pdf` (public market info only), opened by button or in-page viewer when present (2026-12-27). Read-only; no database use.

## 2.1 TOTAL NET WORTH — DASHBOARD (legacy app — superseded by SIMPLE Dashboard above)

The Dashboard's primary financial figure is:

**TOTAL NET WORTH**

It represents the user's complete economic position.

Conceptually:

**TOTAL ASSETS − TOTAL LIABILITIES**

Assets may include:

* Cash
* Bank accounts
* FD
* Investments
* Trading capital/value
* Crypto
* Gambling capital
* Snooker capital
* Debtors
* Other assets

Liabilities may include:

* Credit cards
* Creditors
* EMI/loan liabilities
* Other liabilities

The system must avoid double-counting capital and performance.

---

## 2.2 LIQUIDITY — ACCOUNTS PAGE

The Accounts page's primary financial figure is:

**LIQUIDITY**

Liquidity means readily accessible personal money.

Primary liquidity consists of:

**Cash + Bank Account Balances**

Liquidity should NOT automatically include:

* Investments
* FD
* Trading
* Crypto
* Gambling
* Snooker
* Debtors

Credit-card credit limits are not liquidity.

The Accounts page should clearly distinguish liquidity from Total Net Worth.

A user may have high Net Worth but low Liquidity.

---

# 3. FINANCIAL LAYERS

## LAYER 1 — PERSONAL FINANCE

Includes:

* Bank accounts
* Cash
* Credit cards
* FD
* Personal income
* Personal expenses
* Debtors
* Creditors
* Personal liabilities

---

## LAYER 2 — CAPITAL ALLOCATION

Includes:

* Trading
* Crypto
* Gambling
* Snooker
* Investments

Capital is allocated from personal finances into these activities/assets.

Capital allocation is NOT automatically a personal expense.

---

## LAYER 3 — PERFORMANCE

Each activity maintains its own performance.

Includes:

* Trading P&L
* Crypto P&L
* Gambling P&L
* Snooker P&L
* Investment realized P&L
* Investment unrealized P&L where supported

Performance must not be double-counted as personal income/expense.

---

# 4. TRADING

Trading is treated as a separately tracked business/activity.

Money can be funded from personal finances into Trading.

Example:

**Bank → Trading ₹5,000**

Result:

* Bank decreases ₹5,000
* Trading capital increases ₹5,000

This is NOT a personal expense.

Trading P&L is tracked separately.

Trading must track:

* Capital funded
* Capital withdrawn
* Trading activity
* Trading P&L
* Performance metrics

Trading P&L should not automatically become ordinary personal income/expense.

---

# 5. CRYPTO

Crypto follows exactly the same conceptual model as Trading.

Crypto is treated as a separately tracked business/activity.

Example:

**Bank → Crypto ₹5,000**

This is capital allocation, not personal expense.

Crypto must track:

* Capital funded
* Capital withdrawn
* Crypto activity
* Crypto P&L
* Performance metrics

Do not create a fundamentally different accounting philosophy for Crypto.

---

# 6. GAMBLING

Gambling follows the same capital-allocation model as Trading and Crypto.

Example:

**Bank → Gambling ₹5,000**

This is:

**Capital Funded = ₹5,000**

NOT:

**Personal Expense = ₹5,000**

Gambling maintains its own performance ledger.

It should track:

* Capital funded
* Capital withdrawn
* Bets
* Gambling P&L
* Performance metrics
* Current activity capital where applicable

Gambling funding and withdrawals must not automatically appear as personal income/expense.

---

# 7. SNOOKER

Snooker follows the same capital-allocation model.

Example:

**Bank → Snooker ₹5,000**

This is capital allocation.

Snooker must track:

* Capital funded
* Capital withdrawn
* Snooker activity
* Snooker P&L
* Performance metrics
* Current activity capital where applicable

Snooker funding and withdrawals must not automatically appear as personal income/expense.

---

# 8. COMMON ACTIVITY FORMULA

Trading, Crypto, Gambling and Snooker use:

**Opening Capital

* Capital Funded
  − Capital Withdrawn
* Activity P&L
  = Closing Activity Capital**

Where applicable, additional adjustments must be explicitly identified.

Capital flow and performance must remain separate concepts.

---

# 9. CAPITAL MOVEMENT

Money moving between personal finances and an activity is a capital movement.

Examples:

* Bank → Trading
* Bank → Crypto
* Bank → Gambling
* Bank → Snooker
* Trading → Bank
* Crypto → Bank
* Gambling → Bank
* Snooker → Bank

These are NOT ordinary personal income/expense transactions.

---

# 10. INVESTMENTS

Investments are personal holdings.

Investment purchases move money from a personal account into an investment holding.

Investment purchases are NOT ordinary expenses.

The system should preserve:

* Security name
* Symbol
* Quantity
* Purchase price
* Purchase date
* Cost basis
* Purchase history

Cost basis must remain historically accurate.

Current market value may be obtained through market-data APIs where appropriate.

Investment sales must:

* Record sale proceeds
* Reduce the appropriate cost basis
* Calculate realized gain/loss
* Credit the receiving personal account

Sale proceeds themselves are not automatically ordinary income.

Realized investment P&L is performance.

Partial sales must be supported.

---

# 11. TRANSACTIONS

The Transactions module must remain simple.

It should represent actual financial movements without requiring the user to understand accounting complexity.

Core transaction concepts include:

* Income
* Expense
* Transfer
* Investment Buy
* Investment Sell
* EMI-related movements
* Other necessary financial movements

Transfers are part of Transactions.

Do not unnecessarily complicate the transaction entry interface.

---

# 12. TRANSFERS

Transfers move money between accounts.

Example:

**Bank A → Bank B ₹10,000**

Result:

* Bank A −₹10,000
* Bank B +₹10,000

Transfers are neither income nor expense.

Transfers must not change Total Net Worth.

---

# 13. CREDIT CARDS

Credit cards are personal liabilities.

A credit-card purchase increases the amount owed.

A credit-card payment decreases the amount owed.

Credit-card liabilities contribute negatively to Total Net Worth.

Credit-card credit limits are not liquidity.

Credit-card accounting must not blindly use normal asset-account balance logic.

---

# 14. FD

An FD is a separate personal asset.

If an FD secures a credit card, the FD and credit card remain separate records.

Example:

FD +₹50,000

Credit Card −₹20,000

Net effect:

**+₹30,000**

Never merge the two into one account.

---

# 15. EMI

EMIs represent repayment of an existing liability.

Principal repayment is NOT a new expense.

Interest, GST and applicable fees are expenses.

The EMI system should support:

* EMI amount
* Principal
* Interest
* GST
* Fees
* Tenure
* Schedule
* Due dates
* Paid/unpaid status
* Outstanding principal
* Outstanding interest
* Outstanding charges

The system must prevent double-counting of the original purchase and subsequent principal payments.

---

# 16. LOANS / DEBTORS / CREDITORS

Money lent:

Bank −₹10,000
Debtor +₹10,000

This does not change Net Worth.

Money borrowed:

Bank +₹10,000
Creditor +₹10,000

This does not create ordinary income.

Principal repayments are capital movements.

Interest should be handled separately where applicable.

---

# 17. NET WORTH INVARIANT

Whenever money simply moves between assets:

**Net Worth should not change.**

Examples:

* Bank → Investment
* Bank → Trading
* Bank → Crypto
* Bank → Gambling
* Bank → Snooker
* Bank A → Bank B

These are movements of existing wealth.

Net Worth changes when economic value actually changes.

Examples:

* Activity profit/loss
* Investment gain/loss
* New income
* Genuine expense
* New liability
* Liability repayment

Never double-count the same economic value.

---

# 18. LIQUIDITY INVARIANT

Liquidity is:

**Cash + Bank Accounts**

The primary Accounts-page liquidity figure must not silently include illiquid assets or activity capital.

Liquidity and Net Worth are intentionally different metrics.

---

# 19. PERSONAL INCOME

Personal income should remain separate from activity capital.

Trading funding is not income.

Crypto funding is not income.

Gambling funding is not income.

Snooker funding is not income.

Investment sale proceeds are not automatically ordinary income.

Transfers are not income.

---

# 20. PERSONAL EXPENSES

Personal expenses represent genuine consumption/spending.

Trading funding is not an expense.

Crypto funding is not an expense.

Gambling funding is not an expense.

Snooker funding is not an expense.

Investment purchases are not expenses.

Transfers are not expenses.

EMI principal is not a second expense.

EMI interest/GST/fees are expenses.

---

# 21. ANALYTICS

Analytics must separate:

### Personal Cash Flow

* Income
* Expenses
* Net cash flow
* Savings rate

### Capital Allocation

* Trading funding
* Crypto funding
* Gambling funding
* Snooker funding
* Investment capital

### Performance

* Trading P&L
* Crypto P&L
* Gambling P&L
* Snooker P&L
* Investment realized P&L
* Investment unrealized P&L

Never combine these categories without clearly identifying the relationship.

---

# 22. DATABASE INTEGRITY

Financial operations should be atomic where multiple records are affected.

Examples:

* Transfers
* Investment purchases
* Investment sales
* EMI payments
* Loan movements
* Activity funding
* Activity withdrawals

Prefer:

**Everything succeeds OR nothing changes.**

---

# 23. SECURITY

RLS must protect every user-owned record.

Frontend restrictions are NOT security.

Foreign keys must not permit one user to reference another user's records.

Ownership must be enforced at the database level.

Relevant references include:

* account_id
* to_account_id
* investment_id
* loan_id
* EMI references
* activity references

---

# 24. BACKUP

Dashboard should have a free backup mechanism.

Backup must include all financial tables and preserve relationships required for restoration.

Whenever a new financial table is added, backup functionality must be considered.

---

# 25. RECONCILIATION

Dashboard should eventually support reconciliation between:

**Recorded Balance**

and

**Actual Balance**

Reconciliation should identify discrepancies without silently destroying historical transactions.

---

# 26. DEVELOPMENT PRINCIPLES

Prefer:

**Simple UI + sophisticated financial logic**

over:

**Complex UI + complicated user workflow**

Do not expose unnecessary accounting complexity to the user.

The Transactions module in particular should remain simple.

---

# 27. AI DEVELOPMENT RULES

Any AI working on Dashboard must:

1. Read this document first.
2. Inspect the actual repository.
3. Inspect the actual database/schema when relevant.
4. Never assume architecture.
5. Never silently change financial semantics.
6. Never modify unrelated modules.
7. Check for double-counting.
8. Trace account balance effects.
9. Trace Net Worth effects.
10. Trace liquidity effects.
11. Trace income/expense effects.
12. Check RLS/security implications.
13. Test create/edit/delete behaviour where relevant.
14. Report exactly what changed.

---

# 28. ARCHITECTURAL CHANGES

For major architectural changes:

1. Inspect current implementation.
2. Explain the problem.
3. Propose the design.
4. Explain financial consequences.
5. Identify database changes.
6. Identify migration risks.
7. Wait for approval.
8. Implement.
9. Test.
10. Document the change.

Never silently redesign the financial architecture.

---

# 29. GOLDEN RULE

Before implementing any financial feature, answer:

**Where did the money come from?**

**Where did it go?**

**Is this income, expense, transfer, capital allocation or performance?**

**What happens to account balances?**

**What happens to liquidity?**

**What happens to Total Net Worth?**

**Could this be double-counted?**

**Can the operation be reversed safely?**

**Can the database become inconsistent?**

If these questions cannot be answered clearly, stop and clarify the design first.

