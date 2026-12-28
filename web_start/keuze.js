// De keuze vóór het eerste gebruik: offline of met een eigen database. Bij
// ShowFriend staat er een linkje bij voor wie al een account heeft.
// Hij wordt per app in deze browser onthouden en gaat via de link mee naar de
// app (?gebruik=…), zodat dit ook werkt als de app op een ander domein staat.
import { apps, code, companion, companionVersie } from './adressen.js';

const id = document.body.dataset.app;
const key = 'friend.gebruik.' + id;
const KEUZES = { offline: 'offline', inloggen: 'met je account', database: 'met je eigen database' };

const lees = () => {
  try { const v = localStorage.getItem(key); return Object.hasOwn(KEUZES, v) ? v : null; } catch { return null; }
};
const bewaar = (v) => { try { localStorage.setItem(key, v); } catch { /* privévenster: dan de volgende keer opnieuw vragen */ } };

for (const a of document.querySelectorAll('[data-code]')) a.href = code;
for (const a of document.querySelectorAll('[data-companion]')) a.href = companion;
for (const s of document.querySelectorAll('[data-companion-versie]')) s.textContent = companionVersie;
// Op de uitlegpagina: meteen naar het koppelen in de app.
for (const a of document.querySelectorAll('[data-koppel]')) a.href = apps[a.dataset.koppel].web + '?gebruik=database';

if (id) {
  const app = apps[id];
  // Alleen een nieuwe keuze gaat mee; daarna onthoudt de app hem zelf.
  const adres = (keuze) => { const u = new URL(app.web); u.searchParams.set('gebruik', keuze); return u.href; };
  const dialoog = document.getElementById('keuze');
  const status = document.getElementById('status');

  const toon = () => {
    const keuze = lees();
    status.hidden = !keuze;
    if (keuze) status.querySelector('span').textContent = `Je gebruikt ${app.naam} ${KEUZES[keuze]}.`;
  };

  for (const b of document.querySelectorAll('[data-gebruik]')) {
    b.addEventListener('click', () => {
      if (lees()) location.href = app.web; else dialoog.showModal();
    });
  }
  for (const a of dialoog.querySelectorAll('[data-keuze]')) {
    a.href = adres(a.dataset.keuze);
    a.addEventListener('click', () => bewaar(a.dataset.keuze));
  }
  for (const a of document.querySelectorAll('[data-android]')) a.href = app.android;
  for (const a of document.querySelectorAll('[data-feedback]')) a.href = app.feedback;
  document.getElementById('sluit').addEventListener('click', () => dialoog.close());
  document.getElementById('wijzig').addEventListener('click', () => dialoog.showModal());

  // Klik naast het venster sluit het ook in Safari, dat closedby nog niet kent.
  if (!('closedBy' in HTMLDialogElement.prototype)) {
    const buiten = (e) => { const r = dialoog.getBoundingClientRect(); return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom; };
    let begin = false;
    dialoog.addEventListener('pointerdown', (e) => { begin = buiten(e); });
    dialoog.addEventListener('pointerup', (e) => { if (begin && buiten(e)) dialoog.close(); });
  }

  // Terug vanuit de app: de pagina kan uit het geheugen van de browser komen.
  addEventListener('pageshow', () => { if (dialoog.open) dialoog.close(); toon(); });
  toon();
}
