# FCC as a Claude artifact (parallel run)

The live FCC (index.html on Vercel + Supabase) is unchanged and remains the system of record.
This folder builds a second copy of FCC that runs inside Claude as an artifact, on Claude's artifact storage.

- `fcc-claude-db.js` — replaces supabase-js. Same query API; all database rules ported (balance effects,
  D&C ledger, card statements, Stake pool, books-start lock, opening reset, EMI functions, guards).
  Balances are derived at read time (base + effects), so most actions are a single document write.
- `fcc-artifact-ui.js` — in-page confirm / prompt / alert (blocked in artifacts) and the backup import.
- `build.py` — builds the artifact page from the live `index.html`:

```bash
python3 artifact/build.py /path/to/out
```

Storage rule: everything is owner-only (read and write). Data path: `fcc/v1/<table>/<id>`.
Moving data in: live FCC → Settings → Export Full Backup → artifact → Settings → Import (empty FCC only).

Differences from the live site: Claude login instead of email/password (no Sign Out / Change Password);
entries created by a Stake update can't be edited from the D&C page; EMI RPCs are re-implemented
from their documented behaviour (categories may differ in wording).
