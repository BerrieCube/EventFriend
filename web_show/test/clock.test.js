// Kloklink: het scherm van de spreker krijgt alleen de klok.
import test from 'node:test';
import assert from 'node:assert/strict';
import { act, change, face, forClock, newSec, newShow, newTimer, newTodo, settle, takeOver } from '../core.js';
import { clockKeys, crewSecret, newKeys, open, packKeys, Room, sign, unpackKeys } from '../net.js';

/** Nagemaakt live-kanaal dat onthoudt wat er per kanaal over de lijn gaat. */
class Hub {
  constructor() {
    this.all = new Set(); this.log = [];
    const hub = this;
    this.Socket = class {
      constructor() { this.readyState = 0; setTimeout(() => { if (hub.down) return this.onclose?.(); this.readyState = 1; hub.all.add(this); this.onopen?.(); }, 1); }
      send(t) {
        const m = JSON.parse(t), back = () => this.onmessage?.({ data: JSON.stringify({ topic: m.topic, event: 'phx_reply', ref: m.ref, payload: { status: 'ok' } }) });
        if (this.dead) return;
        if (m.event === 'heartbeat') setTimeout(back, 1);
        if (m.event === 'phx_join') { this.topic = m.topic; setTimeout(back, 1); }
        if (m.event !== 'broadcast') return;
        hub.log.push({ topic: m.topic, m: m.payload.payload });
        for (const o of hub.all) if (o !== this && !o.dead && o.topic === m.topic) setTimeout(() => o.onmessage?.({ data: JSON.stringify({ topic: m.topic, event: 'broadcast', payload: m.payload }) }), 2);
      }
      close() { this.readyState = 3; hub.all.delete(this); setTimeout(() => this.onclose?.(), 0); }
    };
  }
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), PACE = 0.05;
const T = Date.now();
/** Verzonnen show met op elke plek een herkenbaar geheim. */
function secretShow() {
  const sec = { ...newSec('GEHEIM-onderdeel') }, a = newTimer({ title: 'Opening', speaker: 'Spreker A', note: 'GEHEIM-notitie', sec: sec.id }), b = newTimer({ title: 'GEHEIM-volgende', speaker: 'GEHEIM-wie', note: 'GEHEIM-notitie2', sec: sec.id });
  let s = { ...newShow('Congres'), secs: [sec], timers: [a, b, newTodo({ title: 'GEHEIM-punt', speaker: 'GEHEIM-x', note: 'GEHEIM-y', sec: sec.id })], cur: a.id, jobKey: 'GEHEIM-klus', more: { x: 'GEHEIM-meer' }, boss: 'GEHEIM-apparaat' };
  s.msgs.push({ id: 'g', text: 'GEHEIM-klaargezet', flash: false });
  s = change(s, T, (c) => { act.start(c, T); act.say(c, T, 'GEHEIM-crewbericht'); });
  return s;
}
async function rooms(t, { offline = false } = {}) {
  const hub = new Hub(), k = await newKeys(), ck = await clockKeys(k), all = [];
  const live = () => (offline ? null : { url: 'ws://x', key: 'k', Socket: hub.Socket, pace: PACE });
  const mk = (role, x = {}) => {
    const r = new Room({ id: k.id, role, keys: role === 'ctl' ? k : undefined, live: live(), onState() {}, reachable: async () => true, ...x });
    if (!offline) { r.local?.close(); r.local = null; r.clockReady?.then((c) => { c?.local?.close(); if (c) c.local = null; }); }
    all.push(r); return r;
  };
  t.after(() => all.forEach((r) => r.close()));
  return { hub, k, ck, mk, clock: (x) => mk('stage', { id: ck.id, ...x }), on: (id) => hub.log.filter((x) => x.topic === 'realtime:show-' + id).map((x) => x.m) };
}
const looks = (s, now) => { const f = face(s, now), m = s.msgs.find((x) => x.id === s.stage); return { f: { ...f, speaker: f.speaker ?? '', paused: !!f.paused }, msg: f.tone === 'black' || !m ? null : [m.text, !!m.flash], clock: s.clock, name: s.name }; };

