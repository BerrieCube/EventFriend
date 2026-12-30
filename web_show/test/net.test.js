import test from 'node:test';
import assert from 'node:assert/strict';
import { act, change, newShow, takeOver } from '../core.js';
import { crewSecret, newKeys, open, packKeys, Room, sign, signTick, unpackKeys, usable } from '../net.js';

// Nagemaakt live-kanaal: stuurt door naar alle anderen, nooit terug.
class Hub {
  constructor() {
    this.all = new Set(); this.down = false; this.log = [];
    const hub = this;
    this.Socket = class {
      constructor() {
        this.readyState = 0;
        setTimeout(() => {
          if (hub.down) return this.onclose?.();
          this.readyState = 1; hub.all.add(this); this.onopen?.();
        }, 1);
      }
      send(t) {
        const m = JSON.parse(t);
        const reply = () => this.onmessage?.({ data: JSON.stringify({ topic: m.topic, event: 'phx_reply', ref: m.ref, payload: { status: 'ok' } }) });
        if (this.dead) return; // netwerk gewisseld: niemand merkt iets
        if (m.event === 'heartbeat') setTimeout(reply, 1);
        if (m.event === 'phx_join') { this.topic = m.topic; setTimeout(reply, 1); }
        if (m.event === 'broadcast') {
          hub.log.push(m.payload.payload);
          for (const o of hub.all) if (o !== this && !o.dead && o.topic === m.topic) setTimeout(() => o.onmessage?.({ data: JSON.stringify({ topic: m.topic, event: 'broadcast', payload: m.payload }) }), 2);
        }
      }
      close() { this.readyState = 3; hub.all.delete(this); setTimeout(() => this.onclose?.(), 0); }
    };
  }
  /** Verbindingen die nu openstaan zijn stil weg, zoals bij wifi naar 4G. */
  swap(...rooms) { for (const r of rooms) r.live.ws.dead = true; }
  cut() { this.down = true; for (const s of [...this.all]) s.close(); }
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const live = (hub) => ({ url: 'ws://x', key: 'k', Socket: hub.Socket });
const st = (rev, x = {}) => ({ rev, name: 'S' + rev, ...x });

test('sleutels: bedienlink heen en terug, vervalsing geweigerd', async () => {
  const k = await newKeys(), other = await newKeys();
  assert.equal(k.id.length, 22);
  assert.deepEqual(await unpackKeys(packKeys(k)), k);
  await assert.rejects(unpackKeys(`${other.d}.${k.pub}`));
  const m = await sign(k, { k: 'state' });
  assert.equal((await open(m, k.id)).k, 'state');
  assert.equal(await open({ ...m, d: m.d.replace('state', 'pong!') }, k.id), null);
  assert.equal(await open(await sign(other, { k: 'state' }), k.id), null);
  assert.equal(await open({}, k.id), null);
});

test('kijkscherm krijgt de stand en kan niets veranderen', async (t) => {
  const hub = new Hub(), k = await newKeys(), seen = [];
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: live(hub), onState() {} });
  await wait(20);
  await ctl.publish(st(5));
  const stage = new Room({ id: k.id, role: 'stage', live: live(hub), onState: (s) => seen.push(s.rev) });
  t.after(() => { ctl.close(); stage.close(); });
  await wait(60);
  assert.deepEqual(seen, [5]);
  assert.equal([...ctl.peers.values()].filter((p) => p.role === 'stage').length, 1);
  await ctl.publish(st(6)); await wait(30);
  assert.deepEqual(seen, [5, 6]);
  const evil = await newKeys();
  stage.send({ t: 'state', ...(await sign({ ...evil, id: k.id }, { k: 'state', state: st(99) })) });
  await wait(30);
  assert.equal(ctl.state.rev, 6);
});

