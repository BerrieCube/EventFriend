import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dbFields, isSecret, liveFor, packDb, parseHost, readChoice, unpackDb, validDb } from '../db.js';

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
