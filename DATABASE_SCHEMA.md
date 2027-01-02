# Dashboard DATABASE SCHEMA

**Last updated:** 2026-12-05 (Migration 024 — Debtors & Creditors ledger). Sections not touched by 024 still reflect 2026-08-12 unless noted; see CHANGELOG.md for 2026-08-13 changes.
**Source:** Inspected from `index.html` JS queries, all SQL migrations run during build, and verified `pg_tables`/`pg_policies` query results provided by user.
**Supabase project ID:** adcgzaiovsmztipkshws
**Region:** Mumbai/Singapore

This document describes the Dashboard database **as it exists today**.
It does NOT describe future intended state.

Anything not directly verified is explicitly labelled **[UNVERIFIED]**.

---

## ENUMS

```sql
account_type: 'bank' | 'cash' | 'credit_card' | 'trading' | 'crypto' | 'fd'
update_frequency: 'realtime' | 'monthly'
transaction_type: 'income' | 'expense' | 'transfer' | 'investment_buy' | 'investment_sell' | 'emi_conversion' | 'emi_principal' | 'loan_out' | 'loan_in'   -- loan_* added in Migration 024a
bet_outcome: 'pending' | 'win' | 'loss' | 'push'
loan_type: 'debtor' | 'creditor'
reward_type: 'shareholder' | 'credit_card' | 'airline_hotel' | 'app'
```

---

## TABLE: profiles

**Purpose:** 1:1 extension of auth.users. Stores per-user app settings.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK, FK → auth.users ON DELETE CASCADE | equals auth.users.id |
| full_name | text | nullable | |
| timezone | text | NOT NULL, default 'Asia/Kolkata' | |
| created_at | timestamptz | NOT NULL, default now() | |
| updated_at | timestamptz | NOT NULL, default now() | |

**Triggers:** `on_auth_user_created` (AFTER INSERT on auth.users → auto-inserts profile), `set_updated_at`.
**RLS policies:** SELECT (`auth.uid() = id`), UPDATE (`auth.uid() = id`). No INSERT (trigger only). No DELETE.

---

## TABLE: accounts

**Purpose:** All financial accounts — bank, cash, credit card, trading, crypto, FD.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK, default gen_random_uuid() | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| name | text | NOT NULL | e.g. 'Kotak Savings' |
| type | account_type | NOT NULL | enum |
| balance | numeric(14,2) | NOT NULL, default 0 | for credit_card: amount owed (positive) = **Non-EMI card balance**. Trigger direction inverted. Set by the latest cc_statements row (M025). |
| emi_liability | numeric(14,2) | NOT NULL, default 0, ≥ 0 | credit card only (M025): Total future EMI liability incl. interest + GST, typed from the statement |
| statement_day | smallint | nullable, 1–31 | credit card only (M025): Kotak 5, IDFC 17 |
| due_day | smallint | nullable, 1–31 | credit card only (M026): Kotak 23, IDFC 2. Due date = first date with this day AFTER the statement date (rolls monthly in app code) |
| include_in_net_worth | boolean | NOT NULL, default true | false for trading, crypto |
| update_frequency | update_frequency | NOT NULL, default 'realtime' | 'monthly' for trading, crypto, CC, FD |
| credit_limit | numeric(12,2) | nullable | credit card only |
| statement_date | date | nullable | credit card only — superseded by statement_day (M025); no longer used by the UI |
| due_date | date | nullable | credit card only — superseded by due_day (M026); used only as fallback when statement_day/due_day are not set |
| maturity_date | date | nullable | FD only |
| maturity_amount | numeric(14,2) | nullable | FD only |
| lien_marked | boolean | NOT NULL, default false | FD: true if securing a CC |
| lien_against_account_id | uuid | nullable, FK → accounts | self-referential |
| renewal_instruction | text | nullable | FD: e.g. 'Renew upon maturity' |
| created_at | timestamptz | NOT NULL, default now() | |
| updated_at | timestamptz | NOT NULL, default now() | |

**Triggers:** `set_updated_at`.
**RLS policies:** SELECT, INSERT (with_check), UPDATE (qual only — with_check: null), DELETE — all: `auth.uid() = user_id`.
**Known gap:** UPDATE with_check is null — row values not validated after update.

**Current data (verified from user query):**

| Name | Type | Balance | include_in_net_worth |
|------|------|---------|----------------------|
| Kotak Savings | bank | — | true |
| CSB Savings | bank | — | true |
| Cash in Hand | cash | — | true |
| Kotak FD | fd | — | true |
| Kotak Credit Card | credit_card | — | true |
| Groww Trading | trading | — | false |
| Crypto | crypto | — | false |

---

## TABLE: transactions

**Purpose:** All financial movements. Balance changes are trigger-managed, not application-managed.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| account_id | uuid | NOT NULL, FK → accounts ON DELETE CASCADE | source account |
| to_account_id | uuid | nullable, FK → accounts | destination (transfer type only) |
| type | transaction_type | NOT NULL | enum |
| category | text | NOT NULL | from CATEGORIES constant in JS |
| amount | numeric(12,2) | NOT NULL, check > 0 | |
| txn_date | date | NOT NULL, default current_date | |
| note | text | nullable | |
| investment_id | uuid | nullable, FK → investments | links buy/sell to holding |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**Balance trigger logic (all 3 functions are SECURITY DEFINER):**

