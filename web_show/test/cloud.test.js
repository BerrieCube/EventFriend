import test from 'node:test';
import assert from 'node:assert/strict';
import { Account } from '../account.js';
import { adopt, Cloud, follow, fromRecord, printOf, toRecord } from '../cloud.js';
import { act, ahead, change, diverged, newSec, newShow, newTimer, newTodo, plan, remaining, running, takeOf, takeOver } from '../core.js';
import { newKeys, Room } from '../net.js';
import { Fake } from './hulp/server.mjs';

const T0 = new Date(2027, 2, 18, 13, 0).getTime(), live = { url: 'ws://localhost:1/realtime/v1/websocket', key: 'openbaar' };
const names = (s) => s.timers.map((t) => t.title), sleep = (n) => new Promise((r) => setTimeout(r, n));

/** Eén apparaat met eigen opslag en klok. */
function device(server, opts = {}) {
  const map = new Map(), storage = { getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, v), removeItem: (k) => map.delete(k) };
  const shows = {}, metas = {}, copy = (x) => JSON.parse(JSON.stringify(x));
  const store = { all: () => copy(shows), get: (id) => shows[id] && copy(shows[id]), set: (id, x) => { shows[id] = copy({ ...shows[id], ...x }); }, remove: (id) => { delete shows[id]; } };
  const account = new Account(live, { storage, fetch: server.fetch, Channel: null, locks: null, pause: 1 });
  const d = { shows, store, account, opened: null, time: T0 };
  d.cloud = new Cloud({
    account, store, meta: { get: (a) => copy(metas[a] ?? {}), set: (a, v) => { metas[a] = v; } }, now: () => d.time, open: (id) => (d.opened?.id === id ? d.opened : null), elsewhere: async (id) => opts.elsewhere?.(id) ?? false,
    fork: async (record) => { const id = await d.make(adopt(newShow(), d.time, { ...record, name: record.name + ' (versie van)' })); return id; },
  });
  d.make = async (state) => { const keys = await newKeys(); store.set(keys.id, { keys, master: true, offset: 0, state, used: 1 }); if (d.cloud.acc) d.cloud.join(keys.id); return keys.id; };
  d.login = (u = 'u1') => account.signIn(u + '@example.com', 'proef');
  d.edit = (id, fn, wait = 1000) => { d.time += wait; store.set(id, { state: change(shows[id].state, d.time, (c) => fn(c, d.time)) }); d.cloud.touch(id); };
  d.sync = async () => { d.time += 10; await d.cloud.run(); return d.cloud.status; };
  return d;
}
const show = (...titles) => { const timers = titles.map((title) => newTimer({ title })); return { ...newShow('Congres'), begin: '13:00', timers, cur: timers[0].id }; };
const add = (title) => (c) => c.timers.push(newTimer({ title }));

test('opbouw: heen en terug zonder verlies, met leesbare tijden', () => {
  const s = newShow('Voorbeeldcongres'), a = newSec('Opbouw', 0), b = newSec('Programma', 1);
  Object.assign(s, { begin: '13:00', date: '2027-03-18', secs: [a, b], timers: [
    newTodo({ title: 'Soundcheck', speaker: 'Geluid', at: '11:00', sec: a.id, done: true }), newTodo({ title: 'Los', sec: a.id, was: { mode: 'up', auto: true, pin: false } }),
    newTimer({ title: 'Opening', dur: 600_000, sec: b.id, auto: true, note: 'a\nb' }), newTimer({ title: 'Pauze', dur: 90_000, sec: b.id, gap: 300_000, tod: 'hms' }),
    newTimer({ title: 'Vast', sec: b.id, pin: true, at: '14:00' }), newTimer({ title: 'Tot', mode: 'until', until: '15:00', sec: b.id }), newTimer({ title: 'Klok', mode: 'clock', sec: b.id }), newTimer({ title: 'Op', mode: 'up', dur: 0, sec: b.id })] });
  s.cur = s.timers[2].id;
  const r = JSON.parse(JSON.stringify(toRecord(s))), back = adopt(newShow(), T0, r);
  assert.deepEqual(r.rows.slice(0, 5).map((x) => [x.type, x.start, x.end, x.minutes]), [['punt', '11:00', null, null], ['punt', null, null, null], ['timer', '13:00', '13:10', 10], ['timer', '13:15', '13:16', 1.5], ['timer', '14:00', '14:10', 10]]);
  assert.deepEqual([r.v, r.name, r.date, r.jobKey, r.begin, r.sections[0].name], [1, 'Voorbeeldcongres', '2027-03-18', null, '13:00', 'Opbouw']);
  assert.deepEqual({ ...toRecord(back), app: 0 }, { ...r, app: 0 });
  assert.deepEqual(plan(back, T0).planned, plan(s, T0).planned);
  assert.ok(!JSON.stringify(r).includes('keys'));
  // De database bewaart velden in een eigen volgorde.
  const turned = JSON.parse(JSON.stringify(r), (k, v) => (v && typeof v === 'object' && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).reverse()) : v));
  assert.equal(printOf(turned), printOf(r));
});