test('wat er over de lijn gaat naar het klokscherm: geen notities, crewberichten of draaiboek', async (t) => {
  const { hub, k, ck, mk, clock, on } = await rooms(t), ctl = mk('ctl', { master: true }), kijk = clock();
  await wait(40); let s = secretShow(); await ctl.publish(s); await wait(40);
  s = change(s, T, (c) => { c.stage = c.msgs[0].id; }); await ctl.publish(s); await wait(40);
  assert.equal(kijk.state.rev, s.rev);
  const line = on(ck.id); assert.ok(line.some((m) => m.t === 'state'));
  const text = JSON.stringify(line) + JSON.stringify(kijk.state);
  assert.ok(!text.includes('GEHEIM'), text.match(/GEHEIM[\w-]*/)?.[0]);
  assert.ok(text.includes('Graag afronden')); assert.ok(!text.includes('Harder praten'), 'alleen het bericht dat nu in beeld staat');
  assert.ok(JSON.stringify(on(k.id)).includes('GEHEIM-notitie'), 'de crew krijgt nog alles');
});

test('uit de kloklink en alles wat erlangs komt is de crewlink niet af te leiden', async (t) => {
  const { k, ck, mk, clock, on } = await rooms(t), ctl = mk('ctl', { master: true }); clock();
  await wait(40); await ctl.publish(secretShow()); await wait(100);
  assert.notEqual(ck.id, k.id); assert.match(ck.id, /^[\w-]{22}$/);
  const line = JSON.stringify(on(ck.id)), crew = await crewSecret(k);
  for (const [n, v] of Object.entries({ id: k.id, pub: k.pub, d: k.d, crew, sig: ctl.packet.s, kd: ck.d })) assert.ok(!line.includes(v), n);
  // Wat een kijker kan proberen: elke openbare sleutel die langskomt als show openen.
  for (const m of on(ck.id).filter((x) => x.p)) assert.equal(m.p, ck.pub);
  // De letter k in een v of c veranderen: zelfde kanaal, dus ook dan geen draaiboek.
  const crewView = mk('crew', { id: ck.id }); await wait(60);
  assert.equal(crewView.state.only, 'klok'); assert.ok(!JSON.stringify(crewView.state).includes('GEHEIM'));
  // En met een vinkje gebeurt er niets.
  assert.equal(await open(on(ck.id).find((m) => m.t === 'state'), k.id), null);
});

test('elke bediening maakt dezelfde kloklink, en de sleutels kloppen', async () => {
  for (let i = 0; i < 20; i++) {
    const k = await newKeys(), a = await clockKeys(k), b = await clockKeys(await unpackKeys(packKeys(k)));
    assert.deepEqual(a, b); assert.deepEqual(await unpackKeys(packKeys(a)), a);
    assert.equal((await open(await sign(a, { x: 1 }), a.id)).x, 1);
  }
});

test('het klokscherm ziet er precies zo uit als met de hele show', () => {
  const base = secretShow(), now = T + 3000;
  const forms = [(c) => {}, (c) => act.pause(c, now), (c) => { c.view = 'black'; c.stage = c.msgs[0].id; }, (c) => { c.view = 'clock'; c.big = 'hms'; }, (c) => { c.stage = c.msgs[1].id; c.msgs[1].flash = true; },
    (c) => { c.clock = 'hms'; act.add(c, now, 60_000); }, (c) => { c.timers[0].mode = 'clock'; c.timers[0].tod = 'hms'; }, (c) => { Object.assign(c.timers[1], { mode: 'until', until: '23:15' }); act.play(c, now, c.timers[1].id); },
    (c) => { Object.assign(c.timers[1], { mode: 'up', dur: 0 }); act.play(c, now, c.timers[1].id); }, (c) => { Object.assign(c.timers[1], { mode: 'until', until: '23:15' }); act.select(c, now, c.timers[1].id); }, (c) => { c.view = 'clock'; c.timers[0].tod = 'hms'; },
    (c) => { c.timers = []; }, (c) => { c.timers[0].auto = true; }, (c) => { for (const x of c.timers) x.auto = true; }, (c) => { c.timers[0].auto = true; act.pause(c, now); }];
  for (const [i, fn] of forms.entries()) {
    const s = change(base, now, fn), thin = JSON.parse(JSON.stringify(forClock(s)));
    for (const dt of [0, 500, 500_000, 595_000, 620_000, 1_250_000, 4e6]) assert.deepEqual(looks(thin, now + dt), looks(s, now + dt), `vorm ${i} na ${dt}`);
  }
  // Oude show van vóór versie 2, met de kleine klok als waar/onwaar.
  const old = { ...base, v: undefined, big: 'hms', clock: true, view: 'clock' };
  assert.deepEqual(looks(forClock(old), now), looks(old, now));
  assert.deepEqual(forClock({ rev: 3, name: 'x' }).timers, []);
});