| type | account_id effect | to_account_id effect |
|------|-------------------|----------------------|
| income | +amount (bank/cash) / -amount (CC) | n/a |
| expense | -amount (bank/cash) / +amount (CC) | n/a |
| transfer | -amount (bank/cash) / +amount (CC) | +amount (bank/cash) / -amount (CC) |
| investment_buy | -amount (bank/cash) / +amount (CC) | n/a |
| investment_sell | +amount (bank/cash) / -amount (CC) | n/a |
| emi_conversion | -amount (always — reduces CC owed balance) | n/a |
| emi_principal | -amount (always — reduces bank balance) | n/a |
| loan_out (M024) | -amount (bank/cash) / +amount (CC) — like expense direction | n/a |
| loan_in (M024) | +amount (bank/cash) / -amount (CC) — like income direction | n/a |

**loan_out / loan_in are NOT income or expense.** They exist only as the bank side of a double-entry `loan_entries` row and are created/edited/deleted by `loan_entries` triggers. Trigger `transactions_loan_guard` (BEFORE INSERT/UPDATE/DELETE) rejects any direct write of these types. Analytics count only `income` / `expense`, so they are excluded automatically.

**Triggers:** `on_transaction_insert` (AFTER INSERT → apply_transaction_to_balance), `on_transaction_update` (AFTER UPDATE → adjust_transaction_on_update — reverses old then applies new), `on_transaction_delete` (AFTER DELETE → reverse_transaction_from_balance), `set_updated_at` (BEFORE UPDATE).

**RLS policies:** All 4 operations: `auth.uid() = user_id`.
**Known gap:** account_id ownership not verified at DB level. UPDATE with_check null.

**Income categories (JS CATEGORIES constant):**
`Pocket Money`, `Gambling Winnings`, `Snooker Winnings`, `Windfall Gains`, `Stipend`, `Other Income`

**Expense categories (JS CATEGORIES constant):**
`Food & Dining`, `Groceries`, `Transport`, `Fuel`, `Shopping`, `Clothing`, `Personal Care`, `Medical`, `Entertainment`, `Subscriptions`, `Education`, `Mobile & Internet`, `Gifts & Donations`, `Miscellaneous`, `Gambling`, `Snooker`, `Windfall Loss`

---

## TABLE: bets

**Purpose:** Gambling/betting performance ledger. Not connected to accounts or transactions.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| bet_date | date | NOT NULL | |
| sport | text | NOT NULL | 'Cricket', 'Football', 'Tennis', 'Snooker (Bets)', 'F1', 'NBA', 'MLB', 'Other' |
| match | text | nullable | |
| stake | numeric(12,2) | NOT NULL | |
| odds | numeric(6,2) | NOT NULL | |
| outcome | bet_outcome | NOT NULL, default 'pending' | enum |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**No account balance effects.** P&L computed client-side as (stake × odds) - stake for wins.
**34 real historical bets imported** (2026-07-17 to 2026-08-06).
**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: trades

**Purpose:** Trading performance ledger (closed trades only).
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| symbol | text | NOT NULL | e.g. 'RELIANCE', 'NIFTY' |
| quantity | numeric(12,4) | NOT NULL | |
| buy_price | numeric(12,2) | NOT NULL | |
| sell_price | numeric(12,2) | NOT NULL | |
| buy_date | date | NOT NULL | |
| sell_date | date | NOT NULL | |
| notes | text | nullable | |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**P&L:** (sell_price - buy_price) × quantity — computed client-side, never stored.
**No account balance effects.** Capital movement tracked via transfer transactions.
**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: crypto_trades

**Purpose:** Crypto performance ledger. Mirrors trades with higher quantity precision.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| symbol | text | NOT NULL | e.g. 'BTC', 'ETH' |
| quantity | numeric(18,8) | NOT NULL | higher precision for fractional crypto |
| buy_price | numeric(12,2) | NOT NULL | |
| sell_price | numeric(12,2) | NOT NULL | |
| buy_date | date | NOT NULL | |
| sell_date | date | NOT NULL | |
| notes | text | nullable | |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: investments

**Purpose:** Investment holding master records (lot-tracked only; legacy mode removed).
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| name | text | NOT NULL | e.g. 'RELIANCE' (case-insensitive match on buy) |
| category | text | NOT NULL, default 'Stocks' | |
| cost_price | numeric(12,2) | NOT NULL | always 0 for lot-tracked holdings |
| purchase_date | date | NOT NULL | date of first lot |
| is_sold | boolean | NOT NULL, default false | true when remaining_qty ≈ 0 |
| sold_price | numeric(12,2) | nullable | [LEGACY FIELD — not used for lot-tracked] |
| sold_date | date | nullable | [LEGACY FIELD — not used for lot-tracked] |
| notes | text | nullable | |
| uses_lot_tracking | boolean | NOT NULL, default true | false = legacy (no records should exist) |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**Actual cost basis lives in investment_lots, not here.**
**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: investment_lots

**Purpose:** Individual purchase lots. Enables multiple buys of same security with weighted-average cost tracking.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| investment_id | uuid | NOT NULL, FK → investments ON DELETE CASCADE | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| quantity | numeric(18,6) | NOT NULL | |
| price_per_unit | numeric(14,4) | NOT NULL | |
| purchase_date | date | NOT NULL | |
| account_id | uuid | nullable, FK → accounts | funding account |
| transaction_id | uuid | nullable, FK → transactions ON DELETE SET NULL | linked investment_buy transaction |
| created_at | timestamptz | NOT NULL | |

**Remaining cost basis** = sum(quantity × price_per_unit) from lots - sum(cost_basis_removed) from sales.
**RLS policies:** All 4 operations: `auth.uid() = user_id`.
**⚠ NOT BACKED UP by the current backup function.**

---

## TABLE: investment_sales