test('chatbot mag alleen lezen als het aanstaat', () => {
  assert.equal(toRecord(newShow()).assistant, false);
  assert.equal(toRecord({ ...newShow(), assist: true }).assistant, true);
  for (const v of ['ja', 1, null, undefined]) assert.equal(fromRecord({ assistant: v }).assist, false);
  assert.equal(fromRecord({ assistant: true }).assist, true);
  assert.notEqual(printOf(toRecord(newShow())), printOf({ ...toRecord(newShow()), assistant: true }), 'wijziging gaat naar het account');
});

test('vreemde gegevens maken een show nooit stuk, onbekende velden blijven', () => {
  for (const d of [{}, { rows: 'x', sections: 5 }, { rows: [null, { id: 'a b' }, { id: 'ok', type: 'timer', title: 7, start: '99:99', app: { mode: 'x', ms: -5, pin: 'nee' } }, { id: 'ok' }], app: null, begin: 'straks' }]) {
    const s = adopt(newShow(), T0, d);
    assert.ok(s.timers.every((t) => t.mode === 'down' && t.dur === 600_000 && !t.pin) && s.timers.length < 2);
    plan(s, T0);
  }
  assert.equal(toRecord({ ...newShow(), ...fromRecord({ v: 1, zaal: 'Groot' }) }).zaal, 'Groot');
});

test('show op de laptop staat na inloggen op de telefoon, met dezelfde sleutels', async () => {
  const srv = new Fake(), a = device(srv), b = device(srv);
  await a.login(); await b.login();
  const id = await a.make(show('Opening', 'Keynote'));
  assert.equal(await a.sync(), 'ok'); assert.equal(await b.sync(), 'ok');
  assert.deepEqual(names(b.shows[id].state), ['Opening', 'Keynote']);
  assert.deepEqual([b.shows[id].keys, b.shows[id].master, a.shows[id].dirty, b.shows[id].dirty ?? null], [a.shows[id].keys, false, null, null]);
  assert.ok(!JSON.stringify(srv.data('show', id)).includes(a.shows[id].keys.d), 'sleutel niet in het leesbare deel');
  a.edit(id, add('Panel')); await a.sync(); await b.sync();
  assert.deepEqual(names(b.shows[id].state), ['Opening', 'Keynote', 'Panel']);
  const n = srv.log.length; await b.sync();
  assert.deepEqual(srv.log.slice(n), ['GET /rest/v1/records in.(show,showprive)'], 'niets te doen: alleen kijken');
});

test('zonder internet blijft hij klaarstaan', async () => {
  const srv = new Fake(), a = device(srv);
  await a.login(); srv.down = true;
  const id = await a.make(show('A'));
  assert.equal(await a.sync(), 'offline'); assert.equal(a.cloud.waiting, 1);
  srv.down = false;
  assert.equal(await a.sync(), 'ok'); assert.equal(a.cloud.waiting, 0);
  assert.equal(srv.data('show', id).data.name, 'Congres');
});

