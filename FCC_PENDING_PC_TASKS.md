# FCC — Pending tasks for the personal PC

Do these from the personal PC only, in this order. Tick each one off here (or tell Claude) when done.

| # | Task | Where | Status |
|---|------|-------|--------|
| 1 | Check Migration 029 is in: run `select column_name from information_schema.columns where table_name='profiles' and column_name='books_start';` — 1 row = done; 0 rows = run `migrations/029_books_start.sql` | Supabase → SQL Editor | ☐ |
| 2 | Run `migrations/031_simple_fcc_ledger.sql` (030 is already done). Last lines should list `balance_ledger`, `game_sessions`, `accounts with template` | Supabase → SQL Editor | ☐ |
| 3 | Hard refresh FCC (Ctrl+Shift+R); check the menu is Home · Update · Brief · Sectors · Sessions · Ledger · Settings | Browser | ☐ |
| 4 | Add any missing accounts (Groww, crypto, poker wallet) | FCC → Settings → Add account | ☐ |
| 5 | Opening: date = that day, enter every figure → Download backup → Save opening | FCC → Settings → Opening | ☐ |
| 6 | Enter terms for each FD | FCC → Update → Fixed deposits | ☐ |
| 7 | Install FCC on the PC (address-bar install icon) and re-add the phone home-screen icon | Browser / phone | ☐ |
| 8 | Set the app lock PIN on the phone | FCC on phone → Settings → App lock | ☐ |
| 9 | Archive the old Sector Radar-J repo (its workflow is already disabled; README points to FCC) | github.com/Yourfate1312/sector-radar-j → Settings → bottom → Archive this repository | ☐ |
| 10 | Optional: turn off the old repo's website so only FCC's Sectors tab is live | Same repo → Settings → Pages → Unpublish / Source: None (do before step 9, or unarchive first) | ☐ |
| 11 | Only if you used one-click ↻ Refresh on the radar: new fine-grained token for `financial-command-center` with Actions: Read and write, saved in the radar's Refresh dialog | GitHub → Settings → Developer settings → Fine-grained tokens | ☐ |
| 12 | Paste the "Sector Radar-J has moved" prompt (in the FCC chat, 11 Dec) into the sector lens chat | Claude app → sector lens chat (phone is fine) | ☐ |

**Until step 2 is done**, the new FCC shows "Could not load FCC data". To use the old full app meanwhile, open `legacy-full.html` on the same address (e.g. `…/financial-command-center/legacy-full.html`).

Future migrations will be added to this list instead of being run immediately.

## Potential tasks (decide later — not started)

| # | Idea | Options | Status |
|---|------|---------|--------|
| P1 | Rename "FCC" (it now covers net worth, ledger, briefs, Sector Radar) | **A. Display name only** (title, header, app icon label; links unchanged, ~10 min, no risk) — recommended. **B. Repo rename too** (new GitHub Pages URL, reinstall app on phone/PC; do from the PC). Shortlist: Tijori, Kosh, Arth Desk, J-Desk, or keep FCC | ☐ decide |