test('automatisch door: alleen de timers die vanzelf volgen gaan mee', () => {
  let s = secretShow(); s = change(s, T, (c) => { c.timers[0].auto = true; c.timers.splice(2, 0, newTimer({ title: 'DERDE', sec: c.timers[0].sec })); });
  const thin = forClock(s); assert.deepEqual(thin.timers.map((x) => x.title), ['Opening', 'GEHEIM-volgende']);
  assert.ok(!JSON.stringify(thin).includes('notitie'));
  assert.equal(settle(thin, T + 700_000).cur, s.timers[1].id);
});

test('oude kloklink en crewlink blijven werken naast de nieuwe', async (t) => {
  const { mk, clock } = await rooms(t), ctl = mk('ctl', { master: true }), oud = mk('stage'), crew = mk('crew'), nieuw = clock();
  await wait(40); let s = secretShow(); await ctl.publish(s); await wait(40);
  for (const r of [oud, crew, nieuw]) assert.equal(r.state.rev, s.rev);
  assert.equal(crew.state.timers[0].note, 'GEHEIM-notitie'); assert.equal(oud.link, 'ok'); assert.equal(nieuw.link, 'ok');
  await wait(900);
  assert.equal(ctl.screens, 3, 'ook het klokscherm telt mee');
});

test('later openen, en zonder internet op dezelfde computer', async (t) => {
  for (const offline of [false, true]) {
    const { mk, clock } = await rooms(t, { offline }), ctl = mk('ctl', { master: true });
    await wait(40); const s = secretShow(); await ctl.publish(s); await wait(20);
    const kijk = clock(); await wait(80); assert.equal(kijk.state?.rev, s.rev, `offline ${offline}`);
    await ctl.publish(change(s, T, (c) => act.pause(c, T))); await wait(30); assert.equal(kijk.state.run.start, null);
  }
});

test('klokscherm wisselt van netwerk en loopt bij; de klok van de laptop is de baas', async (t) => {
  const { mk, clock } = await rooms(t), ctl = mk('ctl', { master: true, offset: 0 });
  ctl.now = () => Date.now() + 90_000;
  await wait(40); let s = secretShow(); await ctl.publish(s); const kijk = clock(); await wait(80);
  assert.ok(Math.abs(kijk.offset - 90_000) < 60, String(kijk.offset));
  kijk.live.ws.dead = true; await ctl.publish(s = change(s, T, (c) => act.pause(c, T))); await wait(20); assert.notEqual(kijk.state.rev, s.rev);
  kijk.check(); await wait(4500 * PACE + 60); assert.equal(kijk.state.rev, s.rev);
  // Ook de laptop zelf wisselt: het seintje van de browser geldt voor beide verbindingen.
  const c = await ctl.clockReady; ctl.live.ws.dead = c.live.ws.dead = true; await ctl.publish(s = change(s, T, (x) => act.start(x, T)));
  ctl.check(); await wait(4500 * PACE + 60); assert.equal(kijk.state.rev, s.rev);
});

test('andere bediening zonder deze vernieuwing: de laptop geeft het door aan de klok', async (t) => {
  const { mk, clock } = await rooms(t), ctl = mk('ctl', { master: true }), comp = mk('ctl'), kijk = clock();
  await comp.clockReady.then((c) => c.close()); comp.clock = null; // zoals Companion-module 0.2.1
  await wait(40); let s = secretShow(); await ctl.publish(s); await wait(40);
  await comp.publish(s = change(comp.state, T, (c) => act.pause(c, T))); await wait(60);
  assert.equal(kijk.state.rev, s.rev); assert.equal(kijk.state.run.start, null);
});