test('op twee apparaten aangepast: nieuwste blijft, andere ernaast', async () => {
  const srv = new Fake(), a = device(srv), b = device(srv);
  await a.login(); await b.login();
  const id = await a.make(show('A')); await a.sync(); await b.sync();
  a.edit(id, add('van laptop'), 1000); b.edit(id, add('van telefoon'), 60_000);
  await a.sync(); await b.sync(); a.time = b.time; await a.sync(); await b.sync();
  for (const d of [a, b]) {
    const all = Object.entries(d.shows);
    assert.equal(all.length, 2);
    assert.deepEqual(names(d.shows[id].state), ['A', 'van telefoon']);
    assert.deepEqual(names(all.find(([k]) => k !== id)[1].state), ['A', 'van laptop']);
    assert.equal(d.cloud.waiting, 0);
  }
  // En andersom: de laatste upload is de oudste wijziging.
  a.edit(id, add('nieuw'), 90_000); b.edit(id, add('ouder'), 1000);
  await a.sync(); await b.sync(); await a.sync();
  assert.deepEqual(names(b.shows[id].state), ['A', 'van telefoon', 'nieuw']);
  assert.equal(Object.keys(a.shows).length, 3);
});

test('alleen andere vinkjes geven geen kopie', async () => {
  const srv = new Fake(), a = device(srv), b = device(srv);
  await a.login(); await b.login();
  const s = show('A'); s.timers.push(newTodo({ title: 'x' }), newTodo({ title: 'y' }));
  const id = await a.make(s); await a.sync(); await b.sync();
  a.edit(id, (c) => { c.timers[1].done = true; }); b.edit(id, (c) => { c.timers[2].done = true; }, 5000);
  await a.sync(); await b.sync(); a.time = b.time; await a.sync();
  assert.deepEqual([Object.keys(a.shows).length, Object.keys(b.shows).length], [1, 1]);
  assert.equal(printOf(toRecord(a.shows[id].state)), printOf(toRecord(b.shows[id].state)));
});

test('een lopende klok verandert nooit door het account; de gebruiker kiest', async () => {
  const srv = new Fake(), a = device(srv), b = device(srv);
  await a.login(); await b.login();
  const id = await a.make(show('A', 'B')); await a.sync(); await b.sync();
  a.edit(id, (c, now) => act.start(c, now));
  const run = JSON.stringify(a.shows[id].state.run);
  for (let i = 0; i < 5; i++) { b.edit(id, add('nieuw ' + i), 60_000); await b.sync(); a.time = b.time; await a.sync(); }
  assert.equal(JSON.stringify(a.shows[id].state.run), run);
  assert.deepEqual(names(a.shows[id].state), ['A', 'B']);
  assert.ok(a.shows[id].pend);
  assert.equal(await a.cloud.takePending(id), false, 'niet terwijl hij loopt');
  a.edit(id, (c, now) => act.step(c, now, 1)); await a.sync(); // vinkje erbij: gaat niet over de nieuwere heen
  assert.equal(srv.data('show', id).data.rows.length, 7);
  a.edit(id, (c, now) => act.pause(c, now));
  assert.equal(await a.cloud.takePending(id), true); await a.sync();
  assert.deepEqual([a.shows[id].state.timers.length, a.shows[id].pend, a.cloud.waiting, Object.keys(a.shows).length], [7, null, 0, 1]);
  // Zelf ook gewijzigd en de eigen versie houden: de andere komt ernaast.
  a.edit(id, add('eigen')); b.time = a.time; await b.sync(); b.edit(id, add('anders')); await b.sync(); a.time = b.time; await a.sync();
  assert.ok(a.shows[id].pend); await a.cloud.keepMine(id); await a.sync();
  assert.equal(Object.keys(a.shows).length, 2);
  assert.equal(srv.data('show', id).data.rows.at(-1).title, 'eigen');
});

test('verwijderen: overal, elders verwijderd terwijl hij openstaat, en toch bewaren', async () => {
  const srv = new Fake(), a = device(srv), b = device(srv);
  await a.login(); await b.login();
  const id = await a.make(show('A')), id2 = await a.make(show('B')); await a.sync(); await b.sync();
  b.opened = { id: id2, take() {} };
  for (const x of [id, id2]) a.store.set(x, { del: true });
  await a.sync(); await b.sync();
  assert.deepEqual([Object.keys(a.shows), Object.keys(b.shows)], [[], [id2]]);
  assert.deepEqual([srv.data('show', id).data, srv.data('showprive', id).data, srv.data('showprive', id).deleted], [null, null, true]);
  assert.equal(b.shows[id2].gone, true);
  b.cloud.revive(id2); await b.sync(); await a.sync();
  assert.deepEqual(names(a.shows[id2].state), ['B']);
  assert.ok(srv.data('showprive', id2).data.keys.d);
});

