# FCC — Pending tasks for the personal PC

Do these from the personal PC only, in this order. Tick each one off here (or tell Claude) when done.

| # | Task | Where | Status |
|---|------|-------|--------|
| 1 | Check Migration 029 is in: run `select column_name from information_schema.columns where table_name='profiles' and column_name='books_start';` — 1 row = done; 0 rows = run `migrations/029_books_start.sql` | Supabase → SQL Editor | ☑ done (user, 14 Dec) |
| 2 | Run `migrations/031_simple_fcc_ledger.sql` (030 is already done). Last lines should list `balance_ledger`, `game_sessions`, `accounts with template` | Supabase → SQL Editor | ☑ done (user, 14 Dec) |
| 3 | Hard refresh FCC (Ctrl+Shift+R); check the menu is Home · Update · Brief · Sectors · Sessions · Ledger · Settings | Browser | ☑ done (user, 14 Dec) |
| 4 | Add any missing accounts (Groww, crypto, poker wallet) | FCC → Settings → Add account | ☑ done (user, 14 Dec) |
| 5 | Opening: date = that day, enter every figure → Download backup → Save opening | FCC → Settings → Opening | ☐ |
| 6 | Enter terms for each FD | FCC → Update → Fixed deposits | ☑ done (user, 14 Dec) |
| 7 | Install FCC on the PC (address-bar install icon) and re-add the phone home-screen icon | Browser / phone | ◐ PC done; phone icon pending |
| 8 | Set the app lock PIN on the phone | FCC on phone → Settings → App lock | ☑ done (user, 14 Dec) |
| 9 | Archive the old Sector Radar-J repo (workflow disabled; README and site point to FCC) | github.com/Yourfate1312/sector-radar-j → Settings → General → bottom (Danger Zone) → Archive this repository | ☐ |
| 10 | ~~Turn off the old repo's website~~ — not needed: the old site now redirects to FCC → Sectors (done by Claude, 14 Dec) | — | ☑ |
| 11 | Only if you used one-click ↻ Refresh on the radar: new fine-grained token for `financial-command-center` with Actions: Read and write, saved in the radar's Refresh dialog | GitHub → Settings → Developer settings → Fine-grained tokens | ☑ done (user, 14 Dec) |
| 12 | Paste the "Sector Radar-J has moved" prompt (in the FCC chat, 11 Dec) into the sector lens chat | Claude app → sector lens chat (phone is fine) | ☑ done (user, 14 Dec) |

**Still open (14 Dec):** 5 opening balances, 7 phone icon, 9 archive the old repo (GitHub still shows it as not archived).

Future migrations will be added to this list instead of being run immediately.

## Potential tasks (decide later — not started)

| # | Idea | Options | Status |
|---|------|---------|--------|
| P1 | Rename "FCC" (it now covers net worth, ledger, briefs, Sector Radar) | **A. Display name only** (title, header, app icon label; links unchanged, ~10 min, no risk) — recommended. **B. Repo rename too** (new GitHub Pages URL, reinstall app on phone/PC; do from the PC). Shortlist: Tijori, Kosh, Arth Desk, J-Desk, or keep FCC | ☐ decide |

