import test from 'node:test';
import assert from 'node:assert/strict';
import { act, change, clocks, current, newShow, newTimer, newTodo, running } from '../../web_show/core.js';
import { newKeys, packKeys, Room } from '../../web_show/net.js';
import { Fake } from '../../web_show/test/hulp/server.mjs';
import Module from '../src/main.js';
import { readLink } from '../src/link.js';

const wait = (n) => new Promise((r) => setTimeout(r, n));
async function until(fn, ms = 4000) { for (const a = Date.now(); Date.now() - a < ms;) { if (fn()) return; await wait(20); } assert.fail('duurde te lang: ' + fn); }
let port = 55410;

/** Testserver, een show in "ShowFriend" en de module in een nagemaakte Companion. */
async function setup(t, { link, show } = {}) {
  const srv = new Fake().listen(++port), live = { url: `ws://127.0.0.1:${port}/realtime/v1/websocket`, key: 'openbaar' }, keys = await newKeys();
  const s = show ?? (() => { const x = newShow('Congres'); x.timers = [newTimer({ title: 'Opening', dur: 600_000 }), newTodo({ title: 'Licht' }), newTimer({ title: 'Keynote $(x:y)', speaker: 'Anna' })]; x.cur = x.timers[0].id; return x; })();
  const web = new Room({ id: keys.id, role: 'ctl', keys, master: true, live, onState() {} });
  web.local.close(); web.local = null;
  await until(() => web.online); await web.publish(change(s, Date.now(), () => {}));
  const c = { status: [], vars: {}, logs: [], actions: {}, feedbacks: {}, presets: {}, sections: [], checks: 0 };
  const ctx = {
    _isInstanceContext: true, id: 'x', label: 'mijnshow', upgradeScripts: [], updateStatus: (k, m) => c.status.push([k, m]), setActionDefinitions: (a) => { c.actions = a; }, setFeedbackDefinitions: (f) => { c.feedbacks = f; },
    setPresetDefinitions: (a, b) => { c.sections = a; c.presets = b; }, setVariableDefinitions: (d) => { c.defs = d; }, setVariableValues: (x) => { Object.assign(c.vars, x); c.sets = (c.sets ?? 0) + 1; }, checkFeedbacks: () => c.checks++, checkAllFeedbacks() {},
  };
  Module.live = live;
  const m = new Module(ctx); m.log = (l, x) => c.logs.push([l, x]);
  const bed = 'https://eventfriend.app/show/#b=' + packKeys(keys);
  await m.init({}, true, { link: link ?? bed });
  t.after(async () => { await m.destroy(); web.close(); srv.server.closeAllConnections?.(); srv.server.close(); for (const x of srv.socks ?? []) x.destroy(); });
  return { srv, web, keys, m, c, bed, last: () => c.status.at(-1), press: (id, options = {}) => c.actions[id].callback({ options }), is: (id, options = {}) => c.feedbacks[id].callback({ options }) };
}
const join = (x) => { x.m.show.room.local?.close(); x.m.show.room.local = null; return until(() => x.last()[0] === 'ok'); };

test('verbinden, knoppen en tijd komen aan beide kanten overeen', async (t) => {
  const x = await setup(t); await join(x); const { web, c, press, is } = x;
  assert.deepEqual([c.vars.time, c.vars.title, c.vars.next, c.vars.show, c.vars.state], ['10:00', 'Opening', 'Keynote $(x:y)', 'Congres', 'klaar']);
  press('toggle'); await until(() => running(web.state)); assert.equal(is('running'), true); assert.equal(is('tone', { tone: 'ok' }), true);
  press('add', { seconds: 60 }); await until(() => web.state.run.adj === 60_000); assert.match(c.vars.time, /^1[01]:/);
  press('add', { seconds: -595 }); await until(() => c.vars.time < '01:59'); assert.equal(is('tone', { tone: 'warn' }), true);
  press('next'); await until(() => current(web.state).title.startsWith('Keynote')); assert.deepEqual([c.vars.speaker, c.vars.next], ['Anna', '']);
  press('previous'); await until(() => current(web.state).title === 'Opening');
  press('pause'); await until(() => !running(web.state)); assert.equal(c.vars.state, 'pauze');
  press('play', { timer: web.state.timers[2].id }); await until(() => running(web.state) && current(web.state).title.startsWith('Keynote'));
  assert.equal(is('timer', { timer: web.state.timers[2].id }), true);
  press('reset'); await until(() => !running(web.state));
  assert.deepEqual(c.logs.filter(([l]) => l === 'warn'), []);
});