test('alleen hier weghalen, en weer tonen', async () => {
  const srv = new Fake(), a = device(srv);
  await a.login(); const id = await a.make(show('A')); await a.sync();
  a.cloud.hide(id); await a.sync(); assert.deepEqual(Object.keys(a.shows), []);
  assert.equal(srv.data('show', id).deleted, false);
  a.cloud.unhide(); await a.sync(); assert.deepEqual(Object.keys(a.shows), [id]);
});

test('ander account: shows gaan nooit naar de verkeerde', async () => {
  const srv = new Fake(), a = device(srv);
  await a.login(); const id = await a.make(show('A')); await a.sync(); a.edit(id, add('B'));
  await a.login('u2'); await a.sync();
  assert.equal(srv.data('show', id, 'u2'), undefined);
  assert.equal(srv.data('show', id).data.rows.length, 1);
  assert.equal(a.cloud.mine().length, 0);
});

test('database die shows nog niet toelaat: alles blijft hier', async () => {
  const srv = new Fake({ kinds: ['note'] }), a = device(srv);
  await a.login(); const id = await a.make(show('A'));
  assert.equal(await a.sync(), 'soort'); assert.equal(srv.rows.size, 0); assert.ok(a.shows[id].dirty);
  srv.kinds.push('show', 'showprive');
  assert.equal(await a.sync(), 'ok');
});

test('nieuwere opbouw wordt niet overschreven; ontbrekende sleutels geven een nieuwe show', async () => {
  const srv = new Fake(), a = device(srv), b = device(srv);
  await a.login(); await b.login(); const id = await a.make(show('A')); await a.sync();
  srv.write('u1', 'show', id, { data: { v: 2, iets: 1 }, updated_at: new Date(T0 + 1e7).toISOString() });
  await a.sync(); a.edit(id, add('B')); await a.sync();
  assert.deepEqual(srv.data('show', id).data, { v: 2, iets: 1 });
  srv.write('u1', 'show', 'zonder', { data: toRecord(show('C')), updated_at: new Date(T0).toISOString() });
  await b.sync(); await b.sync();
  assert.equal(Object.keys(b.shows).length, 1);
  assert.equal(srv.data('show', 'zonder').deleted, true);
});

test('honderden shows: alles komt binnen, ook met gelijke pagina\'s', async () => {
  const srv = new Fake(), a = device(srv); await a.login();
  const k = await newKeys();
  for (let i = 0; i < 130; i++) { const id = 'show' + i; srv.write('u1', 'showprive', id, { data: { v: 1, keys: k, db: null }, updated_at: '2026-01-01T00:00:00Z' }); srv.write('u1', 'show', id, { data: toRecord(show('A' + i)), updated_at: '2026-01-01T00:00:00Z' }); }
  await a.sync(); assert.equal(Object.keys(a.shows).length, 130);
});

// ---------- Live ----------
const start = (s, now = Date.now()) => change(s, now, (c) => act.start(c, now));
const rooms = async (t) => {
  const keys = await newKeys();
  return (role, extra = {}) => { const r = new Room({ id: keys.id, role, keys: role === 'ctl' ? keys : undefined, onState: () => {}, ...extra }); const close = r.close.bind(r); let shut = false; r.close = () => { if (!shut) close(); shut = true; }; t.after(r.close); return r; };
};
test('herkomst: verder op dezelfde stand, of los ervan', () => {
  const s = start(show('A', 'B')), next = change(change(s, T0, add('x')), T0, (c) => act.restart(c)), other = change(show('A'), T0, () => {});
  assert.deepEqual([diverged(s, next), diverged(next, s), diverged(s, other), diverged(s, s)], [false, true, true, false]);
  assert.equal(diverged({ ...s, log: undefined }, other), false, 'oude show: zoals het was');
  let far = s; for (let i = 0; i < 90; i++) far = change(far, T0, () => {});
  assert.deepEqual([diverged(s, far), far.log.length <= 100], [false, true]);
});

