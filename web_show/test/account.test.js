import test from 'node:test';
import assert from 'node:assert/strict';
import { Account, authOf } from '../account.js';

const live = { url: 'wss://abcdefghijklmnopqrst.supabase.co/realtime/v1/websocket', key: 'openbaar' }, NAME = 'sb-abcdefghijklmnopqrst-auth-token';
const user = { id: 'u1', email: 'test@example.com' }, good = { access_token: 'a.b.c', refresh_token: 'r1', expires_in: 3600, token_type: 'bearer', user };

function setup(answer) {
  const map = new Map(), sent = [], calls = [];
  const storage = { getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, v), removeItem: (k) => map.delete(k) };
  class Channel { constructor(name) { this.name = name; } postMessage(m) { sent.push([this.name, m]); } close() {} }
  const fetch = async (url, o) => { calls.push([url, o]); return answer(url); };
  return { map, sent, calls, a: new Account(live, { storage, fetch, Channel }) };
}
const reply = (body, status = 200) => new Response(JSON.stringify(body), { status });

test('zelfde adres en naam als EventFriend', () => {
  assert.deepEqual(authOf(live), { url: 'https://abcdefghijklmnopqrst.supabase.co/auth/v1', key: 'openbaar', name: NAME });
  assert.deepEqual(authOf({ url: 'ws://localhost:5400/realtime/v1/websocket', key: 'k' }), { url: 'http://localhost:5400/auth/v1', key: 'k', name: 'sb-localhost-auth-token' });
});

test('inloggen: hele sessie bewaren en de andere apps melden, wachtwoord nergens', async () => {
  const { a, map, sent, calls } = setup(() => reply(good));
  assert.equal(await a.signIn('test@example.com', 'proef'), null);
  assert.deepEqual([calls[0][0], calls[0][1].headers.apikey], ['https://abcdefghijklmnopqrst.supabase.co/auth/v1/token?grant_type=password', 'openbaar']);
  const s = JSON.parse(map.get(NAME));
  assert.ok(s.expires_at > Date.now() / 1000 + 3000);
  assert.deepEqual({ ...s, expires_at: 0 }, { ...good, expires_at: 0 });
  assert.deepEqual(sent, [[NAME, { event: 'SIGNED_IN', session: s }]]);
  assert.equal(a.session().user.email, 'test@example.com');
  assert.ok(!JSON.stringify([...map, ...sent]).includes('proef'));
});

test('mislukt inloggen geeft uitleg en verandert niets', async () => {
  const cases = [[() => reply({ error_code: 'invalid_credentials' }, 400), /klopt niet/], [() => reply({}, 429), /Te vaak/], [() => reply({}, 500), /lukt nu niet/], [() => reply({ user }), /lukt nu niet/], [() => { throw new TypeError(); }, /Geen verbinding/], [() => new Response('<html>', { status: 502 }), /lukt nu niet/]];
  for (const [f, text] of cases) {
    const { a, map, sent } = setup(f);
    assert.match(await a.signIn('x', 'y'), text);
    assert.deepEqual([map.size, sent.length], [0, 0]);
  }
});

test('uitloggen: alleen deze browser, ook zonder internet', async () => {
  const { a, map, sent, calls } = setup(() => { throw new TypeError(); });
  map.set(NAME, JSON.stringify(good));
  await a.signOut();
  assert.equal(map.size, 0);
  assert.deepEqual(sent, [[NAME, { event: 'SIGNED_OUT', session: null }]]);
  assert.match(calls[0][0], /logout\?scope=local$/);
  assert.equal(calls[0][1].headers.Authorization, 'Bearer a.b.c');
});

test('kapotte of lege opslag is gewoon niet ingelogd', () => {
  const { a, map } = setup();
  for (const v of ['kapot', 'null', '{}', '{"refresh_token":"x"}']) { map.set(NAME, v); assert.equal(a.session(), null); }
});
