// Sector Radar-J data build.
// Inputs: window.__U = pipeline/universe.json (sectors -> NSE symbols, index tickers)
//         window.__M = pipeline/meta.json    (symbol -> [company name, shares outstanding])
// Fetches 2 years of daily prices + volume from Yahoo Finance (relative /v8 paths, so run it on
// query1.finance.yahoo.com in a browser, or via refresh-node.mjs which rewrites the URLs).
// Resolves to the JSON string saved as data.json.
(async () => {
  const U = window.__U, M = window.__M || {};
  const MIN_ADTV_CR = 1;      // liquidity filter: 60-day average traded value, Rs crore
  const CAP = 0.20;           // max weight of one stock inside a sector basket
  const syms = [...new Set(Object.values(U.S).flat().map(s => s + '.NS')), ...Object.keys(U.IDX)];
  const D = {}, ERR = [];
  let i = 0, list = syms;
  async function worker() {
    while (i < list.length) {
      const s = list[i++];
      try {
        const j = await (await fetch('/v8/finance/chart/' + encodeURIComponent(s) + '?range=2y&interval=1d')).json();
        const res = j.chart.result[0], off = res.meta.gmtoffset || 19800, q = res.indicators.quote[0];
        const adj = res.indicators.adjclose ? res.indicators.adjclose[0].adjclose : null, c = {}, tv = {}, raw = {};
        (res.timestamp || []).forEach((t, k) => {
          const a = adj && adj[k] != null ? adj[k] : q.close[k];
          if (a == null || !isFinite(a) || a <= 0) return;
          const d = new Date((t + off) * 1000).toISOString().slice(0, 10);
          c[d] = a; raw[d] = q.close[k] || a; tv[d] = (q.volume[k] || 0) * (q.close[k] || a);
        });
        if (Object.keys(c).length < 5) throw new Error('few points');
        D[s] = { c, tv, raw, name: res.meta.shortName || res.meta.longName || s };
      } catch (e) { ERR.push(s.replace('.NS', '')); }
    }
  }
  await Promise.all(Array.from({ length: 6 }, worker));
  // second, slower pass for anything that failed (usually rate limiting)
  if (ERR.length) {
    list = ERR.map(e => U.IDX[e] !== undefined || e.startsWith('^') || e.includes('.') ? e : e + '.NS'); ERR.length = 0; i = 0;
    await new Promise(r => setTimeout(r, 5000));
    await Promise.all(Array.from({ length: 2 }, worker));
  }

  const cal = Object.keys(D['^CRSLDX'].c).sort(), N = cal.length;
  const ff = c => { let l = null; return cal.map(d => { if (c[d] != null) l = c[d]; return l; }); };
  const r6 = x => x == null ? null : +x.toPrecision(6);
  const pct = (a, b) => (a != null && b != null && b > 0) ? +(100 * (a / b - 1)).toFixed(2) : null;
  const wk = d => { const t = new Date(d + 'T00:00:00Z'); t.setUTCDate(t.getUTCDate() - (t.getUTCDay() + 6) % 7); return t.toISOString().slice(0, 10); };
  const wIdx = []; for (let k = 0; k < N; k++) if (k == N - 1 || wk(cal[k]) !== wk(cal[k + 1])) wIdx.push(k);
  const ser = {}; for (const s in D) ser[s] = ff(D[s].c);

  // per-stock stats + liquidity filter
  const st = {}, ILLIQ = [];
  for (const s in D) {
    if (U.IDX[s]) continue;
    const sym = s.replace('.NS', ''), a = ser[s], L = a[N - 1];
    const last60 = cal.slice(N - 60).map(d => D[s].tv[d]).filter(v => v != null);
    const adtv = last60.length ? last60.reduce((p, q) => p + q, 0) / last60.length / 1e7 : 0;
    if (last60.length < 20 || adtv < MIN_ADTV_CR || L == null) { ILLIQ.push(sym); continue; }
    const avg = n => { const v = a.slice(N - n).filter(x => x != null); return v.length == n ? v.reduce((p, q) => p + q, 0) / n : null; };
    const hi = Math.max(...a.slice(N - 250).filter(x => x != null)), fi = a.findIndex(x => x != null);
    const lastRaw = D[s].raw[Object.keys(D[s].raw).sort().pop()];
    const sh = M[sym] ? M[sym][1] : null;
    st[sym] = { n: M[sym] ? M[sym][0] : D[s].name, p: L, d1: pct(L, a[N - 2]), w1: pct(L, a[N - 6]), m1: pct(L, a[N - 22]), m3: pct(L, a[N - 64]),
      y1: N - 251 >= fi ? pct(L, a[N - 251]) : null, a50: avg(50) ? L > avg(50) : null, a200: avg(200) ? L > avg(200) : null, hi: pct(L, hi),
      adv: a[N - 2] != null ? Math.sign(L - a[N - 2]) : null, sh, mcap: sh ? sh * lastRaw / 1e7 : null, adtv };
  }

  // capped market-cap weights: w = shares x previous close, then cap each at CAP (or 1/n if fewer than 5 names)
  const capW = w => {
    const n = w.length, cap = Math.max(CAP, 1 / n); let tot = w.reduce((p, q) => p + q, 0); if (!tot) return w.map(() => 1 / n);
    let x = w.map(v => v / tot);
    for (let it = 0; it < 10; it++) {
      const over = x.map(v => v > cap + 1e-12); if (!over.some(Boolean)) break;
      const excess = x.reduce((p, v, k) => p + (over[k] ? v - cap : 0), 0), freeTot = x.reduce((p, v, k) => p + (over[k] ? 0 : v), 0);
      x = x.map((v, k) => over[k] ? cap : (freeTot ? v + excess * v / freeTot : v));
    }
    return x;
  };

  const B = wIdx.map(k => ser['^CRSLDX'][k]), W = wIdx.length;
  const ema = (a, n) => { const k = 2 / (n + 1), o = []; a.forEach((x, j) => o.push(j ? x * k + o[j - 1] * (1 - k) : x)); return o; };
  const rms = a => Math.sqrt(a.reduce((p, q) => p + q * q, 0) / a.length);
  const qOf = p => p[0] >= 100 ? (p[1] >= 100 ? 'L' : 'W') : (p[1] >= 100 ? 'I' : 'G');
  const cap3 = v => Math.max(-3, Math.min(3, v));
  const sectors = {};
  for (const k in U.S) {
    const mem = U.S[k].filter(m => st[m]); if (!mem.length) continue;
    const idx = [100];
    for (let d = 1; d < N; d++) {
      const live = [], wts = [];
      for (const m of mem) {
        const a = ser[m + '.NS'];
        if (a[d] != null && a[d - 1] != null) { live.push(Math.max(-0.25, Math.min(0.25, a[d] / a[d - 1] - 1))); wts.push(st[m].sh ? st[m].sh * a[d - 1] : 0); }
      }
      let r = 0;
      if (live.length) { const w = wts.some(v => v > 0) ? capW(wts) : live.map(() => 1 / live.length); r = live.reduce((p, v, j) => p + v * w[j], 0); }
      idx.push(idx[d - 1] * (1 + r));
    }
    const Sw = wIdx.map(d => idx[d]), rs = Sw.map((x, j) => 100 * x / B[j]);
    const e10 = ema(rs, 10), e30 = ema(rs, 30), rr = rs.map((_, j) => e10[j] / e30[j] - 1), rm = rr.map((x, j) => j >= 4 ? x - rr[j - 4] : 0);
    const sR = rms(rr.slice(30)) || 1, sM = rms(rm.slice(30)) || 1;
    const t = []; for (let j = W - 52; j < W; j++) t.push([+(100 + 2 * rr[j] / sR).toFixed(1), +(100 + 2 * rm[j] / sM).toFixed(1)]);
    const [x, y] = t[51], q = qOf(t[51]); let wkn = 0; for (let j = 51; j >= 0 && qOf(t[j]) === q; j--) wkn++;
    const L = idx[N - 1];
    sectors[k] = { t, q, qPrev: qOf(t[50]), wk: wkn, score: +(10 * (0.6 * cap3((x - 100) / 2) + 0.4 * cap3((y - 100) / 2))).toFixed(1),
      d1: pct(L, idx[N - 2]), w1: pct(L, idx[N - 6]), m1: pct(L, idx[N - 22]), m3: pct(L, idx[N - 64]), m6: pct(L, idx[N - 127]), y1: pct(L, idx[N - 251]),
      b50: Math.round(100 * mem.filter(m => st[m].a50).length / mem.length),
      mcap: Math.round(mem.reduce((p, m) => p + (st[m].mcap || 0), 0)),
      top: [...mem].sort((a, b) => (st[b].m1 ?? -999) - (st[a].m1 ?? -999))[0],
      mem: [...mem].sort((a, b) => (st[b].mcap || 0) - (st[a].mcap || 0)), sp: idx.slice(N - 30).map(v => +v.toFixed(1)) };
  }
  const stocks = {};
  for (const m in st) { const v = st[m]; stocks[m] = [String(v.n).replace(/ (Limited|Ltd\.?|LIMITED|LTD)$/, '').slice(0, 30), +v.p.toFixed(1), v.d1, v.w1, v.m1, v.m3, v.y1, v.a50 ? 1 : 0, v.a200 ? 1 : 0, v.hi, v.mcap == null ? null : Math.round(v.mcap), +v.adtv.toFixed(1)]; }
  const sv = Object.values(st), idxo = {};
  for (const s in U.IDX) { if (!ser[s]) continue; const a = ser[s]; idxo[U.IDX[s]] = [r6(a[N - 1]), pct(a[N - 1], a[N - 2]), a.slice(N - 30).map(v => +v.toPrecision(5))]; }
  return JSON.stringify({ asof: cal[N - 1], weeks: wIdx.slice(-52).map(k => cal[k]), idx: idxo, weighting: 'mcap-capped-20', minAdtvCr: MIN_ADTV_CR,
    adv: sv.filter(v => v.adv === 1).length, dec: sv.filter(v => v.adv === -1).length, ab50: sv.filter(v => v.a50).length, n: sv.length,
    universe: syms.length - Object.keys(U.IDX).length, illiquid: ILLIQ.length,
    sectors, stocks, dropped: ERR.filter(e => !e.startsWith('^')) });
})();
