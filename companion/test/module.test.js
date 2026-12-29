import test from 'node:test';
import assert from 'node:assert/strict';
import { act, change, clocks, current, newShow, newTimer, newTodo, running } from '../../web_show/core.js';
import { newKeys, packKeys, Room } from '../../web_show/net.js';
import { Fake } from '../../web_show/test/hulp/server.mjs';
import WebSocket from 'ws';
import { cleanCode, command, Companion, forCompanion, newCode, PORT } from '../../web_show/companion.js';
import Module from '../src/main.js';
import { readLink } from '../src/link.js';

const wait = (n) => new Promise((r) => setTimeout(r, n));
async function until(fn, ms = 4000) { for (const a = Date.now(); Date.now() - a < ms;) { if (fn()) return; await wait(20); } assert.fail('duurde te lang: ' + fn); }
let port = 55410;

/** Testserver, een show in "ShowFriend" en de module in een nagemaakte Companion. */
async function setup(t, { link, show, config = {} } = {}) {
  const srv = new Fake().listen(++port), live = { url: `ws://127.0.0.1:${port}/realtime/v1/websocket`, key: 'openbaar' }, keys = await newKeys();
  const s = show ?? (() => { const x = newShow('Congres'); x.timers = [newTimer({ title: 'Opening', dur: 600_000 }), newTodo({ title: 'Licht' }), newTimer({ title: 'Keynote $(x:y)', speaker: 'Anna' })]; x.cur = x.timers[0].id; return x; })();
  const web = new Room({ id: keys.id, role: 'ctl', keys, master: true, live, onState() {} });
  web.local.close(); web.local = null;
  await until(() => web.online); await web.publish(change(s, Date.now(), () => {}));
  const c = { status: [], vars: {}, logs: [], actions: {}, feedbacks: {}, presets: {}, sections: [], checks: 0 };
  const ctx = {
    _isInstanceContext: true, id: 'x', label: 'mijnshow', upgradeScripts: [], updateStatus: (k, m) => c.status.push([k, m]), setActionDefinitions: (a) => { c.actions = a; }, setFeedbackDefinitions: (f) => { c.feedbacks = f; },
    setPresetDefinitions: (a, b) => { c.sections = a; c.presets = b; }, setVariableDefinitions: (d) => { c.defs = d; }, setVariableValues: (x) => { Object.assign(c.vars, x); c.sets = (c.sets ?? 0) + 1; }, checkFeedbacks: () => c.checks++, checkAllFeedbacks() {}, saveConfig: (x) => { c.config = x; },
  };
  Module.live = live;
  const m = new Module(ctx); m.log = (l, x) => c.logs.push([l, x]);
  const bed = 'https://eventfriend.app/show/#b=' + packKeys(keys);
  await m.init(config, true, { link: link ?? bed });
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
  const x = await setup(t, { link: '', config: { mode: 'internet' } }); assert.deepEqual([x.last()[0], x.c.vars.time], ['bad_config', '--:--']);
  for (const l of ['hallo', 'https://eventfriend.app/show/#c=abc.def', 'https://eventfriend.app/show/#b=kapot']) { await x.m.configUpdated({ mode: 'internet' }, { link: l }); assert.equal(x.last()[0], 'bad_config'); assert.ok(!x.last()[1].includes('kapot')); }
  await x.m.configUpdated({ mode: 'internet' }, { link: ` ${x.bed}\n` }); await join(x);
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

// ---------- Rechtstreeks, zonder internet ----------
let lport = 55480;
class Browser extends WebSocket { constructor(u) { super(u, { origin: Browser.origin }); } }
Browser.origin = 'https://eventfriend.app';
/** Module die wacht, en ShowFriend in de browser met een eigen show. */
async function local(t, extra = {}) {
  const c = { status: [], vars: {}, logs: [], sets: 0 }, port = ++lport;
  const ctx = { _isInstanceContext: true, id: 'x', label: 'mijnshow', upgradeScripts: [], updateStatus: (k, m) => c.status.push([k, m]), setActionDefinitions: (a) => { c.actions = a; }, setFeedbackDefinitions: (f) => { c.feedbacks = f; }, setPresetDefinitions() {}, setVariableDefinitions() {}, setVariableValues: (x) => Object.assign(c.vars, x), checkFeedbacks() {}, checkAllFeedbacks() {}, saveConfig: (x) => { c.config = x; } };
  const m = new Module(ctx); m.log = (l, x) => c.logs.push([l, x]);
  await m.init({ port, ...extra }, true, {}); t.after(() => m.destroy());
  const page = (name, pace = 0.05) => {
    const p = { status: [], show: change((() => { const x = newShow(name); x.timers = [newTimer({ title: 'Opening', note: 'geheim' }), newTimer({ title: 'Keynote' })]; x.cur = x.timers[0].id; return x; })(), Date.now(), () => {}) };
    p.comp = new Companion({ Socket: Browser, pace, snapshot: () => ({ state: p.show, now: Date.now() + (p.shift ?? 0) }), onStatus: (s) => p.status.push(s), onCommand: (fn) => p.apply(fn) });
    p.apply = (fn) => { const now = Date.now() + (p.shift ?? 0); p.show = change(p.show, now, (x) => fn(x, now)); p.comp.push(); };
    p.use = (code = c.config.code) => p.comp.use({ port, code }); t.after(() => p.comp.close());
    return p;
  };
  return { m, c, port, page, press: (id, options = {}) => c.actions[id].callback({ options }), last: () => c.status.at(-1) };
}

test('rechtstreeks: code, bediening en tijd, zonder internet', async (t) => {
  const x = await local(t), p = x.page('Zaal A'); await until(() => x.last()[0] === 'unknown_warning');
  assert.equal(x.c.config.code.length, 8); assert.match(x.last()[1], new RegExp(x.c.config.code.slice(0, 4) + '-'));
  x.press('next'); assert.equal(x.c.logs.at(-1)[0], 'warn');
  p.shift = 90_000; p.use(x.c.config.code.toLowerCase().replace(/^(.{4})/, '$1 - ')); await until(() => x.last()[0] === 'ok');
  assert.deepEqual([p.comp.status, x.c.vars.show, x.c.vars.time], ['on', 'Zaal A', '10:00']);
  x.press('toggle'); await until(() => running(p.show)); await until(() => x.c.vars.state === 'loopt'); assert.match(x.c.vars.time, /^(10:00|09:59)$/, 'andere klok telt niet mee');
  x.press('add', { seconds: 60 }); await until(() => p.show.run.adj === 60_000);
  x.press('next'); await until(() => x.c.vars.title === 'Keynote'); assert.equal(current(p.show).title, 'Keynote');
  p.apply((c, now) => act.pause(c, now)); await until(() => x.c.vars.state === 'pauze');
  x.press('crew', { text: 'Hallo' }); await until(() => p.show.crew.at(-1)?.text === 'Hallo');
  assert.ok(!JSON.stringify(x.m.show.state).includes('geheim'), 'notities blijven in ShowFriend');
});

test('rechtstreeks: verkeerde code, vreemde website, raden en namaak', async (t) => {
  const x = await local(t), p = x.page('A'); await until(() => x.last()[0] === 'unknown_warning');
  p.use('AAAA-AAAA'); await until(() => p.comp.status === 'code'); await wait(200); assert.deepEqual([p.status, x.m.show.ready], [['busy', 'code'], false]);
  Browser.origin = 'https://kwaad.nl'; p.use(); await until(() => p.comp.status === 'none'); Browser.origin = 'https://eventfriend.app';
  for (let i = 0; i < 10; i++) { p.use('BBBBBBBB'); await until(() => p.comp.status === 'code'); }
  p.use(); await until(() => p.comp.status === 'code'); assert.equal(x.m.show.ready, false, 'na tien fouten even dicht, ook met de goede code');
  // Iets anders op die poort dat zegt dat alles goed is: krijgt niets te zien.
  const { WebSocketServer } = await import('ws'), got = [], fake = new WebSocketServer({ port: ++lport, host: '127.0.0.1' }); t.after(() => { for (const c of fake.clients) c.terminate(); fake.close(); });
  fake.on('connection', (ws) => { ws.send('{"t":"hello","n":"1"}'); ws.on('message', (m) => { got.push(JSON.parse(m).t); ws.send('{"t":"ok","p":"x"}'); ws.send('{"t":"do","a":"next","v":[]}'); }); });
  const rev = p.show.rev; p.comp.use({ port: lport, code: x.c.config.code }); await until(() => p.comp.status === 'code'); await wait(50); assert.deepEqual([got, p.show.rev], [['code'], rev]);
});

test('rechtstreeks: Companion start later of herstart, en een tweede venster', async (t) => {
  const x = await local(t), a = x.page('A'), b = x.page('B'); await until(() => x.last()[0] === 'unknown_warning'); a.use(); await until(() => x.c.vars.show === 'A');
  const cfg = x.c.config; x.m.show.close(); await until(() => a.comp.status === 'none'); x.m.sign = ''; await x.m.configUpdated(cfg, {}); await until(() => a.comp.status === 'on');
  b.use(); await until(() => x.c.vars.show === 'B'); await until(() => a.comp.status === 'taken'); await wait(400); assert.equal(x.c.vars.show, 'B', 'ze vechten er niet om');
  b.comp.close(); await until(() => x.last()[0] === 'unknown_warning' && !x.m.show.ready); a.use(); await until(() => x.c.vars.show === 'A');
});

test('rechtstreeks: standaard alleen deze computer, poort bezet, nieuwe code, wisselen', async (t) => {
  const x = await local(t); await until(() => x.last()[0] === 'unknown_warning'); assert.equal(x.m.show.local.wss.address().address, '127.0.0.1');
  const y = await local(t, {}); y.c.config; await y.m.configUpdated({ ...y.c.config, port: x.port }, {}); await until(() => y.last()[0] === 'bad_config'); assert.match(y.last()[1], /in gebruik/);
  const old = x.c.config.code; await x.m.configUpdated({ ...x.c.config, code: '' }, {}); assert.ok(x.c.config.code.length === 8 && x.c.config.code !== old);
  await x.m.configUpdated({ ...x.c.config, network: true }, {}); await until(() => x.m.show.local.wss.address()?.address === '0.0.0.0');
  await x.m.configUpdated({ ...x.c.config, mode: 'internet' }, {}); assert.match(x.last()[1], /bedienlink/); assert.equal(x.m.show.local, null);
});

test('bijwerken vanaf 0.1: wie een bedienlink had, houdt die', async (t) => { const x = await setup(t); await join(x); assert.equal(x.c.config.mode, 'internet'); });

test('opdrachten: alleen wat klopt', () => {
  for (const [a, v] of [['eval', []], ['__proto__', []], ['add', ['60']], ['add', [1e9]], ['add', [0]], ['view', ['geheim', 'on']], ['play', [{}]], ['crew', ['  ']], ['next', 'x']]) assert.equal(command(a, v), null, a);
  assert.ok(command('next', [])); assert.match(newCode(), /^[A-HJ-NP-Z2-9]{8}$/); assert.equal(cleanCode(' ab-c 1'), 'ABC1'); assert.ok(PORT > 1024);
  const s = { ...newShow('X'), more: { a: 1 }, jobKey: 'k' }; assert.deepEqual(Object.keys(forCompanion(s)).filter((k) => ['more', 'jobKey', 'log', 'crew'].includes(k)), []);
});

test('knoppen zijn zwart, nooit grijs; zonder verbinding wordt alleen de tekst gedimd', async (t) => {
  const x = await setup(t); await join(x); await until(() => Object.keys(x.c.presets).some((k) => k.startsWith('timer_')));
  const grey = (n) => { const [r, g, b] = [n >> 16, (n >> 8) & 255, n & 255]; return n !== 0 && Math.max(r, g, b) - Math.min(r, g, b) < 12; };
  for (const [id, p] of Object.entries(x.c.presets)) {
    assert.equal(p.style.bgcolor, 0, id);
    for (const f of p.feedbacks) assert.ok(!grey(f.style.bgcolor), `${id}: ${f.feedbackId}`);
    const last = p.feedbacks.at(-1);
    assert.deepEqual([last.feedbackId, last.style.bgcolor], ['offline', 0], 'geen verbinding gaat voor alle andere kleuren');
    assert.notEqual(last.style.color, p.style.color, 'wel te zien dat de knop niets doet');
  }
  for (const [id, f] of Object.entries(x.c.feedbacks)) assert.ok(!grey(f.defaultStyle.bgcolor), id);
});