test('live: een losse versie met een hoger nummer verzet de lopende klok niet', async (t) => {
  const room = await rooms(t), a = room('ctl', { master: true }), view = room('stage'), s = start(show('A', 'B'));
  await a.publish(s); await sleep(50);
  const c = room('ctl'), seen = []; const tick = setInterval(() => seen.push(running(view.state)), 5);
  await c.publish({ ...change(show('Oud'), T0, () => {}), rev: 500 }); await sleep(300); clearInterval(tick);
  for (const r of [a, view, c]) assert.deepEqual([r.state.begun, r.state.run.start], [s.begun, s.run.start]);
  assert.ok(seen.every(Boolean), 'het scherm van de spreker knippert niet');
  await c.publish(change(c.state, Date.now(), (x) => act.restart(x))); await sleep(200);
  assert.deepEqual([running(a.state), running(view.state)], [false, false], 'bewust stoppen vanaf een verbonden apparaat mag wel');
});

test('live: dezelfde show zonder internet verder bewerkt, ook dan wint het hoofdapparaat', async (t) => {
  const room = await rooms(t), s = start(show('A', 'B'));
  for (const wild of [(c) => act.reset(c, Date.now()), (c) => act.step(c, Date.now(), 1), (c) => act.pause(c, Date.now()), (c) => act.restart(c)]) {
    const a = room('ctl', { master: true }), b = room('ctl');
    await a.publish(change(s, Date.now(), add('hier'))); let off = s; for (let i = 0; i < 9; i++) off = change(off, Date.now(), wild);
    b.state = null; await b.publish(off); await sleep(150);
    for (const r of [a, b]) { assert.equal(r.state.run.start, s.run.start); assert.deepEqual(names(r.state), ['A', 'B', 'hier']); }
    a.close(); b.close();
  }
});

test('live: gepauzeerde show op het hoofdapparaat gaat niet vanzelf weer lopen', async (t) => {
  const room = await rooms(t), a = room('ctl', { master: true }), b = room('ctl'), s = start(show('A', 'B'));
  await a.publish(change(s, Date.now(), (c) => act.pause(c, Date.now())));
  let off = s; for (let i = 0; i < 9; i++) off = change(off, Date.now(), add('x')); b.state = null; await b.publish(off); await sleep(200);
  assert.deepEqual([running(a.state), running(b.state)], [false, false]);
});

test('live: kijkscherm volgt na even wachten toch, als er geen hoofdapparaat is', async (t) => {
  const room = await rooms(t), view = room('stage'), b = room('ctl'), s = start(show('A'));
  const old = room('ctl', { master: true }); await old.publish(s); await sleep(80); old.close(); b.state = null;
  await b.publish({ ...change(show('Nieuw'), T0, () => {}), rev: 900 }); await sleep(300); assert.equal(running(view.state), true);
  await sleep(2600); assert.deepEqual(names(view.state), ['Nieuw']);
});

// ---------- Inlog vernieuwen ----------
function browser(srv) {
  const map = new Map(), sent = [], storage = { getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, v), removeItem: (k) => map.delete(k) };
  class Channel { postMessage(m) { sent.push(m.event); } close() {} }
  const tab = () => new Account(live, { storage, fetch: srv.fetch, Channel, locks: null, pause: 20 });
  return { map, sent, tab, name: 'sb-localhost-auth-token' };
}
test('inlog: alleen vernieuwen als het moet, en melden aan de andere apps', async () => {
  const srv = new Fake(), b = browser(srv), a = b.tab(); await a.signIn('u1@example.com', 'x');
  await a.access(); assert.equal(srv.refreshes, 0);
  const s = a.session(); b.map.set(b.name, JSON.stringify({ ...s, expires_at: 1 }));
  assert.equal((await a.access()).user, 'u1');
  assert.deepEqual([srv.refreshes, a.session().refresh_token, b.sent], [1, 'r2', ['SIGNED_IN', 'TOKEN_REFRESHED']]);
  // Klok van de laptop loopt ver voor: niet steeds opnieuw vernieuwen.
  b.map.set(b.name, JSON.stringify({ ...a.session(), expires_at: 1 })); await a.access(); assert.equal(srv.refreshes, 1);
  await a.access(a.session().access_token); assert.equal(srv.refreshes, 2, 'wel als de server hem weigert');
});
test('inlog: weigering, uitloggen tijdens vernieuwen en geen internet loggen niemand uit', async () => {
  const srv = new Fake({ grace: 0 }), b = browser(srv), a = b.tab(); await a.signIn('u1@example.com', 'x');
  const old = () => b.map.set(b.name, JSON.stringify({ ...a.session(), expires_at: 1 }));
  old(); srv.down = true; assert.deepEqual(await a.access(), { error: 'offline' }); assert.ok(a.session()); srv.down = false;
  // Net door een andere app vernieuwd.
  const before = b.map.get(b.name), used = JSON.parse(before).refresh_token; srv.tokens.get(used).used = 1;
  const p = a.access(); await sleep(8); b.map.set(b.name, JSON.stringify(srv.session())); assert.equal((await p).user, 'u1');
  // Echt geweigerd: alleen hier opnieuw inloggen, opslag blijft.
  srv.revoked = true; old(); const kept = b.map.get(b.name); assert.deepEqual(await a.access(), { error: 'login' }); assert.equal(b.map.get(b.name), kept);
  srv.revoked = false; const q = a.access(); b.map.delete(b.name); assert.deepEqual(await q, { error: 'login' }); assert.equal(b.map.size, 0, 'uitgelogd blijft uitgelogd');
  assert.ok(!b.sent.includes('SIGNED_OUT'));
});

