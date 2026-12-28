import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dbFields, isSecret, liveFor, mayUse, packDb, parseHost, parseNew, parseOpen, readChoice, unpackDb, validDb } from '../db.js';

const ref = 'abcdefghijklmnopqrst', host = ref + '.supabase.co', key = 'sb_publishable_0123456789abcdef';
const standard = { url: 'wss://standaard/realtime', key: 'std' };
const jwt = (role) => `x.${btoa(JSON.stringify({ role })).replaceAll('=', '')}.y234567890`;

test('bestaande shows en links veranderen niet', () => {
  assert.equal(liveFor({}, standard), standard);
  assert.equal(packDb({}), '');
  assert.deepEqual(unpackDb('A'.repeat(22)), { show: 'A'.repeat(22), rec: {} });
  assert.deepEqual(unpackDb('abc.def'), { show: 'abc.def', rec: {} });
  assert.equal(readChoice(null, { a: { state: {} } }), 'standaard');
  assert.deepEqual(dbFields('standaard'), {});
});

test('nieuw apparaat: niets gekozen, en een offline show maakt nooit verbinding', () => {
  assert.equal(readChoice(null, {}), null);
  assert.equal(readChoice('kapot', {}), null);
  assert.deepEqual(dbFields(null), { db: null });
  assert.deepEqual(dbFields('offline'), { db: null });
  assert.equal(liveFor({ db: null }, standard), null);
  assert.deepEqual(unpackDb('show' + packDb({ db: null })), { show: 'show', rec: { db: null } });
  assert.equal(readChoice(null, { a: { db: null } }), null, 'offline show is geen bestaande gebruiker');
});

test('eigen database: heen en terug in een link', () => {
  for (const h of [host, 'db.voorbeeld.nl', '127.0.0.1:54321']) for (const k of [key, jwt('anon')]) {
    const db = { host: h, key: k }, link = 'show.geheim' + packDb({ db });
    assert.deepEqual(unpackDb(decodeURIComponent(new URL('https://x.nl/#c=' + link).hash.slice(3))), { show: 'show.geheim', rec: { db } });
  }
  assert.equal(liveFor({ db: { host, key } }, standard).url, `wss://${host}/realtime/v1/websocket`);
  assert.deepEqual(readChoice(JSON.stringify({ host, key }), {}), { host, key });
});

test('kapotte of gevaarlijke links worden geweigerd', () => {
  for (const t of ['s!' + ref, `s!evil.nl/pad!${key}`, `s!a@b.nl!${key}`, `s!${ref}!kort`, `s!${ref}!${key}!x`, `s!${ref}!sb_secret_0123456789abcdef`]) assert.throws(() => unpackDb(t), t);
  assert.equal(liveFor({ db: { host: 'x y', key } }, standard), null, 'nooit terug naar de standaardverbinding');
});

test('adres en sleutel herkennen', () => {
  for (const t of [host, ref, ` https://${host}/ `, `https://${host}/rest/v1/`, `https://supabase.com/dashboard/project/${ref}/settings/api-keys`]) assert.equal(parseHost(t), host, t);
  for (const t of ['', 'hallo', 'http://' + host, 'https://supabase.com/dashboard', 'https://a:b@' + host, 'javascript:alert(1)']) assert.equal(parseHost(t), null, t);
  assert.ok(isSecret(' sb_secret_abc') && isSecret(jwt('service_role')) && !isSecret(jwt('anon')) && !isSecret(key));
  assert.equal(validDb({ host, key: 'sb_secret_0123456789abcdef' }), null);
});

test('offline: elk scriptbestand wordt bewaard', () => {
  const dir = new URL('..', import.meta.url), sw = readFileSync(new URL('offline_sw.js', dir), 'utf8');
  for (const f of readdirSync(dir)) if (f.endsWith('.js') && f !== 'offline_sw.js') assert.ok(sw.includes(`'${f}'`), f);
});