test('later binnenkomen zonder bediening: een ander scherm geeft de stand door', async (t) => {
  const hub = new Hub(), k = await newKeys();
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: live(hub), onState() {} });
  const a = new Room({ id: k.id, role: 'stage', live: live(hub), onState() {} });
  await wait(20); await ctl.publish(st(3)); await wait(40);
  ctl.close();
  const b = new Room({ id: k.id, role: 'crew', live: live(hub), onState() {} });
  t.after(() => { a.close(); b.close(); });
  a.local.close(); b.local.close(); a.local = b.local = null; // alleen via het live-kanaal
  await wait(2100);
  assert.equal(b.state?.rev, 3);
});

test('zonder internet werkt het tweede venster op dezelfde pc', async (t) => {
  const hub = new Hub(); hub.down = true;
  const k = await newKeys();
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: live(hub), onState() {} });
  await ctl.publish(st(2));
  const out = new Room({ id: k.id, role: 'stage', live: live(hub), onState() {} });
  t.after(() => { ctl.close(); out.close(); });
  await wait(60);
  assert.equal(out.state.rev, 2);
  assert.equal(ctl.online, false);
  await ctl.publish(st(3)); await wait(20);
  assert.equal(out.state.rev, 3);
});

test('internet valt weg en komt terug: het scherm loopt bij', async (t) => {
  const hub = new Hub(), k = await newKeys();
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: live(hub), onState() {} });
  const out = new Room({ id: k.id, role: 'stage', live: live(hub), onState() {} });
  t.after(() => { ctl.close(); out.close(); });
  ctl.local.close(); out.local.close(); ctl.local = out.local = null;
  await wait(20); await ctl.publish(st(1)); await wait(30);
  hub.cut(); await wait(10);
  await ctl.publish(st(2)); await wait(30);
  assert.equal(out.state.rev, 1);
  hub.down = false; await wait(1700);
  assert.equal(out.state.rev, 2);
});

test('klokken die verschillen worden gelijkgetrokken', async (t) => {
  const hub = new Hub(), k = await newKeys();
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: live(hub), onState() {} });
  ctl.now = () => Date.now() + 90_000; // de laptop loopt anderhalve minuut voor
  await wait(20); await ctl.publish(st(1));
  const out = new Room({ id: k.id, role: 'stage', live: live(hub), onState() {} });
  t.after(() => { ctl.close(); out.close(); });
  await wait(80);
  assert.ok(Math.abs(out.offset - 90_000) < 60, String(out.offset));
});

test('twee bedieningen tegelijk: overal dezelfde uitkomst', async (t) => {
  const hub = new Hub(), k = await newKeys();
  const mk = (master) => new Room({ id: k.id, role: 'ctl', keys: k, master, live: live(hub), onState() {} });
  const a = mk(true), b = mk(false);
  t.after(() => { a.close(); b.close(); });
  await wait(20); await a.publish(st(1)); await wait(30);
  await Promise.all([a.publish(st(2, { by: 'a' })), b.publish(st(2, { by: 'b' }))]);
  await wait(60);
  assert.equal(a.state.by, b.state.by);
});

test('crew mag afvinken, een kijker en een verzonnen vinkje niet', async (t) => {
  const hub = new Hub(), k = await newKeys(), got = [];
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: live(hub), onState() {}, onTick: (row, done) => got.push([row, done]) });
  const secret = await crewSecret(k);
  assert.equal(secret.length, 22);
  assert.equal(await crewSecret(await unpackKeys(packKeys(k))), secret, 'elke bediening rekent hetzelfde uit');
  const crew = new Room({ id: k.id, role: 'crew', secret, live: live(hub), onState() {} });
  t.after(() => { ctl.close(); crew.close(); });
  await wait(30);
  crew.ask('r1', true); await wait(40);
  assert.deepEqual(got, [['r1', true]], 'één keer, ook al komt het langs twee wegen');
  const again = hub.log.findLast((m) => m.t === 'tick');
  crew.send(again); await wait(40);
  assert.equal(got.length, 1, 'nog eens afspelen doet niets');
  const other = await crewSecret(await newKeys());
  crew.send(await signTick(other, { id: k.id, n: 'x', at: Date.now(), row: 'r2', done: true }));
  crew.send(await signTick(k.id, { id: k.id, n: 'y', at: Date.now(), row: 'r2', done: true }));
  crew.send(await signTick(secret, { id: k.id, n: 'z', at: Date.now() - 600_000, row: 'r2', done: true }));
  crew.send(await signTick(secret, { id: 'andere show', n: 'q', at: Date.now(), row: 'r2', done: true }));
  crew.send({ t: 'tick', d: '{}', s: '!' });
  await wait(60);
  assert.equal(got.length, 1);
});