// ---------- Noodkopie ----------
/** Apparaat met een echte klok die [skew] ms verkeerd staat. */
const skewed = (srv, skew) => { const d = device(srv); Object.defineProperty(d, 'time', { get: () => Date.now() + skew, set() {} }); return d; };

test('noodkopie: verder op een andere laptop, ook als de klokken verschillen', async () => {
  const srv = new Fake(), a = skewed(srv, -300_000), b = skewed(srv, 40_000);
  await a.login(); await b.login();
  const id = await a.make(show('Opening', 'Keynote'));
  a.edit(id, (c, now) => act.start(c, now)); await a.sync(); await b.sync();
  assert.equal(b.shows[id].state.begun, null, 'de klok komt niet vanzelf mee');
  await a.cloud.saveLive(id, a.shows[id].state, 0, () => a.time);
  assert.ok(!JSON.stringify(srv.data('show', id)).includes('"run"'), 'niet in het leesbare deel');
  assert.deepEqual(srv.data('showprive', id).data.keys, { d: a.shows[id].keys.d, pub: a.shows[id].keys.pub });
  const found = await b.cloud.readLive(id);
  assert.ok(ahead(b.shows[id].state, found.live.state)); assert.ok(!ahead(a.shows[id].state, found.live.state), 'zelf herladen vraagt niets');
  const shift = await b.cloud.claim(id, found, 'b');
  assert.ok(Math.abs(shift - 340_000) < 1000, 'verschil ' + shift);
  const s = takeOver(found.live.state, b.time, { by: 'b', shift });
  assert.ok(Math.abs(remaining(s, b.time) - remaining(a.shows[id].state, a.time)) < 1000); assert.ok(running(s));
  await b.cloud.saveLive(id, s, 1, () => b.time);
  // De eerste laptop mag de noodkopie nu niet meer overschrijven, en een derde is te laat.
  assert.equal((await a.cloud.saveLive(id, a.shows[id].state, 0, () => a.time)).lost.state.boss, 'b');
  assert.equal(await a.cloud.claim(id, found, 'a'), null);
  assert.equal(srv.data('showprive', id).data.live.state.boss, 'b');
});

test('noodkopie: weg na opnieuw beginnen, en zonder rij in het account eerst die maken', async () => {
  const srv = new Fake(), a = skewed(srv, 0); await a.login();
  const id = await a.make(show('A')); a.edit(id, (c, now) => act.start(c, now));
  assert.ok((await a.cloud.saveLive(id, a.shows[id].state)).at, 'nog nooit bijgewerkt');
  assert.ok(await a.cloud.readLive(id));
  await a.cloud.saveLive(id, null, 0); assert.equal(await a.cloud.readLive(id), null);
  assert.ok(srv.data('showprive', id).data.keys.d);
  srv.down = true; await assert.rejects(a.cloud.saveLive(id, a.shows[id].state)); srv.down = false;
  a.store.set(id, { del: true }); await a.sync(); assert.equal(await a.cloud.readLive(id), null);
});

