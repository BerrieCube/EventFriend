// ShowFriend: alle bestanden bewaren, zodat bediening en tweede scherm ook
// zonder internet starten.
'use strict';
const CACHE = 'showfriend-v13'; // online vult tool/build_web.sh dit in
const FILES = ['./', 'index.html', 'style.css', 'app.js', 'core.js', 'net.js', 'qr.js', 'import.js', 'config.js', 'db.js', 'account.js', 'cloud.js', 'companion.js', 'print.js',
  'manifest.json', 'icons/icon-192.png', 'icons/icon-512.png'];

self.addEventListener('install', (e) => e.waitUntil((async () => {
  await (await caches.open(CACHE)).addAll(FILES.map((f) => new Request(f, { cache: 'reload' })));
  await self.skipWaiting();
})()));

self.addEventListener('activate', (e) => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k !== CACHE && k.startsWith('showfriend-')) await caches.delete(k);
  await self.clients.claim();
})()));

// Altijd alles uit dezelfde versie. Eerder won per bestand het internet als het
// snel genoeg was: op trage 4G kreeg je dan oude en nieuwe bestanden door elkaar
// en deden vinkjes niets. Een nieuwe versie wordt nu eerst helemaal opgehaald;
// daarna ververst de pagina zichzelf (zie app.js).
self.addEventListener('fetch', (e) => {
  if (e.request.method !== 'GET' || new URL(e.request.url).origin !== self.location.origin) return;
  e.respondWith((async () => {
    const cache = await caches.open(CACHE);
    return (await cache.match(e.request, { ignoreSearch: true }))
      ?? (e.request.mode === 'navigate' ? await cache.match('index.html') : undefined)
      ?? fetch(e.request);
  })());
});
