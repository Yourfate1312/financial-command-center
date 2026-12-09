  // ---------- ARTIFACT UI HELPERS (in-page dialogs, import) ----------
  (function () {
    const css = document.createElement('style');
    css.textContent = `
      .fcc-dlg-back{position:fixed;inset:0;background:rgba(0,0,0,.65);display:flex;align-items:center;justify-content:center;z-index:10000;padding:16px}
      .fcc-dlg{background:var(--panel,#101216);border:1px solid var(--amber-dim,#7a5a1a);max-width:520px;width:100%;padding:20px;max-height:85vh;overflow:auto;font-family:var(--font-mono,monospace)}
      .fcc-dlg pre{white-space:pre-wrap;font:inherit;font-size:13px;line-height:1.55;color:var(--text,#e8e6e1);margin:0 0 14px}
      .fcc-dlg input{width:100%;background:var(--bg,#08090b);border:1px solid var(--border,#24282f);color:var(--text,#e8e6e1);padding:10px;font:inherit;font-size:16px;margin:0 0 14px}
      .fcc-dlg .row{display:flex;gap:10px;justify-content:flex-end;flex-wrap:wrap}
      .fcc-dlg button{width:auto;padding:10px 20px;min-height:44px}`;
    document.head.appendChild(css);

    function dialog(message, opts) {
      return new Promise((resolve) => {
        const back = document.createElement('div');
        back.className = 'fcc-dlg-back';
        const box = document.createElement('div');
        box.className = 'fcc-dlg'; box.setAttribute('role', 'dialog'); box.setAttribute('aria-modal', 'true');
        const pre = document.createElement('pre'); pre.textContent = String(message ?? '');
        box.appendChild(pre);
        let input = null;
        if (opts.prompt) { input = document.createElement('input'); input.value = opts.def ?? ''; box.appendChild(input); }
        const row = document.createElement('div'); row.className = 'row';
        const done = (v) => { document.removeEventListener('keydown', onKey); back.remove(); resolve(v); };
        if (opts.cancel) {
          const c = document.createElement('button'); c.type = 'button'; c.className = 'btn-ghost'; c.textContent = 'Cancel';
          c.onclick = () => done(opts.prompt ? null : false); row.appendChild(c);
        }
        const ok = document.createElement('button'); ok.type = 'button'; ok.className = 'btn-primary'; ok.textContent = 'OK';
        ok.onclick = () => done(opts.prompt ? input.value : true); row.appendChild(ok);
        box.appendChild(row); back.appendChild(box); document.body.appendChild(back);
        const onKey = (e) => {
          if (e.key === 'Escape' && opts.cancel) done(opts.prompt ? null : false);
          if (e.key === 'Enter' && (input ? document.activeElement === input : true)) { e.preventDefault(); ok.click(); }
        };
        document.addEventListener('keydown', onKey);
        (input || ok).focus();
      });
    }
    window.fccConfirm = (m) => dialog(m, { cancel: true });
    window.fccPrompt = (m, def) => dialog(m, { cancel: true, prompt: true, def });
    window.fccAlert = (m) => { dialog(m, {}); };

    document.addEventListener('DOMContentLoaded', () => {
      const file = document.getElementById('imp-file'), st = document.getElementById('imp-status');
      if (!file) return;
      const refresh = async () => {
        await window.FCC_STORE.ready;
        const c = window.FCC_STORE.counts();
        const n = Object.entries(c).filter(([t]) => t !== 'profiles').reduce((s, [, v]) => s + v, 0);
        if (window.FCC_STORE.status() !== 'ready') { st.textContent = 'Storage is not available in this view. Open FCC on claude.ai while signed in.'; file.disabled = true; }
        else if (n > 0) { st.textContent = `This FCC holds ${n} records. Import is only for an empty FCC.`; file.disabled = true; }
      };
      refresh();
      file.addEventListener('change', async () => {
        const f = file.files && file.files[0]; if (!f) return;
        let backup;
        try { backup = JSON.parse(await f.text()); } catch (e) { st.textContent = 'That file is not valid JSON.'; return; }
        const t = backup.tables || Object.fromEntries(Object.entries(backup).filter(([k, v]) => Array.isArray(v)));
        const summary = Object.keys(t).map(k => `${k}: ${(t[k] || []).length}`).join('\n');
        if (!(await fccConfirm(`Import this backup?\n\nExported: ${(backup.metadata && backup.metadata.exported_at) || 'unknown'}\n\n${summary}`))) { file.value = ''; return; }
        file.disabled = true; st.textContent = 'Importing…';
        try {
          const res = await window.FCC_STORE.importBackup(backup, (m) => { st.textContent = m; });
          const total = Object.values(res.counts).reduce((s, v) => s + v, 0);
          st.textContent = `Imported ${total} records. ` + (res.mismatches.length ? 'Check these D&C balances: ' + res.mismatches.join('; ') : 'All D&C balances match the backup.');
          if (typeof enterApp === 'function') await enterApp();
        } catch (e) { st.textContent = 'Import failed: ' + (e.message || e); file.disabled = false; }
      });
    });
  })();
