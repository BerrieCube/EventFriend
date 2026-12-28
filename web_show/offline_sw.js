// ShowFriend: alle bestanden bewaren, zodat bediening en tweede scherm ook
// zonder internet starten. Online wordt altijd eerst de nieuwste versie gehaald.
'use strict';
const CACHE = 'showfriend-v11';
const FILES = ['./', 'index.html', 'style.css', 'app.js', 'core.js', 'net.js', 'qr.js', 'import.js', 'config.js', 'db.js', 'account.js', 'cloud.js',
  'manifest.json', 'icons/icon-192.png', 'icons/icon-512.png'];

self.addEventListener('install', (e) => e.waitUntil((async () => {
  await (await caches.open(CACHE)).addAll(FILES.map((f) => new Request(f, { cache: 'reload' })));
  await self.skipWaiting();
})()));

self.addEventListener('activate', (e) => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k !== CACHE && k.startsWith('showfriend-')) await caches.delete(k);
  await self.clients.claim();
})()));

self.addEventListener('fetch', (e) => {
  if (e.request.method !== 'GET' || new URL(e.request.url).origin !== self.location.origin) return;
  e.respondWith((async () => {
    const cache = await caches.open(CACHE);
    // Slechte wifi op locatie: niet eindeloos wachten op het netwerk.
    const net = fetch(e.request, { cache: 'no-cache' }).then((r) => { if (r.ok) cache.put(e.request, r.clone()); return r; });
    const slow = new Promise((r) => setTimeout(r, 2500));
    const first = await Promise.race([net.catch(() => null), slow]);
    if (first) return first;
    return (await cache.match(e.request, { ignoreSearch: true }))
      ?? (e.request.mode === 'navigate' ? await cache.match('index.html') : undefined)
      ?? net;
  })());
});
