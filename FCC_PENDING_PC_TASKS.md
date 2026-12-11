# FCC — Pending tasks for the personal PC

Do these from the personal PC only, in this order. Tick each one off here (or tell Claude) when done.

| # | Task | Where | Status |
|---|------|-------|--------|
| 1 | Check Migration 029 is in: run `select column_name from information_schema.columns where table_name='profiles' and column_name='books_start';` — 1 row = done; 0 rows = run `migrations/029_books_start.sql` | Supabase → SQL Editor | ☐ |
| 2 | Run `migrations/031_simple_fcc_ledger.sql` (030 is already done). Last lines should list `balance_ledger`, `game_sessions`, `accounts with template` | Supabase → SQL Editor | ☐ |
| 3 | Hard refresh FCC (Ctrl+Shift+R); check the menu is Home · Update · Sessions · Ledger · Settings | Browser | ☐ |
| 4 | Add any missing accounts (Groww, crypto, poker wallet) | FCC → Settings → Add account | ☐ |
| 5 | Opening: date = that day, enter every figure → Download backup → Save opening | FCC → Settings → Opening | ☐ |
| 6 | Enter terms for each FD | FCC → Update → Fixed deposits | ☐ |
| 7 | Install FCC on the PC (address-bar install icon) and re-add the phone home-screen icon | Browser / phone | ☐ |
| 8 | Set the app lock PIN on the phone | FCC on phone → Settings → App lock | ☐ |

**Until step 2 is done**, the new FCC shows "Could not load FCC data". To use the old full app meanwhile, open `legacy-full.html` on the same address (e.g. `…/financial-command-center/legacy-full.html`).

Future migrations will be added to this list instead of being run immediately.
