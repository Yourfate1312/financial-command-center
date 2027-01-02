# Dashboard — BOOKS START (10 DEC 2026) ARCHITECTURE

Status: **APPROVED and BUILT (Migration 029 + Settings screen). Migration to be run in Supabase before 10 Dec 2026.**

Implementation notes: "Move Books Start" (§2.5, §7) is not built — the opening is final in the app (Undo removed at user's request; `undo_opening_reset` remains for SQL-editor emergency use only); record late items on/after the start date with a note. The reset refuses to run if any record is already dated on/after the chosen start date.
Target migration: **029**. Go-live: **10 Dec 2026**.

---

## 1. Goal

Dashboard data entered so far is partly backdated. The user will make Dashboard "official" from **10 Dec 2026**:

- Every balance is confirmed or corrected **once**, as the **opening position at the start of 10 Dec 2026** (= close of 9 Dec).
- **Any figure the user does not change carries forward exactly as it is.**
- All existing data is **kept**. Nothing is deleted.
- From 10 Dec onwards, only fresh transactions move balances.

## 2. Principles

1. **One opening, one moment.** The opening position is as at 00:00 on 10 Dec 2026. Anything dated on or after 10 Dec is a "new books" movement.
2. **No double counting.** The 10 Dec figures already include every earlier movement, so pre-10 Dec entries are never counted again in any balance, ledger, position or period report.
3. **Nothing deleted, nothing silently changed.** Pre-10 Dec records stay in the database (and in backups) but are **hidden from the app** — Dashboard visibly starts on 10 Dec. Every changed figure is logged as old → new with the difference.
4. **All-or-nothing.** The opening reset is a single database function call. Any failure means nothing changes.
5. **Closed period.** After go-live, records dated before 10 Dec can't be added, edited or deleted. Changing that requires moving the Books Start date deliberately in Settings.
6. **Net Worth after reset = exactly the figures on the Opening Balances screen.** It's shown before Save and verified after.

## 3. What each part of Dashboard does at go-live

| Area | How balances work today | At the 10 Dec reset | Pre-10 Dec records after reset |
|---|---|---|---|
| **Accounts** (bank, cash, FD, trading, crypto, gambling) | Stored `accounts.balance`, moved by triggers on transactions | Balance set to the typed figure; untouched = same | Transactions kept in DB, hidden, locked. Already absorbed, so balances are not recomputed from them |
| **Credit cards** | Non-EMI balance + future EMI liability (from statements) | Both figures set as typed; untouched = same. Logged as a statement dated 10 Dec only if changed | Statements kept in DB, hidden |
| **Debtors & Creditors** | Derived: opening + Σ entries | **Every** person rebased: opening amount and side = typed figure (or current balance if untouched), opening date = 10 Dec | Entries dated < 10 Dec kept in DB, hidden, excluded from the derived balance |
| **Stake pool** | Positions = opening allocation + Stake-tagged entries | Stake balance + each person's position set as typed (or carried). Your position = balancing figure | Earlier tagged entries kept in DB, hidden, excluded from positions |
| **EMI plans** | Schedule rows, pending/paid | No change: pending instalments continue | Paid instalments remain |
| **Investments** (lots, sales) | Holdings from lots | No change. Holdings are positions, not flows; pre-10 Dec lots stay valid | Unchanged |
| **Bets, trades, crypto trades** | Performance ledgers | No change | Count in all-time stats; excluded from "since books start" figures |
| **Rewards, goals, documents** | Independent | No change | Unchanged |

## 4. Data model (Migration 029)

### 4.1 `profiles.books_start date` (nullable)
- NULL means not live yet: today's behaviour, no locks.
- Set by the reset function to `2026-12-10`.

### 4.2 `opening_resets` (header) and `opening_reset_lines` (audit)

```
opening_resets
  id, user_id, books_start date, created_at,
  net_worth_before numeric, net_worth_after numeric, note

opening_reset_lines
  id, reset_id → opening_resets, user_id,
  entity      text   -- 'account' | 'card' | 'loan' | 'pool_position'
  entity_id   uuid   -- accounts.id / loans.id
  pool_account_id uuid null
  label       text   -- name at the time
  old_value   numeric, new_value numeric          -- signed: +asset / −liability
  old_extra   numeric null, new_extra numeric null -- card: EMI liability
  changed     boolean
```
RLS: owner select / insert. No update or delete (it's a record).

### 4.3 Rule changes inside existing logic

| Object | Change |
|---|---|
| `loans_derive_balance()` | Sum only entries with `entry_date >= opening_date`. The current check "opening date is after existing entries" is removed, because earlier entries are now allowed and simply excluded |
| `loan_ledger` view | Returns only entries `>= opening_date`; running balance starts from the opening |
| `pool_positions` view | Counts tagged entries with `entry_date >= books_start` (all entries if books_start is NULL) |
| `pool_openings` | Gains `as_of date`. The reset writes the 10 Dec positions here |

### 4.4 Closed-period guard (new trigger, one function, several tables)
`guard_books_start()` is BEFORE INSERT / UPDATE / DELETE on:
- `transactions` (txn_date)
- `loan_entries` (entry_date)
- `cc_statements` (statement_date)
- `balance_updates` (update_date)
- `bets` (bet_date)
- `trades` / `crypto_trades` (sell_date)
- `investment_lots` (purchase_date)
- `investment_sales` (sale_date)

What it does:
- Raises *"Before books start (10 Dec 2026). Move Books Start in Settings to change the closed period."* when the old or new row's date is before `books_start`.
- Allows everything when books_start is NULL.
- Is skipped inside the reset function, via a session flag, as M024 does with `fcc.loan_sync`.

This also protects stored balances. Editing or deleting an old transaction would move a balance that the 10 Dec opening already fixed, so the guard is what keeps the opening safe.

### 4.5 `apply_opening_reset(p_books_start date, p_lines jsonb, p_note text)` — SECURITY INVOKER, one transaction

1. Refuse if books_start is already set to a different date (use "Move Books Start" instead).
2. Compute and store Net Worth before (same formula as the dashboard).
3. **Accounts:** `balance := new_value`. **Cards:** `balance := new non-EMI`, `emi_liability := new EMI`.
4. **Loans (every open person, including untouched ones):** `opening_balance := abs(new)`, `opening_type := sign(new)`, `opening_date := books_start`. The derive trigger then recomputes, and since no entries are dated ≥ 10 Dec, balance = typed figure.
5. **Stake pool:** `accounts.balance := new total`. Upsert `pool_openings` (amount = typed position, as_of = books_start).
6. Set `profiles.books_start`.
7. Compute Net Worth after. Assert it equals Σ of the lines' new values (same formula), or raise and roll everything back.
8. Write the header and every line (changed = old ≠ new).

## 5. Opening Balances screen (10 Dec)

Located under Settings → **Books Start / Opening Balances**:

```
Books start: [10-12-2026]

ACCOUNTS                Dashboard now        10 Dec opening   Δ
Kotak Savings           ₹x             [ prefilled ]    —
...
CREDIT CARDS            Non-EMI / EMI  [ ] / [ ]
D&C PEOPLE              Dashboard now        10 Dec (Dr/Cr)
Rahul                   ₹x Cr          [ ] [Dr|Cr]
STAKE                   Total [ ]   Rahul [ ]  Amit [ ]  You = balancing
-----------------------------------------------------------
Net Worth now ₹A   →   Net Worth at 10 Dec opening ₹B   (Δ ₹B−A)
[ Download backup ]   [ Save opening — 10 Dec 2026 ]
```

- Every box is **prefilled with the current figure**, so anything left alone carries forward exactly.
- Changed rows are highlighted, with Δ shown per row and in total.
- The **Save** button stays disabled until a backup has been downloaded in this session.
- A confirmation lists the changed rows only.

## 6. App behaviour after go-live

- **Transactions, D&C ledger, Stake history, Statements, Reconciliation:** show only records dated on/after 10 Dec. Earlier records are **not shown at all** (no grey rows) — they remain in the database and in every backup, untouched and locked.
- **Date pickers:** dates before 10 Dec are refused (the database refuses them too).
- **Dashboard:**
  - This-month income/expense/cash-flow for Dec counts from 10 Dec.
  - Gambling P&L (Stake share) and activity P&L show **since books start**, with all-time available.
- **Net Worth / balances:** unchanged formulas. They start from the opening.
- **Backup:** includes the new tables, with `schema_version: migration_029`.

## 7. Edge cases

| Case | Handling |
|---|---|
| A real transaction dated before 10 Dec turns up after go-live | Correct the 10 Dec opening via Settings → Move Books Start (audited), or record it on/after 10 Dec with a note |
| A person settled (closed) before 10 Dec | Kept closed. Rebased with opening ₹0 |
| A new person after 10 Dec | Normal: opening ₹0 on their first date |
| EMI instalment paid before 10 Dec but not marked paid | Mark it paid before the reset (otherwise blocked by the guard) |
| Card statement dated before 10 Dec | Allowed only before the reset; afterwards blocked. The 10 Dec card figures cover it |
| Stake allocation leaves your position negative | Save blocked with a red message |
| Reset run twice | Second run blocked unless the date is the same (re-confirm). Correct with Move Books Start |
| Undo | As long as nothing has been entered on/after 10 Dec, "Undo opening reset" re-applies the old values from the audit lines and clears books_start |

## 8. Build and test plan

| When | Step |
|---|---|
| 7–8 Dec | Migration 029 (re-runnable, **no effect while books_start is NULL**), the reset function, the guard, view changes and the screen |
| 7–8 Dec | Local Postgres tests: carry-forward, changed figures, NW assertion, guard on every table, D&C exclusion, Stake positions, undo, re-run. Browser test on laptop and phone |
| by 9 Dec | You run Migration 029 in Supabase. Nothing visible changes |
| 10 Dec | Download backup → Opening Balances → check prefilled figures, change only what differs → Save → verify Net Worth and the per-person list |

## 9. Risks

- **Mis-typed opening figures** carry into everything. Mitigation: prefilled values, Δ highlighting, a confirmation listing changes, the audit log, and undo while 10 Dec is still clean.
- **Locking can block a genuine late correction.** Mitigation: Move Books Start is available but deliberate and audited.
- **Period reports for December are partial** (10–31 Dec). This is by design.
