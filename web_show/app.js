import { adopt, Cloud, follow, printOf, toRecord } from './cloud.js';
import { cleanCode, Companion, PORT, showCode } from './companion.js';
import { act, ahead, change, clocks, clockText, COLORS, cornerText, diverged, durText, face, groups, isDone, isTodo, newId, newSec, newShow, newTimer, newTodo, parseDur, plan, running, settle, takeOf, takeOver } from './core.js';
import { Account } from './account.js';
import { live as standard } from './config.js';
import { dbFields, isSecret, liveFor, mayUse, packDb, parseHost, parseNew, parseOpen, readChoice, unpackDb, validDb } from './db.js';
import { build, combine, FIELDS, findHeader, guessColumns, guessPair, hm, overview, parseCsv, readFile, sections, suggestPoints } from './import.js';
import { clockKeys, crewSecret, Live, newKeys, packKeys, Room, unpackKeys, usable } from './net.js';
import { lists, parts, subtitle } from './print.js';
import { qrSvg } from './qr.js';

// ---------- Hulpjes ----------
const app = document.getElementById('app');

/** Element maken; tekst gaat altijd als tekst, nooit als HTML. */
function h(tag, props = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k in el && k !== 'list') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat().filter((x) => x != null && x !== false));
  return el;
}
const ICONS = {
  print: 'M7 9V4h10v5M7 17H4V9h16v8h-3M7 14h10v6H7z',
  play: 'M7 4l13 8-13 8z', pause: 'M8 5v14M16 5v14', next: 'M5 5l10 7-10 7zM19 5v14', prev: 'M19 5L9 12l10 7zM5 5v14',
  reset: 'M4 12a8 8 0 108-8 8 8 0 00-6 3M5 3v5h5', plus: 'M12 5v14M5 12h14', back: 'M19 12H5M11 6l-6 6 6 6',
  gear: 'M12 9a3 3 0 100 6 3 3 0 000-6zM12 3v3M12 18v3M3 12h3M18 12h3M6 6l2 2M16 16l2 2M18 6l-2 2M8 16l-2 2',
  share: 'M12 15V4M8 8l4-4 4 4M5 13v7h14v-7', screen: 'M3 5h18v11H3zM9 20h6M12 16v4', db: 'M4 6c0-4 16-4 16 0s-16 4-16 0v12c0 4 16 4 16 0V6M4 12c0 4 16 4 16 0', grip: 'M9 6h.01M15 6h.01M9 12h.01M15 12h.01M9 18h.01M15 18h.01',
  clock: 'M12 3a9 9 0 100 18 9 9 0 000-18zM12 7v5l3 2', send: 'M4 12l16-8-5 16-3-7z', full: 'M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5',
  file: 'M6 3h8l4 4v14H6zM14 3v4h4M12 11v6M9 14l3 3 3-3',
  check: 'M5 13l5 5 9-11', pin: 'M9 3h6l-1 7 3 3v2H7v-2l3-3zM12 15v6', down: 'M6 9l6 6 6-6',
  copy: 'M9 9h11v11H9zM5 15H4V4h11v1', trash: 'M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13',
};
function icon(n) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('class', 'i'); s.setAttribute('aria-hidden', 'true');
  p.setAttribute('d', ICONS[n]); s.append(p);
  return s;
}
const btn = (label, onclick, { ic, cls = '', title, ...x } = {}) =>
  h('button', { type: 'button', className: cls, onclick, title, 'aria-label': title, ...x }, ic && icon(ic), label && h('span', {}, label));

let toastTimer;
function toast(text, label, fn) {
  const el = document.getElementById('toast');
  const hide = () => el.classList.remove('on');
  el.replaceChildren(h('span', {}, text), label ? btn(label, () => { hide(); fn(); }) : '');
  el.classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(hide, label ? 8000 : 3000);
}

function dialog(title, body, foot) {
  const d = h('dialog', { 'aria-label': title, onclose: () => d.remove(), onclick: (e) => { if (e.target === d && !d.dataset.form) d.close(); } },
    h('h2', {}, title), body, h('div', { className: 'foot' }, foot?.(() => d.close()) ?? btn('Sluiten', () => d.close())));
  document.body.append(d);
  d.showModal();
  return d;
}
const ask = (title, text, ok, fn) => dialog(title, h('p', { className: 'mut' }, text),
  (close) => [btn('Annuleren', close), btn(ok, () => { close(); fn(); }, { cls: 'main' })]);
const field = (label, input) => h('label', { className: 'f' }, h('span', {}, label), input);
const check = (label, checked) => { const i = h('input', { type: 'checkbox', checked }); return [i, h('label', { className: 'c' }, i, label)]; };

// ---------- Bewaren (op dit apparaat) ----------
const KEY = 'showfriend.shows';
const saved = {
  all() { try { return JSON.parse(localStorage.getItem(KEY)) ?? {}; } catch { return {}; } },
  get(id) { return this.all()[id]; },
  put(id, x) {
    const a = this.all();
    a[id] = { ...a[id], ...x, used: Date.now() };
    try { localStorage.setItem(KEY, JSON.stringify(a)); } catch { toast('Bewaren op dit apparaat lukt niet.'); }
  },
  /** Bijwerken zonder de volgorde van de lijst te veranderen. */
  set(id, x) {
    const a = this.all();
    a[id] = { ...a[id], ...x };
    try { localStorage.setItem(KEY, JSON.stringify(a)); } catch { toast('Bewaren op dit apparaat lukt niet.'); }
  },
  remove(id) { const a = this.all(); delete a[id]; localStorage.setItem(KEY, JSON.stringify(a)); },
};
const base = () => location.href.split('#')[0].split('?')[0];
const go = (hash) => { location.hash = hash; };

// ---------- Offline of via een database (zie db.js) ----------
const CHOICE = 'showfriend.database';
const choice = {
  get() {
    const raw = localStorage.getItem(CHOICE), v = readChoice(raw, saved.all());
    if (v === 'standaard' && !raw) this.set(v); // blijft zo, ook als je later shows weggooit
    return v;
  },
  set(v) { try { localStorage.setItem(CHOICE, JSON.stringify(v)); } catch { toast('Bewaren op dit apparaat lukt niet.'); } },
};

// ---------- Account ----------
const account = new Account(standard); // van de standaardverbinding
const META = 'showfriend.account', OPEN = 'showfriend-open-';
const ASSIST = 'showfriend.assistent'; // gebruikt iemand hier een eigen chatbot?
/** Kenmerk van deze browser: van welk apparaat komt de bediening? */
const DEVICE = (() => { try { let v = localStorage.getItem('showfriend.apparaat'); if (!v) localStorage.setItem('showfriend.apparaat', v = newId() + newId()); return v; } catch { return newId(); } })();
const metas = () => { try { return JSON.parse(localStorage.getItem(META)) ?? {}; } catch { return {}; } };
const clouds = new Map();
let openShow = null; // de show die in dit venster openstaat

/** Account dat hoort bij de gekozen database, ook als je niet bent ingelogd. */
function cloudFor() {
  const db = validDb(choice.get()), key = db ? db.host + ' ' + db.key : '';
  if (!clouds.has(key)) clouds.set(key, new Cloud({
    account: db ? new Account(liveFor({ db }, null)) : account, store: saved, fork,
    meta: { get: (acc) => metas()[acc] ?? {}, set: (acc, v) => localStorage.setItem(META, JSON.stringify({ ...metas(), [acc]: v })) },
    open: (id) => (openShow?.id === id ? openShow : null),
    elsewhere: async (id) => openShow?.id !== id && !!(await navigator.locks?.query())?.held.some((x) => x.name === OPEN + id),
    onChange: () => { refreshHome(); openShow?.mark(); },
  }));
  return clouds.get(key);
}
/** Idem, maar null zonder inlog. */
const cloud = () => { const c = cloudFor(); return c.acc ? c : null; };

let syncTimer, syncFirst = 0;
/** Bijwerken; met [wait] pas als er even niets verandert, hooguit na 30 seconden. */
function sync(wait = 0) {
  const now = Date.now();
  if (!cloud()) return;
  syncFirst ||= now;
  clearTimeout(syncTimer);
  syncTimer = setTimeout(() => { syncFirst = 0; cloud()?.run(); }, wait && Math.max(0, Math.min(wait, syncFirst + 30_000 - now)));
}
document.addEventListener('visibilitychange', () => sync());
addEventListener('online', () => sync());
setInterval(() => { if (document.visibilityState === 'visible') sync(); }, 60_000);
// Een ander venster heeft iets gewijzigd, of een andere app logde in of uit.
addEventListener('storage', () => refreshHome());

const dayText = (d) => new Date(d).toLocaleDateString('nl-NL', { day: 'numeric', month: 'long' });
/** Andere versie van een show, als losse show ernaast. */
async function fork(record, x, at) {
  const when = at && (new Date(at).toDateString() === new Date().toDateString() ? clockText(at) : `${dayText(at)} ${clockText(at)}`);
  const state = adopt(newShow(), Date.now(), { ...record, assistant: false, jobKey: null, ...(at ? { name: `${String(record.name).slice(0, 50)} (versie van ${when})` } : {}) });
  return create(state, !x ? dbFields(choice.get()) : 'db' in x ? { db: x.db } : {}, true);
}

/** Alles van een show van dit apparaat halen. */
function forget(id) {
  saved.remove(id);
  for (const k of ['kijk', 'filter', 'beeld']) localStorage.removeItem(`showfriend.${k}.${id}`);
}
async function forgetAll(ids) {
  const held = new Set((await navigator.locks?.query())?.held.map((x) => x.name));
  if (ids.some((id) => held.has(OPEN + id))) { toast('Er staat nog een show open in een ander venster. Sluit die eerst.'); return false; }
  ids.forEach(forget);
  return true;
}

async function logout() {
  const c = cloud(), own = validDb(choice.get());
  if (!c) return home();
  if (c.waiting) { toast('Nog even bijwerken…'); await c.run(); }
  const mine = c.mine(), left = c.waiting, n = mine.length;
  dialog('Uitloggen?', h('div', {},
    left > 0 && h('p', { className: 'late', style: 'margin-bottom:10px' }, `Let op: ${left === 1 ? 'van 1 show staan' : `van ${left} shows staan`} de laatste wijzigingen nog niet in je account. Die raak je kwijt.`),
    h('p', { className: 'mut' }, (n ? `${n === 1 ? 'De show' : `De ${n} shows`} uit je account ${n === 1 ? 'verdwijnt' : 'verdwijnen'} van dit apparaat, maar ${n === 1 ? 'blijft' : 'blijven'} in je account staan. ` : '')
      + 'Shows die alleen op dit apparaat staan, blijven hier. Gedeelde links blijven werken.'),
    h('p', { className: 'mut', style: 'margin-top:8px' }, 'Je wordt in deze browser ook uitgelogd bij EventFriend en NoteFriend.')),
  (close) => [btn('Annuleren', close, { cls: left ? 'main' : '' }), btn(left ? 'Toch uitloggen' : 'Uitloggen', async () => {
    close();
    if (!(await forgetAll(mine.map(([id]) => id)))) return;
    c.account.signOut();
    if (!own) choice.set('offline');
    home(); toast('Je bent uitgelogd');
  }, { cls: left ? 'danger' : 'main' })]);
}

/** Inloggen bij het account van de gekozen database, of [std]: met je EventFriend-account. after() volgt als het gelukt is. */
function loginForm(after, std = !validDb(choice.get())) {
  const to = std ? account : cloudFor().account;
  const mail = h('input', { type: 'email', name: 'email', autocomplete: 'username', required: true }), word = h('input', { type: 'password', name: 'password', autocomplete: 'current-password', required: true }),
    err = h('p', { className: 'err small', role: 'alert' });
  let d, busy = false;
  const save = async () => {
    if (busy) return;
    if (!mail.value.trim() || !word.value) { err.textContent = 'Vul je e-mailadres en wachtwoord in.'; return; }
    busy = go1.disabled = true; err.textContent = 'Inloggen…';
    const wrong = await to.signIn(mail.value.trim(), word.value);
    busy = go1.disabled = false;
    if (wrong) { err.textContent = wrong; word.value = ''; if (d.isConnected) word.focus(); return; }
    if (std) choice.set('standaard');
    sync();
    if (d.isConnected) { d.close(); after(); }
    toast('Je bent ingelogd');
  };
  const go1 = btn('Inloggen', () => save(), { cls: 'main' });
  d = dialog('Inloggen', h('form', { onsubmit: (e) => { e.preventDefault(); save(); } },
    h('p', { className: 'mut small', style: 'margin-bottom:14px' }, (std ? 'Met je EventFriend-account.' : `Met je account in je eigen database (${new URL(to.url).host}).`) + ' Nieuwe shows komen dan ook in je account te staan, zodat je ze op een ander apparaat terugvindt.'),
    std && h('p', { className: 'mut small', style: 'margin-bottom:14px' }, 'Heb je een eigen database? Kies dan eerst "Eigen database toevoegen".'),
    field('E-mailadres', mail), field('Wachtwoord', word), err, h('button', { type: 'submit', hidden: true })),
  (close) => [btn('Annuleren', close), go1]);
  d.dataset.form = '1';
  mail.focus();
}

/** Lukt het om via deze database verbinding te maken? */
const tryDb = (db) => new Promise((done) => {
  const end = (v) => { clearTimeout(timer); c.close(); done(v); };
  const timer = setTimeout(() => end(false), 9000);
  const c = new Live({ ...liveFor({ db }, null), topic: 'show-proef', onMessage() {}, onStatus: (on) => on && end(true) });
});

/** Adres en sleutel invullen. after() volgt als de verbinding werkt. */
function dbForm(after) {
  const now = validDb(choice.get());
  const host = h('input', { value: now ? 'https://' + now.host : '', placeholder: 'https://….supabase.co', autocomplete: 'off', spellcheck: false, inputMode: 'url' }),
    key = h('input', { value: now?.key ?? '', placeholder: 'sb_publishable_…', autocomplete: 'off', spellcheck: false }), err = h('p', { className: 'err small', role: 'alert' });
  let d, busy = false;
  const save = async (b) => {
    if (busy) return;
    err.textContent = '';
    const at = parseHost(host.value);
    if (!at) { err.textContent = 'Dit is geen geldig adres. Het ziet eruit als https://….supabase.co'; return; }
    if (isSecret(key.value)) { key.value = ''; err.textContent = 'Dit is de geheime sleutel. Die geeft toegang tot alles en komt anders in je links te staan. Gebruik de openbare sleutel (publishable of anon).'; return; }
    const db = validDb({ host: at, key: key.value.trim() });
    if (!db) { err.textContent = 'Vul de openbare sleutel in.'; return; }
    busy = b.disabled = true; err.textContent = 'Verbinding proberen…';
    const ok = await tryDb(db);
    busy = b.disabled = false;
    if (!d.isConnected) return;
    if (!ok) { err.textContent = 'Verbinden lukt niet. Controleer het adres, de sleutel en je internet. Een project op pauze start je weer bij Supabase.'; return; }
    choice.set(db);
    // Offline shows hebben nog geen links buiten dit apparaat: die gaan mee.
    for (const [id, x] of Object.entries(saved.all())) if (x.db === null) saved.set(id, { db });
    d.close(); toast('Database gekoppeld'); after();
  };
  d = dialog('Eigen database toevoegen', h('div', {},
    h('p', { className: 'mut small', style: 'margin-bottom:14px' }, 'Hiermee deel je shows via een link. Je vindt het adres en de sleutel in je project bij Supabase. Wil je shows ook in die database bewaren, log dan daarna in.'),
    h('p', { className: 'small', style: 'margin-bottom:14px' }, h('a', { href: new URL('../database/', base()).href, target: '_blank', rel: 'noopener', style: 'color:var(--amber)' }, 'Zo maak je een eigen database')),
    field('Adres van je database', host), field('Openbare sleutel', key), err),
  (close) => { const b = btn('Koppelen', () => save(b), { cls: 'main' }); return [btn('Annuleren', close), b]; });
  d.dataset.form = '1';
}

