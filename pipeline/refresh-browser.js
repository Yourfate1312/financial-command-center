// Sector Radar-J data refresh.
// Run in a browser tab open at https://query1.finance.yahoo.com/ (same-origin fetches).
// Usage: set window.__U = <contents of pipeline/universe.json>, paste this file, await the
// promise; it resolves to the JSON string to save as data.json.
(async () => {
  const U = window.__U;
  const syms = [...new Set(Object.values(U.S).flat().map(s => s + '.NS')), ...Object.keys(U.IDX)];
  const D = {}, ERR = [];
  let i = 0;
  async function worker() {
    while (i < syms.length) {
      const s = syms[i++];
      try {
        const j = await (await fetch('/v8/finance/chart/' + encodeURIComponent(s) + '?range=2y&interval=1d')).json();
        const res = j.chart.result[0], off = res.meta.gmtoffset || 19800, q = res.indicators.quote[0];
        const adj = res.indicators.adjclose ? res.indicators.adjclose[0].adjclose : null, out = {};
        (res.timestamp || []).forEach((t, k) => {
          const c = adj && adj[k] != null ? adj[k] : q.close[k];
          if (c == null || !isFinite(c) || c <= 0) return;
          out[new Date((t + off) * 1000).toISOString().slice(0, 10)] = c;
        });
        if (Object.keys(out).length < 5) throw new Error('few points');
        D[s] = { c: out, name: res.meta.shortName || res.meta.longName || s };
      } catch (e) { ERR.push(s.replace('.NS', '')); }
    }
  }
  await Promise.all(Array.from({ length: 8 }, worker));

  const cal = Object.keys(D['^CRSLDX'].c).sort(), N = cal.length;
  const ff = c => { let l = null; return cal.map(d => { if (c[d] != null) l = c[d]; return l; }); };
  const r6 = x => x == null ? null : +x.toPrecision(6);
  const pct = (a, b) => (a != null && b != null && b > 0) ? +(100 * (a / b - 1)).toFixed(2) : null;
  const wk = d => { const t = new Date(d + 'T00:00:00Z'); t.setUTCDate(t.getUTCDate() - (t.getUTCDay() + 6) % 7); return t.toISOString().slice(0, 10); };
  const wIdx = []; for (let k = 0; k < N; k++) if (k == N - 1 || wk(cal[k]) !== wk(cal[k + 1])) wIdx.push(k);
  const ser = {}; for (const s in D) ser[s] = ff(D[s].c);

  const st = {};
  for (const s in D) {
    if (U.IDX[s]) continue;
    const a = ser[s], L = a[N - 1];
    const avg = n => { const v = a.slice(N - n).filter(x => x != null); return v.length == n ? v.reduce((p, q) => p + q, 0) / n : null; };
    const hi = Math.max(...a.slice(N - 250).filter(x => x != null)), fi = a.findIndex(x => x != null);
    st[s.replace('.NS', '')] = { n: D[s].name, p: L, d1: pct(L, a[N - 2]), w1: pct(L, a[N - 6]), m1: pct(L, a[N - 22]), m3: pct(L, a[N - 64]),
      y1: N - 251 >= fi ? pct(L, a[N - 251]) : null, a50: avg(50) ? L > avg(50) : null, a200: avg(200) ? L > avg(200) : null, hi: pct(L, hi),
      adv: a[N - 2] != null ? Math.sign(L - a[N - 2]) : null };
  }
  const B = wIdx.map(k => ser['^CRSLDX'][k]), W = wIdx.length;
  const ema = (a, n) => { const k = 2 / (n + 1), o = []; a.forEach((x, j) => o.push(j ? x * k + o[j - 1] * (1 - k) : x)); return o; };
  const rms = a => Math.sqrt(a.reduce((p, q) => p + q * q, 0) / a.length);
  const qOf = p => p[0] >= 100 ? (p[1] >= 100 ? 'L' : 'W') : (p[1] >= 100 ? 'I' : 'G');
  const cap = v => Math.max(-3, Math.min(3, v));
  const sectors = {};
  for (const k in U.S) {
    const mem = U.S[k].filter(m => ser[m + '.NS']), idx = [100];
    for (let d = 1; d < N; d++) {
      const rs = [];
      for (const m of mem) { const a = ser[m + '.NS']; if (a[d] != null && a[d - 1] != null) rs.push(Math.max(-0.25, Math.min(0.25, a[d] / a[d - 1] - 1))); }
      idx.push(idx[d - 1] * (1 + (rs.length ? rs.reduce((p, q) => p + q, 0) / rs.length : 0)));
    }
    const Sw = wIdx.map(d => idx[d]), rs = Sw.map((x, j) => 100 * x / B[j]);
    const e10 = ema(rs, 10), e30 = ema(rs, 30), rr = rs.map((_, j) => e10[j] / e30[j] - 1), rm = rr.map((x, j) => j >= 4 ? x - rr[j - 4] : 0);
    const sR = rms(rr.slice(30)), sM = rms(rm.slice(30));
    const t = []; for (let j = W - 52; j < W; j++) t.push([+(100 + 2 * rr[j] / sR).toFixed(1), +(100 + 2 * rm[j] / sM).toFixed(1)]);
    const [x, y] = t[51], q = qOf(t[51]); let wkn = 0; for (let j = 51; j >= 0 && qOf(t[j]) === q; j--) wkn++;
    const L = idx[N - 1], mm = mem.filter(m => st[m]);
    sectors[k] = { t, q, qPrev: qOf(t[50]), wk: wkn, score: +(10 * (0.6 * cap((x - 100) / 2) + 0.4 * cap((y - 100) / 2))).toFixed(1),
      d1: pct(L, idx[N - 2]), w1: pct(L, idx[N - 6]), m1: pct(L, idx[N - 22]), m3: pct(L, idx[N - 64]), m6: pct(L, idx[N - 127]), y1: pct(L, idx[N - 251]),
      b50: mm.length ? Math.round(100 * mm.filter(m => st[m].a50).length / mm.length) : null,
      top: [...mm].sort((a, b) => (st[b].m1 ?? -999) - (st[a].m1 ?? -999))[0], mem: mm, sp: idx.slice(N - 30).map(v => +v.toFixed(1)) };
  }
  const stocks = {};
  for (const m in st) { const v = st[m]; stocks[m] = [String(v.n).replace(/ (Limited|Ltd\.?|LIMITED|LTD)$/, '').slice(0, 26), +v.p.toFixed(1), v.d1, v.w1, v.m1, v.m3, v.y1, v.a50 ? 1 : 0, v.a200 ? 1 : 0, v.hi]; }
  const sv = Object.values(st), idxo = {};
  for (const s in U.IDX) { if (!ser[s]) continue; const a = ser[s]; idxo[U.IDX[s]] = [r6(a[N - 1]), pct(a[N - 1], a[N - 2]), a.slice(N - 30).map(v => +v.toPrecision(5))]; }
  return JSON.stringify({ asof: cal[N - 1], weeks: wIdx.slice(-52).map(k => cal[k]), idx: idxo,
    adv: sv.filter(v => v.adv === 1).length, dec: sv.filter(v => v.adv === -1).length, ab50: sv.filter(v => v.a50).length, n: sv.length,
    sectors, stocks, dropped: ERR.filter(e => !e.startsWith('^')) });
})();
