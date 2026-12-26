import test from 'node:test';
import assert from 'node:assert/strict';
import { crewSecret, newKeys, open, packKeys, Room, sign, signTick, unpackKeys } from '../net.js';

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
        if (m.event === 'phx_join') { this.topic = m.topic; setTimeout(reply, 1); }
        if (m.event === 'broadcast') {
          hub.log.push(m.payload.payload);
          for (const o of hub.all) if (o !== this && o.topic === m.topic) setTimeout(() => o.onmessage?.({ data: JSON.stringify({ topic: m.topic, event: 'broadcast', payload: m.payload }) }), 2);
        }
      }
      close() { this.readyState = 3; hub.all.delete(this); setTimeout(() => this.onclose?.(), 0); }
    };
  }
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
  hub.down = false; await wait(1300);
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
  await crew.tick('r1', true); await wait(40);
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
  await crew.tick('r', true); await wait(60);
  assert.deepEqual(got, ['hoofd']);
  await wait(550);
  assert.deepEqual(got, ['hoofd', 'telefoon'], 'daarna staat het al goed en verandert er niets');
});
