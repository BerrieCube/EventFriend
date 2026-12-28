// ShowFriend: via welke database (Supabase) een show wordt gedeeld.
//
// Per show, in het veld db:
// - geen veld: de standaardverbinding uit config.js. Zo zijn alle shows en
//   links van vóór deze keuze; die veranderen niet.
// - null: offline, alleen op dit apparaat (met tweede scherm).
// - { host, key }: een eigen database. Die gaat mee in de gedeelde links.

const LOCAL = /^(localhost|127\.0\.0\.1)(:\d{1,5})?$/;
const HOST = /^(?=.{4,120}$)([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$/;
const KEY = /^[\w.-]{16,400}$/;

/** Van wat iemand plakt (ook het dashboard-adres) naar de servernaam, of null. */
export function parseHost(text) {
  const t = text.trim();
  if (/^[a-z]{20}$/.test(t)) return t + '.supabase.co';
  let u;
  try { u = new URL(t.includes('://') ? t : (LOCAL.test(t) ? 'http://' : 'https://') + t); } catch { return null; }
  if (u.username || u.password) return null;
  if (u.hostname === 'supabase.com' || u.hostname.endsWith('.supabase.com')) {
    const ref = u.pathname.match(/\/project\/([a-z]{20})(\/|$)/)?.[1];
    return ref ? ref + '.supabase.co' : null;
  }
  if (LOCAL.test(u.host)) return u.host;
  return u.protocol === 'https:' && !u.port && HOST.test(u.host) ? u.host : null;
}

/** De geheime sleutel geeft toegang tot alles en mag nooit in een link. */
export function isSecret(key) {
  const k = key.trim();
  if (k.startsWith('sb_secret_')) return true;
  try {
    return JSON.parse(atob(k.split('.')[1].replaceAll('-', '+').replaceAll('_', '/'))).role === 'service_role';
  } catch { return false; }
}

/** Geldige { host, key }, of null. */
export function validDb(db) {
  const { host, key } = db ?? {};
  return typeof host === 'string' && typeof key === 'string' && (HOST.test(host) || LOCAL.test(host)) && KEY.test(key) && !isSecret(key) ? { host, key } : null;
}

/** Instellingen voor het live-kanaal; standard is de verbinding uit config.js. */
export function liveFor(rec, standard) {
  if (rec.db === undefined) return standard;
  const db = validDb(rec.db);
  return db ? { url: `${LOCAL.test(db.host) ? 'ws' : 'wss'}://${db.host}/realtime/v1/websocket`, key: db.key } : null;
}

/** Deel van de link achter de show: niets bij de standaardverbinding. */
export function packDb(rec) {
  if (rec.db === undefined) return '';
  const db = validDb(rec.db);
  return db ? `!${db.host.replace(/\.supabase\.co$/, '')}!${db.key}` : '!';
}

/** Splitst een link in het showdeel en { db }. Gooit een fout als het niet klopt. */
export function unpackDb(text) {
  const [show, host, key, ...rest] = text.split('!');
  if (host === undefined) return { show, rec: {} };
  if (host === '' && key === undefined) return { show, rec: { db: null } };
  const db = validDb({ host: /^[a-z]{20}$/.test(host) ? host + '.supabase.co' : host, key });
  if (!db || rest.length) throw new Error('Deze link klopt niet.');
  return { show, rec: { db } };
}

/**
 * De keuze op dit apparaat: 'standaard', 'offline', { host, key } of null (nog
 * niet gekozen). Wie al shows had via de standaardverbinding houdt die.
 */
export function readChoice(raw, shows) {
  let v = null;
  try { v = JSON.parse(raw); } catch {}
  if (v === 'standaard' || v === 'offline') return v;
  return validDb(v) ?? (Object.values(shows).some((x) => x.db === undefined) ? 'standaard' : null);
}
/** Is dit dezelfde keuze? */
export const sameChoice = (a, b) => (typeof a === 'string' || typeof b === 'string' ? a === b : a?.host === b?.host && a?.key === b?.key);

const fieldsOf = (hash) => new Map(hash.slice(1).split('&').map((x) => { const i = x.indexOf('='); return [x.slice(0, i), decodeURIComponent(x.slice(i + 1))]; }));
/** Naam voor een nieuwe show, en de klus en datum waar hij bij hoort. */
const showOf = (f) => ({
  name: f.has('nieuw') ? f.get('nieuw').trim().slice(0, 80) : null,
  job: f.get('klus')?.slice(0, 300) || null, date: /^\d{4}-\d{2}-\d{2}$/.test(f.get('datum') ?? '') ? f.get('datum') : '',
});
/** Link zonder verbinding: #nieuw=naam&klus=sleutel&datum=2027-03-18. Of null. */
export function parseNew(hash) {
  if (!hash.startsWith('#nieuw=')) return null;
  try { return showOf(fieldsOf(hash)); } catch { return null; }
}

/**
 * Link vanuit EventFriend: #open=standaard of #open=host!sleutel, met
 * eventueel &nieuw=naam van de show, &klus= en &datum=. Geeft { want, name,
 * job, date }; want is de keuze die de link meegeeft. null = geen geldige link. Een link kan van iedereen komen:
 * wat ermee mag, bepaalt mayUse.
 */
export function parseOpen(hash) {
  if (!hash.startsWith('#open=')) return null;
  try {
    const f = fieldsOf(hash), open = f.get('open'), show = showOf(f);
    if (open === 'standaard') return { want: open, ...show };
    const want = unpackDb('x!' + open).rec.db;
    return want ? { want, ...show } : null;
  } catch { return null; }
}

/**
 * Mag de verbinding uit de link? 'same': die is er al, 'yes': overnemen zonder
 * vraag, 'ask': eerst vragen. [note] is het briefje dat EventFriend in dezelfde
 * browser klaarlegt ({ host, key, at }); een andere website kan dat niet.
 */
export function mayUse(want, now, note, time) {
  if (sameChoice(want, now)) return 'same';
  if (now !== null) return 'ask';
  if (want === 'standaard') return 'yes';
  const age = time - note?.at;
  return sameChoice(want, validDb(note)) && age >= 0 && age < 60_000 ? 'yes' : 'ask';
}
/** Het veld db voor een nieuwe show bij deze keuze. */
export const dbFields = (choice) => (choice === 'standaard' ? {} : { db: validDb(choice) });
