// Crypto Sector Radar — daily data build (Node 20+): node pipeline/refresh-crypto.mjs  (run in sectors/crypto)
// Inputs: pipeline/universe.json (sector -> coin keys), pipeline/meta.json (key -> [name, circulating supply, Yahoo ticker, CoinGecko id])
// Prices: Yahoo Finance daily closes (00:00 UTC, 7 days a week), 2 years. Supply: CoinGecko (free, no key), refreshed each run,
// falling back to meta.json. Benchmark "Crypto Market" = market-cap-weighted index of the whole universe (uncapped, like Nifty 500).
// Same method as the stock radar: weekly RS vs benchmark, RS-Ratio = EMA10/EMA30, RS-Momentum = 4-week change, 2-year RMS scaling.
// Writes data.json only if it passes sanity checks and is not older than the current file. Public market data only.
import { readFile, writeFile } from 'node:fs/promises';

const here = new URL('.', import.meta.url);
const U = JSON.parse(await readFile(new URL('universe.json', here), 'utf8'));
const M = JSON.parse(await readFile(new URL('meta.json', here), 'utf8'));
const UA = { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36' };
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function getJSON(url, tries = 4) {
  for (let a = 0; a < tries; a++) {
    try { const r = await fetch(url, { headers: UA }); if (r.ok) return await r.json(); if (r.status !== 429 && r.status < 500) throw new Error('HTTP ' + r.status); }
    catch (e) { if (a === tries - 1) throw e; }
    await sleep(2000 * (a + 1));
  }
  throw new Error('failed ' + url);
}

const MIN_ADTV_M = 1;   // liquidity filter: 30-day average traded value, US$ million
const CAP = 0.20;       // max weight of one coin inside a sector basket
const CLIP = 0.5;       // daily return clip (bad ticks)
const keys = [...new Set(Object.values(U.S).flat())].filter(k => M[k]);

// 1. Circulating supply from CoinGecko (best effort)
const supply = Object.fromEntries(keys.map(k => [k, M[k][1]]));
const ath = {};   // % below all-time high (CoinGecko)
let supplyFresh = 0;
try {
  const ids = keys.map(k => M[k][3]);
  for (let p = 0; p < ids.length; p += 200) {
    const rows = await getJSON('https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&per_page=250&ids=' + ids.slice(p, p + 200).join(','));
    const byId = Object.fromEntries(rows.map(r => [r.id, r]));
    for (const k of keys) { const r = byId[M[k][3]]; if (r && r.circulating_supply > 0) { supply[k] = r.circulating_supply; supplyFresh++; } if (r && r.ath_change_percentage != null) ath[k] = +r.ath_change_percentage.toFixed(1); }
    await sleep(6000);
  }
} catch (e) { console.log('CoinGecko supply refresh failed, using stored supply:', e.message); }

// 2. Prices from Yahoo
const D = {}, ERR = [];
let i = 0, list = keys;
async function worker() {
  while (i < list.length) {
    const k = list[i++];
    try {
      const j = await getJSON('https://query1.finance.yahoo.com/v8/finance/chart/' + encodeURIComponent(M[k][2]) + '?range=2y&interval=1d');
      const res = j.chart.result[0], q = res.indicators.quote[0], c = {}, tv = {};
      (res.timestamp || []).forEach((t, n) => {
        const a = q.close[n]; if (a == null || !isFinite(a) || a <= 0) return;
        const d = new Date(t * 1000).toISOString().slice(0, 10); c[d] = a; tv[d] = (q.volume[n] || 0);   // Yahoo crypto volume is in US$
      });
      if (Object.keys(c).length < 40) throw new Error('few points');
      D[k] = { c, tv };
    } catch { ERR.push(k); }
  }
}
await Promise.all(Array.from({ length: 6 }, worker));
if (ERR.length) { list = ERR.splice(0); i = 0; await sleep(5000); await Promise.all(Array.from({ length: 2 }, worker)); }
if (!D.BTC) throw new Error('no BTC data');
// Yahoo rounds daily closes of sub-$0.001 coins (e.g. PEPE stuck at 0.000004): use CoinGecko daily history (free tier: 365 days) for those.
const tiny = Object.keys(D).filter(k => { const v = Object.values(D[k].c); return v.length && v[v.length - 1] < 0.001; });
const cgUsed = [];
for (const k of tiny) {
  try {
    let j = null;   // CoinGecko free tier rate-limits shared cloud IPs: back off and retry
    for (let a = 0; a < 4 && !j; a++) { try { j = await getJSON(`https://api.coingecko.com/api/v3/coins/${M[k][3]}/market_chart?vs_currency=usd&days=365&interval=daily`, 1); } catch { await sleep(20000 * (a + 1)); } }
    if (!j) throw new Error('rate-limited');
    const c = {}, tv = {};
    // CoinGecko's 00:00 UTC point = the previous day's close; Yahoo dates a bar by its own day. Shift by one day to align.
    const day = t => new Date(t - 864e5).toISOString().slice(0, 10);
    j.prices.forEach(([t, v]) => { if (v > 0 && t % 864e5 === 0) c[day(t)] = v; });
    j.total_volumes.forEach(([t, v]) => { if (t % 864e5 === 0) tv[day(t)] = v; });
    if (Object.keys(c).length > 100) { D[k] = { c, tv }; cgUsed.push(k); }
  } catch (e) { console.log(`CoinGecko history for ${k} failed, keeping Yahoo: ${e.message}`); }
  await sleep(10000);
}

// 3. Calendar (BTC days; drop today's partial UTC day)
const today = new Date().toISOString().slice(0, 10);
const cal = Object.keys(D.BTC.c).filter(d => d < today).sort(), N = cal.length;
const ff = c => { let l = null; return cal.map(d => { if (c[d] != null) l = c[d]; return l; }); };
const pct = (a, b) => (a != null && b != null && b > 0) ? +(100 * (a / b - 1)).toFixed(2) : null;
const at = (a, n) => N - n >= 0 ? a[N - n] : null;
const wk = d => { const t = new Date(d + 'T00:00:00Z'); t.setUTCDate(t.getUTCDate() - (t.getUTCDay() + 6) % 7); return t.toISOString().slice(0, 10); };
const wIdx = []; for (let k = 0; k < N; k++) if (k == N - 1 || wk(cal[k]) !== wk(cal[k + 1])) wIdx.push(k);
const ser = {}; for (const k in D) ser[k] = ff(D[k].c);

// 4. Per-coin stats + liquidity filter (periods in calendar days: crypto trades 7 days a week)
const st = {}, ILLIQ = [];
for (const k in D) {
  const a = ser[k], L = a[N - 1];
  const last30 = cal.slice(N - 30).map(d => D[k].tv[d]).filter(v => v != null);
  const adtv = last30.length ? last30.reduce((p, q) => p + q, 0) / last30.length / 1e6 : 0;
  if (last30.length < 15 || adtv < MIN_ADTV_M || L == null) { ILLIQ.push(k); continue; }
  const avg = n => { const v = a.slice(N - n).filter(x => x != null); return v.length == n ? v.reduce((p, q) => p + q, 0) / n : null; };
  const hi = Math.max(...a.slice(Math.max(0, N - 365)).filter(x => x != null)), fi = a.findIndex(x => x != null);
  const v0 = D[k].tv[cal[N - 1]], prior = cal.slice(N - 31, N - 1).map(d => D[k].tv[d]).filter(v => v > 0);
  const vx = v0 && prior.length >= 15 ? +(v0 / (prior.reduce((p, q) => p + q, 0) / prior.length)).toFixed(2) : null;
  st[k] = { vx, ath: ath[k] ?? null, n: M[k][0], p: L, d1: pct(L, at(a, 2)), w1: pct(L, at(a, 8)), m1: pct(L, at(a, 31)), m3: pct(L, at(a, 91)),
    y1: N - 366 >= fi ? pct(L, at(a, 366)) : null, a50: avg(50) ? L > avg(50) : null, a200: avg(200) ? L > avg(200) : null, hi: pct(L, hi),
    adv: at(a, 2) != null ? Math.sign(L - at(a, 2)) : null, sh: supply[k], mcap: supply[k] * L / 1e6, adtv };
}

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
// basket index from members; capped = sector baskets (20%), uncapped = benchmark
function basket(mem, capped) {
  const idx = [100];
  for (let d = 1; d < N; d++) {
    const live = [], wts = [];
    for (const m of mem) { const a = ser[m]; if (a[d] != null && a[d - 1] != null) { live.push(Math.max(-CLIP, Math.min(CLIP, a[d] / a[d - 1] - 1))); wts.push(st[m].sh * a[d - 1]); } }
    let r = 0;
    if (live.length) { const tot = wts.reduce((p, q) => p + q, 0); const w = capped ? capW(wts) : wts.map(v => tot ? v / tot : 1 / wts.length); r = live.reduce((p, v, j) => p + v * w[j], 0); }
    idx.push(idx[d - 1] * (1 + r));
  }
  return idx;
}
const all = Object.keys(st), bench = basket(all, false);
const B = wIdx.map(k => bench[k]), W = wIdx.length;
if (W < 60) throw new Error(`only ${W} weeks of history`);
const ema = (a, n) => { const k = 2 / (n + 1), o = []; a.forEach((x, j) => o.push(j ? x * k + o[j - 1] * (1 - k) : x)); return o; };
const rms = a => Math.sqrt(a.reduce((p, q) => p + q * q, 0) / a.length);
const qOf = p => p[0] >= 100 ? (p[1] >= 100 ? 'L' : 'W') : (p[1] >= 100 ? 'I' : 'G');
const cap3 = v => Math.max(-3, Math.min(3, v));
const sectors = {};
for (const s in U.S) {
  const mem = U.S[s].filter(m => st[m]); if (!mem.length) continue;
  const idx = basket(mem, true);
  const Sw = wIdx.map(d => idx[d]), rs = Sw.map((x, j) => 100 * x / B[j]);
  const e10 = ema(rs, 10), e30 = ema(rs, 30), rr = rs.map((_, j) => e10[j] / e30[j] - 1), rm = rr.map((x, j) => j >= 4 ? x - rr[j - 4] : 0);
  const sR = rms(rr.slice(30)) || 1, sM = rms(rm.slice(30)) || 1;
  const t = []; for (let j = W - 52; j < W; j++) t.push([+(100 + 2 * rr[j] / sR).toFixed(1), +(100 + 2 * rm[j] / sM).toFixed(1)]);
  const [x, y] = t[51], q = qOf(t[51]); let wkn = 0; for (let j = 51; j >= 0 && qOf(t[j]) === q; j--) wkn++;
  const L = idx[N - 1];
  sectors[s] = { t, q, qPrev: qOf(t[50]), wk: wkn, score: +(10 * (0.6 * cap3((x - 100) / 2) + 0.4 * cap3((y - 100) / 2))).toFixed(1),
    d1: pct(L, at(idx, 2)), w1: pct(L, at(idx, 8)), m1: pct(L, at(idx, 31)), m3: pct(L, at(idx, 91)), m6: pct(L, at(idx, 181)), y1: pct(L, at(idx, 366)),
    b50: Math.round(100 * mem.filter(m => st[m].a50).length / mem.length),
    mcap: Math.round(mem.reduce((p, m) => p + (st[m].mcap || 0), 0)),
    top: [...mem].sort((a, b) => (st[b].m1 ?? -999) - (st[a].m1 ?? -999))[0],
    mem: [...mem].sort((a, b) => (st[b].mcap || 0) - (st[a].mcap || 0)), sp: idx.slice(N - 30).map(v => +v.toFixed(1)) };
}
const stocks = {};
for (const m in st) { const v = st[m]; stocks[m] = [String(v.n).slice(0, 30), +v.p.toPrecision(5), v.d1, v.w1, v.m1, v.m3, v.y1, v.a50 ? 1 : 0, v.a200 ? 1 : 0, v.hi, Math.round(v.mcap), +v.adtv.toFixed(1), v.ath, v.vx]; }
const sv = Object.values(st), mcapAll = sv.reduce((p, v) => p + v.mcap, 0);
const sp30 = a => a.slice(N - 30).map(v => v == null ? null : +v.toPrecision(5));
// BTC dominance (within this universe) over the last 30 days
const dom = cal.map((_, d) => { let t = 0; for (const k of all) if (ser[k][d] != null) t += st[k].sh * ser[k][d]; return t ? 100 * st.BTC.sh * ser.BTC[d] / t : null; });
const idxo = {
  'Crypto Market': [+bench[N - 1].toFixed(2), pct(bench[N - 1], bench[N - 2]), sp30(bench)],
  'Bitcoin': [+ser.BTC[N - 1].toFixed(0), pct(ser.BTC[N - 1], ser.BTC[N - 2]), sp30(ser.BTC)],
  ...(ser.ETH ? { 'Ethereum': [+ser.ETH[N - 1].toFixed(1), pct(ser.ETH[N - 1], ser.ETH[N - 2]), sp30(ser.ETH)],
                  'ETH/BTC': [+(ser.ETH[N - 1] / ser.BTC[N - 1]).toFixed(5), pct(ser.ETH[N - 1] / ser.BTC[N - 1], ser.ETH[N - 2] / ser.BTC[N - 2]), sp30(ser.ETH.map((v, d) => v / ser.BTC[d]))] } : {}),
  'BTC dominance': [+dom[N - 1].toFixed(2), +(dom[N - 1] - dom[N - 2]).toFixed(2), sp30(dom)],
};
const out = { asof: cal[N - 1], weeks: wIdx.slice(-52).map(k => cal[k]), idx: idxo, weighting: 'mcap-capped-20', minAdtvM: MIN_ADTV_M,
  mcapAll: Math.round(mcapAll), supplyFresh, adv: sv.filter(v => v.adv === 1).length, dec: sv.filter(v => v.adv === -1).length,
  ab50: sv.filter(v => v.a50).length, n: sv.length, cgHistory: cgUsed, universe: keys.length, illiquid: ILLIQ.length, sectors, stocks, dropped: ERR };

// 5. Market pulse snapshot (best effort; the page fetches these live and falls back to this daily copy)
const pulse = { at: new Date().toISOString() };
async function tryGet(name, fn) { try { pulse[name] = await fn(); } catch (e) { console.log(`pulse ${name} unavailable: ${e.message}`); } }
await tryGet('global', async () => { const g = (await getJSON('https://api.coingecko.com/api/v3/global', 2)).data;
  return { mcap: g.total_market_cap.usd, vol: g.total_volume.usd, chg24: g.market_cap_change_percentage_24h_usd, btcDom: g.market_cap_percentage.btc, ethDom: g.market_cap_percentage.eth }; });
await tryGet('fng', async () => (await getJSON('https://api.alternative.me/fng/?limit=31', 2)).data.map(x => [+x.value, x.value_classification, +x.timestamp]));
await tryGet('stables', async () => { const a = await getJSON('https://stablecoins.llama.fi/stablecoincharts/all', 2);
  return a.slice(-91).map(x => [+x.date, Math.round((x.totalCirculatingUSD && x.totalCirculatingUSD.peggedUSD) || 0)]); });
const okx = p => getJSON('https://www.okx.com/api/v5/' + p, 2).then(j => { if (j.code !== '0') throw new Error(j.msg || j.code); return j.data; });
for (const c of ['BTC', 'ETH']) {
  await tryGet(c + 'oi', async () => (await okx(`rubik/stat/contracts/open-interest-volume?ccy=${c}&period=1D`)).slice(0, 31).map(r => [+r[0], +r[1], +r[2]]));
  await tryGet(c + 'ls', async () => (await okx(`rubik/stat/contracts/long-short-account-ratio?ccy=${c}&period=1D`)).slice(0, 31).map(r => [+r[0], +r[1]]));
  await tryGet(c + 'fund', async () => (await okx(`public/funding-rate-history?instId=${c}-USDT-SWAP&limit=90`)).map(r => [+r.fundingTime, +r.realizedRate]));
}
out.pulse = pulse;

const nSect = Object.keys(out.sectors).length;
if (nSect < Object.keys(U.S).length - 1) throw new Error(`only ${nSect} sectors built`);
if (out.n < 0.6 * out.universe) throw new Error(`only ${out.n} of ${out.universe} coins usable`);
let prev = null; try { prev = JSON.parse(await readFile('data.json', 'utf8')); } catch {}
if (prev && out.asof < prev.asof) throw new Error(`as-of ${out.asof} is older than current ${prev.asof}`);
await writeFile('data.json', JSON.stringify(out));
console.log(`CoinGecko history for ${cgUsed.length} sub-$0.001 coins: ${cgUsed.join(', ')}`);
console.log(`data.json written: as of ${out.asof}, ${out.n} of ${out.universe} coins in ${nSect} sectors (${out.illiquid} below liquidity cut-off), supply refreshed for ${supplyFresh}, no data: ${out.dropped.join(', ') || 'none'}`);
