// Network-first service worker: always fetches the latest version when online,
// falls back to the cached copy so the app still opens without signal.
const CACHE = 'pulse-obd-v3';
const ASSETS = ['./', 'index.html', 'css/app.css', 'js/app.js', 'js/elm.js', 'js/pids.js', 'js/dtc.js', 'js/analysis.js', 'js/sim.js', 'js/db.js', 'js/export.js', 'manifest.webmanifest', 'icon.svg'];
self.addEventListener('install', e => { e.waitUntil(caches.open(CACHE).then(c => c.addAll(ASSETS)).then(() => self.skipWaiting())); });
self.addEventListener('activate', e => { e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())); });
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || new URL(e.request.url).origin !== location.origin) return;
  e.respondWith(fetch(e.request, { cache: 'no-cache' }).then(r => { const copy = r.clone(); caches.open(CACHE).then(c => c.put(e.request, copy)); return r; })
    .catch(() => caches.match(e.request).then(r => r || caches.match('index.html'))));
});