test('twee bedieningen tegelijk: de klok toont wat de bediening ook toont', async (t) => {
  for (let i = 0; i < 12; i++) {
    const { mk, clock } = await rooms(t), a = mk('ctl', { master: true }), b = mk('ctl'), kijk = clock();
    await wait(30); const s = secretShow(); await a.publish(s); await wait(30);
    await Promise.all([a.publish(change(s, T, (c) => { c.view = 'clock'; })), b.publish(change(s, T, (c) => { c.view = 'black'; }))]);
    await wait(60);
    assert.equal(a.state.view, b.state.view); assert.equal(kijk.state.view, a.state.view, `ronde ${i}`);
  }
});

test('laptop loopt achter op de klok: de eerste druk op een knop telt weer', async (t) => {
  const { mk, clock } = await rooms(t), a = mk('ctl', { master: true }), b = mk('ctl'), kijk = clock();
  await wait(40); const s = secretShow(); await a.publish(s); await wait(40);
  const c = await a.clockReady; a.live.ws.dead = c.live.ws.dead = true; // laptop stil weg
  let n = s; for (let i = 0; i < 4; i++) { n = change(n, T, (x) => act.add(x, T, 60_000)); await b.publish(n); }
  await wait(30); assert.equal(kijk.state.rev, n.rev); b.close(); a.check(); await wait(4500 * PACE + 400);
  const mine = change(a.state, T, (x) => act.pause(x, T)); await a.publish(mine); await wait(2200);
  assert.equal(kijk.state.run.start, null); assert.equal(kijk.state.rev, a.state.rev);
});

test('overnemen op een ander apparaat: de klok volgt het nieuwe', async (t) => {
  const { mk, clock } = await rooms(t), a = mk('ctl', { master: true }), b = mk('ctl'), kijk = clock();
  await wait(40); const s = secretShow(); await a.publish(s); await wait(40);
  a.live.ws.dead = (await a.clockReady).live.ws.dead = true;
  b.master = true; const n = takeOver(b.state, T, { by: 'b' }); await b.publish(n); await wait(40);
  assert.equal(kijk.state.rev, n.rev);
  await (await a.clockReady).show(change(s, T, (c) => act.pause(c, T)), 'zz'); await b.publish(change(b.state, T, (c) => { c.view = 'clock'; })); await wait(40);
  assert.equal(kijk.state.view, 'clock');
});

test('links intrekken stopt ook de nieuwe kloklink', async (t) => {
  const { mk, clock } = await rooms(t), ctl = mk('ctl', { master: true }), kijk = clock();
  await wait(40); const s = secretShow(); await ctl.publish(s); await ctl.publish({ ...s, rev: s.rev + 1, closed: true }); await wait(40);
  assert.equal(kijk.state.closed, true);
});

test('wie alleen de kloklink heeft, kan de klok niet veranderen', async (t) => {
  const { ck, mk, clock } = await rooms(t), ctl = mk('ctl', { master: true }), a = clock(), b = clock();
  await wait(40); const s = secretShow(); await ctl.publish(s); await wait(40);
  const evil = await newKeys(), fake = { ...forClock(s), rev: 999 };
  a.send({ t: 'state', ...(await sign({ ...evil, id: ck.id }, { k: 'state', m: true, state: fake })) }); await wait(40);
  assert.equal(b.state.rev, s.rev); assert.equal(ctl.state.rev, s.rev);
  await ctl.publish(change(s, T, (c) => act.pause(c, T))); assert.equal(ctl.state.rev, s.rev + 1);
});

test('afsluiten terwijl er nog een bericht klaarstaat geeft geen fout', async () => {
  const k = await newKeys();
  const r = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: null, onState() {} });
  await r.clockReady;
  const sent = r.publish(newShow('Congres'));
  r.close();
  await sent;
});
