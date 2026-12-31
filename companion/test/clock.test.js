// De kloklink loopt mee als alleen de module bedient en ShowFriend dicht is.
// Elke test draait met de code hier en met het pakket dat op de website staat:
// dat pakket is een momentopname en kan dus achterlopen op web_show.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join as path } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { act, change, current, face, newShow, newTimer, running } from '../../web_show/core.js';
import { clockKeys, newKeys, packKeys, Room } from '../../web_show/net.js';
import { Fake } from '../../web_show/test/hulp/server.mjs';
import { companionVersie } from '../../web_start/adressen.js';
import Source from '../src/main.js';

const wait = (n) => new Promise((r) => setTimeout(r, n));
async function until(fn, what = String(fn), ms = 6000) { for (const a = Date.now(); Date.now() - a < ms;) { if (fn()) return; await wait(20); } assert.fail('duurde te lang: ' + what); }
let port = 55510;

// SHOWFRIEND_PAKKET: een ander pakket proberen, bijvoorbeeld een oude versie.
const file = process.env.SHOWFRIEND_PAKKET ?? fileURLToPath(new URL(`../../web_start/showfriend/showfriend-companion-${companionVersie}.tgz`, import.meta.url));
const dir = mkdtempSync(path(tmpdir(), 'showfriend-'));
test.after(() => rmSync(dir, { recursive: true, force: true }));
execFileSync('tar', ['xzf', file, '-C', dir]);
const Download = (await import(pathToFileURL(path(dir, 'showfriend/main.js')))).default;

/** Alleen via de testserver, niet via het kanaal binnen dit ene proces. */
async function online(room) {
  for (const r of [room, await room.clockReady]) { r?.local?.close(); if (r) r.local = null; }
  return room;
}
async function setup(t, Module) {
  const srv = new Fake().listen(++port), live = { url: `ws://127.0.0.1:${port}/realtime/v1/websocket`, key: 'openbaar' }, keys = await newKeys(), ck = await clockKeys(keys), rooms = [];
  const room = async (x) => { const r = await online(new Room({ live, onState() {}, ...x })); rooms.push(r); await until(() => r.online && (!r.clock || r.clock.online), 'verbinden'); return r; };
  const laptop = (x = {}) => room({ id: keys.id, role: 'ctl', keys, master: true, ...x }), clock = () => room({ id: ck.id, role: 'stage' });
  const show = newShow('Congres'); show.timers = [newTimer({ title: 'Opening', dur: 600_000, note: 'GEHEIM' }), newTimer({ title: 'Keynote', speaker: 'Anna', note: 'GEHEIM' })]; show.cur = show.timers[0].id;
  const web = await laptop(); await web.publish(change(show, Date.now(), () => {}));
  const c = { status: [], actions: {} };
  const m = new Module({
    _isInstanceContext: true, id: 'x', label: 'x', upgradeScripts: [], updateStatus: (k, x) => c.status.push([k, x]), setActionDefinitions: (a) => { c.actions = a; }, setFeedbackDefinitions() {}, setPresetDefinitions() {},
    setVariableDefinitions() {}, setVariableValues() {}, checkFeedbacks() {}, checkAllFeedbacks() {}, saveConfig() {},
  });
  m.log = () => {}; Module.live = live;
  await m.init({ mode: 'internet' }, true, { link: 'https://eventfriend.app/show/#b=' + packKeys(keys) });
  t.after(async () => { await m.destroy(); rooms.forEach((r) => r.close()); srv.server.closeAllConnections?.(); srv.server.close(); for (const x of srv.socks ?? []) x.destroy(); });
  await online(m.show.room); await until(() => m.show.ready, 'module verbonden');
  return { srv, web, m, laptop, clock, press: (id, options = {}) => c.actions[id].callback({ options }) };
}
const same = (view, m) => { const now = Date.now(); return face(view.state, now).text === face(m.show.state, now).text && view.state.view === m.show.state.view; };

for (const [name, Module] of [['code', Source], ['download', Download]]) {
  test(`${name}: alleen de Stream Deck en de kloklink, ShowFriend dicht`, async (t) => {
    const { web, m, clock, press } = await setup(t, Module), view = await clock(); await until(() => view.state, 'klok krijgt de show');
    web.close(); await wait(300);
    press('toggle'); await until(() => running(view.state), 'start');
    press('add', { seconds: 60 }); await until(() => view.state.run.adj === 60_000, 'minuut erbij');
    press('next'); await until(() => current(view.state)?.title === 'Keynote', 'volgende'); assert.equal(current(view.state).speaker, 'Anna');
    press('message', { message: m.show.state.msgs[0].id, how: 'on' }); await until(() => view.state.msgs[0]?.text === 'Graag afronden', 'bericht');
    press('hide'); await until(() => view.state.stage === null, 'bericht weg');
    press('view', { what: 'black', how: 'on' }); await until(() => view.state.view === 'black', 'zwart');
    press('view', { what: 'black', how: 'off' }); await until(() => view.state.view === 'timer', 'weer de klok');
    press('pause'); await until(() => !running(view.state), 'pauze');
    assert.ok(same(view, m)); assert.equal(view.link, 'ok', 'het scherm meldt niet dat er geen bediening is');
    assert.ok(!JSON.stringify(view.state).includes('GEHEIM'), 'geen notities naar de klok');
  });

  test(`${name}: klok die later opent of even weg was, terwijl alleen de Stream Deck bedient`, async (t) => {
    const { srv, web, m, clock, press } = await setup(t, Module); web.close(); await wait(200);
    press('toggle'); const view = await clock(); await until(() => view.state && running(view.state), 'later geopend');
    srv.nolive = true; for (const s of [...srv.socks]) s.destroy(); await until(() => !view.online && !m.show.ready, 'verbinding weg');
    srv.nolive = false; await until(() => m.show.ready, 'module terug', 12_000);
    press('pause'); await until(() => !running(view.state), 'klok loopt weer bij', 15_000); assert.ok(same(view, m));
  });

  test(`${name}: ShowFriend weer open: laptop, Stream Deck en klok blijven gelijk`, async (t) => {
    const { web, m, laptop, clock, press } = await setup(t, Module), view = await clock(), old = web.packet; web.close(); await wait(200);
    press('toggle'); press('next'); await until(() => current(view.state)?.title === 'Keynote', 'volgende');
    const back = await laptop({ packet: old }); await until(() => back.state?.rev === m.show.state.rev, 'laptop loopt bij');
    await back.publish(change(back.state, back.now(), (c) => act.pause(c, back.now())));
    await until(() => !running(view.state) && !running(m.show.state), 'laptop bedient'); assert.ok(same(view, m));
    press('previous'); await until(() => current(view.state)?.title === 'Opening' && current(back.state).title === 'Opening', 'Stream Deck bedient');
    assert.equal(view.state.rev, back.state.rev);
  });

  test(`${name}: naast een ShowFriend die nog in de vorige versie openstaat`, async (t) => {
    const { web, clock, press } = await setup(t, Module); web.clock.close(); web.clock = null; // die kent de nieuwe kloklink niet
    const view = await clock(); await until(() => view.state, 'klok krijgt de show van de module');
    press('toggle'); await until(() => running(view.state) && running(web.state), 'Stream Deck bedient');
    await web.publish(change(web.state, web.now(), (c) => act.pause(c, web.now()))); await until(() => !running(view.state), 'laptop bedient');
  });
}