test('twee bedieningen open: het hoofdapparaat vinkt af, de andere is reserve', async (t) => {
  const hub = new Hub(), k = await newKeys(), got = [];
  const mk = (name, master) => new Room({ id: k.id, role: 'ctl', keys: k, master, live: live(hub), onState() {}, onTick: () => got.push(name) });
  const a = mk('hoofd', true), b = mk('telefoon', false);
  const crew = new Room({ id: k.id, role: 'crew', secret: await crewSecret(k), live: live(hub), onState() {} });
  t.after(() => { a.close(); b.close(); crew.close(); });
  await wait(30);
  crew.ask('r', true); await wait(60);
  assert.deepEqual(got, ['hoofd']);
  await wait(550);
  assert.deepEqual(got, ['hoofd', 'telefoon'], 'daarna staat het al goed en verandert er niets');
});

// ---------- Wisselen van netwerk ----------
const PACE = 0.05; // twintig keer zo snel
async function floor(t, { offset = 0 } = {}) {
  const hub = new Hub(), k = await newKeys(), done = [], lost = [], L = () => ({ ...live(hub), pace: PACE });
  let rows = {};
  const ctl = new Room({ id: k.id, role: 'ctl', keys: k, master: true, live: L(), onState() {}, reachable: async () => true,
    onTick(row, v) { done.push([row, v]); rows = { ...rows, [row]: v }; ctl.publish(st(ctl.state.rev + 1, { rows })); } });
  const crew = new Room({ id: k.id, role: 'crew', secret: await crewSecret(k), live: L(), offset, reachable: async () => true, onLost: (row, why) => lost.push([row, why]),
    onState(s) { for (const [r, a] of crew.asks) if (s.rows?.[r] === a.done) crew.asks.delete(r); } });
  t.after(() => { ctl.close(); crew.close(); });
  for (const r of [ctl, crew]) { r.local.close(); r.local = null; }
  await wait(30); await ctl.publish(st(1)); await wait(40);
  crew.joinedAt -= 60_000; // al een tijd verbonden
  return { hub, ctl, crew, done, lost, k, L };
}

test('telefoon wisselt van netwerk: vinkje komt toch aan, precies één keer', async (t) => {
  const { hub, crew, ctl, done, lost } = await floor(t);
  hub.swap(crew); assert.equal(crew.online, true, 'lijkt nog verbonden');
  crew.ask('r1', true); await wait(8000 * PACE + 60);
  assert.deepEqual([done, crew.asks.size, lost, crew.state.rev], [[['r1', true]], 0, [], ctl.state.rev]);
});

test('seintje van de browser: binnen ongeveer drie seconden weer verbonden', async (t) => {
  const { hub, crew, done } = await floor(t), old = crew.live.ws;
  hub.swap(crew); crew.check(); crew.check(); await wait(3500 * PACE + 40);
  assert.ok(crew.online && crew.live.ws !== old);
  crew.ask('r1', true); await wait(30); assert.equal(done.length, 1);
  const ok = crew.live.ws; crew.check(); await wait(4000 * PACE); assert.equal(crew.live.ws, ok, 'een goede verbinding blijft staan');
});

test('laptop van de bediening wisselt: laatste stand wordt opnieuw gestuurd', async (t) => {
  const { hub, crew, ctl, done } = await floor(t);
  hub.swap(ctl); await ctl.publish(st(7)); await wait(20); assert.equal(crew.state.rev, 1);
  crew.ask('r1', true); ctl.check(); await wait(6000 * PACE + 60);
  assert.deepEqual([crew.state.rev, done.length, crew.asks.size], [8, 1, 0]);
});

