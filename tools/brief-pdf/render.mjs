// Render Dashboard market briefs (Markdown) to a clean A4 PDF.
// Usage: node render.mjs --out file.pdf [--private private.md] brief.md
// The optional --private file (chat-only holdings/watchlist block) is placed first
// and is never written anywhere except the output PDF.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { marked } from 'marked';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const args = process.argv.slice(2);
let out = 'brief.pdf', priv = null; const files = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--out') out = args[++i];
  else if (args[i] === '--private') priv = args[++i];
  else files.push(args[i]);
}
const md = files.map(f => readFileSync(f, 'utf8')).join('\n\n');
const title = (md.match(/^#\s+(.+)$/m) || [, 'Market Brief'])[1];
let body = marked.parse(md);
// Turn the "Today in 30 seconds" blockquote into a highlighted card.
body = body.replace('<blockquote>', '<blockquote class="tldr">');
let privHtml = '';
if (priv) privHtml = `<section class="private"><div class="tag">Private — chat only, not published</div>${marked.parse(readFileSync(priv, 'utf8'))}</section>`;

const css = `
@page { size: A4; margin: 14mm 12mm 16mm 12mm; }
* { box-sizing: border-box; }
body { font-family: 'DejaVu Sans', Arial, sans-serif; font-size: 9.2pt; color: #1f2933; line-height: 1.38; }
h1 { font-size: 17pt; color: #0b3d63; margin: 0 0 6px; border-bottom: 3px solid #0b3d63; padding-bottom: 4px; }
h2 { font-size: 11.5pt; color: #0b3d63; margin: 14px 0 5px; padding: 3px 6px; background: #eef4f9; border-left: 4px solid #0b3d63; page-break-after: avoid; }
h3 { font-size: 10pt; color: #24496b; margin: 10px 0 4px; page-break-after: avoid; }
p, li { margin: 3px 0; }
ul, ol { padding-left: 18px; margin: 3px 0; }
table { border-collapse: collapse; width: 100%; margin: 5px 0 7px; font-size: 8.2pt; page-break-inside: auto; }
tr { page-break-inside: avoid; }
th { background: #0b3d63; color: #fff; text-align: left; padding: 3px 5px; font-weight: 600; }
td { border-bottom: 1px solid #dfe6ee; padding: 3px 5px; vertical-align: top; }
tr:nth-child(even) td { background: #f7f9fb; }
blockquote.tldr { margin: 6px 0 10px; padding: 7px 10px; background: #fff8e6; border: 1px solid #f0c75e; border-left: 5px solid #e0a800; border-radius: 4px; }
blockquote.tldr p { margin: 2px 0; }
blockquote { margin: 6px 0; padding: 4px 10px; border-left: 3px solid #9aa5b1; color: #3e4c59; }
code, pre { font-family: 'DejaVu Sans Mono', monospace; font-size: 8pt; background: #f2f4f7; }
pre { padding: 6px; white-space: pre-wrap; }
a { color: #0b5cad; text-decoration: none; }
em { color: #52606d; }
hr { border: none; border-top: 1px solid #d3dce6; margin: 8px 0; }
.private { border: 2px solid #c0392b; border-radius: 6px; padding: 8px 10px; margin-bottom: 12px; background: #fff5f4; page-break-after: always; }
.private .tag { color: #c0392b; font-weight: 700; font-size: 8pt; text-transform: uppercase; letter-spacing: .5px; margin-bottom: 4px; }
`;
const html = `<!doctype html><html><head><meta charset="utf-8"><title>${title}</title><style>${css}</style></head><body>${privHtml}${body}</body></html>`;
const browser = await chromium.launch();
const page = await browser.newPage();
await page.setContent(html, { waitUntil: 'load' });
await page.pdf({ path: out, format: 'A4', printBackground: true,
  displayHeaderFooter: true,
  headerTemplate: `<div style="font-size:7pt;width:100%;padding:0 12mm;color:#7b8794;">Dashboard · ${title.replace(/</g,'&lt;')}</div>`,
  footerTemplate: '<div style="font-size:7pt;width:100%;padding:0 12mm;color:#7b8794;text-align:right;">Analysis, not financial advice · page <span class="pageNumber"></span>/<span class="totalPages"></span></div>',
  margin: { top: '16mm', bottom: '16mm', left: '12mm', right: '12mm' } });
await browser.close();
console.log('wrote', out);