const big = (title, text, fn, main) => h('button', { type: 'button', className: 'keus' + (main ? ' main' : ''), onclick: fn }, h('b', {}, title), h('span', {}, text));
const options = (offline, login, own) => h('div', {},
  big('Offline gebruiken', 'Op dit apparaat, met een tweede scherm. Je kunt meteen beginnen.', offline, true),
  big('Eigen database toevoegen', 'Shows ook delen via een link, via je eigen Supabase. Je hebt het adres en de openbare sleutel nodig.', own),
  login && btn('Ik heb al een account', login, { cls: 'al small' }));

/** Tandwiel op het beginscherm: de keuze later wijzigen. */
function dbSettings() {
  const now = choice.get(), own = validDb(now), old = Object.values(saved.all()).some((x) => x.db === undefined), me = cloudFor().account.session();
  const use = (v, text) => { choice.set(v); d.close(); home(); toast(text); };
  const [bot, botL] = check('Ik gebruik een eigen chatbot of assistent met deze database', localStorage.getItem(ASSIST) === '1');
  bot.onchange = () => (bot.checked ? localStorage.setItem(ASSIST, '1') : localStorage.removeItem(ASSIST));
  const d = dialog('Database en account', h('div', {},
    me && h('div', { className: 'bar2', style: 'align-items:center' }, h('span', { style: 'overflow-wrap:anywhere' }, `Ingelogd als ${me.user.email ?? 'jezelf'}`), h('span', { className: 'spacer' }), btn('Uitloggen', () => { d.close(); logout(); })),
    h('p', {}, own ? `Je eigen database (${own.host})` : now === 'standaard' ? 'Je shows gaan via de standaardverbinding.' : 'Offline: je shows staan alleen op dit apparaat.'),
    h('p', { className: 'mut small', style: 'margin:6px 0 4px' }, 'Een andere keuze geldt voor nieuwe shows. Links die je al hebt gedeeld blijven werken.'),
    options(() => use('offline', 'Nieuwe shows blijven op dit apparaat'), !me && !own && (() => { d.close(); loginForm(home, true); }), () => { d.close(); dbForm(home); }),
    own && !me && btn('Inloggen bij deze database', () => { d.close(); loginForm(home); }, { cls: 'al small' }),
    (old || me) && now !== 'standaard' && h('div', { style: 'margin-top:12px' }, btn(me ? 'Verbinding van je account gebruiken' : 'Terug naar de standaardverbinding', () => use('standaard', 'Standaardverbinding staat weer aan'))),
    me && h('div', { style: 'margin-top:18px' }, botL, h('p', { className: 'mut small' }, 'Zet je dit aan, dan kies je per show, bij het tandwiel van die show, of je chatbot hem mag lezen. Standaard mag dat niet.'))));
}

/** [join]: naar je account; standaard als je bent ingelogd en niet voor offline koos. */
async function create(state, fields = dbFields(choice.get()), join = choice.get() !== 'offline') {
  const keys = await newKeys();
  saved.put(keys.id, { keys, master: true, offset: 0, state, ...fields });
  if (join && cloud()) { cloud().join(keys.id); sync(1000); }
  // Vraag de browser je shows niet op te ruimen. Firefox toont hier een vraag
  // voor, dus alleen als er iets te bewaren is en nooit op een kijkscherm.
  navigator.storage?.persist?.().catch(() => {});
  return keys.id;
}

// ---------- Beeld aan houden ----------
let lock, wantLock = false;
async function awake(on = wantLock) {
  wantLock = on;
  if (!on) { lock?.release().catch(() => {}); lock = null; return; }
  if (document.visibilityState !== 'visible' || (lock && !lock.released)) return;
  try { lock = await navigator.wakeLock?.request('screen'); } catch {}
}
document.addEventListener('visibilitychange', () => { if (wantLock) awake(); if (document.visibilityState === 'visible') room?.check(); });
// Ander netwerk, bijvoorbeeld van wifi naar 4G: meteen nagaan of we nog verbonden zijn.
for (const [on, e] of [[globalThis, 'online'], [globalThis, 'offline'], [navigator.connection, 'change']]) on?.addEventListener?.(e, () => { room?.check(); room?.onChange(); });

// ---------- Klokbeeld ----------
function faceView() {
  const tt = h('div', { className: 'tt' }), big = h('div', { className: 'big' }), ms = h('div', { className: 'ms' }),
    tod = h('div', { className: 'tod' }), i = h('i'), bar = h('div', { className: 'bar' }, i), el = h('div', { className: 'face' }, tod, tt, big, ms, bar);
  const text = (n, v) => { if (n.textContent !== v) n.textContent = v; };
  return {
    el,
    draw(s, now) {
      const f = face(s, now), m = f.tone === 'black' ? null : s.msgs.find((x) => x.id === s.stage) ?? (s.stage?.text ? s.stage : null);
      el.className = `face t-${f.tone}${f.paused ? ' paused' : ''}${m ? ' msg2' : ''}`;
      text(big, f.text);
      big.style.setProperty('--n', Math.max(4.6, [...f.text].reduce((a, c) => a + (c === ':' ? 0.5 : 1.02), 0)));
      text(tt, [f.title, f.speaker].filter(Boolean).join(' · '));
      tt.hidden = !tt.textContent;
      ms.hidden = !m;
      if (m) { text(ms, m.text); ms.classList.toggle('flash', !!m.flash); ms.classList.toggle('long', m.text.length > 40); }
      tod.hidden = !s.clock || f.tone === 'black' || f.tone === 'clock';
      text(tod, cornerText(s, now));
      bar.hidden = f.part == null;
      if (f.part != null) i.style.width = `${Math.min(100, Math.max(0, f.part * 100))}%`;
    },
  };
}

/** Meer regels past niet in één live-bericht. */
const MAX = 300;