**Purpose:** Individual sale events. Supports partial and multiple sales.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| investment_id | uuid | NOT NULL, FK → investments ON DELETE CASCADE | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| quantity_sold | numeric(18,6) | NOT NULL | |
| sale_proceeds | numeric(14,2) | NOT NULL | full cash received |
| cost_basis_removed | numeric(14,2) | NOT NULL | avg_cost × qty_sold |
| realized_pl | numeric(14,2) | NOT NULL | proceeds - cost_basis_removed (stored, not computed) |
| sale_date | date | NOT NULL | |
| receiving_account_id | uuid | nullable, FK → accounts | bank account credited |
| transaction_id | uuid | nullable, FK → transactions ON DELETE SET NULL | linked investment_sell transaction |
| created_at | timestamptz | NOT NULL | |

**Cost method:** Weighted average (pooled across all lots for the holding).
**RLS policies:** All 4 operations: `auth.uid() = user_id`.
**⚠ NOT BACKED UP by the current backup function.**

---

## TABLE: loans

**Purpose:** Debtors (money owed to user) and creditors (money user owes). Net Worth impact.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| type | loan_type | NOT NULL | **DERIVED (M024)**: 'debtor' if net > 0, 'creditor' if net < 0, unchanged at 0. 'debtor' adds to NW, 'creditor' subtracts |
| counterparty | text | NOT NULL | name of person/entity (people and banks) |
| balance | numeric(12,2) | NOT NULL, default 0 | **DERIVED (M024)**: abs(net). Always ≥ 0 after M024 |
| notes | text | nullable | |
| is_closed | boolean | NOT NULL, default false | settled records excluded from Net Worth. M024: can only be set when net = 0; a settled record cannot change until reopened |
| opening_balance | numeric(12,2) | NOT NULL, CHECK ≥ 0 | M024. Backfilled from balance as on 2026-12-04 |
| opening_type | loan_type | NOT NULL | M024. Side of the opening balance (debtor = Dr, creditor = Cr) |
| opening_date | date | NOT NULL, default current_date | M024. Backfilled 2026-12-04. Entries cannot be dated earlier |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**Constraints (M024):** `loans_id_user_id_key UNIQUE (id, user_id)` (target of loan_entries composite FK), `loans_opening_balance_nonneg`.

**Derivation (trigger `loans_derive_balance`, BEFORE INSERT/UPDATE):**
```
net = (opening_type = 'debtor' ? +opening_balance : -opening_balance)
      + Σ loan_entries.amount WHERE side = 'DR'
      - Σ loan_entries.amount WHERE side = 'CR'
net > 0 → type = 'debtor',   balance = net
net < 0 → type = 'creditor', balance = -net
```
A client UPDATE that changes `balance` (or `type`) without changing `opening_balance` (or `opening_type`) is rejected. INSERT without opening_* falls back to balance/type (backward compatible).

**Net Worth effect:** +debtors_total - creditors_total (open only) — formula unchanged by M024.
**Account balances:** only through double-entry `loan_entries` (see below).
**RLS policies:** All 4 operations: `auth.uid() = user_id` (UPDATE with_check per Migration 023).

---

## TABLE: loan_entries (Migration 024)

**Purpose:** Dated DR/CR ledger for each loans row. Single entry (balance only) or double entry (also moves a bank/cash/credit-card account).
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| loan_id | uuid | NOT NULL, composite FK (loan_id, user_id) → loans(id, user_id) ON DELETE CASCADE | same-owner enforced by DB |
| entry_date | date | NOT NULL, default current_date | must be ≥ loans.opening_date |
| side | text | NOT NULL, CHECK IN ('DR','CR') | DR = owed to you more / you paid them (money OUT). CR = they paid you / you owe more (money IN) |
| amount | numeric(12,2) | NOT NULL, CHECK > 0 | |
| description | text | NOT NULL, non-blank | |
| account_id | uuid | nullable, composite FK (account_id, user_id) → accounts(id, user_id) | NULL = single entry. Must be bank / cash / credit_card |
| transaction_id | uuid | nullable, UNIQUE, FK → transactions | linked loan_out/loan_in transaction; set by trigger only (client value ignored) |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**CHECK:** `(account_id IS NULL) = (transaction_id IS NULL)`.

**Triggers:**
- `loan_entries_sync_before` (BEFORE INSERT/UPDATE): validates date and account type; creates / updates the linked transaction (DR → loan_out, CR → loan_in, category 'Debtors & Creditors', note "<counterparty> — <description>"). Switching account → NULL schedules the transaction for removal.
- `loan_entries_cleanup_txn` (AFTER UPDATE/DELETE): deletes a linked transaction that is no longer needed (reverses the bank movement via the normal balance triggers).
- `loan_entries_resync_balance` (AFTER INSERT/UPDATE/DELETE): touches the parent loans row so `loans_derive_balance` recomputes from scratch.
- `set_updated_at`.

**Session flag:** the triggers set `fcc.loan_sync = 'on'` (transaction-local) around their own writes so `transactions_loan_guard` lets them through; it is switched back off immediately.

**Financial effects:**

| | Loan balance | Account balance | Liquidity | Net Worth | Income/Expense |
|---|---|---|---|---|---|
| Double entry (account set) | moves | moves opposite | bank/cash: moves | unchanged | none |
| Single entry (no account) | moves | none | none | changes by amount | none |

**Deletes:** deleting an entry, or a loans row (cascade), reverses every linked account movement. Deleting an account referenced by loan_entries is blocked.

**RLS policies:** SELECT/DELETE `user_id = auth.uid()`. INSERT/UPDATE with_check: `user_id = auth.uid()` AND loan owned by auth.uid() AND (account_id NULL OR account owned by auth.uid()).

## VIEW: loan_ledger (Migration 024)