test('link vanuit EventFriend', () => {
  assert.deepEqual(parseOpen('#open=standaard'), { want: 'standaard', name: null, job: null, date: '' });
  assert.deepEqual(parseOpen('#open=standaard&nieuw=' + encodeURIComponent('A & B = 50% #1')), { want: 'standaard', name: 'A & B = 50% #1', job: null, date: '' });
  assert.deepEqual(parseOpen(`#open=${ref}!${key}&nieuw=X&later=iets`), { want: { host, key }, name: 'X', job: null, date: '' });
  assert.deepEqual(parseOpen('#open=' + encodeURIComponent(`${host}!${key}`)), { want: { host, key }, name: null, job: null, date: '' });
  assert.equal(parseOpen('#open=standaard&nieuw=' + 'x'.repeat(200)).name.length, 80);
  for (const t of ['#nieuw=X', '#open=', '#open=offline', '#open=!', '#open=%', `#open=evil.nl/pad!${key}`, `#open=${ref}!sb_secret_0123456789abcdef`, `#open=${ref}!${jwt('service_role')}`, '#open=__proto__']) assert.equal(parseOpen(t), null, t);
});

test('een link zet nooit ongemerkt een andere verbinding aan', () => {
  const own = { host, key }, t = 1e6, note = { ...own, at: t - 1000 };
  assert.equal(mayUse('standaard', 'standaard', null, t), 'same');
  assert.equal(mayUse(own, { ...own }, null, t), 'same');
  assert.equal(mayUse('standaard', null, null, t), 'yes');
  assert.equal(mayUse(own, null, null, t), 'ask');
  assert.equal(mayUse(own, null, note, t), 'yes');
  for (const n of [{ ...note, at: t - 61_000 }, { ...note, at: t + 5000 }, { ...note, host: 'ander.nl' }, { ...own }, 'x']) assert.equal(mayUse(own, null, n, t), 'ask');
  for (const now of ['offline', 'standaard', { host: 'ander.nl', key }]) assert.equal(mayUse(own, now, note, t), 'ask');
  assert.equal(mayUse('standaard', 'offline', null, t), 'ask');
  assert.equal(mayUse('standaard', own, null, t), 'ask');
});

test('link vanuit een klus: sleutel en datum gaan mee, vreemde waarden niet', () => {
  const job = 'cal1|a&b=c#1@rentman', at = `&klus=${encodeURIComponent(job)}&datum=2027-03-18`;
  assert.deepEqual(parseOpen('#open=standaard&nieuw=Gala' + at), { want: 'standaard', name: 'Gala', job, date: '2027-03-18' });
  assert.deepEqual(parseNew('#nieuw=Caf%C3%A9%20%26%20meer' + at), { name: 'Café & meer', job, date: '2027-03-18' });
  assert.deepEqual(parseNew('#nieuw=X&klus=&datum=morgen'), { name: 'X', job: null, date: '' });
  assert.equal(parseNew('#nieuw=%'), null); assert.equal(parseNew('#s=x'), null);
});

test('offline: nooit bestanden van twee versies door elkaar', async () => {
  const src = readFileSync(new URL('../offline_sw.js', import.meta.url), 'utf8'), on = {}, asked = [];
  const store = new Map([['app.js', 'oud app'], ['net.js', 'oud net'], ['index.html', 'oud index']]), name = (r) => (typeof r === 'string' ? r : new URL(r.url).pathname.split('/').pop());
  const self = { location: { origin: 'https://x.nl' }, addEventListener: (k, f) => { on[k] = f; }, skipWaiting() {}, clients: { claim() {} } };
  new Function('self', 'caches', 'fetch', 'Request', src)(self, { open: async () => ({ match: async (r) => store.get(name(r)) }) }, async (r) => { asked.push(name(r)); return 'nieuw ' + name(r); }, class {});
  const get = async (file, mode = 'cors') => { let p; on.fetch({ request: { method: 'GET', url: 'https://x.nl/show/' + file, mode }, respondWith: (x) => { p = x; } }); return p; };
  assert.deepEqual([await get('', 'navigate'), await get('app.js'), await get('net.js?x=1')], ['oud index', 'oud app', 'oud net']);
  assert.deepEqual(asked, []);
  assert.equal(await get('anders.png'), 'nieuw anders.png');
});