test('antwoord raakt kwijt: niet twee keer verwerkt, wel opnieuw gemeld', async (t) => {
  const { hub, crew, ctl, done } = await floor(t);
  crew.ask('r1', true); hub.swap(crew); await wait(4); // vinkje is onderweg, het antwoord niet meer
  await wait(9000 * PACE + 60);
  assert.deepEqual([done.length, crew.asks.size, crew.state.rev], [1, 0, ctl.state.rev]);
});

test('lang geen verbinding: vinkje wacht, en verloopt niet door de tijd', async (t) => {
  const { hub, crew, done, lost } = await floor(t);
  hub.cut(); await wait(10); crew.ask('r1', true); crew.ask('r2', true); crew.ask('r2', false);
  await wait(40_000 * PACE); assert.deepEqual([crew.asks.size, lost], [2, []]);
  hub.down = false; crew.check(); await wait(30_000 * PACE);
  assert.deepEqual([done.sort(), crew.asks.size], [[['r1', true], ['r2', false]], 0]);
});

test('klok van de telefoon loopt tien minuten verkeerd', async (t) => {
  const { hub, crew, done } = await floor(t), real = crew.now;
  crew.now = () => real.call(crew) - 600_000 + 600_000 * (crew.samples.length > 0); // pas goed na een meting
  hub.swap(crew); crew.samples = []; crew.ask('r1', true); await wait(12_000 * PACE);
  assert.equal(done.length, 1);
});

test('bediening staat niet open: na een seconde of twaalf een eerlijke melding', async (t) => {
  const { crew, ctl, lost } = await floor(t);
  ctl.close(); await wait(6000 * PACE); assert.equal(crew.link, 'alone');
  crew.ask('r1', true); await wait(5000 * PACE); assert.equal(lost.length, 0);
  await wait(12_000 * PACE); assert.deepEqual(lost, [['r1', 'alone']]);
});

test('melding: netwerk houdt tegen, server onbereikbaar of geen internet', async (t) => {
  for (const [server, site, want] of [[true, true, 'blocked'], [false, true, 'unreachable'], [false, false, 'offline']]) {
    const hub = new Hub(), k = await newKeys(); hub.down = true;
    const r = new Room({ id: k.id, role: 'stage', live: { ...live(hub), url: 'wss://x.nl/realtime/v1/websocket', pace: PACE }, onState() {}, reachable: async (u) => (u === 'https://x.nl/auth/v1/health' ? server : site) });
    t.after(() => r.close()); r.local.close(); r.local = null;
    await wait(4000 * PACE); assert.equal(r.link, 'busy'); await wait(8000 * PACE); assert.equal(r.link, want);
    hub.down = false; r.check(); await wait(8000 * PACE); assert.equal(r.link, 'alone');
  }
});

test('vijftig telefoons komen tegelijk terug: geen stormloop', async (t) => {
  const { hub, ctl, k, L } = await floor(t), all = [];
  for (let i = 0; i < 50; i++) { const r = new Room({ id: k.id, role: 'crew', live: L(), onState() {} }); r.local.close(); r.local = null; all.push(r); }
  t.after(() => all.forEach((r) => r.close())); await wait(400);
  hub.cut(); await wait(20); await ctl.publish(st(9)); hub.log.length = 0; hub.down = false; for (const r of [ctl, ...all]) r.check();
  await wait(2500);
  assert.ok(all.every((r) => r.state?.rev === 9));
  const states = hub.log.filter((m) => m.t === 'state').length; assert.ok(states < 25, `${states} keer de hele stand`);
});

