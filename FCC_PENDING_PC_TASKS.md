# FCC — Pending tasks for the personal PC

Do these from the personal PC only, in this order. Tick each one off here (or tell Claude) when done.

**Rule updated (owner, 21 Dec):** Claude now runs migrations and data loads from chat through the Supabase Management API (token saved as a network secret) — backup first, dry run with rollback, then the real run with a built-in check. The old "SQL only from the home PC" rule is retired.

| # | Task | Where | Status |
|---|------|-------|--------|
| 1 | Check Migration 029 is in: run `select column_name from information_schema.columns where table_name='profiles' and column_name='books_start';` — 1 row = done; 0 rows = run `migrations/029_books_start.sql` | Supabase → SQL Editor | ☑ done (user, 14 Dec) |
| 2 | Run `migrations/031_simple_fcc_ledger.sql` (030 is already done). Last lines should list `balance_ledger`, `game_sessions`, `accounts with template` | Supabase → SQL Editor | ☑ done (user, 14 Dec) |
| 3 | Hard refresh FCC (Ctrl+Shift+R); check the menu is Home · Update · Brief · Sectors · Sessions · Ledger · Settings | Browser | ☑ done (user, 14 Dec) |
| 4 | Add any missing accounts (Groww, crypto, poker wallet) | FCC → Settings → Add account | ☑ done (user, 14 Dec) |
| 5 | Opening balances | FCC → Settings → Opening | ☑ done by Claude, 21 Dec — opening dated 21 Dec 2026; pre-opening history removed from FCC |
| 6 | Enter terms for each FD | FCC → Update → Fixed deposits | ☑ done (user, 14 Dec) |
| 7 | Install FCC on the PC (address-bar install icon) and re-add the phone home-screen icon | Browser / phone | ☑ done (user, 21 Dec) |
| 8 | Set the app lock PIN on the phone | FCC on phone → Settings → App lock | ☑ done (user, 14 Dec) |
| 9 | Archive the old Sector Radar-J repo (workflow disabled; README and site point to FCC) | github.com/Yourfate1312/sector-radar-j → Settings → General → bottom (Danger Zone) → Archive this repository | ☑ done (user, 14 Dec) |
| 10 | ~~Turn off the old repo's website~~ — not needed: the old site now redirects to FCC → Sectors (done by Claude, 14 Dec) | — | ☑ |
| 11 | Only if you used one-click ↻ Refresh on the radar: new fine-grained token for `financial-command-center` with Actions: Read and write, saved in the radar's Refresh dialog | GitHub → Settings → Developer settings → Fine-grained tokens | ☑ done (user, 14 Dec) |
| 12 | Paste the "Sector Radar-J has moved" prompt (in the FCC chat, 11 Dec) into the sector lens chat | Claude app → sector lens chat (phone is fine) | ☑ done (user, 14 Dec) |
| 13 | Run the **portfolio import SQL** — copy it from the Market Brief chat (18 Dec; holdings are private, so the script is NOT in this repo). Check query should show 22 rows (NVDA cost updated 18 Dec — copy the latest version) | Supabase → SQL Editor | ☑ done by Claude from chat (21 Dec): 22 holdings, check query matched |
| 14 | Confirm the two NSE symbols assumed in the import (Karamtara Engineering, Tempsens Instruments) in the broker app; tell the Market Brief chat if either differs | Broker app | ☑ done (both symbols resolve on NSE, 18 Dec) |
| 16 | Add the FCC Supabase **secret key** to the **Default** cloud environment (the one the Card Auditor chat runs on): Network secrets → host `adcgzaiovsmztipkshws.supabase.co`, header `apikey`, no prefix. Enter the key only in that form — never in chat or in this repo. Then tell the Card Auditor chat "write Kotak" (held write, 18 Dec) | Claude app → Card Auditor session → environment menu in the title bar → Edit → Network secrets | ☑ done (user, 21 Dec, via key form) |
| 17 | Run `migrations/032_tax_provision.sql` (Stake tax provision). Last lines should list `tax_provision_loan_id` and `tax_provision_pct`. Then FCC → Settings → Stake → **Tax provision % = 5**, Provision line = Create automatically → Save | Supabase → SQL Editor, then FCC | ☑ done by Claude, 21 Dec (Management API) |
| 18 | Delete the 3 old merged branches `claude/fervent-cerf-t2n13t`, `claude/gracious-dirac-hrs43a`, `claude/stoic-mendel-374vt5` (no longer used). Leave **main**. Then tell the FCC chat "done" so it can rescan | github.com/Yourfate1312/financial-command-center/branches → 🗑 next to each (phone is fine) | ☐ |
| 19 | GitHub repo settings check (steps in the FCC chat, 28 Dec) | github.com/Yourfate1312/financial-command-center → Settings | ☐ |
| 20 | Yearly account settings review (steps in the FCC chat, 28 Dec) | GitHub, Supabase, Google | ☐ |
| 21 | Sign out of FCC and sign back in once, to confirm login after the 28 Dec update | FCC (phone is fine) | ☐ |

**Still open (28 Dec):** 18 delete 3 old branches · 19 repo settings · 20 account settings · 21 login check.

Future migrations will be added to this list instead of being run immediately.

## Potential tasks (decide later — not started)

| # | Idea | Options | Status |
|---|------|---------|--------|
| P1 | Rename "FCC" (it now covers net worth, ledger, briefs, Sector Radar) | **A. Display name only** (title, header, app icon label; links unchanged, ~10 min, no risk) — recommended. **B. Repo rename too** (new GitHub Pages URL, reinstall app on phone/PC; do from the PC). Shortlist: Tijori, Kosh, Arth Desk, J-Desk, or keep FCC | ✅ 2 Jan 2027: option A done, "Jainiel’s dashboard" |