`security_invoker = true` (caller's RLS applies). One row per entry with `debit`, `credit`, `account_name`, `entry_mode` ('single'/'double'), `running_net` (+ receivable / − payable), `running_balance` (abs) and `running_side` ('Dr'/'Cr'/null). Order: entry_date, created_at, id. The opening line is shown by the UI from loans.opening_*.

---

## TABLE: emi_plans

**Purpose:** EMI plan master records.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| description | text | NOT NULL | |
| merchant | text | nullable | |
| credit_card_account_id | uuid | NOT NULL, FK → accounts | must be credit_card type |
| original_amount | numeric(12,2) | NOT NULL | |
| conversion_date | date | NOT NULL | |
| tenure_months | int | NOT NULL | |
| interest_rate | numeric(6,3) | NOT NULL, default 0 | annual % |
| monthly_emi | numeric(12,2) | NOT NULL | |
| processing_fee | numeric(12,2) | NOT NULL, default 0 | |
| gst_rate | numeric(5,2) | NOT NULL, default 18 | |
| first_emi_date | date | NOT NULL | |
| status | text | NOT NULL, default 'active' | 'active' / 'completed' / 'foreclosed' |
| notes | text | nullable | |
| conversion_transaction_id | uuid | nullable, FK → transactions ON DELETE SET NULL | |
| processing_fee_transaction_id | uuid | nullable, FK → transactions ON DELETE SET NULL | |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**RLS policies:** All 4 operations: `auth.uid() = user_id`.
**⚠ NOT BACKED UP by the current backup function.**

---

## TABLE: emi_schedule

**Purpose:** Installment-level schedule. Auto-generated on plan creation via reducing-balance amortization.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| emi_plan_id | uuid | NOT NULL, FK → emi_plans ON DELETE CASCADE | |
| installment_number | int | NOT NULL | 1-based |
| due_date | date | NOT NULL | |
| opening_principal | numeric(12,2) | NOT NULL | |
| emi_amount | numeric(12,2) | NOT NULL | |
| principal_component | numeric(12,2) | NOT NULL | |
| interest_component | numeric(12,2) | NOT NULL | |
| gst_component | numeric(12,2) | NOT NULL | 18% of interest |
| closing_principal | numeric(12,2) | NOT NULL | |
| payment_status | text | NOT NULL, default 'pending' | 'pending' / 'paid' |
| paid_date | date | nullable | |
| principal_transaction_id | uuid | nullable, FK → transactions ON DELETE SET NULL | emi_principal type |
| interest_transaction_id | uuid | nullable, FK → transactions ON DELETE SET NULL | expense type |
| created_at | timestamptz | NOT NULL | |

**RLS policies:** All 4 operations — ownership verified via emi_plans parent (existence subquery).
**⚠ NOT BACKED UP by the current backup function.**

---

## TABLE: rewards

**Purpose:** Loyalty points, credit card rewards, airline miles, shareholder perks tracking.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| brand | text | NOT NULL | e.g. 'HDFC Credit Card', 'IndiGo BluChip' |
| type | reward_type | NOT NULL | enum |
| balance | numeric(12,2) | NOT NULL, default 0 | points/miles count |
| expiry_date | date | nullable | |
| notes | text | nullable | |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**No financial effect.** Expiry alerts computed client-side (<30 days = amber, past = red).
**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: goals

**Purpose:** Manually tracked financial targets with progress bar.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| name | text | NOT NULL | |
| target_amount | numeric(12,2) | NOT NULL | |
| current_amount | numeric(12,2) | NOT NULL, default 0 | manually entered — no auto-link to accounts |
| target_date | date | nullable | |
| notes | text | nullable | |
| is_achieved | boolean | NOT NULL, default false | |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**No financial effect. No account links.**
**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: documents

**Purpose:** Document reference tracker. Stores name/category/link only — no file storage.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| name | text | NOT NULL | e.g. 'Health Insurance Policy' |
| category | text | NOT NULL, default 'Other' | Insurance / Investment Certificate / Tax / Identity / Other |
| url | text | nullable | Google Drive link etc. |
| notes | text | nullable | |
| created_at | timestamptz | NOT NULL | |
| updated_at | timestamptz | NOT NULL | |

**No financial effect.**
**RLS policies:** All 4 operations: `auth.uid() = user_id`.

---

## TABLE: cc_statements (Migration 025)

**Purpose:** One row per credit-card statement, typed by the user. The latest row sets the card's two figures.
**RLS:** Enabled. SELECT / INSERT / DELETE: `user_id = auth.uid()`. No UPDATE (blocked by trigger too — delete and re-enter).

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| account_id | uuid | NOT NULL, composite FK (account_id, user_id) → accounts(id, user_id) ON DELETE CASCADE | must be credit_card |
| statement_date | date | NOT NULL, UNIQUE (account_id, statement_date) | |
| non_emi_balance | numeric(14,2) | NOT NULL, ≥ 0 | |
| emi_liability | numeric(14,2) | NOT NULL, default 0, ≥ 0 | incl. future interest + GST |
| note | text | nullable | |
| created_at | timestamptz | NOT NULL | |

**Triggers:** `cc_statements_apply` (AFTER INSERT): rejects non-credit-card accounts; if no newer statement exists for the card, sets `accounts.balance = non_emi_balance` and `accounts.emi_liability = emi_liability`. A back-dated statement is history only. `cc_statements_no_update` (BEFORE UPDATE): raises.
**Delete:** removes the history row only — card figures are NOT rolled back.

**Net Worth (app code):** credit card contributes −(balance + emi_liability). EMI-engine (emi_schedule) pending principal is excluded for any card that has at least one cc_statements row, because the statement EMI liability already includes it.

---

## TABLE: balance_updates (Migration 027)

**Purpose:** History of balance-only updates on a shared account (e.g. Stake, used by several people). The account keeps its TOTAL balance; each other person's win/loss is posted to their Debtors & Creditors ledger as a single entry (no bank movement); the remainder is the user's own share.
**RLS:** SELECT / INSERT `user_id = auth.uid()`. No UPDATE / DELETE (history is a record; correct with a new update).

| Column | Type | Notes |
|--------|------|-------|
| id | uuid | PK |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE |
| account_id | uuid | composite FK (account_id, user_id) → accounts(id, user_id) ON DELETE CASCADE |
| update_date | date | NOT NULL |
| old_balance / new_balance | numeric(14,2) | |
| change | numeric(14,2) | CHECK = new − old |
| others_share | numeric(14,2) | signed: + = others won (you owe), − = others lost (they owe) |
| own_share | numeric(14,2) | CHECK = change − others_share. User's P&L |
| splits | jsonb | [{loan_id, counterparty, result won/lost, amount}] |
| note | text | nullable |
| created_at | timestamptz | |

**Function `apply_balance_update(p_account_id, p_new_balance, p_date, p_splits jsonb, p_note)`** — SECURITY INVOKER, one transaction:
locks the account (must be the caller's, not credit_card) → for each split creates the person in `loans` if new (opening ₹0 debtor, opening_date = p_date) and inserts a single-entry `loan_entries` row (lost → DR, won → CR, account_id NULL so no bank transaction) → sets `accounts.balance = p_new_balance` → inserts the `balance_updates` row. Any failure rolls back everything.

**Net Worth effect:** account change + others' ledger entries = own_share only.
**Dashboard Gambling P&L** = settled bets (non-snooker) + Σ own_share of updates on `gambling`-type accounts.

---

## STAKE POOL (Migration 028)

Stake holds several people's money. Each person's **position** (their money inside Stake) = opening portion + Stake-tagged D&C entries (CR +, DR −). **User's position = Stake balance − Σ others' positions** (never typed).

- `accounts.is_pool boolean` (default false) — true for the Stake gambling account. Pool accounts are excluded from the Gambling page capital figures and have their own Stake page.
- `loan_entries.pool_account_id uuid` (nullable, FK → accounts ON DELETE SET NULL) — tags D&C entries that belong to the pool. Back-filled for entries posted by `apply_balance_update` (description "Stake win/loss on <account>").
- `balance_updates.kind` text: `result` | `pay_in` | `pay_out`. CHECK: change = new − old; for `result` own_share = change − others_share, otherwise own_share = 0 (pay-ins/pay-outs are never P&L).
- **TABLE `pool_openings`** (id, user_id, account_id, loan_id, amount signed: + = their money in pool, created_at, updated_at). Composite same-owner FKs to accounts and loans; UNIQUE (account_id, loan_id). RLS: all ops `user_id = auth.uid()`. One-time allocation of the existing balance — nothing is posted to D&C (already inside their balances).
- **VIEW `pool_positions`** (security_invoker): user_id, account_id, loan_id, counterparty, opening, moved, position.
- **FUNCTION `pool_movement(p_account_id, p_kind, p_loan_id, p_counterparty, p_amount, p_date, p_bank_account_id, p_note)`** — SECURITY INVOKER, one transaction, pool accounts only:
  - `pay_in` (they paid you, you deposited to Stake): single-entry CR tagged; Stake balance + amount; no net bank effect.
  - `pay_out` (you paid them, money stays in Stake): DR entry with account_id = bank/cash/card (creates loan_out transaction, bank −); tagged; Stake balance unchanged.
  - Logs a `balance_updates` row (own_share 0). Creates the person (opening ₹0) if new.
- `apply_balance_update` (redefined) tags its entries with the pool account and logs kind `result`.

**Dashboard:** Gambling Capital = non-pool gambling balances + user's Stake position. Gambling P&L = settled bets + Σ own_share of `result` rows.

---

## BOOKS START (Migration 029)

One-time opening reset. While `profiles.books_start` is NULL nothing changes (no locks, no hiding).

- `profiles.books_start date` — first day of the official books. Set only by `apply_opening_reset`, cleared only by `undo_opening_reset`.
- `pool_openings.as_of date` — the date the pool opening applies from (books start after the reset).
- **TABLE `opening_resets`** (id, user_id, books_start, net_worth_before, net_worth_after, undo_state jsonb, note, created_at, undone_at). Changed only through the reset / undo functions.
- **TABLE `opening_reset_lines`** (reset_id, entity `account`|`card`|`loan`|`pool_position`, entity_id, pool_account_id, label, old/new_value (loans signed: + Dr / − Cr), old/new_extra (card EMI liability), old_state jsonb, changed). Audit record.
- **Rule changes:** `loans_derive_balance` sums only entries dated on/after the loan's `opening_date` (the old "opening after entries" error is removed); `loan_ledger` shows only those entries; `pool_positions` counts tagged entries on/after `books_start` only.
- **Closed-period guard** `guard_books_start()` (trigger `books_start_guard`) on transactions, loan_entries, cc_statements, balance_updates, bets, trades (sell_date), crypto_trades, investment_lots, investment_sales, account_reconciliations: no insert/update/delete of a row dated before books start. Loans: opening date can't be before books start; openings set by the reset are locked; a person/account with pre-start history can't be deleted.
- **FUNCTION `apply_opening_reset(p_books_start, p_lines jsonb, p_note)`** — SECURITY INVOKER, all-or-nothing. Lines `{entity, id, value, extra?, pool_account_id?}`; unlisted items carry forward. Refuses if books already started or any record is dated on/after the start date. Sets balances / card figures, rebases **every** person to opening = typed (or current) figure at books start (closed → 0), writes pool openings (refuses if others' money > pool balance), sets `books_start`, asserts Net Worth after = expected, writes the audit.
- **FUNCTION `undo_opening_reset(p_reset_id)`** — only while nothing is dated on/after books start; restores every figure from the audit, clears `books_start`, checks Net Worth = before.
- **App:** every list/report reads `>= books_start` (transactions, reports, CSV, dashboard, reconciliation, Stake history, statements); date pickers have `min = books_start`; the Stake "Opening Allocation" tab is hidden after the reset. Settings → Books Start / Opening Balances runs the reset (Save unlocks only after a backup in the same session) and shows the changed lines afterwards. No Undo in the app; `undo_opening_reset` is SQL-editor-only emergency recovery.

## NET WORTH SNAPSHOTS (Migration 030)

- **TABLE `net_worth_snapshots`** (id, user_id, as_of, net_worth, accounts_total, debtors, creditors, investments, emi_outstanding, liquidity, lines jsonb, changes jsonb, source `update`|`opening`|`manual`, note, created_at). RLS: owner select/insert/delete. Feeds the Net Worth History screen.
- `profiles.simple_mode boolean not null default true` — short menu (Dashboard, Update Balances, Net Worth History, Accounts, D&C, Stake, Cards, Settings) and a Net Worth–only dashboard.
- **FUNCTION `take_net_worth_snapshot(p_as_of, p_source, p_investments, p_emi_outstanding, p_note, p_changes)`** — accounts total, debtors, creditors, liquidity and line detail computed in the database; investments and EMI-engine outstanding are passed in by the app (same figures the Dashboard uses). Called after the opening reset (`opening`) and from History → Take snapshot (`manual`).
- **FUNCTION `apply_balance_snapshot(p_date, p_lines jsonb, p_investments, p_emi_outstanding, p_note)`** — SECURITY INVOKER, all-or-nothing. Needs books start; date between books start and today (IST). Lines `{entity, id, value, extra?}`:
  - account → Stake pool account goes through `apply_balance_update` (difference = result, own share when no splits); others set `accounts.balance`.
  - card → a `cc_statements` row on that date (note "Balance update"), replacing one on the same date; refused if a later statement exists.
  - loan → one single-entry `loan_entries` row for the difference (Dr if up). Refused for closed people or dates before their opening.
  - Refuses "Nothing changed"; then writes an `update` snapshot listing the changes.

## SIMPLE Dashboard (Migration 031)

- `account_type` gains `'receivable'` (TDS Receivable).
- **accounts** new columns: `tmpl` (`balance`|`fd`|`card`|`cost`|`receivable`; default from type, card ⇔ credit_card, fd ⇔ fd), `entry_style` (`balance`|`change`), `default_note`, `link_account_id`, `remind_days`, `sort_order`, `closed_on`, `fd_principal`, `fd_start` (+ `maturity_date`, `maturity_amount` if missing). First run sets trading/crypto to `cost` and counts them in Net Worth.
- **TABLE `balance_ledger`** (id bigserial, user_id, as_of, entity `account`|`card`|`loan`, entity_id, label, old/new_value, old/new_extra (card EMI), change = Net Worth effect, nw_after, source, note, batch, created_at). RLS select-own only; no insert/update/delete for users; trigger blocks update/delete.
  - Written by SECURITY DEFINER triggers: `fcc_ledger_accounts` (accounts insert/update/delete of balance, EMI or Net Worth inclusion), `fcc_ledger_loans` (loans), `fcc_ledger_opening` (one row per opening_reset_lines line). Context from session settings `fcc.source`, `fcc.note`, `fcc.date`, `fcc.batch` (default source `direct`); `fcc.ledger = off` skips (used for 0-balance account creation).
- **TABLE `game_sessions`** (id, user_id, session_date, game `poker`|`snooker`, put_in, took_out, result generated, account_id, note). Insert/delete move the account balance by the result (trigger `game_sessions_apply`); no update; books-start guard.
- **Functions** (SECURITY INVOKER unless noted): `fcc_today()` (IST), `fcc_open_books(date, lines, note)` (opening; zeroes Stake pool shares, then `apply_opening_reset`), `fcc_update(date, lines, note)` (lines `account` / `cost` / `card` / `loan` / `new_loan`; all-or-nothing; refuses "Nothing changed"), `fcc_fd_value`, `fcc_fd_accrue(date)`, `fcc_fd_terms`, `fcc_fd_new`, `fcc_fd_close` (matured/broken, expected vs received, TDS, payout, renewal), `fcc_account_add`, `fcc_account_settings`, `fcc_account_close` (only at ₹0).

---

## GAMBLING (Migration 033)
- **`game_sessions`** now: game `poker`|`snooker`|`cards`; settled to **either** `account_id` **or** `loan_id` (check `game_sessions_settle_one`); `venue`, `players`. Insert posts the result to the account balance, or a `loan_entries` row (win = DR, loss = CR) dated max(session date, loan opening). Delete reverses; update refused; no future dates; books must be started.
- **TABLE `stake_sessions`** (id, user_id, session_date, account_id, stake_before, stake_after, people_change, implied_pnl, noted_pnl, difference, status `reconciled`|`unreconciled`|`pnl_pending`, people jsonb, note, batch, created_at). RLS by owner; update only of noted_pnl/difference/status/note; books-start guard.
- **`fcc_stake_session(p_date, p_account, p_new_balance, p_people jsonb [{id,value}|{name,value}], p_noted_pnl, p_note, p_accept_difference)`** — value = signed (Dr +, Cr −). Builds `fcc_update` lines (new names → new loans), implied P&L = ΔStake + Σ Δpeople; raises "Doesn't reconcile…" on a mismatch unless accepted.
- **`fcc_stake_session_pnl(p_id, p_noted_pnl, p_accept_difference)`** — add or correct the noted P&L later.

## PORTFOLIO MARKS (Migration 034)
- **TABLES `briefs`** (Migration 042: user_id, kind `market`|`sports`, brief_id `YYYY-MM-DD`[`-pm`], markdown, has_pdf, created_at, updated_at; PK user_id + kind + brief_id) **and `brief_files`** (user_id, kind, name, content jsonb, updated_at; the briefs' logs and the odds board). RLS: owner select only; written by `scripts/brief_store.py`. PDFs: private bucket `briefs`, path `<user_id>/market/<brief_id>.pdf`, owner read. `profiles.market_brief_public` / `sports_brief_public` boolean, default false (market is locked to false by constraint `market_briefs_always_private`, Migration 043).
- **TABLE `private_briefs`** (Migration 041: id, user_id, brief_date, session `am`|`pm`|`adhoc`, kind `holdings_news`|`positions`|`holdings_review`|`impact`, title, markdown, created_at, updated_at). Unique (user_id, brief_date, session, kind). RLS: owner select only; written only by `scripts/private_brief_push.py` with the service key. CHECK `private_briefs_no_secrets` uses `fcc_private_text_ok()`.
- **TABLE `portfolio_marks`** (user_id, mark_date, session `am`|`pm`|`adhoc`, as_of, usd_inr, cost, market_value, unrealised, day_change, priced, unpriced text[], holdings jsonb [{sym, cat, ticker, qty, cost, ccy, price, prev, price_inr, value, pnl, day}], created_at). PK (user_id, mark_date, session) — a re-run replaces that session's mark. RLS: owner select/delete; written only by `scripts/portfolio_mtm.py` with the service key. No Net Worth effect.

## NET WORTH AT MTM (Migration 035)
- **accounts:** `mtm_source` (`india` | `us` | null), `mtm_adjust` numeric(16,2) default 0, `mtm_as_of`. Net Worth = Σ (balance + mtm_adjust) for non-card accounts in NW − cards (balance + EMI) + debtors − creditors (`fcc_reset_nw`).
- **`fcc_portfolio_mtm_apply(p_uid, p_date, p_session)`** — sets each linked account's `mtm_adjust` from that portfolio mark (`us` = category 'US…', `india` = other non-crypto holdings; unpriced at cost); ledger source `mtm`; returns the Net Worth move. Callable by the owner or the service key.
- **Ledger** for linked accounts: old/new value = value in Net Worth (cost + MTM); old/new extra = the MTM part.

## PORTFOLIO AT COST (Migration 036)
- Net Worth carries the portfolio at cost again: no account has `mtm_source`; `mtm_adjust` = 0 (035 kept, unused).
- **`portfolio_marks.updates`** jsonb `{SYM: {text, source, date}}` — per-stock notes for that mark.

## GROWW AT MTM AGAIN + GAMBLING LIMIT (21 Dec, Migration 037)
- Groww India / Groww US have `mtm_source` = `india` / `us` again (035 mechanism; 036 note superseded): Net Worth = cost + MTM adjustment, re-valued at every portfolio mark.
- **profiles.gambling_monthly_limit** numeric(12,2), null = no limit (> 0 check). Owner updates it from the Gambling tab (existing profile update policy).

## GROWW AT MARKET VALUE (Migration 038)
- **accounts.mtm_cash** numeric(16,2) default 0 — broker wallet cash in ₹ for an MTM-linked account (owner-supplied).
- **fcc_portfolio_mtm_apply** now sets `mtm_adjust = (holdings at market, unpriced at cost) + mtm_cash − balance`; balance + mtm_adjust = value at market; To recover = −mtm_adjust, plus any open MTF creditor (1 Jan 2027, worked out in the app and `portfolio_mtm.py`, not stored).

## TABLE: account_reconciliations

**Purpose:** Manual reconciliation events. Comparison record only — never modifies financial data.
**RLS:** Enabled.

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | uuid | PK | |
| user_id | uuid | NOT NULL, FK → auth.users ON DELETE CASCADE | |
| account_id | uuid | NOT NULL, FK → accounts ON DELETE CASCADE | |
| reconciliation_date | date | NOT NULL | |
| actual_statement_balance | numeric(14,2) | NOT NULL | user-entered from real statement |
| system_balance_at_time | numeric(14,2) | NOT NULL | snapshot of accounts.balance at time of entry |
| difference | numeric(14,2) | NOT NULL | system - actual (stored, not recomputed) |
| note | text | nullable | |
| created_at | timestamptz | NOT NULL | |

**No financial effect. Read-only history.** `source` ('manual' | 'statement' | ...) tags how the row was made. `fcc_reconcile(account, date, statement, note, source, uid)` inserts one, computing the Dashboard balance from the ledger on that date.
**Expected balance reconstruction:** most recent reconciliation's actual_statement_balance + sum of txnDeltaForAccount() for all transactions after reconciliation_date.
**RLS policies:** All 4 operations: `auth.uid() = user_id`.
**⚠ NOT BACKED UP by the current backup function.**

---

## DATABASE FUNCTIONS

### handle_new_user()
- Type: trigger function
- Fires: AFTER INSERT on auth.users
- Action: inserts row into profiles with matching id

### handle_updated_at()
- Type: trigger function
- Fires: BEFORE UPDATE on all tables with updated_at
- Action: sets updated_at = now()
- Shared across all tables — not duplicated

### apply_transaction_to_balance()
- Type: SECURITY DEFINER trigger function
- Fires: AFTER INSERT on transactions
- Action: credit-card-direction-aware balance update on account_id (and to_account_id for transfers)
- Bypasses RLS (security definer)

### reverse_transaction_from_balance()
- Type: SECURITY DEFINER trigger function
- Fires: AFTER DELETE on transactions
- Action: exact mirror of apply — reverses the original effect

### adjust_transaction_on_update()
- Type: SECURITY DEFINER trigger function
- Fires: AFTER UPDATE on transactions
- Action: Step 1 — reverse old row's effect on old accounts. Step 2 — apply new row's effect on new accounts.
- ⚠ Does NOT handle emi_conversion / emi_principal (verified from live definition 2026-12-05). Not changed by M024.

**M024 changes to the three balance functions:** added `loan_out` / `loan_in` branches and `SET search_path = public` (hardening). All existing branches byte-for-byte equivalent.

### loans_derive_balance(), loan_entries_sync_before(), loan_entries_cleanup_txn(), loan_entries_resync_balance(), transactions_loan_guard()
- Type: SECURITY INVOKER trigger functions (RLS applies), `SET search_path = public`
- Added in Migration 024b — see loans / loan_entries / transactions sections above.

---

## NET WORTH FORMULA (verified from code)

**From Migration 031 (simple app):** Net Worth = `fcc_reset_nw` = Σ accounts in Net Worth (credit card −(balance + emi_liability)) + open debtors − open creditors. The formula below is the legacy dashboard.


```
Net Worth = 
  Σ signedAccountBalance(a) for accounts WHERE include_in_net_worth = true
  + Σ balance for loans WHERE type = 'debtor' AND is_closed = false
  - Σ balance for loans WHERE type = 'creditor' AND is_closed = false
  + investments: per holding, (lots qty − sold qty) × current_price if a price is set,
    else Σ lot cost − Σ cost_basis_removed
  - EMI-engine outstanding principal (cards with statements excluded — EMI is in the card figure)

where signedAccountBalance(a) = 
  credit_card → -balance
  all others → +balance
```

---

## LIQUIDITY FORMULA (verified from code)

```
Liquidity (Accounts page) = 
  Σ balance for accounts WHERE type IN ('bank', 'cash')
```

Note: labelled "Accounts Total" in UI. Matches Master Spec definition of Liquidity = Cash + Bank Accounts.

---

## BACKUP COVERAGE

| Table | Backed Up? |
|-------|-----------|
| accounts | ✅ |
| transactions | ✅ |
| bets | ✅ |
| trades | ✅ |
| loans | ✅ |
| loan_entries | ✅ (M024) — restore with `SET session_replication_role = replica` so triggers don't recreate linked transactions |
| investments | ✅ |
| rewards | ✅ |
| goals | ✅ |
| documents | ✅ |
| profiles | ✅ (since 2026-08-13 per changelog) |
| crypto_trades | ✅ (since 2026-08-13 per changelog) |
| investment_lots | ✅ (since 2026-08-13 per changelog) |
| investment_sales | ✅ (since 2026-08-13 per changelog) |
| emi_plans | ✅ (since 2026-08-13 per changelog) |
| emi_schedule | ✅ (since 2026-08-13 per changelog) |
| account_reconciliations | ✅ (since 2026-08-13 per changelog) |

| cc_statements, balance_updates, pool_openings | ✅ (M025–M028) |
| opening_resets, opening_reset_lines | ✅ (M029) |
| net_worth_snapshots | ✅ (M030) |
| balance_ledger, game_sessions | ✅ (M031) |

Coverage: 25/25 tables after M031; 23/23 after M030; 22/22 after M029 (17/17 after M024 (was ❌ for the last 7 rows as of 2026-08-12)).

---

## KNOWN OPEN ISSUES

1. **Gambling/Snooker not modelled as capital allocation** — expenses appear in personal expense analytics incorrectly.
2. **investment_lots and investment_sales not backed up** — loss of these tables means permanent loss of actual cost basis history.
3. **transactions.account_id ownership not DB-enforced** — crafted API calls could affect other users' balances.
4. **UPDATE with_check null on all tables** — post-update row values not DB-validated.
5. **Multi-step operations not atomic** — investment buy, sell, EMI creation involve separate Supabase calls; partial failure leaves DB in inconsistent state.
6. **No Snooker capital-allocation module** — Snooker follows different model than Master Spec §7 describes.

_Status note (2026-12-05): items 1, 2, 3, 4 and 6 were addressed on 2026-08-13 (see CHANGELOG.md); item 5 was addressed for EMI only. Kept here for history._

7. **adjust_transaction_on_update() ignores emi_conversion / emi_principal** — an UPDATE to such a row would not move balances. Not reachable from the UI today (EMI rows have no Edit button). Found 2026-12-05; not fixed.
8. **Loan movements recorded before 2026-12-04** are already inside account opening balances — they must never be re-entered as double entries.


## Migration 032 — tax provision (2026-12-21)
- `accounts.tax_provision_pct numeric(5,2)` (0–100, NULL = none; not allowed on credit cards) and `accounts.tax_provision_loan_id uuid` → `loans(id)` (ON DELETE SET NULL).
- `fcc_tax_provision_apply(account, date)` (definer; acts only on the caller's accounts) + trigger `fcc_tax_provision` (after update of balance / tax_provision_pct / tax_provision_loan_id / include_in_net_worth / closed_on): keeps the linked creditor at round(max(balance,0) × pct/100, 2) with single-entry `loan_entries` ("Auto provision: …"); creates "<Account> tax provision" if none is linked; releases a previously linked line to ₹0 on relink. Skipped during the opening reset; `fcc_open_books` trues up afterwards. `fcc_account_settings` accepts both fields.