test('overnemen: het nieuwe apparaat wint, ook van een baas die los verder ging', async (t) => {
  const hub = new Hub(), k = await newKeys(), T = Date.now();
  const s0 = change({ ...newShow(), rev: 5 }, T, (c) => act.start(c, T));
  const mk = (master) => new Room({ id: k.id, role: 'ctl', keys: k, master, live: live(hub), onState() {} });
  const a = mk(true), b = mk(false), kijk = new Room({ id: k.id, role: 'stage', live: live(hub), onState() {} });
  t.after(() => { a.close(); b.close(); kijk.close(); });
  await wait(20); await a.publish(s0); await wait(60);
  // a gaat zonder verbinding verder; b neemt intussen over.
  hub.swap(a);
  await a.publish(change(s0, T + 1, (c) => act.add(c, T + 1, 60_000)));
  const n = takeOver(b.state, Date.now(), { by: 'b' }); b.master = true; await b.publish(n); await wait(60);
  assert.equal(kijk.state.boss, 'b');
  // a is terug: zijn stand telt niet meer, en hij hoort dat hij het niet meer is.
  hub.log.length = 0;
  await b.handle(a.packet); await wait(500);
  assert.equal(b.state.boss, 'b');
  await a.handle(b.packet);
  assert.deepEqual([a.master, a.state.boss, a.state.rev], [false, 'b', n.rev]);
  // Terugnemen kan ook.
  const back = takeOver(a.state, Date.now(), { by: 'a' }); a.master = true; await b.handle((await a.publish(back), a.packet));
  assert.deepEqual([b.master, b.state.boss, b.state.take], [false, 'a', 2]);
});

// ---------- Vinkje komt niet aan terwijl de bediening openstaat ----------
test('oude bewaarde versie zet de show na herladen niet terug', async () => {
  const k = await newKeys(), packet = { t: 'state', ...(await sign(k, { k: 'state', state: st(2) })) };
  assert.equal(usable(packet, st(5)), null, 'ouder dan de show zelf');
  assert.equal(usable(packet, st(2)), packet);
  assert.equal(usable(packet, st(0)), packet, 'show nog leeg');
  for (const x of [null, undefined, {}, { d: 'x' }]) assert.equal(usable(x, st(1)), null);
});

test('show kwam na een overname opnieuw uit het account: vinkje komt aan', async (t) => {
  const { hub, ctl, crew, done, lost, k } = await floor(t);
  // De telefoon kent de show nog van na de overname, de laptop weet dat niet meer.
  await crew.handle({ t: 'state', ...(await sign(k, { k: 'state', state: st(100_005, { take: 1, rows: {} }) })) });
  ctl.state = st(100_005); await ctl.publish(st(100_006, { rows: {} })); await wait(20);
  assert.equal(crew.state.rev, 100_006);
  hub.log.length = 0; crew.ask('r1', true); await wait(12_000 * PACE);
  assert.deepEqual([done, lost, crew.asks.size], [[['r1', true]], [], 0]);
});

test('bediening loopt achter op de telefoon: gelijktrekken en het vinkje toch verwerken', async (t) => {
  const { ctl, crew, done, lost, k } = await floor(t);
  await crew.handle({ t: 'state', ...(await sign(k, { k: 'state', state: st(50, { rows: {} }) })) });
  crew.ask('r1', true); await wait(1400);
  assert.deepEqual([crew.asks.size, lost, ctl.state.rev >= 51, crew.state.rev], [0, [], true, ctl.state.rev]);
  assert.deepEqual(done.at(-1), ['r1', true]);
});

/** Ondertekende stand die bij gelijk nummer wint (sterk) of verliest van [than]. */
async function packed(k, state, than, strong) {
  for (;;) { const m = { t: 'state', ...(await sign(k, { k: 'state', m: true, state })) }; if (!than || (m.s > than.s) === strong) return m; }
}

test('bediening loopt precies één versie achter: haar antwoord heeft hetzelfde nummer en telt toch', async (t) => {
  const { ctl, crew, done, lost, k } = await floor(t);
  // Sterkste handtekening, zodat het antwoord van de bediening het bij gelijk nummer altijd verliest.
  const m = await packed(k, st(2, { rows: { r2: true } })); await crew.handle({ ...m }); crew.packet = { ...m, s: '~' };
  crew.ask('r1', true); await wait(1500);
  assert.deepEqual([done, lost, crew.asks.size, crew.state.rows, crew.state.rev], [[['r1', true]], [], 0, { r1: true }, ctl.state.rev]);
});