test('beeld en berichten', async (t) => {
  const x = await setup(t); await join(x); const { web, press, is, c } = x, id = web.state.msgs[0].id;
  press('view', { what: 'black', how: 'toggle' }); await until(() => web.state.view === 'black'); assert.ok(is('view', { what: 'black' })); assert.equal(c.vars.time, '10:00', 'tijd blijft op de knop');
  press('view', { what: 'clock', how: 'off' }); await wait(60); assert.equal(web.state.view, 'black');
  press('view', { what: 'black', how: 'toggle' }); await until(() => web.state.view === 'timer');
  press('message', { message: id, how: 'toggle' }); await until(() => web.state.stage === id); assert.ok(is('message', { message: id })); assert.equal(c.vars.message, 'Graag afronden');
  press('message', { message: 'bestaat-niet', how: 'on' }); await wait(60); assert.equal(web.state.stage, id);
  press('hide'); await until(() => web.state.stage === null);
  press('crew', { text: ' Deuren open ' }); await until(() => web.state.crew.at(-1)?.text === 'Deuren open');
});

test('knop en laptop tegelijk op volgende: één stap, niet twee', async (t) => {
  const show = newShow('X'); show.timers = ['A', 'B', 'C', 'D'].map((title) => newTimer({ title })); show.cur = show.timers[0].id;
  const x = await setup(t, { show }); await join(x);
  for (const want of ['B', 'C']) {
    const s = x.web.state; x.press('next'); await x.web.publish(change(s, x.web.now(), (c) => act.step(c, x.web.now(), 1))); await wait(150);
    assert.deepEqual([current(x.web.state).title, x.c.vars.title], [want, want]);
  }
});

test('zonder verbinding doet een knop niets, en daarna klopt alles weer', async (t) => {
  const x = await setup(t); await join(x); const { srv, web, press, is, c } = x;
  srv.nolive = true; for (const s of srv.socks) s.destroy(); await until(() => !x.m.show.ready); assert.equal(is('offline'), true);
  const rev = web.state.rev; press('next'); press('toggle'); assert.equal(x.m.show.state.rev, rev); assert.equal(c.logs.filter(([l]) => l === 'warn').length, 2);
  srv.nolive = false; await until(() => x.m.show.ready && x.last()[0] === 'ok', 8000);
  press('toggle'); await until(() => running(web.state)); assert.equal(is('offline'), false);
});

test('instellingen: lege, verkeerde, vernieuwde en nieuwe link', async (t) => {
  const x = await setup(t, { link: '' }); assert.deepEqual([x.last()[0], x.c.vars.time], ['bad_config', '--:--']);
  for (const l of ['hallo', 'https://eventfriend.app/show/#c=abc.def', 'https://eventfriend.app/show/#b=kapot']) { await x.m.configUpdated({}, { link: l }); assert.equal(x.last()[0], 'bad_config'); assert.ok(!x.last()[1].includes('kapot')); }
  await x.m.configUpdated({}, { link: ` ${x.bed}\n` }); await join(x);
  await x.web.publish({ ...x.web.state, rev: x.web.state.rev + 1, closed: true }); await until(() => x.last()[0] === 'bad_config'); assert.match(x.last()[1], /vernieuwd/);
  assert.equal(x.m.show.ready, false);
  await assert.rejects(readLink('#k=' + x.keys.id), /geen bedienlink/);
  assert.ok(!JSON.stringify([x.c.status, x.c.logs]).includes(x.keys.d), 'sleutel nooit in meldingen');
});

test('ShowFriend dicht: duidelijke melding', async (t) => {
  const x = await setup(t); await join(x); x.web.close(); await until(() => x.last()[1].includes('nergens open'), 8000);
});

test('kant-en-klare knoppen verwijzen alleen naar dingen die bestaan', async (t) => {
  const x = await setup(t); await join(x); await until(() => x.c.sections.length === 2);
  const { presets, sections, actions, feedbacks, defs } = x.c, used = sections.flatMap((s) => s.definitions.flatMap((g) => g.presets));
  assert.deepEqual([...used].sort(), Object.keys(presets).sort());
  for (const p of Object.values(presets)) {
    for (const a of p.steps[0].down) { assert.ok(actions[a.actionId], a.actionId); assert.deepEqual(Object.keys(a.options).sort(), actions[a.actionId].options.map((o) => o.id).sort()); }
    for (const f of p.feedbacks) { assert.ok(feedbacks[f.feedbackId]); assert.deepEqual(Object.keys(f.options).sort(), feedbacks[f.feedbackId].options.map((o) => o.id).sort()); }
    for (const [, l, v] of p.style.text.matchAll(/\$\((.*?):(.*?)\)/g)) assert.ok(l === 'mijnshow' && defs[v], p.style.text);
  }
  x.web.publish(change(x.web.state, Date.now(), (c) => { c.timers.push(newTimer({ title: 'Panel' })); })); await until(() => Object.values(x.c.presets).some((p) => p.name === '3. Panel'));
});

test('stil als er niets verandert', async (t) => {
  const x = await setup(t); await join(x); await wait(400); const n = [x.c.sets, x.c.checks]; await wait(900);
  assert.ok(x.c.sets - n[0] <= 1 && x.c.checks === n[1], 'hooguit de huidige tijd');
});