const mins = (m) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)} u ${m % 60} min`);

/** Geplande tijd links, verwachte tijd rechts (alleen als die afwijkt). */
function timeCells() {
  const from = h('span'), to = h('small'), planned = h('span', { className: 'pl num', title: 'Gepland' }, from, to), expected = h('span', { className: 'at num', title: 'Verwacht' });
  const put = (n, v) => { if (n.textContent !== v) n.textContent = v; };
  return {
    planned, expected,
    draw(p, id) {
      const a = p.planned[id], b = p.start[id];
      planned.hidden = !a;
      if (a) { put(from, clockText(a.s)); put(to, a.e > a.s ? '–' + clockText(a.e) : ''); }
      // Op de minuut vergelijken: zo staan er nooit twee gelijke tijden.
      const d = a && b ? Math.floor(b / 60_000) - Math.floor(a.s / 60_000) : 0;
      put(expected, !b ? '' : !a ? clockText(b) : d ? '→ ' + clockText(b) : '');
      expected.classList.toggle('late', d > 0); expected.classList.toggle('early', d < 0);
    },
  };
}

const lenText = (t) => (t.mode === 'until' ? 'tot ' + t.until : t.mode === 'clock' ? 'klok' : t.mode === 'up' ? '↑' + (t.dur ? ' ' + durText(t.dur) : '') : durText(t.dur));
const pick = (value, options, onchange) => h('select', { onchange }, options.map(([v, l]) => h('option', { value: v, selected: v === value }, l)));

/** Vinkvakje. fn krijgt de nieuwe stand. */
function tickBox(done, name, fn) {
  const el = h('button', { type: 'button', className: 'ck', role: 'checkbox', 'aria-label': `${name} afvinken`, onclick: () => fn(!el.classList.contains('on')) }, icon('check'));
  el.set = (v) => { el.classList.toggle('on', v); el.setAttribute('aria-checked', String(v)); };
  el.set(done);
  return el;
}

/** Vóór een punaise of bewust gat: hoeveel tijd er over is of te kort. */
const roomHint = (p) => (p?.over ? h('p', { className: 'hint late' }, `${mins(Math.round(p.over / 60_000))} te veel, past niet voor de vaste tijd`)
  : p?.room ? h('p', { className: 'hint' }, `${mins(Math.round(p.room / 60_000))} ruimte`) : null);

/**
 * Keuze wat je ziet: alles, alleen de show (onderdelen met timers) of één
 * onderdeel. Geeft de zichtbare groepen, de geldige keuze en de knoppen.
 */
function viewOf(s, value, onpick) {
  const all = groups(s), live = all.filter((g) => g.rows.some((t) => !isTodo(t))), rest = all.filter((g) => !live.includes(g));
  const items = [['', 'Alles'], ...(live.length && rest.length ? [['show', 'Show']] : []),
    ...all.filter((g) => g.sec && (rest.includes(g) || live.length > 1 || !rest.length)).map((g) => [g.sec.id, g.sec.name])];
  const use = items.some(([v]) => v === value) ? value : '';
  return {
    use, live, shown: !use ? all : use === 'show' ? live : all.filter((g) => g.sec?.id === use),
    chips: all.length < 2 ? null : h('div', { className: 'flt view', role: 'group', 'aria-label': 'Wat wil je zien?' }, items.map(([v, l]) =>
      h('button', { type: 'button', className: 'chip' + (v === use ? ' on' : ''), 'aria-pressed': String(v === use), title: v === 'show' ? 'Alleen de onderdelen met timers' : '', onclick: () => onpick(v) }, l))),
  };
}

const countText = (s) => {
  const c = clocks(s).length, p = s.timers.length - c;
  return [(c || !p) && `${c} ${c === 1 ? 'timer' : 'timers'}`, p && `${p} ${p === 1 ? 'punt' : 'punten'}`].filter(Boolean).join(' · ');
};

// ---------- Schermen ----------
let room, ticker;
function leave() {
  openShow?.close();
  openShow = null;
  clearInterval(ticker);
  room?.close();
  room = null;
  awake(false);
  document.querySelectorAll('dialog').forEach((d) => d.close());
  if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
}
addEventListener('pagehide', () => room?.bye());
addEventListener('pageshow', (e) => { if (e.persisted) { room?.check(); room?.hello(); room?.clock?.hello(); } });

/** Wat er met de verbinding is, voor kijkschermen: [kort, uitleg bij een leeg scherm, wat nu]. */
const LINK = {
  ok: ['verbonden', 'Verbinden met de show…', ''],
  busy: ['verbinden…', 'Verbinden met de show…', ''],
  alone: ['verbonden, maar de bediening staat niet open', 'Verbonden, maar de show staat niet open.', 'Open de show op het apparaat dat hem bedient en laat dat scherm aan. Dit scherm start dan vanzelf.'],
  offline: ['geen internet', 'Geen internet.', 'Zodra er weer internet is, gaat dit scherm vanzelf verder.'],
  blocked: ['dit netwerk houdt de verbinding tegen, probeer 4G of 5G', 'Dit netwerk houdt de verbinding tegen.', 'Er is wel internet. Probeer 4G of 5G, of een andere wifi.'],
  unreachable: ['de show is niet te bereiken, probeer 4G of 5G', 'De show is niet te bereiken.', 'Er is wel internet. Misschien houdt dit netwerk het tegen: probeer 4G of 5G, of een andere wifi.'],
};

/** Eigen show naar het account. Delen gaat dan ook via die database. */
function toAccount(id) {
  const own = validDb(choice.get());
  if (choice.get() === 'offline') choice.set('standaard');
  cloud().join(id, { db: own ?? undefined });
  sync(); home();
}

const LABEL = { offline: 'Wacht op internet', login: 'Log opnieuw in', soort: 'Nog niet in je account', tabel: 'Nog niet in je account' };
/** Waar staat deze show? [tekst, kleur] */
function whereText(x, c) {
  if (x.gone) return ['Elders verwijderd', 'w'];
  if (x.pend) return ['Nieuwere versie', 'w'];
  if (x.newer) return ['Ververs ShowFriend', 'w'];
  if (x.acc) return x.dirty ? [LABEL[c ? c.status : 'login'] ?? 'Bijwerken…', 'w'] : ['In je account', 'a'];
  return c ? ['Alleen dit apparaat', ''] : null;
}

/** Regel boven de lijst: ben je ingelogd, en is alles bijgewerkt? */
function accountLine(c, stray) {
  const line = (dot, text, ...more) => h('div', { className: 'acc small' }, h('span', { role: 'status' }, h('i', { className: 'dot ' + dot }), text), ...more);
  const small = (t, fn) => btn(t, fn, { cls: 'small' });
  const clear = () => ask('Van dit apparaat halen?', 'De shows uit je account verdwijnen van dit apparaat. Wijzigingen die nog niet zijn bijgewerkt, raak je kwijt.', 'Weghalen', async () => { if (await forgetAll(stray)) home(); });
  if (!c) {
    if (stray.length) return line('off', 'Je bent niet meer ingelogd. De shows uit je account staan nog op dit apparaat.', small('Inloggen', () => loginForm(home)), small('Van dit apparaat halen', clear));
    return choice.get() && choice.get() !== 'offline' ? line('', 'Niet ingelogd. Je shows staan alleen op dit apparaat.', small('Inloggen', () => loginForm(home))) : null;
  }
  const others = stray.length > 0 && small(`${stray.length} van een ander account weghalen`, clear), hidden = metas()[c.acc]?.hidden?.length;
  const more = [others, hidden > 0 && small(hidden === 1 ? '1 verborgen show tonen' : `${hidden} verborgen shows tonen`, () => { c.unhide(); sync(); })];
  if (c.status === 'login') return line('off', 'Log opnieuw in om bij te werken. Je shows staan veilig op dit apparaat.', small('Inloggen', () => loginForm(home)), more);
  if (c.status === 'soort' || c.status === 'tabel') {
    return line('off', 'Je database kan nog geen shows bewaren. Ze blijven zolang op dit apparaat.', h('a', { href: new URL('../database/#bijwerken', base()).href, target: '_blank', rel: 'noopener', style: 'color:var(--amber)' }, 'Zo werk je hem bij'), small('Opnieuw proberen', () => sync()), more);
  }
  if (c.status === 'offline' || !navigator.onLine) return line('off', 'Ingelogd, maar geen verbinding. Bijwerken volgt vanzelf.', more);
  return line('on', !c.pulled || c.waiting ? 'Ingelogd · bijwerken…' : 'Ingelogd · alles bijgewerkt', more);
}

function deleteShow(id, x) {
  if (!x.acc) return ask('Show verwijderen?', `"${x.state.name}" verdwijnt van dit apparaat. Dit kan niet ongedaan worden gemaakt.`, 'Verwijderen', () => { forget(id); home(); });
  if (x.gone) { forget(id); return home(); }
  const c = cloud();
  dialog('Show verwijderen?', h('div', {}, h('p', { className: 'mut' }, `"${x.state.name}" staat in je account. "Overal verwijderen" kan niet ongedaan worden gemaakt.`),
    x.dirty && h('p', { className: 'late', style: 'margin-top:8px' }, 'Je laatste wijzigingen staan nog niet in je account.')),
  (close) => [btn('Annuleren', close), c && btn('Alleen hier weghalen', () => { close(); c.hide(id); forget(id); home(); }),
    c && btn('Overal verwijderen', () => { close(); saved.set(id, { del: true }); sync(); home(); }, { cls: 'danger' })].filter(Boolean));
}

let homeSign = null;
const signOf = () => { const c = cloud(); return JSON.stringify([c?.acc, c?.status, !!c?.pulled, c?.waiting, navigator.onLine, metas()[c?.acc]?.hidden, choice.get(), Object.entries(saved.all()).map(([id, x]) => [id, x.state.name, x.state.date, countText(x.state), !!x.state.jobKey, x.acc, x.dirty && 1, !!x.pend, x.gone, x.newer, x.del])]); };
/** Beginscherm opnieuw tekenen, alleen als dat openstaat en er iets anders is. */
function refreshHome() { if (homeSign !== null && document.querySelector('.home') && !location.hash && homeSign !== signOf()) home(); }

function home() {
  document.title = 'ShowFriend';
  // Al ingelogd bij EventFriend of NoteFriend in deze browser: niets vragen.
  if (!Object.keys(saved.all()).length && !choice.get() && account.session()) { choice.set('standaard'); sync(); }
  const c = cloud(), all = Object.entries(saved.all()).filter(([, x]) => !x.del), stray = all.filter(([, x]) => x.acc && x.acc !== c?.acc).map(([id]) => id);
  // Shows van een ander account niet laten zien; ben je uitgelogd, dan wel.
  const shows = all.filter(([id]) => !c || !stray.includes(id)).sort((a, b) => b[1].used - a[1].used);
  homeSign = signOf();
  const make = async () => go('s=' + await create(newShow()));
  if (!shows.length && !choice.get()) {
    return app.replaceChildren(h('div', { className: 'home' },
      h('header', {}, h('img', { src: 'icons/icon-192.png', alt: '' }), h('h1', { className: 'brand' }, 'ShowFriend')),
      h('p', { className: 'mut', style: 'margin-bottom:16px' }, 'Hoe wil je ShowFriend gebruiken? Je kunt dit later wijzigen bij het tandwiel.'),
      options(() => { choice.set('offline'); home(); }, () => loginForm(home), () => dbForm(home)), readyLine()));
  }
  const item = ([id, x]) => {
    const where = whereText(x, c), day = x.state.date && dayText(x.state.date + 'T12:00');
    return h('div', { className: 'item' },
      h('button', { className: 'open', type: 'button', onclick: () => go('s=' + id) }, h('span', {}, x.state.name),
        h('small', { className: 'mut', style: 'font-weight:400' }, [day, countText(x.state), x.state.jobKey && 'bij een klus'].filter(Boolean).join(' · '))),
      where && h('span', { className: 'where ' + where[1] }, where[0]),
      x.gone ? btn('Toch bewaren', () => { c?.revive(id); sync(); home(); }, { cls: 'small' }) : c && !x.acc && btn('Naar mijn account', () => toAccount(id), { cls: 'small' }),
      btn('', async () => {
        const n = change(x.state, Date.now(), (s) => { act.restart(s); s.name += ' (kopie)'; s.assist = false; s.jobKey = null; });
        await create(n, 'db' in x ? { db: x.db } : {}, !!x.acc); home(); toast('Kopie gemaakt');
      }, { ic: 'copy', cls: 'ic', title: `Kopie maken van ${x.state.name}` }),
      btn('', () => deleteShow(id, x), { ic: 'trash', cls: 'ic', title: `${x.state.name} verwijderen` }));
  };
  app.replaceChildren(h('div', { className: 'home' },
    h('header', {}, h('img', { src: 'icons/icon-192.png', alt: '' }), h('h1', { className: 'brand' }, 'ShowFriend'),
      h('span', { className: 'spacer' }), btn('', dbSettings, { ic: 'gear', cls: 'ic', title: 'Database en account' })),
    h('p', { className: 'mut' }, 'Klok, timers en draaiboek op elk scherm. Jij bedient ze.'),
    accountLine(c, stray) ?? '',
    h('div', { style: 'margin:18px 0 6px' }, btn('Nieuwe show', make, { ic: 'plus', cls: 'main' })),
    shows.map(item),
    !shows.length && h('p', { className: 'mut small', style: 'margin-top:14px' }, c ? 'Nieuwe shows komen in je account te staan.' : 'Een show blijft op dit apparaat staan. Bedienen vanaf een ander apparaat kan met een bedienlink.'), readyLine()));
}

// ---------- Vanuit een klus in EventFriend ----------
/** Nieuwe show, of de show die al bij deze klus hoort. */
async function openNew({ name, job, date }) {
  const make = async () => location.replace(base() + '#s=' + await create({ ...newShow(name || undefined), jobKey: job, date }));
  if (!job) return make();
  const acc = () => cloud()?.acc, list = () => Object.entries(saved.all()).filter(([, x]) => !x.del && !x.gone && (!x.acc || !acc() || x.acc === acc())).sort((a, b) => b[1].used - a[1].used);
  const find = () => list().find(([, x]) => x.state.jobKey === job);
  history.replaceState(null, '', base());
  home();
  let hit = find();
  if (!hit && cloud()) { // misschien op een ander apparaat gemaakt
    toast('Show bij deze klus zoeken…');
    await Promise.race([cloud().run(), new Promise((r) => setTimeout(r, 8000))]);
    hit = find();
    if (location.hash) return; // intussen zelf iets geopend
    home();
  }
  if (hit) {
    const [id, x] = hit, old = x.state.date, open = () => go('s=' + id);
    if (!date || !old || old === date || x.keepDate === date) return open();
    const d = dialog('Klus verplaatst?', h('p', { className: 'mut' }, `De klus staat op ${dayText(date + 'T12:00')}, deze show op ${dayText(old + 'T12:00')}. Tijden in het draaiboek veranderen niet.`), (close) => [
      btn(`${dayText(old + 'T12:00')} houden`, () => { saved.set(id, { keepDate: date }); close(); open(); }),
      btn(`${dayText(date + 'T12:00')} overnemen`, () => { edit(id, (c) => { c.date = date; }); close(); open(); }, { cls: 'main' })]);
    d.dataset.form = '1';
    return;
  }
  const free = list().filter(([, x]) => !x.state.jobKey), lost = cloud() && cloud().status !== 'ok';
  if (!free.length && !lost) return make();
  const d = dialog('Show bij deze klus', h('div', {},
    lost && h('p', { className: 'late', style: 'margin-bottom:10px' }, 'Je account is nu niet bereikbaar. Had je op een ander apparaat al een show bij deze klus, dan is die hier niet te zien.'),
    big('Nieuwe show', name || 'Leeg draaiboek', () => { d.close(); make(); }, true),
    free.length > 0 && h('p', { className: 'mut small', style: 'margin:14px 0 2px' }, 'Of koppel een show die je al hebt:'),
    h('div', { className: 'kieslijst' }, free.map(([id, x]) => h('button', { type: 'button', className: 'keus', onclick: () => {
      edit(id, (c) => { c.jobKey = job; if (!c.date) c.date = date; }); d.close(); go('s=' + id);
    } }, h('b', {}, x.state.name), h('span', {}, [x.state.date && dayText(x.state.date + 'T12:00'), countText(x.state)].filter(Boolean).join(' · ')))))),
  (close) => [btn('Annuleren', close)]);
}
/** Een show wijzigen die niet openstaat. */
function edit(id, fn) {
  const x = saved.get(id);
  saved.set(id, { state: change(x.state, Date.now(), fn), ...(x.acc ? { dirty: new Date().toISOString() } : {}) });
  if (x.acc) sync(1000);
}

// ---------- Zonder internet en als programma ----------
let install = null; // aanbod van de browser (Chrome en Edge)
const redraw = () => document.querySelector('.klaar')?.replaceWith(readyLine());
addEventListener('beforeinstallprompt', (e) => { e.preventDefault(); install = e; redraw(); });
addEventListener('appinstalled', () => { install = null; redraw(); });

/** Pas klaar als alles is opgeslagen; de service worker start pas daarna. */
const offlineReady = (async () => {
  if (!navigator.serviceWorker) return false;
  await navigator.serviceWorker.ready;
  return !!(await caches.match(new URL('app.js', base()).href)) && !!(await caches.match(new URL('index.html', base()).href));
})().catch(() => false);

function readyLine() {
  const el = h('div', { className: 'klaar' }), text = h('span', { className: 'small mut', role: 'status' });
  offlineReady.then((ok) => { if (ok) text.replaceChildren(h('i', { className: 'dot on' }), 'Klaar voor gebruik zonder internet'); });
  el.append(text);
  const phone = matchMedia('(pointer:coarse)').matches, ua = navigator.userAgent;
  const label = phone ? 'Op je beginscherm zetten' : 'Als programma op je laptop zetten';
  if (matchMedia('(display-mode: standalone)').matches || navigator.standalone) return el;
  if (install) el.append(btn(label, async () => { const e = install; install = null; await e.prompt(); redraw(); }, { ic: 'screen', cls: 'small' }));
  // Safari heeft geen knop hiervoor, wel een menu. Firefox op de Mac kan het niet.
  else if (/Safari\//.test(ua) && !/Chrom|CriOS|FxiOS|Edg|Android/.test(ua)) {
    el.append(btn(label, () => dialog(label, h('p', {}, phone ? 'Tik onderin op de deelknop en kies "Zet op beginscherm".' : 'Kies in de menubalk "Archief" en dan "Voeg toe aan Dock".')), { ic: 'screen', cls: 'small' }));
  }
  return el;
}

/**
 * Geopend vanuit EventFriend: de link geeft de verbinding mee. Zo'n link kan
 * ook van een ander komen, dus een andere verbinding nooit ongemerkt gebruiken.
 */
async function openLink() {
  const link = parseOpen(location.hash), NOTE = 'showfriend.koppeling', NO = 'showfriend.koppeling.nee';
  history.replaceState(null, '', base());
  if (!link) return home();
  let note = null;
  try { note = JSON.parse(localStorage.getItem(NOTE)); localStorage.removeItem(NOTE); } catch {}
  const next = () => (link.name === null ? home() : openNew(link));
  const { want } = link, now = choice.get(), id = JSON.stringify(want), may = mayUse(want, now, note, Date.now());
  if (may === 'yes') choice.set(want);
  if (may !== 'ask' || localStorage.getItem(NO) === id) return next();
  const nameOf = (c) => (c === 'standaard' ? 'de verbinding van EventFriend' : c?.host ? `de database ${c.host}` : c === 'offline' ? 'offline, alleen dit apparaat' : 'nog niets gekozen');
  home();
  let use = false;
  const d = dialog('Andere verbinding gebruiken?', h('div', {},
    h('p', {}, `De link waarmee je ShowFriend opende, gebruikt ${nameOf(want)}.`), h('p', { className: 'mut', style: 'margin:8px 0' }, `Nu ingesteld: ${nameOf(now)}.`),
    h('p', { className: 'mut small' }, 'Kies alleen "Gebruiken" als je dit zelf vanuit je eigen EventFriend opende. Wie de database beheert, kan meelezen met shows die je deelt. Het geldt voor nieuwe shows; bestaande shows veranderen niet.')),
  (close) => [btn('Niet gebruiken', close, { cls: want === 'standaard' ? '' : 'main' }), btn('Gebruiken', () => { use = true; close(); }, { cls: want === 'standaard' ? 'main' : '' })]);
  d.dataset.form = '1';
  d.addEventListener('close', () => {
    if (use) { choice.set(want); localStorage.removeItem(NO); } else if (location.hash === '') localStorage.setItem(NO, id);
    if (location.hash === '') next();
  });
}

// ---------- Bediening ----------
function control(id) {
  const rec = saved.get(id);
  if (!rec || rec.del) {
    history.replaceState(null, '', base());
    home();
    // Staat hij wel in je account, maar nog niet hier? Ophalen en dan openen.
    if (!rec) cloud()?.run().then(() => { if (!location.hash && saved.get(id) && !document.querySelector('dialog')) go('s=' + id); });
    return;
  }
  follow(rec, () => saved.get(id)); // een ander venster kan hem naar het account zetten
  awake(true);
  let s = rec.state, dragging = false;
  // Voorbereiden of Live. Een show met onderdelen begint bij Voorbereiden.
  let tab = rec.tab ?? (s.secs?.length && !s.begun ? 'prep' : 'live');
  const shut = new Set(rec.shut ?? []);
  let only = rec.only ?? ''; // wat je bij Voorbereiden ziet
  const setOnly = (v) => { only = v; saved.put(id, { only }); };
  // Net binnen met een bedienlink: pas bedienen als de show er is.
  const wait = h('div', { className: 'wait', style: 'position:fixed;z-index:5' }, h('b', { className: 'brand' }, 'ShowFriend'), h('p', {}, 'Show ophalen…'),
    h('p', { className: 'mut small' }, 'Laat de show op je andere apparaat even open staan.'), btn('Alle shows', () => go('')));
  // Shows in het account: het ondertekende bericht niet ook nog bewaren.
  const pack = (packet) => (rec.acc ? {} : { packet });
  let r, boss = !!rec.master;
  /**
   * Een ander apparaat ging los van dit apparaat verder, en die versie wint.
   * Stond het draaiboek van hier nog niet in het account, dan blijft het als
   * losse show bestaan. Stond het er wel, dan kiest de gebruiker later.
   */
  function keepOurs(state) {
    const x = saved.get(id), c = cloud();
    if (!x?.acc || !c || x.acc !== c.acc || !s.rev || !diverged(s, state)) return;
    const ours = toRecord(s), mine = printOf(ours, false);
    if (mine === printOf(toRecord(state), false)) return;
    if (x.dirty && mine !== x.base) { saved.set(id, { dirty: null }); fork(ours, x, Date.parse(x.dirty)); }
    else if (mine === x.base && Date.now() - c.pulled < 120_000) saved.set(id, { pend: ours });
  }
  room = new Room({
    id, role: 'ctl', keys: rec.keys, master: rec.master, offset: rec.offset ?? 0, live: liveFor(rec, standard), packet: usable(rec.packet, rec.state),
    onState(state, packet) {
      if (state.closed) { saved.remove(id); leave(); return problem('Deze show is op een ander apparaat van nieuwe links voorzien. Open de nieuwe bedienlink.'); }
      keepOurs(state);
      const lost = boss && !room.master; // een ander apparaat nam de bediening over
      boss = room.master;
      s = state; saved.put(id, { state, ...pack(packet), ...(lost ? { master: false, lost: true } : {}) }); wait.remove(); render();
      if (boss) keepLive();
    },
    onChange: () => status(), onOffset: (offset) => { saved.put(id, { offset }); openShow?.comp?.push(); },
    // Vinkje van de crew: alleen punten, nooit een timer.
    onTick(row, done) {
      const t = s.timers.find((x) => x.id === row);
      if (t && isTodo(t) && isDone(s, t) !== done) apply((c, now) => act.tick(c, now, row, done));
    },
  });
  r = room;
  // Eigen laatste stand is leidend zolang er niets nieuwers binnenkomt.
  r.ready.then(() => { if (rec.state.rev && (!r.state || r.state.rev < rec.state.rev)) return r.publish(rec.state).then(() => saved.put(id, pack(r.packet))); });

  const apply = (fn) => {
    const now = r.now();
    s = change(s, now, (c) => fn(c, now));
    const sent = r.publish(s); // kan het versienummer ophogen, dus vóór het bewaren
    saved.put(id, { state: s, ...(rec.acc ? { dirty: new Date().toISOString() } : {}) });
    render();
    sent.then(() => { if (r.state === s && !rec.acc) saved.put(id, { packet: r.packet }); });
    if (rec.acc) sync(5000);
    keepLive();
  };
  const on = (name, ...a) => () => apply((c, now) => act[name](c, now, ...a));

  // ---------- Noodkopie ----------
  let liveTimer, liveAt = 0, sending = Promise.resolve();
  /** Stand naar het account, hooguit elke 5 seconden; de laatste altijd. */
  function keepLive(wait = 300) {
    if (!rec.acc || (s.begun == null && !saved.get(id)?.lv)) return;
    clearTimeout(liveTimer);
    liveTimer = setTimeout(sendLive, Math.max(wait, liveAt + 5000 - Date.now()));
  }
  function sendLive() {
    clearTimeout(liveTimer); liveTimer = null;
    sending = sending.then(async () => {
      const c = cloud(), now = s, on = now.begun != null;
      if (!c || c.acc !== rec.acc) return;
      liveAt = Date.now();
      try {
        const out = await c.saveLive(id, on ? now : null, takeOf(now), () => r.now());
        if (out.lost) overtaken(out.lost.state); else if (out.at) saved.set(id, { lv: on });
      } catch (e) {
        if (openShow?.id === id && !liveTimer) keepLive(['offline', undefined].includes(e.status) ? 10_000 : 60_000);
      }
    });
  }
  /** Via het account gehoord dat een ander apparaat nu bedient. */
  function overtaken(state) {
    if (takeOf(state) <= takeOf(s) || room !== r) return;
    keepOurs(state);
    boss = r.master = false; r.state = s = state; r.packet = null; r.clock?.show(s, '', true);
    saved.put(id, { state, master: false, lost: true }); render(); r.hello();
  }
  /** Vanaf nu bedient dit apparaat. */
  function takeHere(from, shift, restart = false) {
    if (from !== s) keepOurs(from);
    s = takeOver(from, Date.now(), { by: DEVICE, shift, restart, rev: Math.max(s.rev, r.state?.rev ?? 0) });
    boss = r.master = true; r.offset = 0; r.samples = [];
    saved.put(id, { state: s, master: true, offset: 0, lost: null, lv: true, dirty: new Date().toISOString() });
    tab = s.begun != null ? 'live' : tab;
    render(); r.publish(s); r.hello(); keepLive(); sync(5000);
  }
  /** Liep deze show nog op een ander apparaat? */
  async function resume() {
    const c = cloud();
    if (!rec.acc || !c || c.acc !== rec.acc) return;
    let found;
    try { found = await c.readLive(id); } catch { return; }
    const live = found?.live, here = () => room === r;
    if (!here() || !live || !ahead(s, live.state) || Date.now() - Date.parse(live.at) > 12 * 3_600_000) return;
    const look = dialog('Even kijken…', h('p', { className: 'mut' }, 'Loopt deze show al op een ander apparaat?'), () => []);
    look.dataset.form = '1'; look.oncancel = (e) => e.preventDefault();
    // Kan er een ander antwoorden, geef die dan even de tijd.
    for (let n = 0, up = 0; here() && !r.ctlSeen && n < 32 && up < 14; n++) { await new Promise((ok) => setTimeout(ok, 250)); if (r.online) up++; }
    if (!here()) return;
    look.close();
    // Een kijkscherm kan een nog nieuwere stand hebben doorgegeven.
    const from = ahead(s, live.state) ? live.state : s, now = settle(from, r.now()), t = now.timers.find((x) => x.id === now.cur);
    const main = (d) => { d.dataset.form = '1'; d.querySelector('.main').focus(); };
    if (r.ctlSeen) {
      if (saved.get(id)?.lost) return; // staat al boven de show
      main(dialog('Deze show loopt al', h('p', { className: 'mut' }, 'Een ander apparaat bedient hem nu. Jij kunt meebedienen; de klok loopt gewoon door.'),
        (close) => [btn('Terug', () => { close(); go(''); }), btn('Meebedienen', () => { setTab('live'); close(); }, { cls: 'main' })]));
      return;
    }
    const start = async (restart) => {
      let shift = 0;
      try { shift = await c.claim(id, found, DEVICE); } catch { /* geen internet: dan zonder correctie */ }
      if (!here()) return;
      if (shift === null) return resume(); // een ander apparaat was net eerder
      takeHere(from, shift, restart);
      toast('Je bedient de show nu hier');
    };
    main(dialog('Deze show liep nog', h('div', {},
      h('p', {}, `Laatste stand van ${clockText(Date.parse(live.at))}: ${t ? `"${t.title || 'Timer'}" ${running(from) ? 'loopt' : 'staat stil'}` : 'geen timer'}. ${r.online ? 'Er is nu geen ander apparaat dat de show bedient.' : 'Er is geen live-verbinding, dus niet te zien of een ander apparaat hem nog bedient.'}`),
      h('p', { className: 'mut small', style: 'margin-top:8px' }, 'Loopt de show nog op je eerste laptop? Ga dan daar verder.')),
    (close) => [btn('Terug', () => { close(); go(''); }), h('span', { className: 'spacer' }), btn('Vanaf het begin', () => { close(); start(true); }), btn('Hier verdergaan', () => { close(); start(false); }, { cls: 'main' })]));
  }

  const notice = h('div', { className: 'notice', hidden: true, role: 'status' });
  /** Melding uit het account: nieuwere versie, of elders verwijderd. */
  function mark() {
    const x = saved.get(id), c = cloud(), run = running(s), kind = x?.lost ? 'lost' : !x || !c ? '' : x.gone ? 'gone' : x.pend ? 'pend' + run : '';
    if (notice.dataset.kind === kind) return;
    notice.dataset.kind = kind; notice.hidden = !kind;
    const small = (t, fn, cls = '') => btn(t, fn, { cls: 'small ' + cls });
    if (kind === 'lost') notice.replaceChildren(h('span', {}, 'Deze show wordt nu bediend vanaf een ander apparaat. Je ziet hier de stand van dat apparaat.'), small('Hier weer overnemen', () => takeHere(s, -r.offset)));
    else if (kind === 'gone') notice.replaceChildren(h('span', {}, 'Deze show is op een ander apparaat verwijderd. Hier blijft hij staan.'), small('Toch bewaren', () => { c.revive(id); sync(); mark(); }));
    else if (kind) {
      notice.replaceChildren(h('span', {}, 'In je account staat een andere versie van dit draaiboek.' + (run ? ' Overnemen kan als de klok stilstaat.' : '')),
        ...(run ? [] : [small('Overnemen', async () => { await c.takePending(id); sync(); mark(); }, 'main')]), small('Deze houden', async () => { await c.keepMine(id); sync(); mark(); toast('De andere versie staat als losse show in je lijst'); }));
    }
  }
  // Stream Deck: één keer ingesteld op dit apparaat, dan voor elke show die je opent.
  const comp = new Companion({
    snapshot: () => ({ state: s, now: r.now() }), onStatus: () => { status(); compChanged?.(); },
    onCommand: (fn) => { if (s.rev) apply(fn); },
  });
  let unlock = () => {};
  navigator.locks?.request(OPEN + id, { mode: 'shared' }, () => new Promise((done) => { unlock = done; }));
  openShow = {
    id, mark, comp, close: () => { comp.close(); unlock(); if (liveTimer) sendLive(); sync(); },
    /** Draaiboek uit het account overnemen; komt alleen als de show stilstaat. */
    take(record) { s = adopt(s, r.now(), record); saved.set(id, { state: s }); render(); r.publish(s); },
  };

  const pv = faceView(), name = h('button', { className: 'name', type: 'button', onclick: () => settings() }),
    net = h('span', { className: 'small mut net', role: 'status' }), tod = h('span', { className: 'num tod2' }), late = h('span'), list = h('div'), prep = h('div'), msgs = h('div'), log = h('div', { className: 'log' }),
    goBtn = h('button', { className: 'go main', type: 'button', onclick: on('toggle') }),
    clockBtn = btn('Huidige tijd', () => apply((c) => { c.view = c.view === 'clock' ? 'timer' : 'clock'; }), { cls: 'half', ic: 'clock' }),
    blackBtn = btn('Zwart beeld', () => apply((c) => { c.view = c.view === 'black' ? 'timer' : 'black'; }), { cls: 'half danger' });

  const free = h('input', { placeholder: 'Bericht voor de spreker', maxLength: 160, 'aria-label': 'Bericht voor de spreker' }),
    floor = h('input', { placeholder: 'Bericht voor de crew', maxLength: 300, 'aria-label': 'Bericht voor de crew' });
  const send = (input, fn) => (e) => { e.preventDefault(); const t = input.value.trim(); if (t) { fn(t); input.value = ''; } };

  // Snel een timer erbij, direct na de huidige.
  const qName = h('input', { placeholder: 'Snel een timer erbij', maxLength: 80, 'aria-label': 'Naam van de nieuwe timer' }), qMin = h('input', { className: 'm num', value: '5', inputMode: 'text', 'aria-label': 'Minuten' });
  const quick = h('form', {
    className: 'quick', onsubmit: (e) => {
      e.preventDefault();
      const dur = parseDur(qMin.value);
      if (!dur) { toast('Vul een tijd in, bijvoorbeeld 5 of 2:30.'); return qMin.focus(); }
      if (full()) return;
      apply((c, now) => act.insert(c, now, newTimer({ title: qName.value.trim() || 'Extra timer', dur })));
      qName.value = ''; qName.focus();
    },
  }, qName, qMin, btn('Timer', null, { type: 'submit', ic: 'plus', cls: 'main', title: 'Timer toevoegen na de huidige' }));
  const full = () => s.timers.length >= MAX && (toast(`Er passen ${MAX} regels in een show.`), true);
  const restartBtn = () => btn('Opnieuw beginnen', restart, { ic: 'reset', cls: 'small' });

  const tabs = Object.entries({ prep: 'Voorbereiden', live: 'Live' }).map(([k, l]) => h('button', { type: 'button', role: 'tab', id: 'tab-' + k, onclick: () => setTab(k) }, l));
  const liveEl = h('div', { className: 'cols', role: 'tabpanel', 'aria-labelledby': 'tab-live' },
    h('section', {}, h('div', { className: 'pv' }, pv.el),
      h('div', { className: 'keys' }, goBtn,
        btn('−1 min', on('add', -60_000)), btn('+1 min', on('add', 60_000)),
        btn('', on('step', -1), { ic: 'prev', title: 'Vorige timer' }), btn('', on('reset'), { ic: 'reset', title: 'Terug naar het begin van deze timer' }),
        btn('Volgende', on('step', 1), { ic: 'next', cls: 'half' }), clockBtn, blackBtn)),
    h('section', {}, h('div', { className: 'lb' }, 'DRAAIBOEK', late), quick, list, h('div', { style: 'margin-top:8px' }, restartBtn())),
    h('section', {}, h('div', { className: 'lb' }, 'OP HET SCHERM VAN DE SPREKER'),
      h('form', { className: 'say', onsubmit: send(free, (text) => apply((c) => { const m = { id: newId(), text, flash: false }; c.msgs.unshift(m); c.msgs = c.msgs.slice(0, 40); c.stage = m.id; })) }, free, btn('Toon', null, { type: 'submit' })),
      msgs, h('div', { className: 'lb', style: 'margin-top:14px' }, 'NAAR DE CREW'),
      h('form', { className: 'say', onsubmit: send(floor, (text) => apply((c, now) => act.say(c, now, text))) }, floor, btn('', null, { type: 'submit', ic: 'send', title: 'Versturen naar de crew' })), log));
  const prepEl = h('div', { className: 'prep', role: 'tabpanel', 'aria-labelledby': 'tab-prep' },
    h('div', { className: 'bar2' }, btn('Onderdeel', () => editSec(), { ic: 'plus', title: 'Onderdeel toevoegen' }),
      btn('Timer', () => edit(), { ic: 'clock', title: 'Timer toevoegen' }),
      btn('Importeren', () => importer(s, loadList), { ic: 'file', title: 'Draaiboek importeren uit Excel of CSV' }),
      btn('Afdrukken', () => printForm(() => s), { ic: 'print', title: 'Draaiboek op papier of als PDF' }), h('span', { className: 'spacer' }), restartBtn()), prep);

  app.replaceChildren(h('div', { className: 'ctl' },
    h('div', { className: 'top' },
      btn('', () => go(''), { ic: 'back', cls: 'ic', title: 'Alle shows' }), name, h('div', { className: 'tabs', role: 'tablist' }, tabs), net, h('span', { className: 'spacer' }), tod,
      btn('', () => settings(), { ic: 'gear', cls: 'ic', title: 'Instellingen van de show' }),
      btn('Tweede scherm', () => second(id, rec), { ic: 'screen', cls: 'txt', title: 'Klok op je tweede scherm' }),
      btn('Link delen', () => share(id, rec), { ic: 'share', cls: 'main txt', title: 'Link delen' })),
    notice, prepEl, liveEl));

  function setTab(k) { tab = k; saved.put(id, { tab }); scrollTo(0, 0); render(); }

  function restart() {
    const [ticks, label] = check('Ook alle afgevinkte punten weer openzetten', false);
    dialog('Opnieuw beginnen?', h('div', {}, h('p', { className: 'mut', style: 'margin-bottom:12px' }, 'Alle gelopen tijden en berichten naar de crew worden gewist. Je draaiboek blijft staan.'), label),
      (close) => [btn('Annuleren', close), btn('Opnieuw beginnen', () => { close(); apply((c) => act.restart(c, ticks.checked)); }, { cls: 'main' })]);
  }

  function status() {
    if (room !== r) return;
    const n = r.screens;
    // Zelf voor offline gekozen: dan is er niets mis en dus geen rode stip.
    net.replaceChildren(h('i', { className: `dot ${n ? 'on' : r.online || !r.live ? '' : 'off'}` }),
      n ? `${n} ${n === 1 ? 'scherm' : 'schermen'}` : 'Geen schermen', r.online || !r.live ? '' : { offline: ' · geen internet', blocked: ' · netwerk houdt links tegen', unreachable: ' · links niet bereikbaar' }[r.trouble ?? (navigator.onLine ? '' : 'offline')] ?? ' · verbinden…', comp.status === 'on' ? ' · Companion' : '');
    net.title = !r.live ? 'Deze show staat alleen op dit apparaat' : r.online ? 'Verbonden met internet' : 'Je tweede scherm werkt gewoon. Links wachten tot er weer verbinding is.' + (r.trouble === 'blocked' || r.trouble === 'unreachable' ? ' Probeer 4G of 5G, of een andere wifi.' : '');
  }

  function render() {
    if (room !== r) return;
    name.textContent = s.name;
    document.title = s.name + ' – ShowFriend';
    clockBtn.classList.toggle('on', s.view === 'clock'); clockBtn.setAttribute('aria-pressed', s.view === 'clock');
    blackBtn.classList.toggle('on', s.view === 'black'); blackBtn.setAttribute('aria-pressed', s.view === 'black');
    msgs.replaceChildren(...s.msgs.map((m) => h('div', { className: 'msg' },
      h('button', { className: 'open', type: 'button', title: 'Bericht wijzigen', onclick: () => editMsg(m) }, m.text),
      btn(s.stage === m.id ? 'Verberg' : 'Toon', () => apply((c) => { c.stage = c.stage === m.id ? null : m.id; }), { cls: 'show' + (s.stage === m.id ? ' main' : '') }))));
    tabs.forEach((t) => { const v = t.id === 'tab-' + tab; t.classList.toggle('on', v); t.setAttribute('aria-selected', String(v)); });
    prepEl.hidden = tab !== 'prep'; liveEl.hidden = tab !== 'live';
    log.replaceChildren(...[...s.crew].reverse().map((m) => h('div', {}, h('span', { className: 'mut num' }, clockText(m.at) + '  '), m.text)));
    if (!dragging) rows();
    status(); tick(); mark(); comp.push();
  }

  let drawn = [];
  const adders = new Map();

  /** Lijst opnieuw tekenen, maar waar je typt blijf je typen. */
  function rows() {
    const typing = document.activeElement;
    drawn = [];
    const p = plan(s, r.now()).planned;
    tab === 'prep' ? prepRows(p) : liveRows(p);
    if (typing !== document.activeElement && typing?.isConnected) typing.focus({ preventScroll: true });
  }

  const nameOf = (t) => t.title || (isTodo(t) ? 'Punt' : 'Timer');
  const tick1 = (t) => (done) => apply((c, now) => act.tick(c, now, t.id, done));
  const grip = (t, start) => (t.pin
    ? h('span', { className: 'grip fixed', title: 'Staat vast. Haal eerst de punaise eraf om te verslepen.', onclick: () => toast('Deze timer staat vast. Haal eerst de punaise eraf.') }, icon('grip'))
    : h('span', { className: 'grip', title: 'Versleep om te ordenen', onpointerdown: start }, icon('grip')));

  /** Punaise: zet een timer vast op zijn geplande begintijd. */
  function pinBtn(t, p) {
    const at = t.pin ? t.at : p[t.id] && clockText(p[t.id].s);
    return h('button', {
      type: 'button', className: 'ic pin' + (t.pin ? ' on' : ''), 'aria-pressed': String(!!t.pin), 'aria-label': `${nameOf(t)} vastzetten`,
      title: t.pin ? `Staat vast op ${at}. Klik om los te maken.` : at ? `Vastzetten op ${at}` : 'Vastzetten op een tijd',
      onclick: () => {
        if (!at) return edit(t, false, true);
        const old = structuredClone(s);
        apply((c, now) => act.pin(c, now, t.id));
        toast(t.pin ? `${nameOf(t)} schuift weer mee` : `${nameOf(t)} staat vast op ${at}`, 'Ongedaan', () => apply((c) => {
          c.begin = old.begin;
          const o = old.timers.find((x) => x.id === t.id), n = c.timers.find((x) => x.id === t.id);
          if (n) for (const k of ['pin', 'at', 'gap']) { if (o[k] == null) delete n[k]; else n[k] = o[k]; }
        }));
      },
    }, icon('pin'));
  }

  function prepRows(p) {
    const spots = [], out = [], timed = Object.keys(p).length > 0 || s.timers.some((t) => isTodo(t) && t.at);
    const view = viewOf(s, only, (v) => { setOnly(v); rows(); tick(); });
    if (view.chips) out.push(view.chips);
    for (const { sec, rows: list } of view.shown) {
      const sid = sec?.id ?? '', closed = shut.has(sid), els = [];
      if (sec) {
        const left = list.filter((t) => isDone(s, t)).length;
        const head = h('div', { className: 'sh' },
          h('button', { type: 'button', className: 'ic fold' + (closed ? ' shut' : ''), 'aria-expanded': String(!closed), title: closed ? 'Uitklappen' : 'Inklappen', onclick: () => { closed ? shut.delete(sid) : shut.add(sid); saved.put(id, { shut: [...shut] }); rows(); tick(); } }, icon('down')),
          h('i', { className: 'bol', style: `background:${sec.color}` }),
          h('button', { type: 'button', className: 'open', title: 'Onderdeel wijzigen', onclick: () => editSec(sec) }, h('b', {}, sec.name)),
          h('span', { className: 'mut small' }, list.length ? `${left} van ${list.length} klaar` : 'leeg'), h('span', { className: 'spacer' }), secSwitch(sec, list));
        els.push(head);
        spots.push({ el: head, sec: sid, before: list[0]?.id ?? null });
      }
      if (!closed) {
        list.forEach((t, i) => {
          const hint = roomHint(p[t.id]), when = timeCells(), todo = isTodo(t);
          const ck = tickBox(isDone(s, t), nameOf(t), tick1(t));
          const row = h('div', { className: 'row' }, grip(t, (e) => drag(e, row, spots, (x) => apply((c, now) => act.place(c, now, t.id, x.before, x.sec)))), ck,
            todo ? h('span', { className: 'pl num' + (t.at ? '' : ' none'), hidden: !t.at && !timed }, t.at || '') : when.planned,
            h('button', { className: 'open', type: 'button', title: 'Wijzigen', onclick: () => edit(t) }, h('b', {}, nameOf(t)),
              h('small', {}, [t.speaker, t.note, t.auto && !todo && 'daarna automatisch door'].filter(Boolean).join(' · '))),
            todo ? null : pinBtn(t, p),
            todo ? btn('klok', () => edit(t, true), { ic: 'plus', cls: 'chip', title: `Klok zetten op ${nameOf(t)}` })
              : h('button', { type: 'button', className: 'chip on num', title: 'Timer wijzigen', onclick: () => edit(t) }, icon('clock'), lenText(t)));
          drawn.push({ id: t.id, row, when: todo ? null : when, ck });
          if (hint) els.push(hint);
          els.push(row);
          spots.push({ el: row, id: t.id, sec: sid, before: list[i + 1]?.id ?? null });
        });
        els.push(adder(sid));
      }
      out.push(h('section', { className: 'sec' }, els));
    }
    prep.replaceChildren(...out);
  }

  /** Schakelaar per onderdeel: timers in Live, of alleen punten met een tijd. */
  function secSwitch(sec, list) {
    const on = list.some((t) => !isTodo(t));
    if (!on && !list.some((t) => t.at || t.was)) return null;
    return h('button', {
      type: 'button', role: 'switch', className: 'chip sw' + (on ? ' on' : ''), 'aria-checked': String(on), 'aria-label': `Timers voor ${sec.name}`,
      title: on ? 'Dit onderdeel staat met timers in Live. Klik om er punten van te maken.' : 'Dit onderdeel staat niet in Live. Klik om van de punten met een tijd timers te maken.',
      onclick: () => {
        if (on && running(s) && list.some((t) => t.id === s.cur)) return toast('Er loopt nu een timer uit dit onderdeel. Pauzeer die eerst.');
        const old = structuredClone(s);
        apply((c, now) => act.secTimers(c, now, sec.id, !on));
        toast(on ? `${sec.name} staat niet meer in Live` : `${sec.name} heeft nu timers in Live`, 'Ongedaan', () => apply((c) => { for (const k of ['timers', 'begin', 'cur', 'run', 'hist', 'begun']) c[k] = old[k]; }));
      },
    }, icon('clock'), on ? 'Timers aan' : 'Timers uit');
  }

  /** "Punt toevoegen": typen en Enter. Blijft bestaan, zodat je door kunt typen. */
  function adder(sid) {
    if (!adders.has(sid)) {
      const input = h('input', { placeholder: 'Punt toevoegen, dan Enter', maxLength: 120, 'aria-label': 'Punt toevoegen' });
      adders.set(sid, h('form', {
        className: 'adder', onsubmit: (e) => {
          e.preventDefault();
          const title = input.value.trim();
          if (!title || full()) return;
          input.value = '';
          apply((c, now) => act.save(c, now, newTodo({ title, sec: sid })));
          input.focus();
        },
      }, icon('plus'), input));
    }
    return adders.get(sid);
  }

  function liveRows(p) {
    const list0 = clocks(s), spots = [], out = [], shown = groups(s).filter((g) => g.rows.some((t) => !isTodo(t)));
    const point = (t) => {
      const ck = tickBox(isDone(s, t), nameOf(t), tick1(t));
      drawn.push({ id: t.id, ck });
      return h('div', { className: 'do' }, ck, h('span', {}, nameOf(t), t.speaker && h('span', { className: 'mut small' }, ' ' + t.speaker)));
    };
    for (const { sec, rows: rs } of shown) {
      if (sec && shown.length > 1) out.push(h('div', { className: 'lb sub' }, h('i', { className: 'bol', style: `background:${sec.color}` }), sec.name));
      let block = null;
      for (const t of rs) {
        if (isTodo(t)) { block ? block.append(point(t)) : out.push(point(t)); continue; }
        const n = list0.indexOf(t), when = timeCells(), hint = roomHint(p[t.id]);
        const row = h('div', { className: 'row' }, grip(t, (e) => drag(e, wrap, spots, (x) => apply((c) => act.move(c, t.id, x.n < n ? x.n + 1 : x.n)))), when.planned,
          h('button', { className: 'open', type: 'button', title: 'Timer wijzigen', onclick: () => edit(t) }, h('b', {}, nameOf(t)),
            h('small', {}, [t.speaker, t.auto && 'daarna automatisch door'].filter(Boolean).join(' · '))),
          h('span', { className: 'end' }, h('span', { className: 'len num' }, lenText(t)), when.expected), pinBtn(t, p),
          btn('', on('play', t.id), { ic: 'play', cls: 'ic', title: `${nameOf(t)} nu starten` }));
        const wrap = h('div', { className: 'blk' }, hint, row);
        drawn.push({ id: t.id, row, when });
        spots.push({ el: wrap, id: t.id, n });
        block = wrap;
        out.push(wrap);
      }
    }
    list.replaceChildren(...out);
    if (!list0.length) list.append(h('p', { className: 'mut' }, s.timers.length ? 'Nog geen timers. Voeg er hierboven een toe, of zet bij Voorbereiden een klok op een punt.' : 'Nog geen timers. Voeg er hierboven een toe.'));
  }

  /**
   * Slepen. [spots]: plekken waar iets achter kan komen; een streep laat zien
   * waar het terechtkomt. [drop] krijgt de plek waar het achter moet, of een
   * plek met n: -1 voor helemaal vooraan.
   */
  function drag(e, el, spots, drop) {
    e.preventDefault();
    dragging = true;
    el.classList.add('drag');
    const grip = e.currentTarget, box = (x) => { const b = x.getBoundingClientRect(); return { top: b.top + scrollY, bottom: b.bottom + scrollY, left: b.left, width: b.width }; };
    const me = spots.findIndex((x) => x.el === el), all = spots.map((x) => ({ ...x, ...box(x.el) }));
    const line = h('div', { className: 'drop-line' }), startY = e.clientY + scrollY, mine = all[me], middle = (mine.top + mine.bottom) / 2;
    document.body.append(line);
    grip.setPointerCapture(e.pointerId);
    let y = e.clientY, target = null;
    const move = () => {
      const dy = y + scrollY - startY, at = middle + dy;
      el.style.transform = `translateY(${dy}px)`;
      let k = -1;
      all.forEach((x, i) => { if (i !== me && (x.top + x.bottom) / 2 < at) k = i; });
      // Bij Voorbereiden kan het ook vóór de eerste regel zonder kop.
      const x = k < 0 ? { ...all[0], bottom: all[0].top - 7, before: all[0].id ?? all[0].before ?? null, n: -1 } : all[k];
      const same = k === me - 1 && (me === 0 || all[k].sec === mine.sec);
      target = same ? null : x.before === mine.id ? { ...x, before: mine.before } : x;
      Object.assign(line.style, { top: x.bottom + 2 + 'px', left: x.left + 'px', width: x.width + 'px', opacity: same ? 0 : 1 });
    };
    const track = (ev) => { y = ev.clientY; move(); };
    // Vanzelf schuiven bij de boven- en onderrand.
    const edge = setInterval(() => { const v = y < 90 ? -12 : y > innerHeight - 70 ? 12 : 0; if (v) { scrollBy(0, v); move(); } }, 16);
    const end = (ev) => {
      clearInterval(edge);
      grip.removeEventListener('pointermove', track);
      line.remove();
      dragging = false;
      if (ev.type === 'pointerup' && target) drop(target); else render();
    };
    grip.addEventListener('pointermove', track);
    grip.addEventListener('pointerup', end, { once: true });
    grip.addEventListener('pointercancel', end, { once: true });
  }

  function loadList(data, append) {
    const old = structuredClone(s), n = data.rows.length;
    setOnly('');
    apply((c, now) => act.load(c, now, data, append));
    toast(`${n} ${n === 1 ? 'regel' : 'regels'} ingelezen`, 'Ongedaan', () => apply((c) => {
      for (const k of ['timers', 'secs', 'begin', 'cur', 'run', 'begun', 'hist', 'view', 'stage', 'crew']) c[k] = old[k] ?? (k === 'secs' ? [] : old[k]);
    }));
  }

  let wasRunning, wasPaused;
  function tick() {
    if (room !== r) return;
    const now = r.now(), e = settle(s, now), p = plan(s, now), run = running(e), has = !!e.hist[e.cur] && !run;
    pv.draw(s, now);
    const c = clockText(now, true);
    if (tod.textContent !== c) tod.textContent = c;
    if (run !== wasRunning || has !== wasPaused) {
      wasRunning = run; wasPaused = has;
      goBtn.replaceChildren(icon(run ? 'pause' : 'play'), h('span', {}, run ? 'Pauze' : has ? 'Verder' : 'Start'));
    }
    for (const d of drawn) {
      const t = e.timers.find((x) => x.id === d.id);
      if (!t) continue;
      const cur = d.id === e.cur, done = isDone(e, t);
      d.ck?.set(done);
      if (d.row) { d.row.classList.toggle('cur', cur); d.row.classList.toggle('run', cur && run); d.row.classList.toggle('done', done && !cur); }
      d.when?.draw(p, d.id);
    }
    const m = p.late == null ? 0 : Math.trunc(p.late / 60_000);
    late.className = m > 0 ? 'late' : m < 0 ? 'early' : '';
    const lt = p.late == null ? '' : m > 0 ? `loopt ${mins(m)} uit` : m < 0 ? `${mins(-m)} voor` : 'op schema';
    if (late.textContent !== lt) late.textContent = lt;
  }

  /** Regel toevoegen of wijzigen. [clock]: van een punt een timer maken. */
  function edit(t, clock, fix) {
    const here = viewOf(s, only).shown.at(-1)?.sec?.id;
    const x = t ?? newTimer({ sec: here ?? '' }), err = h('p', { className: 'err small', role: 'alert' });
    const title = h('input', { value: x.title, maxLength: 120 }), speaker = h('input', { value: x.speaker, maxLength: 80 }), note = h('textarea', { value: x.note, rows: 2, maxLength: 500 });
    const mode = pick(clock ? 'down' : x.mode, [['down', 'Aftellen'], ['until', 'Aftellen tot een tijdstip'], ['up', 'Optellen'], ['clock', 'Huidige tijd'], ['todo', 'Geen klok, alleen afvinken']]);
    const sec = pick(x.sec ?? '', [['', 'Geen onderdeel'], ...(s.secs ?? []).map((y) => [y.id, y.name])]);
    const dur = h('input', { value: durText(x.dur), inputMode: 'text' }), until = h('input', { type: 'time', value: x.until }), at = h('input', { type: 'time', value: x.pin || isTodo(x) ? x.at ?? '' : '' });
    const tod = pick(x.tod ?? '', [['', 'Zoals de show'], ['hm', '14:30'], ['hms', '14:30:05']]);
    const [auto, autoL] = check('Daarna automatisch door naar de volgende', x.auto);
    const durF = field('Tijd (minuten, of min:sec)', dur), untilF = field('Tot', until), whoF = field('Spreker', speaker), atF = field('', at), todF = field('Knop "Huidige tijd" toont', tod);
    let was = x.mode;
    const sync = () => {
      const m = mode.value, todo = m === 'todo';
      durF.hidden = !['down', 'up'].includes(m); untilF.hidden = m !== 'until'; autoL.hidden = todo || m === 'clock'; todF.hidden = todo;
      whoF.firstChild.textContent = todo ? 'Wie of wat (bijvoorbeeld Licht)' : 'Spreker';
      atF.firstChild.textContent = todo ? 'Tijd (mag leeg)' : 'Vaste begintijd (leeg: schuift mee)';
      // De tijd van een punt is geen punaise, en andersom.
      if ((was === 'todo') !== todo) at.value = todo ? clockAt(x.id) : '';
      was = m;
    };
    const clockAt = (tid) => { const p = plan(s, r.now()).planned[tid]; return p ? clockText(p.s) : ''; };
    mode.onchange = sync; sync();
    const save = () => {
      const ms = parseDur(dur.value), m = mode.value, todo = m === 'todo';
      if (!title.value.trim() && todo) { err.textContent = 'Vul een naam in.'; return title.focus(); }
      if (!durF.hidden && (ms == null || (!ms && m === 'down'))) { err.textContent = 'Vul een tijd in, bijvoorbeeld 20 of 12:30.'; return dur.focus(); }
      if (!untilF.hidden && !until.value) { err.textContent = 'Vul een tijdstip in.'; return until.focus(); }
      if (!t && full()) return;
      const n = { ...x, title: title.value.trim(), speaker: speaker.value.trim(), note: note.value.trim(), sec: sec.value, mode: m, dur: ms ?? x.dur, until: until.value || x.until, tod: tod.value, at: at.value, pin: !todo && !!at.value, auto: auto.checked && !todo && m !== 'clock' };
      if (n.pin) delete n.gap;
      if (!viewOf(s, only).shown.some((g) => (g.sec?.id ?? '') === n.sec)) setOnly('');
      apply((c, now) => act.save(c, now, n));
      d.close();
    };
    const form = h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Naam', title),
      h('div', { className: 'two' }, whoF, s.secs?.length ? field('Onderdeel', sec) : null, field('Soort', mode), durF, untilF, atF, todF), autoL, field('Notitie (ook te zien voor de crew)', note), err, h('button', { type: 'submit', hidden: true }));
    const d = dialog(!t ? 'Timer toevoegen' : isTodo(t) && !clock ? 'Punt wijzigen' : isTodo(t) ? 'Klok op dit punt' : 'Timer wijzigen', form, (close) => [
      t && btn('Verwijderen', () => {
        close();
        const at = s.timers.findIndex((y) => y.id === t.id);
        apply((c, now) => act.remove(c, now, t.id));
        toast(isTodo(t) ? 'Punt verwijderd' : 'Timer verwijderd', 'Ongedaan', () => apply((c) => { if (!c.timers.some((y) => y.id === t.id)) c.timers.splice(at, 0, t); }));
      }, { cls: 'danger' }), h('span', { className: 'spacer' }), btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
    if (!t) title.focus();
    if (clock) { dur.focus(); dur.select(); }
    if (fix) { err.textContent = 'Er is nog geen begintijd. Vul bij "Vaste begintijd" in hoe laat dit begint.'; at.focus(); }
  }

  function editSec(x) {
    const cur = x ?? newSec('', s.secs?.length ?? 0), name = h('input', { value: cur.name, maxLength: 60, placeholder: 'bijvoorbeeld Opbouw' }), err = h('p', { className: 'err small', role: 'alert' });
    let color = cur.color;
    const dots = h('div', { className: 'dots', role: 'group', 'aria-label': 'Kleur' }, COLORS.map((c, i) => h('button', { type: 'button', className: c === color ? 'on' : '', style: `background:${c}`, 'aria-label': `Kleur ${i + 1}`, onclick: (e) => { color = c; dots.querySelectorAll('button').forEach((b) => b.classList.toggle('on', b === e.currentTarget)); } })));
    const save = () => {
      if (!name.value.trim()) { err.textContent = 'Vul een naam in.'; return name.focus(); }
      if (!x) setOnly('');
      apply((c, now) => act.saveSec(c, now, { ...cur, name: name.value.trim(), color }));
      d.close();
    };
    const shift = (n) => () => apply((c, now) => act.moveSec(c, now, cur.id, n));
    const d = dialog(x ? 'Onderdeel wijzigen' : 'Onderdeel toevoegen', h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Naam', name), dots,
      x && s.secs.length > 1 && h('div', { className: 'bar2' }, btn('Omhoog', shift(-1)), btn('Omlaag', shift(1))), err), (close) => [
      x && btn('Verwijderen', () => { close(); dropSec(x); }, { cls: 'danger' }), h('span', { className: 'spacer' }), btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
    if (!x) name.focus();
  }

  function dropSec(x) {
    const n = s.timers.filter((t) => t.sec === x.id).length;
    const run = (rows) => {
      const old = structuredClone({ timers: s.timers, secs: s.secs });
      apply((c, now) => act.removeSec(c, now, x.id, rows));
      toast('Onderdeel verwijderd', 'Ongedaan', () => apply((c) => Object.assign(c, old)));
    };
    if (!n) return run(false);
    dialog(`"${x.name}" verwijderen?`, h('p', { className: 'mut' }, `Er ${n === 1 ? 'staat 1 regel' : `staan ${n} regels`} in dit onderdeel.`), (close) => [
      btn('Annuleren', close), btn('Ook de regels', () => { close(); run(true); }, { cls: 'danger' }), btn('Regels bewaren', () => { close(); run(false); }, { cls: 'main' })]);
  }

  function editMsg(m) {
    const text = h('input', { value: m.text, maxLength: 160 }), [flash, flashL] = check('Laten knipperen', m.flash);
    const save = () => { const v = text.value.trim(); if (v) apply((c) => { const y = c.msgs.find((q) => q.id === m.id); if (y) { y.text = v; y.flash = flash.checked; } }); d.close(); };
    const d = dialog('Bericht', h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Tekst', text), flashL), (close) => [
      btn('Verwijderen', () => { close(); apply((c) => { c.msgs = c.msgs.filter((q) => q.id !== m.id); if (c.stage === m.id) c.stage = null; }); }, { cls: 'danger' }),
      h('span', { className: 'spacer' }), btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
  }

  function settings() {
    const err = h('p', { className: 'err small', role: 'alert' }), n = h('input', { value: s.name, maxLength: 80 }), b = h('input', { type: 'time', value: s.begin }),
      warn = h('input', { value: durText(s.warn) }), crit = h('input', { value: durText(s.crit) }), day = h('input', { type: 'date', value: s.date ?? '' }),
      [assist, assistL] = check('Mijn chatbot mag deze show lezen', s.assist === true), [linked, linkedL] = check('Hoort bij een klus in EventFriend', true), bot = s.assist === true || (rec.acc && localStorage.getItem(ASSIST) === '1'),
      big = pick((s.v ?? 1) >= 2 ? s.big : 'hm', [['hm', '14:30 (zonder seconden)'], ['hms', '14:30:05 (met seconden)']]),
      corner = pick(s.clock === true ? 'hm' : s.clock || '', [['', 'Niet tonen'], ['hm', '14:30'], ['hms', '14:30:05']]);
    const save = () => {
      const w = parseDur(warn.value), k = parseDur(crit.value);
      if (w == null || k == null) { err.textContent = 'Vul tijden in als 2 of 0:30.'; return; }
      apply((c) => { c.name = n.value.trim() || c.name; c.begin = b.value; c.date = day.value; c.assist = assist.checked; if (!linked.checked) c.jobKey = null; c.warn = w; c.crit = k; c.big = big.value; c.clock = corner.value; });
      d.close();
    };
    const d = dialog('Instellingen van de show', h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Naam', n), h('div', { className: 'two' }, field('Datum (mag leeg)', day), field('Geplande begintijd', b)),
      field('Knop "Huidige tijd" toont (per timer aan te passen)', big), field('Kleine klok in de hoek', corner),
      h('div', { className: 'two' }, field('Oranje vanaf (min:sec)', warn), field('Rood vanaf (min:sec)', crit)),
      s.jobKey && linkedL,
      bot && h('div', {}, assistL, h('p', { className: 'mut small', style: 'margin:-6px 0 10px' }, 'Dit is een afspraak met je chatbot, geen slot. Mag hij lezen, dan gaan namen, tijden en notities uit dit draaiboek naar de diensten die je chatbot gebruikt.')), err, h('button', { type: 'submit', hidden: true })),
    (close) => [btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
  }

  control.keys = (e) => {
    if (e.ctrlKey || e.metaKey || e.altKey || e.repeat || !s.rev || tab !== 'live' || document.querySelector('dialog') || /INPUT|TEXTAREA|SELECT/.test(e.target.tagName)) return;
    const f = { ' ': on('toggle'), ArrowRight: on('step', 1), ArrowLeft: on('step', -1), '+': on('add', 60_000), '=': on('add', 60_000), '-': on('add', -60_000), k: () => clockBtn.click(), z: () => blackBtn.click() }[e.key];
    if (!f || (e.key === ' ' && e.target.tagName === 'BUTTON')) return;
    e.preventDefault(); f();
  };
  if (!s.rev) app.append(wait);
  render();
  comp.use(compSaved());
  ticker = setInterval(tick, 100);
  resume();
}
addEventListener('keydown', (e) => { if (location.hash.startsWith('#s=')) control.keys?.(e); });

/** Losse klok voor een extra scherm aan deze computer; werkt zonder internet. */
async function second(id, rec) {
  const url = base() + '#k=' + (room?.clock?.id ?? (await clockKeys(rec.keys)).id) + packDb(rec);
  // Meteen openen (anders houdt de browser het venster tegen), dan pas verplaatsen.
  const w = open(url, 'showfriend-' + id, 'popup,width=960,height=540');
  if (!w) return toast('De browser hield het venster tegen. Sta pop-ups toe voor deze pagina.');
  if (!window.getScreenDetails) return toast('Sleep het venster naar je tweede scherm en dubbelklik erop.');
  try {
    const d = await window.getScreenDetails(), o = d.screens.find((x) => x !== d.currentScreen);
    if (!o) return toast('Geen tweede scherm gevonden. Zet je beeldscherm op "uitbreiden".');
    w.moveTo(o.availLeft, o.availTop); w.resizeTo(o.availWidth, o.availHeight); w.focus();
    toast('Dubbelklik op de klok voor schermvullend.');
  } catch { toast('Sleep het venster naar je tweede scherm en dubbelklik erop.'); }
}

// ---------- Afdrukken ----------
/** Kiezen wat er op papier komt. read(): de show zoals hij nu is. */
function printForm(read) {
  const list = parts(read()), full = list.filter((p) => p.count), boxes = list.map((p) => {
    const [i, el] = check(p.name, p.count > 0);
    i.disabled = !p.count; i.addEventListener('change', draw);
    el.append(h('span', { className: 'mut small' }, !p.count ? 'leeg' : p.count === 1 ? '1 regel' : `${p.count} regels`));
    return { id: p.id, i, el };
  });
  const [dur, durEl] = check('Duur', true), [who, whoEl] = check('Wie', true), [note, noteEl] = check('Notities', true);
  const why = h('p', { className: 'err small', role: 'status' }), all = (on) => () => { for (const b of boxes) if (!b.i.disabled) b.i.checked = on; draw(); };
  const ids = () => boxes.filter((b) => b.i.checked).map((b) => b.id);
  const go1 = btn('Afdrukken', () => {
    const s = read(), out = lists(s, { ids: ids(), dur: dur.checked, who: who.checked, note: note.checked }, Date.now());
    d.close();
    if (!out.length) return toast('Deze onderdelen zijn intussen leeg of verwijderd.');
    paper(s, out);
  }, { cls: 'main', ic: 'print' });
  function draw() {
    go1.disabled = !ids().length;
    why.textContent = !full.length ? 'Er staan nog geen regels in dit draaiboek.' : go1.disabled ? 'Kies minstens één onderdeel om af te drukken.' : '';
  }
  const d = dialog('Draaiboek afdrukken', h('div', {},
    h('div', { className: 'lb' }, 'ONDERDELEN', h('span', { className: 'spacer' }), btn('Alles', all(true), { cls: 'chip' }), btn('Niets', all(false), { cls: 'chip' })),
    h('div', { className: 'pick' }, boxes.map((b) => b.el)),
    h('div', { className: 'lb' }, 'OP ELKE REGEL'), h('div', { className: 'clk' }, durEl, whoEl, noteEl),
    h('p', { className: 'mut small' }, 'Elk onderdeel begint op een nieuw blad. Kies in het afdrukvenster je printer of "Bewaar als PDF".'),
    running(read()) && h('p', { className: 'hint', style: 'margin-top:10px' }, 'De show loopt. Zolang het afdrukvenster openstaat, kun je hier misschien niet bedienen.'), why),
  (close) => [btn('Annuleren', close), go1]);
  d.dataset.form = '1';
  draw();
}

/**
 * Bladen maken en het afdrukvenster openen. Zelf over bladen verdelen, want niet
 * elke browser zet kopjes en bladnummers op elk vel.
 */
function paper(s, out) {
  document.querySelector('.paper')?.remove();
  const root = h('div', { className: 'paper', 'aria-hidden': 'true' }), sub = subtitle(s), sheets = [], now = new Date();
  document.body.append(root);
  for (const { name, rows, cols } of out) {
    let body, table, more = false;
    const sheet = () => {
      const nr = h('span');
      table = h('tbody');
      body = h('div', { className: 'in' }, h('table', {}, h('thead', {}, h('tr', {}, cols.todo && h('th', { className: 'b' }), cols.time && h('th', { className: 't' }, 'Tijd'), cols.dur && h('th', { className: 'd' }, 'Duur'), h('th', {}, 'Wat'), cols.who && h('th', { className: 'w' }, 'Wie'))), table));
      root.append(h('section', {}, h('h1', {}, s.name), sub && h('p', { className: 's' }, sub), h('h2', {}, name, more && h('small', {}, ' vervolg')), body,
        h('footer', {}, h('span', {}, `Afgedrukt op ${now.toLocaleDateString('nl-NL')} om ${clockText(+now)}`), nr)));
      sheets.push(nr); more = true;
    };
    sheet();
    for (const r of rows) {
      const tr = h('tr', {}, cols.todo && h('td', { className: 'b' }, r.todo && h('i')), cols.time && h('td', { className: 't' }, r.time), cols.dur && h('td', { className: 'd' }, r.dur),
        h('td', {}, h('b', {}, r.title), r.note && h('div', { className: 'n' }, r.note)), cols.who && h('td', { className: 'w' }, r.who));
      table.append(tr);
      if (body.scrollHeight > body.clientHeight && table.children.length > 1) { tr.remove(); sheet(); table.append(tr); }
    }
  }
  sheets.forEach((el, i) => { el.textContent = `${i + 1} van ${sheets.length}`; });
  // De naam van het tabblad wordt de naam van de PDF.
  const title = document.title;
  document.title = `${s.name} - draaiboek`;
  addEventListener('afterprint', () => { document.title = title; setTimeout(() => root.remove(), 60_000); }, { once: true }); // op een iPhone komt dit te vroeg
  print();
}

/** Draaiboek inlezen in drie stappen: bestand, kolommen, controle. */
function importer(show, done) {
  const REMEMBER = 'showfriend.import2';
  let file = '', sheets = [], sheet = 0, head = -1, map = [], pair = null, gaps = true, fix = {}, off = new Set(), points = null, info = null, picked = new Set(), joined = null;
  const ALL = -1; // alle bladen samen
  const body = h('div'), foot = h('div', { className: 'foot' });
  const d = dialog('Draaiboek importeren', body, () => []);
  d.classList.add('wide');
  d.dataset.form = '1'; // niet per ongeluk sluiten met een klik ernaast
  d.querySelector('.foot').replaceWith(foot);
  const screen = (title, parts, buttons) => {
    d.querySelector('h2').textContent = title;
    body.replaceChildren(...parts.flat().filter(Boolean)); foot.replaceChildren(...buttons.flat().filter(Boolean)); d.scrollTop = 0;
  };
  const rows = () => (sheet === ALL ? (joined ??= combine(sheets, picked)) : sheets[sheet].rows);
  const recall = () => { try { return JSON.parse(localStorage.getItem(REMEMBER)) ?? {}; } catch { return {}; } };
  const key = () => (head < 0 || sheet === ALL ? null : rows()[head].map((x) => x.toLowerCase()).join('|'));

  function guess(keepHead) {
    if (!keepHead) head = findHeader(rows());
    const old = key() && recall()[key()];
    map = Array.isArray(old) && old.length === rows()[0].length ? [...old] : guessColumns(rows(), head);
    pair = guessPair(rows(), head, map); fix = {}; off = new Set(); points = null;
  }

  function pick(message) {
    const err = h('p', { className: 'err', role: 'alert' }, message ?? '');
    const load = async (get) => {
      err.textContent = '';
      try {
        sheets = (await get()).filter((x) => x.rows.length);
        if (!sheets.length) throw new Error('Hier staan geen gegevens in.');
        info = overview(sheets); picked = new Set(info.use.flatMap((x, i) => (x ? [i] : []))); joined = null;
        sheet = info.join ? ALL : Math.max(0, info.use.indexOf(true)); guess(); columns();
      } catch (e) { console.warn(e); err.textContent = /^(Dit|Hier|In dit)/.test(e.message) ? e.message : 'Dit bestand kan niet worden gelezen. Sla het op als .xlsx of CSV, of plak de tabel hieronder.'; }
    };
    const open = (f) => f && load(async () => { file = f.name; if (f.size > 30e6) throw new Error('Dit bestand is te groot.'); return readFile(f.name, await f.arrayBuffer()); });
    const input = h('input', { type: 'file', accept: '.xlsx,.xlsm,.csv,.tsv,.txt', hidden: true, onchange: () => open(input.files[0]) });
    const area = h('textarea', { rows: 5, placeholder: 'Kopieer de cellen in Excel of Google Spreadsheets en plak ze hier', 'aria-label': 'Geplakte cellen' });
    const usePaste = () => { if (area.value.trim()) load(async () => { file = 'Geplakt'; return [{ name: 'Geplakt', rows: parseCsv(area.value) }]; }); else err.textContent = 'Plak eerst de cellen in het vak.'; };
    const drop = h('div', { className: 'drop' }, icon('file'), h('b', {}, 'Sleep je draaiboek hierheen'), h('span', { className: 'mut small' }, 'Excel (.xlsx) of CSV. Het bestand blijft op dit apparaat.'), btn('Bestand kiezen', () => input.click(), { cls: 'main' }), input);
    d.ondragover = (e) => { e.preventDefault(); drop.classList.add('over'); };
    d.ondragleave = () => drop.classList.remove('over');
    d.ondrop = (e) => { e.preventDefault(); drop.classList.remove('over'); if (drop.isConnected) open(e.dataTransfer.files[0]); };
    screen('1. Draaiboek kiezen', [drop, h('p', { className: 'mut small', style: 'margin:14px 0 6px' }, 'Of plak de tabel:'), area, err], [btn('Annuleren', () => d.close()), btn('Geplakte tabel gebruiken', usePaste)]);
  }

  const choose = (options, value, onchange, label) => h('select', { 'aria-label': label, onchange: (e) => onchange(e.target.value) }, options.map(([v, l]) => h('option', { value: v, selected: String(v) === String(value) }, l)));

  function columns() {
    const all = rows(), err = h('p', { className: 'err small', role: 'alert' });
    const set = (c, v) => {
      // Elk soort één keer, behalve notities.
      if (v !== 'skip' && v !== 'note') map = map.map((m) => (m === v ? 'skip' : m));
      map[c] = v; fix = {}; off = new Set(); points = null; pair = guessPair(all, head, map); columns();
    };
    const next = () => {
      if (!map.includes('title')) { err.textContent = 'Kies in welke kolom de naam of titel staat.'; return; }
      if (key()) { const m = recall(); m[key()] = map; localStorage.setItem(REMEMBER, JSON.stringify(Object.fromEntries(Object.entries(m).slice(-20)))); }
      check();
    };
    const show = all.slice(Math.max(0, head), Math.max(0, head) + 7);
    screen('2. Wat staat waar?', [
      h('p', { className: 'mut small' }, `${file} · ${all.length} rijen`),
      h('div', { className: 'two', style: 'margin-top:10px' },
        info.many && field('Blad', choose([[ALL, sheets.length > 1 ? 'Meerdere bladen samen' : 'Alle tabellen op het blad'], ...sheets.map((x, i) => [i, x.name])], sheet, (v) => { sheet = +v; guess(); columns(); }, 'Blad')),
        sheet !== ALL && field('Kopjes staan op', choose([[-1, 'Geen kopjes'], ...all.slice(0, 20).map((r, i) => [i, `Rij ${i + 1}: ${r.filter(Boolean).join(', ').slice(0, 40) || '(leeg)'}`])], head, (v) => { head = +v; guess(true); columns(); }, 'Rij met kopjes'))),
      sheet === ALL && sheets.length > 1 && h('div', { className: 'clk' }, h('p', { className: 'mut small' }, 'Welke bladen horen bij deze show? Elk blad wordt een onderdeel.'),
        sheets.map((x, i) => tick2(x.name, picked.has(i), (v) => { if (!v && picked.size < 2) return columns(); v ? picked.add(i) : picked.delete(i); joined = null; guess(); columns(); }))),
      h('div', { className: 'tbl' }, h('table', {},
        h('thead', {}, h('tr', {}, map.map((m, c) => h('th', { className: m === 'skip' ? 'skip' : '' }, choose(Object.entries(FIELDS), m, (v) => set(c, v), `Kolom ${c + 1}`))))),
        h('tbody', {}, show.map((r, i) => h('tr', { className: head >= 0 && i === 0 ? 'head' : '' }, r.map((x, c) => h('td', { className: map[c] === 'skip' ? 'skip' : '' }, x.length > 60 ? x.slice(0, 60) + '…' : x))))))),
      err,
    ], [btn('Terug', () => pick()), btn('Verder', next, { cls: 'main' })]);
  }

  function check() {
    const make = (p) => build(rows(), head, map, { pair: pair ?? 'ms', gaps, fix, off, points: p });
    points ??= new Set(suggestPoints(make(new Set())));
    const list = make(points), used = list.filter((x) => ['item', 'gap', 'todo'].includes(x.kind)), items = used.filter((x) => x.kind !== 'todo'), todos = used.length - items.length;
    const missing = items.filter((x) => x.dur == null), odd = items.filter((x) => x.warn && x.dur != null), first = items[0]?.start, last = items.at(-1);
    // Onderdelen waar een tijd bij staat: die kun je ook als punten inlezen.
    const timed = sections(make(new Set()).filter((x) => x.kind === 'item'));
    const minutes = h('input', { inputMode: 'text', value: '10', style: 'width:90px', 'aria-label': 'Minuten' });
    const len = (x) => {
      if (x.kind !== 'item') return x.kind === 'gap' ? durText(x.dur * 1000) : '';
      if (x.dur != null && fix[x.row] == null) return h('button', { type: 'button', className: 'plain num', title: 'Duur wijzigen', onclick: () => { fix[x.row] = x.dur; check(); } }, durText(x.dur * 1000));
      const i = h('input', { className: 'num', value: x.dur == null ? '' : durText(x.dur * 1000), placeholder: 'min', 'aria-label': `Duur van ${x.title || 'onderdeel'}`, onchange: () => { const v = parseDur(i.value); if (v) { fix[x.row] = v / 1000; } else if (!i.value.trim()) delete fix[x.row]; check(); } });
      return i;
    };
    const why = { todo: 'Punt om af te vinken', head: 'Wordt een onderdeel', off: 'Weggelaten' };
    const line = (x) => {
      const planned = x.start == null ? '' : hm(x.start) + (x.kind !== 'todo' && x.dur ? '–' + hm(x.start + x.dur) : '');
      const side = x.kind === 'gap' ? null : x.kind === 'off'
        ? btn('', () => { off.delete(x.row); check(); }, { ic: 'plus', cls: 'ic', title: `${x.title || 'Rij'} toevoegen` })
        : btn('', () => { off.add(x.row); check(); }, { ic: 'trash', cls: 'ic', title: `${x.title || 'Rij'} weglaten` });
      return h('tr', { className: `k-${x.kind}${x.warn && x.kind === 'item' ? ' odd' : ''}` }, h('td', { className: 'num' }, planned), h('td', {}, x.title || '(geen titel)', x.speaker && h('small', {}, x.speaker), map.includes('sec') && x.sec && h('small', {}, x.sec)), h('td', {}, len(x)), h('td', { className: 'why' }, x.warn && x.kind === 'item' ? x.warn : why[x.kind] ?? x.how), h('td', {}, side));
    };
    const finish = (append) => {
      const secs = sections(used).filter(Boolean).map((n, i) => newSec(n, i + (append ? show.secs?.length ?? 0 : 0))), idOf = Object.fromEntries(secs.map((x) => [x.name, x.id]));
      const out = used.map((x) => {
        const base = { title: x.title, speaker: x.speaker, note: x.note, sec: idOf[x.sec] ?? '' };
        if (x.kind === 'todo') return newTodo({ ...base, at: x.start == null ? '' : hm(x.start) });
        // Overlapt het in het bestand, dan blijft de tijd uit het bestand staan.
        return newTimer({ ...base, dur: x.dur * 1000, ...(x.clash ? { pin: true, at: hm(x.start) } : x.free ? { gap: x.free * 1000 } : {}) });
      });
      d.close();
      done({ rows: out, secs, begin: first == null ? (append ? null : '') : hm(first) }, append);
    };
    const room = MAX - (show.timers?.length ?? 0), can = used.length && !missing.length;
    const from = first == null ? '' : ` · ${hm(first)} tot ${last.dur == null ? '?' : hm(last.start + last.dur)}`;
    screen('3. Klopt dit?', [
      h('p', { className: 'mut small' }, [items.length && `${items.length} ${items.length === 1 ? 'timer' : 'timers'}`, todos && `${todos} ${todos === 1 ? 'punt' : 'punten'}`].filter(Boolean).join(' · ') || 'Geen regels', from, odd.length ? ` · ${odd.length} om naar te kijken` : ''),
      h('div', { style: 'margin-top:10px' },
        timed.length > 0 && h('div', { className: 'clk' }, h('b', {}, 'Welke onderdelen krijgen timers in Live?'), h('p', { className: 'mut small' }, 'De rest wordt punten met hun tijd erbij. Die zie je bij Voorbereiden en op het crewscherm. Later aanpassen kan ook.'),
          timed.map((n) => tick2(n || (timed.length > 1 ? 'Zonder onderdeel' : 'Regels met een tijd'), !points.has(n), (v) => { v ? points.delete(n) : points.add(n); check(); }))),
        map.includes('start') && items.length > 1 && tick2('Gaten opvullen met een timer "Wissel"', gaps, (v) => { gaps = v; check(); }),
        pair && field('Een duur als 1:30 betekent', choose([['hm', '1 uur en 30 minuten'], ['ms', '1 minuut en 30 seconden']], pair, (v) => { pair = v; check(); }, 'Betekenis van de duur')),
        missing.length > 0 && h('div', { className: 'fill' }, h('span', { className: 'late' }, `${missing.length} zonder duur. Overal`), minutes, h('span', {}, 'minuten'),
          btn('Invullen', () => { const v = parseDur(minutes.value); if (v) { for (const x of missing) fix[x.row] = v / 1000; check(); } }))),
      h('div', { className: 'tbl list' }, h('table', {}, h('thead', {}, h('tr', { className: 'head' }, ['Gepland', 'Naam', 'Duur', '', ''].map((x) => h('td', {}, x)))), h('tbody', {}, list.map(line)))),
      used.length > MAX && h('p', { className: 'err' }, `Er passen ${MAX} regels in een show. Laat rijen weg of splits het bestand.`),
      show.run.start != null && h('p', { className: 'late small' }, 'Er loopt nu een timer. Bij "Draaiboek vervangen" stopt die.'),
    ], [btn('Terug', columns), show.timers.length > 0 && btn('Achteraan toevoegen', () => finish(true), { disabled: !can || used.length > room }), btn('Draaiboek vervangen', () => finish(false), { cls: 'main', disabled: !can || used.length > MAX })]);
  }
  pick();
}
function tick2(label, checked, fn) { const [i, l] = check(label, checked); i.onchange = () => fn(i.checked); return l; }

// ---------- Companion ----------
const COMP = 'showfriend.companion';
const compSaved = () => { try { return JSON.parse(localStorage.getItem(COMP)); } catch { return null; } };
let compChanged = null; // venster bijwerken als de verbinding verandert

/** Bedienen vanaf een Stream Deck, via de ShowFriend-module in Companion. */
function companionForm(id, rec) {
  const comp = openShow?.comp, now = compSaved(), fox = /Firefox\//.test(navigator.userAgent);
  if (!comp) return;
  const code = h('input', { value: now ? showCode(now.code) : '', placeholder: 'ABCD-2345', maxLength: 12, autocomplete: 'off', spellcheck: false, className: 'num', style: 'text-transform:uppercase' }),
    host = h('input', { value: now?.host ?? '', placeholder: 'leeg = deze computer', autocomplete: 'off', spellcheck: false, inputMode: 'decimal' }), port = h('input', { value: String(now?.port ?? PORT), inputMode: 'numeric', maxLength: 5 }),
    line = h('p', { className: 'small', role: 'status', style: 'margin:4px 0 12px' }), err = h('p', { className: 'err small', role: 'alert' });
  const WORDS = {
    off: 'Niet verbonden.', on: 'Verbonden met Companion.', busy: 'Zoeken… Vraagt je browser of ShowFriend mag verbinden met apps op dit apparaat? Kies dan Toestaan.',
    code: 'De code klopt niet. Hij staat in Companion bij de ShowFriend-module. Na vaak proberen moet je een minuut wachten.',
    taken: 'Een ander venster van ShowFriend gebruikt Companion nu. Klik op Verbinden om hem hier te gebruiken.',
    none: 'Companion is niet gevonden. Staat hij aan, met de ShowFriend-module op "Op deze computer"? Heb je eerder op Blokkeren geklikt, sta het dan alsnog toe via het icoon links in de adresbalk. ShowFriend blijft zoeken.',
    denied: fox ? 'Firefox staat een ander adres op je netwerk niet toe. Laat dat vak leeg, of gebruik Chrome, Edge of de verbinding via internet.' : 'Je browser staat dit adres niet toe. Gebruik het IP-adres van de computer met Companion.',
  };
  const connect = () => {
    err.textContent = '';
    const c = cleanCode(code.value), p = Number(port.value), to = host.value.trim();
    if (c.length < 6) { err.textContent = 'Vul de code uit Companion in.'; return code.focus(); }
    if (!(p >= 1024 && p <= 65535) || (to && !/^[\w.-]{1,100}$/.test(to))) { err.textContent = `Vul een IP-adres in, zoals 192.168.1.20, en een poort zoals ${PORT}.`; return; }
    const cfg = { code: c, port: p, host: to };
    localStorage.setItem(COMP, JSON.stringify(cfg)); comp.use(cfg);
  };
  const off = btn('Loskoppelen', () => { localStorage.removeItem(COMP); comp.use(null); }), live = liveFor(rec, standard);
  const draw = () => { line.replaceChildren(h('i', { className: 'dot ' + (comp.status === 'on' ? 'on' : ['off', 'busy'].includes(comp.status) ? '' : 'off') }), WORDS[comp.status === 'none' && fox && comp.cfg?.host ? 'denied' : comp.status]); off.hidden = comp.status === 'off'; };
  const d = dialog('Companion', h('div', {},
    h('p', { className: 'mut small', style: 'margin-bottom:14px' }, 'Bedien je shows vanaf een Stream Deck. Daarvoor zet je eerst de ShowFriend-module in Companion.'),
    h('form', { onsubmit: (e) => { e.preventDefault(); connect(); } }, h('b', {}, 'Op deze computer'), h('p', { className: 'mut small', style: 'margin:2px 0 10px' }, 'Werkt ook zonder internet, voor elke show die je op dit apparaat opent.'),
      field('Code uit Companion', code), line, err, h('div', { className: 'bar2' }, btn('Verbinden', null, { type: 'submit', cls: 'main' }), off),
      h('details', { open: !!now?.host, style: 'margin-bottom:14px' }, h('summary', { className: 'small', style: 'cursor:pointer;padding:6px 0' }, 'Andere computer in je netwerk'),
        h('p', { className: 'mut small', style: 'margin:4px 0 10px' }, fox ? 'Dit kan niet in Firefox. Open ShowFriend in Chrome of Edge, of gebruik de verbinding via internet.' : 'Zet dit in Companion eerst aan bij de module. Gebruik het niet op een openbaar netwerk.'),
        h('div', { className: 'two' }, field('IP-adres', host), field('Poort', port)))),
    live && h('div', { className: 'share' }, h('b', {}, 'Via internet'), h('p', { className: 'mut small' }, 'Voor Companion op een andere computer. Kies in de module "Ergens anders, via internet" en plak daar deze link. Wie hem heeft, kan alles bedienen.'),
      h('div', { className: 'r' }, btn('Link kopiëren', async () => { const link = base() + '#b=' + packKeys(rec.keys) + packDb(rec); try { await navigator.clipboard.writeText(link); toast('Link gekopieerd'); } catch { prompt('Kopieer deze link:', link); } }, { ic: 'copy' })))));
  d.dataset.form = '1';
  compChanged = draw; d.addEventListener('close', () => { if (compChanged === draw) compChanged = null; });
  draw();
}

async function share(id, rec) {
  if (rec.db === null) {
    const d = dialog('Link delen', h('p', { className: 'mut' }, 'Deze show staat alleen op dit apparaat. Een tweede scherm aan deze computer werkt gewoon. Voor een link naar een ander apparaat '
      + (choice.get() === 'standaard' || validDb(choice.get()) ? 'zet je hier links aan voor deze show.' : 'koppel je een eigen database, of log je in met je EventFriend-account.')),
      (close) => [btn('Sluiten', close), btn('Companion', () => { close(); companionForm(id, rec); }), choice.get() !== 'standaard' && !validDb(choice.get()) && btn('Ik heb al een account', () => {
        d.close();
        const on = () => { saved.set(id, { db: undefined }); route(); toast('Je kunt nu links delen'); };
        if (account.session()) { choice.set('standaard'); on(); } else loginForm(on, true);
      }), choice.get() === 'standaard' ? btn('Links aanzetten', () => { d.close(); saved.set(id, { db: undefined }); route(); toast('Je kunt nu links delen'); }, { cls: 'main' }) : btn(validDb(choice.get()) ? 'Links aanzetten' : 'Eigen database toevoegen', () => {
        d.close();
        // Al een database gekoppeld voor nieuwe shows? Dan kan deze show er zo bij.
        const db = validDb(choice.get()), join = () => { route(); toast('Je kunt nu links delen'); };
        if (db) { saved.set(id, { db }); join(); } else dbForm(join);
      }, { cls: 'main' })].filter(Boolean));
    return;
  }
  const db = packDb(rec);
  const secret = await crewSecret(rec.keys), clock = await clockKeys(rec.keys);
  const block = (title, text, link) => {
    const q = h('div', { className: 'qr', hidden: true });
    return h('div', { className: 'share' }, h('b', {}, title), h('p', { className: 'mut small' }, text), h('div', { className: 'r' },
      btn('Kopiëren', async () => { try { await navigator.clipboard.writeText(link); toast('Link gekopieerd'); } catch { prompt('Kopieer deze link:', link); } }, { ic: 'copy', cls: 'main' }),
      navigator.share && matchMedia('(pointer:coarse)').matches && btn('Versturen', () => navigator.share({ url: link }).catch(() => {}), { ic: 'share' }),
      btn('QR-code', () => { try { if (!q.firstChild) q.innerHTML = qrSvg(link); q.hidden = !q.hidden; } catch { toast('Deze link is te lang voor een QR-code. Kopieer hem.'); } }), btn('Openen', () => open(link, '_blank', 'noopener'))), q);
  };
  const d = dialog('Link delen', h('div', {},
    block('Klok', 'Voor het scherm van de spreker. Laat alleen de klok en je bericht zien.', base() + '#k=' + clock.id + db),
    block('Crew', 'Klok, draaiboek, jouw berichten en taken. Kan punten afvinken, maar de show niet bedienen.', base() + '#c=' + id + '.' + secret + db),
    block('Bedienen', 'Voor je eigen telefoon of laptop. Wie deze link heeft, kan alles bedienen. Deel hem dus niet.', base() + '#b=' + packKeys(rec.keys) + db),
    h('div', { className: 'share' }, h('b', {}, 'Companion'), h('p', { className: 'mut small' }, 'Bedien je shows vanaf een Stream Deck, ook zonder internet.'),
      h('div', { className: 'r' }, btn(openShow?.comp.status === 'on' ? 'Verbonden' : 'Instellen', () => { d.close(); companionForm(id, rec); }))),
    h('div', { className: 'share' }, h('b', {}, 'Links intrekken'), h('p', { className: 'mut small' }, 'De oude links stoppen, ook op je eigen andere apparaten. Daarna deel je nieuwe.'),
      h('div', { className: 'r' }, btn('Nieuwe links maken', () => { d.close(); ask('Links intrekken?', 'Alle schermen die nu meekijken stoppen.', 'Intrekken', renew); }, { cls: 'danger' })))));
  async function renew() {
    const old = room, state = old.state ?? rec.state;
    const next = await create(state, 'db' in rec ? { db: rec.db } : {}, !!rec.acc);
    await old.publish({ ...state, rev: state.rev + 1, closed: true });
    await new Promise((r) => setTimeout(r, 300));
    if (rec.acc) { saved.set(id, { del: true }); sync(); } else saved.remove(id);
    go('s=' + next);
    toast('Nieuwe links zijn klaar');
  }
}

// ---------- Kijkschermen ----------
/** Waarom een vinkje niet is verwerkt. */
const LOST = {
  alone: 'Niet aangekomen: de bediening antwoordt niet. Staat de show daar open, kijk dan of dat apparaat internet heeft.',
  unsure: 'Je vinkje is niet bevestigd. Kijk of de show op de laptop openstaat en ververs ShowFriend daar. Vink het daarna opnieuw af.',
  refused: 'Je vinkje is ontvangen, maar niet verwerkt. Herlaad deze pagina en probeer het opnieuw.',
  late: 'Niet aangekomen, er was te lang geen verbinding. Vink het opnieuw af.',
};
function watch(id, role, secret, rec) {
  if (!/^[\w-]{22}$/.test(id) || (secret != null && !/^[\w-]{22}$/.test(secret))) return problem('Deze link klopt niet. Vraag om een nieuwe.');
  const key = 'showfriend.kijk.' + id;
  let s = null, packet = null;
  try { packet = JSON.parse(localStorage.getItem(key)); } catch {}
  const wait = h('div', { className: 'wait' }, h('b', { className: 'brand' }, 'ShowFriend'), h('p', {}, LINK.busy[1]), h('p', { className: 'mut small', style: 'max-width:440px' }));
  const view = role === 'stage' ? stage(wait) : crew(wait, id, !!secret);
  awake(true);
  room = new Room({
    id, role, live: liveFor(rec, standard), packet, secret,
    onState(state, p) {
      if (state.only && role !== 'stage') { leave(); return problem('Deze link is alleen voor de klok. Vraag om de crewlink.'); }
      s = state;
      try { localStorage.setItem(key, JSON.stringify(p)); } catch {}
      if (s.closed) { localStorage.removeItem(key); leave(); return problem('Deze link is ingetrokken.'); }
      document.title = s.name + ' – ShowFriend';
      wait.hidden = true;
      view.state(s);
      view.tick(s, room.now());
    },
    onChange: () => link(),
    onLost(row, why) {
      toast(LOST[why], 'Sluiten', () => {});
      if (s) view.state(s);
    },
  });
  const r = room;
  /** Verbinding tonen, ook op het scherm dat nog wacht. */
  function link() {
    if (room !== r) return;
    const [, big, more] = LINK[r.link], [, p, q] = wait.children;
    if (p.textContent !== big) { p.textContent = big; q.textContent = more; }
    view.net(r);
  }
  link();
  let n = 0;
  ticker = setInterval(() => {
    if (room !== r) return;
    if (s) view.tick(s, r.now());
    if (++n % 10 === 0) link();
  }, 100);
}

function stage(wait) {
  const f = faceView(), net = h('span', { className: 'small mut' });
  const full = () => { document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen?.().catch(() => {}); awake(true); };
  const out = h('div', { className: 'out', ondblclick: full }, f.el, wait, h('div', { className: 'tools' }, btn('Schermvullend', full, { ic: 'full', cls: 'main' }), net));
  let idle;
  const wake = () => { out.classList.remove('idle'); clearTimeout(idle); idle = setTimeout(() => out.classList.add('idle'), 3500); };
  out.addEventListener('pointermove', wake); out.addEventListener('pointerdown', wake); wake();
  app.replaceChildren(out);
  return {
    state() {}, tick: (s, now) => f.draw(s, now),
    net: (r) => { const l = LINK[r.link][0], t = l[0].toUpperCase() + l.slice(1) + (r.link === 'ok' ? '' : '. De klok loopt door.'); if (net.textContent !== t) net.textContent = t; },
  };
}

/** Crewscherm: nu en straks links, taken rechts. [can]: mag punten afvinken. */
function crew(wait, id, can) {
  const f = faceView(), title = h('b', { className: 'nm' }), net = h('span', { className: 'small mut' }), news = h('div'), next = h('div', { className: 'next' }), todo = h('div'), list = h('div'), older = h('div', { className: 'log' }), tod = h('span', { className: 'num' });
  const todoBox = h('section', {}, h('div', { className: 'lb' }, 'TE DOEN'), todo), listBox = h('section', {}, h('div', { className: 'lb' }, 'DRAAIBOEK'), list), views = h('div'), KEY = 'showfriend.filter.' + id, VIEW = 'showfriend.beeld.' + id;
  let view = null, seen = localStorage.getItem(VIEW) ?? '', last, first = true, cells = {}, show = null, filter = localStorage.getItem(KEY) ?? '';
  app.replaceChildren(h('div', { className: 'crew' }, h('div', { className: 'ctop' }, title, net, h('span', { className: 'spacer' }), tod),
    news, h('div', { className: 'two2' }, h('section', { className: 'nu' }, h('div', { className: 'pv' }, f.el), next, older),
      h('div', {}, views, todoBox, listBox))), wait);
  wait.style.position = 'fixed';

  /** Vinkje versturen. Pas echt klaar als de bediening het heeft verwerkt. */
  function ask1(t, done) { room?.ask(t.id, done); draw(show); }

  const pointRow = (s, t) => {
    const wait = room?.asks.get(t.id), done = wait ? wait.done : isDone(s, t), ck = tickBox(done, t.title, (v) => ask1(t, v));
    ck.disabled = !can;
    ck.classList.toggle('busy', !!wait);
    return h('div', { className: 'row' + (done ? ' done' : '') }, ck, h('div', { className: 'txt' }, h('b', {}, t.title), h('small', {}, [t.at, t.speaker, wait && (room.linked ? 'wordt verstuurd…' : 'wacht op verbinding')].filter(Boolean).join(' · ')), t.note && h('div', { className: 'note small' }, t.note)));
  };
  const headRow = (g) => g.sec && h('div', { className: 'lb sub' }, h('i', { className: 'bol', style: `background:${g.sec.color}` }), g.sec.name);

  function draw(s) {
    view = viewOf(s, seen, (v) => { seen = v; localStorage.setItem(VIEW, v); draw(s); });
    views.replaceChildren(...(view.chips ? [view.chips] : []));
    todos(s);
    plan1(s);
  }

  function todos(s) {
    // Bij Show staan de punten in het draaiboek zelf, onder hun timer.
    const mine = view.shown.map((g) => ({ ...g, rows: g.rows.filter(isTodo) })), all = view.use === 'show' ? [] : mine.flatMap((g) => g.rows);
    const who = [...new Set(all.map((t) => t.speaker).filter(Boolean))].slice(0, 12);
    todoBox.hidden = !all.length;
    const use = who.includes(filter) ? filter : '';
    const chip = (v, l) => h('button', { type: 'button', className: 'chip' + (v === use ? ' on' : ''), 'aria-pressed': String(v === use), onclick: () => { filter = v; localStorage.setItem(KEY, v); todos(s); } }, l);
    const gs = mine.map((g) => ({ ...g, rows: g.rows.filter((t) => !use || t.speaker === use) })).filter((g) => g.rows.length);
    todo.replaceChildren(...(who.length > 1 ? [h('div', { className: 'flt' }, chip('', 'Iedereen'), who.map((w) => chip(w, w)))] : []),
      ...gs.flatMap((g) => [headRow(g), ...g.rows.map((t) => pointRow(s, t))]).filter(Boolean));
  }

  /** Het draaiboek met de timers; bij Show ook met de punten ertussen. */
  function plan1(s) {
    cells = {};
    const gs = view.shown.filter((g) => view.live.includes(g)), mix = view.use === 'show';
    listBox.hidden = !gs.length;
    list.replaceChildren(...gs.flatMap((g) => [gs.length > 1 && headRow(g), ...g.rows.filter((t) => mix || !isTodo(t)).map((t) => {
      if (isTodo(t)) { const el = pointRow(s, t); el.classList.add('sub1'); return el; }
      const when = timeCells();
      const row = h('div', { className: 'row' }, when.planned, h('div', { className: 'txt' }, h('b', {}, t.title || 'Timer'), t.speaker && h('div', { className: 'mut small' }, t.speaker), t.note && h('div', { className: 'note small' }, t.note)),
        h('span', { className: 'end' }, h('span', { className: 'len num' }, t.mode === 'clock' ? '' : lenText(t)), when.expected));
      cells[t.id] = { row, when };
      return row;
    })]).filter(Boolean));
  }

  return {
    state(s) {
      show = s;
      for (const [k, w] of room?.asks ?? []) { const t = s.timers.find((x) => x.id === k); if (!t || isDone(s, t) === w.done) room.asks.delete(k); }
      title.textContent = s.name;
      const m = s.crew.at(-1);
      if (m?.id !== last) {
        news.replaceChildren(...(m ? [h('div', { className: 'new' + (first ? '' : ' fresh'), role: 'alert' }, h('small', {}, `Bericht van ${clockText(m.at)}`), m.text)] : []));
        if (m && !first) navigator.vibrate?.([200, 100, 200]);
        last = m?.id;
      }
      first = false;
      const rest = s.crew.slice(0, -1).reverse();
      older.replaceChildren(...(rest.length ? [h('p', { className: 'lb' }, 'EERDERE BERICHTEN')] : []), ...rest.map((x) => h('div', {}, h('span', { className: 'mut num' }, clockText(x.at) + '  '), x.text)));
      draw(s);
    },
    tick(s, now) {
      f.draw({ ...s, stage: null, view: s.view === 'black' ? 'timer' : s.view }, now);
      const e = settle(s, now), p = plan(s, now), c = clockText(now, true), cs = clocks(e), n = cs[cs.findIndex((t) => t.id === e.cur) + 1];
      if (tod.textContent !== c) tod.textContent = c;
      const nt = !cs.length ? '' : n ? `Straks: ${n.title || 'volgende timer'}${p.start[n.id] ? ', ' + clockText(p.start[n.id]) : ''}` : 'Dit is de laatste';
      next.hidden = !nt;
      if (next.textContent !== nt) next.textContent = nt;
      for (const t of cs) {
        const x = cells[t.id];
        if (!x) continue;
        x.row.classList.toggle('cur', t.id === e.cur); x.row.classList.toggle('run', t.id === e.cur && running(e)); x.row.classList.toggle('done', t.id !== e.cur && isDone(e, t));
        x.when.draw(p, t.id);
      }
    },
    net(r) {
      const l = r.link, sign = l + r.linked;
      if (net.dataset.l === sign) return;
      net.dataset.l = sign;
      net.replaceChildren(h('i', { className: 'dot ' + (l === 'ok' ? 'on' : l === 'busy' ? '' : 'off') }), LINK[l][0]);
      if (show && r.asks.size) draw(show);
    },
  };
}

function problem(text) {
  app.replaceChildren(h('div', { className: 'home' }, h('h1', { className: 'brand' }, 'ShowFriend'), h('p', { style: 'margin:14px 0' }, text), btn('Naar mijn shows', () => go(''))));
}

// ---------- Route ----------
async function route() {
  leave();
  if (location.hash.startsWith('#open=')) return openLink();
  const k = location.hash.slice(1, 2);
  let v, rec = {};
  try {
    v = decodeURIComponent(location.hash.slice(3));
    if ('kvcb'.includes(k) && location.hash[2] === '=') ({ show: v, rec } = unpackDb(v));
  } catch { return problem('Deze link klopt niet. Vraag om een nieuwe.'); }
  if (location.hash.startsWith('#nieuw=')) {
    const link = parseNew(location.hash);
    return link ? openNew(link) : problem('Deze link klopt niet. Open ShowFriend opnieuw vanuit je klus.');
  }
  if (k === 'k') return watch(v, 'stage', undefined, rec);
  if (k === 'v') return watch(v, 'crew', undefined, rec); // links van vóór de crewlink: alleen kijken
  if (k === 'c') { const [id, secret] = v.split('.'); return watch(id, 'crew', secret ?? '', rec); }
  if (k === 's') return control(v);
  if (k === 'b') {
    try {
      const keys = await unpackKeys(v), old = saved.get(keys.id);
      if (!old) saved.put(keys.id, { keys, master: false, offset: 0, state: { ...newShow('Show laden…'), rev: 0 }, ...rec });
      // De geheime sleutel meteen uit de adresbalk halen.
      return location.replace(base() + '#s=' + keys.id);
    } catch { return problem('Deze bedienlink klopt niet. Kopieer hem opnieuw.'); }
  }
  home();
}
addEventListener('hashchange', route);

// Keuze van de presentatiepagina (?gebruik=offline, inloggen of database). Wie de
// standaardverbinding al gebruikt, houdt die.
const wish = new URLSearchParams(location.search).get('gebruik');
if (wish) history.replaceState(null, '', base() + location.hash);
if (wish === 'offline' && choice.get() !== 'standaard') choice.set('offline');
route();
if (wish === 'database' && !location.hash && !validDb(choice.get()) && choice.get() !== 'standaard') dbForm(home);
if (wish === 'inloggen' && !location.hash && !account.session()) loginForm(home, true);
sync();

// ---------- Nieuwe versie ----------
// Een telefoon kan de crewlink dagen open hebben staan. Daarom kijkt ShowFriend
// ook tussendoor of er een nieuwe versie is, en ververst op een rustig moment.
if ('serviceWorker' in navigator) {
  const sw = navigator.serviceWorker, opened = Date.now();
  let before = !!sw.controller, newer = false, touched = 0, looked = Date.now(), reg = null;
  const calm = () => {
    if (document.querySelector('dialog') || /INPUT|TEXTAREA|SELECT/.test(document.activeElement?.tagName)) return false;
    if (Date.now() - opened < 10_000) return !room?.asks.size; // net geopend: merk je niet
    if (!room) return true; // beginscherm
    // De crew: niet terwijl iemand bezig is of een vinkje onderweg is. Een
    // klok op het podium en de bediening blijven staan tot je ze zelf opent.
    return room.role === 'crew' && !room.asks.size && Date.now() - touched > 20_000;
  };
  const renew = () => { if (newer && calm()) { newer = false; location.reload(); } };
  const look = () => { if (reg && Date.now() - looked > 10 * 60_000) { looked = Date.now(); reg.update().catch(() => {}); } };
  addEventListener('pointerdown', () => { touched = Date.now(); }, true);
  sw.addEventListener('controllerchange', () => {
    if (!before) { before = true; return; } // allereerste bezoek
    newer = true; renew();
    if (newer && room?.role === 'ctl') toast('Er is een nieuwe versie van ShowFriend.', 'Verversen', () => location.reload());
  });
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') { if (room?.role === 'crew') touched = 0; renew(); look(); } });
  setInterval(() => { renew(); look(); }, 15_000);
  sw.register('offline_sw.js').then((r) => { reg = r; }).catch((e) => console.warn('Offline niet beschikbaar', e));
}
