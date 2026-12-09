#!/usr/bin/env python3
"""Build the Claude-artifact version of FCC from the live index.html.

    python3 artifact/build.py <output-dir>

The live site (index.html on Vercel + Supabase) is not changed. The build:
  * swaps supabase-js for artifact/fcc-claude-db.js (Claude artifact storage)
  * turns confirm()/prompt()/alert() into in-page dialogs (blocked in artifacts)
  * saves backups through the artifact `downloads` capability
  * adds "Import from FCC backup" to Settings
  * hides the password login, Sign Out, Change Password and the service worker
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE.parent / 'index.html'
out_dir = Path(sys.argv[1] if len(sys.argv) > 1 else HERE / 'dist')
out_dir.mkdir(parents=True, exist_ok=True)

s = SRC.read_text()
shim = (HERE / 'fcc-claude-db.js').read_text()
ui = (HERE / 'fcc-artifact-ui.js').read_text()


def rep(a, b, n=1):
    global s
    c = s.count(a)
    assert c == n, f'expected {n} x {a[:70]!r}, found {c}'
    s = s.replace(a, b)


# 1. head: title, search meta, no manifest / supabase-js
rep('<title>FCC — Financial Command Center</title>',
    '<title>FCC — Financial Command Center</title>\n<meta name="claude:search" content="A personal finance command center: accounts, '
    'transactions, credit cards, debtors and creditors, Stake pool, EMI, investments and reports with net worth and cash-flow figures. '
    'Dark terminal-style dashboard with amber accents. Like a personal ledger or money manager app.">')
rep('<link rel="manifest" href="/manifest.webmanifest">', '')
rep('<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script>',
    '<script>\n' + shim.replace('</script', '<\\/script') + '\n</script>')

# 2. dialogs: blocked in the artifact frame -> async in-page versions
script_start = s.index('<script>\n  const SUPABASE_URL')
head, body = s[:script_start], s[script_start:]
body = re.sub(r'(?<![\w.])confirm\(', 'await fccConfirm(', body)
body = re.sub(r'(?<![\w.])prompt\(', 'await fccPrompt(', body)
body = re.sub(r'(?<![\w.])alert\(', 'fccAlert(', body)
s = head + body



def make_async(doc):
    """Mark every function that now contains `await` as async (checked with node --check)."""
    import subprocess, tempfile
    for _ in range(200):
        a = doc.rindex('<script>\n  const SUPABASE_URL') + len('<script>\n')
        b = doc.index('</script>', a)
        code = doc[a:b]
        with tempfile.NamedTemporaryFile('w', suffix='.js', delete=False) as f:
            f.write(code)
        r = subprocess.run(['node', '--check', f.name], capture_output=True, text=True)
        if r.returncode == 0:
            return doc
        m = re.search(r':(\d+)\n', r.stderr)
        assert m and ('await is only valid' in r.stderr or 'await ' in r.stderr.split('\n')[1]), r.stderr[:800]
        ln = int(m.group(1)) - 1
        L = code.split('\n')
        for j in range(ln, -1, -1):
            hm = re.search(r'(function\s*\w*\s*\(|\([^()]*\)\s*=>|\b\w+\s*=>)', L[j])
            if hm and 'async' not in L[j][max(0, hm.start() - 6):hm.start()]:
                L[j] = L[j][:hm.start()] + 'async ' + L[j][hm.start():]
                print('  async:', L[j].strip()[:110])
                break
        doc = doc[:a] + '\n'.join(L) + doc[b:]
    raise SystemExit('could not make functions async')


# 3. backup download -> downloads capability
rep("""  function downloadFile(content, filename, mimeType) {
    const blob = new Blob([content], { type: mimeType });""", """  async function downloadFile(content, filename, mimeType) {
    try {
      const dl = await window.claude.use('downloads');
      if (!dl) throw { message: 'Saving files is not available in this view.' };
      await dl.save({ filename, data: content });
    } catch (e) { if (!(e && e.code === 'declined')) fccAlert('Could not save the file: ' + ((e && e.message) || e)); throw e; }
    return;
    const blob = new Blob([content], { type: mimeType });""")
rep("""    downloadFile(JSON.stringify(backup, null, 2), `fcc-backup-${exportedAt.slice(0,10)}.json`, 'application/json');""",
    """    await downloadFile(JSON.stringify(backup, null, 2), `fcc-backup-${exportedAt.slice(0,10)}.json`, 'application/json');""")

# 4. no service worker; no password login / sign out / change password
rep("if ('serviceWorker' in navigator && (location.protocol === 'https:' || location.hostname === 'localhost')) {",
    "if (false) {")
rep('<button class="btn-ghost" id="logout-btn">Sign Out</button>',
    '<button class="btn-ghost" id="logout-btn" style="display:none">Sign Out</button>')
rep('<div class="section-title">Change Password</div>',
    '<div class="section-title" style="display:none">Change Password</div>')

# 5. import section + artifact UI helpers, before the main script
rep('        <div class="section-title">Data Backup</div>', '''        <div class="section-title">Import From FCC (Supabase) Backup</div>
        <div class="txn-form" style="margin-bottom:20px;" id="imp-panel">
          <div class="ledger-hint" style="margin:0 0 10px;">One time. Pick the <strong>fcc-backup-YYYY-MM-DD.json</strong> file exported from the live FCC (Settings → Export Full Backup). Every table is copied and every account balance is matched to the backup to the rupee. Works only into an empty FCC.</div>
          <input type="file" id="imp-file" accept=".json,application/json" style="max-width:360px;">
          <div class="ledger-hint" id="imp-status" style="margin:8px 0 0;"></div>
        </div>

        <div class="section-title">Data Backup</div>''')
rep('<script>\n  const SUPABASE_URL', '<script>\n' + ui + '\n</script>\n<script>\n  const SUPABASE_URL')

s = make_async(s)
(out_dir / 'index.html').write_text(s)
print('built', out_dir / 'index.html', len(s), 'bytes')
