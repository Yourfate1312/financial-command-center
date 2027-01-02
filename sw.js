// Dashboard service worker — makes Dashboard installable as a home-screen app.
// Deliberately minimal and SAFE for financial data:
//  * Only same-origin GET requests for the app shell (HTML, icons, manifest) are handled.
//  * Supabase API calls, auth and CDN scripts are NEVER intercepted or cached,
//    so balances are always live and nothing financial is stored by the worker.
//  * Network-first: a new deploy is picked up on the next open; the cached copy
//    is only used when the phone is offline (shows the shell, data needs a connection).
const CACHE = 'dashboard-shell-v8';
// Paths are relative to where Dashboard is served (site root on Vercel, /financial-command-center/ on GitHub Pages)
const BASE = new URL('./', self.location).pathname;
const SHELL = ['', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/icon-512.png', 'icons/apple-touch-icon.png'].map((p) => BASE + p);

self.addEventListener('install', (event) => {
  event.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return; // Supabase, CDN, fonts: browser handles directly

  event.respondWith(
    fetch(req)
      .then((res) => {
        if (res.ok && (req.mode === 'navigate' || SHELL.includes(url.pathname))) {
          const copy = res.clone();
          caches.open(CACHE).then((c) => c.put(req.mode === 'navigate' ? BASE : req, copy));
        }
        return res;
      })
      .catch(() => caches.match(req.mode === 'navigate' ? BASE : req).then((r) => r || Response.error()))
  );
});
