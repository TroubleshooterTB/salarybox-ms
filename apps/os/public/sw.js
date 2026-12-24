// Minimal Stroke OS offline helper.
// - App files (/_next/static, icons) are kept after the first visit, so pages open without network.
// - Pages are always fetched fresh when online; the last copy is used only when offline, else the Offline page.
// - Data (Supabase, /api) is never stored here: the Offline page keeps its own catalogue copy (MRP only).
const STATIC = 'ms-static-v1';
const PAGES = 'ms-pages-v1';
const KEEP = [STATIC, PAGES, 'ms-offline-photos'];

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(PAGES).then((c) => c.add('/offline')).catch(() => null).then(() => self.skipWaiting()));
});
self.addEventListener('activate', (e) => {
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => !KEEP.includes(k)).map((k) => caches.delete(k)))).then(() => self.clients.claim()));
});

async function trim(name, max) {
  const c = await caches.open(name);
  const ks = await c.keys();
  for (let i = 0; i < ks.length - max; i++) await c.delete(ks[i]);
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin || url.pathname.startsWith('/api/')) return;

  if (url.pathname.startsWith('/_next/static/') || url.pathname.startsWith('/icons/') || url.pathname === '/manifest.json') {
    e.respondWith(caches.open(STATIC).then(async (c) => {
      const hit = await c.match(req);
      if (hit) return hit;
      const res = await fetch(req);
      if (res.ok) { c.put(req, res.clone()); trim(STATIC, 600); }
      return res;
    }));
    return;
  }
  if (req.mode === 'navigate') {
    e.respondWith((async () => {
      try {
        const res = await fetch(req);
        if (res.ok && !res.redirected && res.type === 'basic') {
          const c = await caches.open(PAGES);
          c.put(url.pathname, res.clone());
          trim(PAGES, 60);
        }
        return res;
      } catch {
        const c = await caches.open(PAGES);
        return (await c.match(url.pathname)) || (await c.match('/offline')) || new Response('You are offline.', { headers: { 'content-type': 'text/plain' } });
      }
    })());
  }
});
