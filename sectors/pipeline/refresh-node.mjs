// Runs pipeline/refresh-browser.js under Node 20+ and writes data.json.
// Used by .github/workflows/refresh.yml; also works locally: node pipeline/refresh-node.mjs
import { readFile, writeFile } from 'node:fs/promises';

const here = new URL('.', import.meta.url);
const U = JSON.parse(await readFile(new URL('universe.json', here), 'utf8'));
const M = JSON.parse(await readFile(new URL('meta.json', here), 'utf8'));
const src = await readFile(new URL('refresh-browser.js', here), 'utf8');

globalThis.window = { __U: U, __M: M };
const realFetch = globalThis.fetch;
const sleep = ms => new Promise(r => setTimeout(r, ms));
globalThis.fetch = async (path) => {
  const url = path.startsWith('http') ? path : 'https://query1.finance.yahoo.com' + path;
  for (let attempt = 0; attempt < 4; attempt++) {
    const r = await realFetch(url, { headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36' } });
    if (r.status !== 429 && r.status < 500) return r;
    await sleep(1500 * (attempt + 1));
  }
  return realFetch(url);
};

const out = JSON.parse(await (0, eval)(src));

// Sanity checks: never publish a broken or thinner dataset.
const nSect = Object.keys(out.sectors).length;
if (nSect !== Object.keys(U.S).length) throw new Error(`only ${nSect} sectors built`);
if (out.n < 0.6 * out.universe) throw new Error(`only ${out.n} of ${out.universe} stocks usable`);
if (!/^\d{4}-\d{2}-\d{2}$/.test(out.asof)) throw new Error('bad as-of date');
let prev = null;
try { prev = JSON.parse(await readFile('data.json', 'utf8')); } catch {}
// Yahoo sometimes drops the latest NSE index bar for a few hours late at night IST (seen most nights since 16 Dec 2026).
// The published data.json is already newer, so keep it and finish cleanly instead of failing the run.
if (prev && out.asof < prev.asof) {
  console.log(`Yahoo returned as-of ${out.asof}, older than published ${prev.asof}; keeping data.json unchanged.`);
  process.exit(0);
}

await writeFile('data.json', JSON.stringify(out));
console.log(`data.json written: as of ${out.asof}, ${out.n} of ${out.universe} stocks (${out.illiquid} below liquidity cut-off), no data: ${out.dropped.join(', ') || 'none'}`);