test('overnemen: tijden schuiven mee, "tot 12:00" niet, en vanaf het begin', () => {
  const s0 = show('A', 'B'); s0.timers[0].mode = 'until'; s0.timers[0].until = '14:00';
  const s = change(s0, T0, (c) => act.start(c, T0)), n = takeOver(s, T0 + 60_000, { by: 'x', shift: 5000, rev: 900 });
  assert.deepEqual([n.begun, n.run.start, n.run.target, n.take, n.boss, n.rev], [T0 + 5000, T0 + 5000, s.run.target, 1, 'x', 100_900]);
  assert.equal(s.begun, T0, 'het origineel blijft heel');
  const r = takeOver(n, T0 + 70_000, { by: 'y', restart: true });
  assert.deepEqual([r.begun, running(r), r.take], [null, false, 2]);
});

test('versie uit het account krijgt een hoger nummer dan die versie zelf', () => {
  const r = toRecord({ ...show('A'), rev: 50 });
  assert.equal(adopt({ ...newShow(), rev: 3 }, T0, r).rev, 51, 'anders wint een telefoon met de oude stand');
  assert.equal(adopt({ ...newShow(), rev: 80 }, T0, r).rev, 81);
});

test('naar het account: een oud bericht gaat niet mee', async () => {
  const s = new Fake(), a = device(s), id = await a.make(show('A'));
  a.store.set(id, { packet: { d: 'oud' } }); await a.login(); a.cloud.join(id);
  assert.equal(a.shows[id].packet, null);
});

test('show hier teruggevallen op een oude versie: de goede komt terug uit het account', async () => {
  const s = new Fake(), a = device(s); await a.login();
  const id = await a.make(show('A')), old = structuredClone(a.shows[id].state);
  a.edit(id, add('B')); a.edit(id, add('C')); await a.sync();
  a.store.set(id, { state: old }); // zoals 0.1.35 na herladen deed
  await a.sync();
  assert.deepEqual(names(a.shows[id].state), ['A', 'B', 'C']);
  assert.ok(a.shows[id].state.rev > old.rev + 2);
  // Is de show al begonnen, dan kiest de gebruiker.
  a.store.set(id, { state: change(old, T0, (c) => act.start(c, T0)) });
  const b = device(s); b.shows[id] = structuredClone(a.shows[id]); await b.login(); await b.sync();
  assert.deepEqual([names(b.shows[id].state), b.shows[id].pend?.rows.length], [['A'], 3]);
});

test('overname blijft bekend als de show opnieuw uit het account komt', async () => {
  const s = new Fake(), a = device(s); await a.login();
  const id = await a.make(show('A')); await a.sync();
  a.edit(id, add('B')); a.store.set(id, { state: takeOver(a.shows[id].state, a.time, { by: 'a' }) }); a.edit(id, add('C')); await a.sync();
  const b = device(s); await b.login(); await b.sync();
  assert.equal(takeOf(b.shows[id].state), 1);
});

test('open venster merkt dat een ander venster de show naar het account zette', async () => {
  const s = new Fake(), a = device(s), id = await a.make(show('A')), rec = follow(a.store.get(id), () => a.store.get(id));
  assert.equal(rec.acc, undefined);
  await a.login(); a.cloud.join(id);
  assert.equal(rec.acc, a.cloud.acc);
  assert.equal({ ...rec }.acc, a.cloud.acc);
});

test('wijzigingen die eerder zijn blijven liggen, gaan alsnog naar het account', async () => {
  const s = new Fake(), a = device(s); await a.login();
  const id = await a.make(show('A')); await a.sync();
  const later = () => a.store.set(id, { state: change(a.shows[id].state, a.time, add('B')) }); // zonder dirty, zoals 0.1.35 deed
  const again = () => { a.cloud.checked.clear(); return a.sync(); };
  later(); a.store.set(id, { master: false }); await again();
  assert.equal(s.data('show', id).data.rows.length, 1, 'meebedienen: het hoofdapparaat brengt het weg');
  a.store.set(id, { master: true }); await again();
  assert.deepEqual(s.data('show', id).data.rows.map((r) => r.title), ['A', 'B']);
  assert.equal(Object.keys(a.shows).length, 1, 'geen kopie');
});