test('zelfde nummer, andere inhoud, en bij de bediening staat het al goed: de telefoon neemt dat over', async (t) => {
  const { ctl, crew, lost, k } = await floor(t);
  await ctl.publish(st(2, { rows: { r1: true } })); await wait(30);
  ctl.onTick = () => {}; // staat al zo, dus er verandert niets
  crew.state = st(2, { rows: {} }); crew.packet = { ...(await packed(k, crew.state)), s: '~' };
  crew.ask('r1', true); await wait(12_000 * PACE);
  assert.deepEqual([lost, crew.asks.size, crew.state.rows], [[], 0, { r1: true }]);
});

test('laptop nog op 0.1.35 streept het vinkje af en neemt daarna de stand van de telefoon over', async (t) => {
  const { ctl, crew, done, lost, k } = await floor(t);
  ctl.ticked.clear = () => {}; // vergat verwerkte nummers toen niet
  const send = ctl.send.bind(ctl); ctl.send = (m) => { if (m.t !== 'ack') send(m); }; // en bevestigde niet
  await crew.handle(await packed(k, st(50, { rows: {} })));
  // Pas na de eerste poging komt de nieuwere stand bij de laptop.
  crew.ask('r1', true); await wait(20); assert.equal(done.length, 1);
  await wait(38_000 * PACE);
  assert.deepEqual([lost, crew.asks.size, crew.state.rows, crew.state.rev], [[], 0, { r1: true }, ctl.state.rev]);
});

test('gelijk nummer zonder vinkje onderweg: overal wint nog steeds dezelfde', async (t) => {
  const { crew, k } = await floor(t), a = await packed(k, st(2, { by: 'a' })), b = await packed(k, st(2, { by: 'b' }), a, false);
  await crew.handle(a); await crew.handle(b); assert.equal(crew.state.by, 'a');
});

test('wel een bediening gehoord, maar geen bevestiging: andere melding dan bij niet verwerkt', async (t) => {
  const { ctl, crew, lost, k, L } = await floor(t);
  ctl.close(); await wait(50);
  // Zoals Companion via internet: heeft de sleutels, maar doet niets met vinkjes.
  const comp = new Room({ id: k.id, role: 'ctl', keys: k, live: L(), onState() {} }); t.after(() => comp.close());
  comp.local.close(); comp.local = null;
  await wait(100); crew.ask('r1', true); await wait(40_000 * PACE);
  assert.deepEqual(lost, [['r1', 'unsure']]);
});

test('bediening is er wel maar verwerkt het vinkje niet: dat zegt de melding ook', async (t) => {
  const { ctl, crew, lost } = await floor(t);
  ctl.onTick = () => {};
  crew.ask('weg', true); await wait(40_000 * PACE);
  assert.deepEqual(lost, [['weg', 'refused']]);
});

test('klok van de telefoon verkeerd en nog niet gemeten: de bediening zegt hoe laat het is', async (t) => {
  const { ctl, crew, done, lost } = await floor(t);
  ctl.now = () => Date.now() + 600_000; // de klokken schelen tien minuten
  const pong = crew.handle.bind(crew); crew.handle = (m, via) => (m?.t === 'pong' ? undefined : pong(m, via)); // te traag om te meten
  crew.ask('r1', true); await wait(12_000 * PACE);
  assert.deepEqual([done, lost], [[['r1', true]], []]);
});

test('laptop is stil weg terwijl hij open lijkt: het vinkje wacht tot die terug is', async (t) => {
  const { hub, ctl, crew, done, lost } = await floor(t);
  hub.swap(ctl); crew.ask('r1', true); await wait(38_000 * PACE);
  assert.deepEqual([done, lost], [[['r1', true]], []]);
});

test('een vreemde kan geen antwoord van de bediening namaken', async (t) => {
  const { ctl, crew, lost } = await floor(t), evil = await newKeys();
  ctl.close(); await wait(100);
  crew.ask('r1', true); const { n } = crew.asks.get('r1');
  await crew.handle({ t: 'ack', ...(await sign({ ...evil, id: crew.id }, { k: 'ack', n, now: Date.now() + 9e6 })) });
  assert.equal(crew.asks.get('r1').got, undefined); assert.equal(crew.offset, 0);
});
