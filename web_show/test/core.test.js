import test from 'node:test';
import assert from 'node:assert/strict';
import { act, atTime, change, clockText, cornerText, durText, elapsed, face, MIN, newShow, newTimer, parseDur, plan, remaining, running, settle } from '../core.js';

const T = new Date(2026, 11, 26, 10, 0, 0).getTime();
const show = (...timers) => {
  const s = newShow('Test');
  s.timers = timers.map((t, i) => newTimer({ id: 't' + i, title: 'T' + i, ...t }));
  s.cur = 't0';
  return change(s, T, (c) => act.reset(c, T));
};
const go = (s, at, fn, ...a) => change(s, at, (c) => act[fn](c, at, ...a));

test('aftellen, pauzeren en verder', () => {
  let s = show({ dur: 10 * MIN });
  assert.equal(face(s, T).text, '10:00');
  s = go(s, T, 'start');
  assert.equal(face(s, T + 500).text, '10:00');
  assert.equal(face(s, T + 90_000).text, '08:30');
  s = go(s, T + 90_000, 'pause');
  assert.equal(face(s, T + 500_000).text, '08:30');
  s = go(s, T + 500_000, 'start');
  assert.equal(face(s, T + 501_000).text, '08:29');
  s = go(s, T + 501_000, 'reset');
  assert.equal(face(s, T + 501_000).text, '10:00');
  assert.equal(running(s), false);
});

test('kleuren en over tijd', () => {
  const s = go(show({ dur: 5 * MIN }), T, 'start');
  assert.equal(face(s, T).tone, 'ok');
  assert.equal(face(s, T + 3 * MIN).tone, 'warn');
  assert.equal(face(s, T + 4.6 * MIN).tone, 'crit');
  assert.deepEqual([face(s, T + 5 * MIN).text, face(s, T + 5 * MIN).tone], ['00:00', 'over']);
  assert.equal(face(s, T + 5 * MIN + 80_000).text, '+01:20');
});

test('tijd erbij en eraf, nooit door nul heen', () => {
  let s = go(show({ dur: 2 * MIN }), T, 'start');
  s = go(s, T, 'add', MIN);
  assert.equal(face(s, T).text, '03:00');
  s = go(s, T + 2.5 * MIN, 'add', -MIN);
  assert.equal(remaining(s, T + 2.5 * MIN), 0);
});

test('automatisch door, ook als er lang niemand kijkt', () => {
  const s = go(show({ dur: MIN, auto: true }, { dur: MIN, auto: true }, { dur: 10 * MIN }), T, 'start');
  assert.equal(face(s, T + 59_000).title, 'T0');
  assert.equal(face(s, T + 61_000).title, 'T1');
  const late = settle(s, T + 5 * MIN);
  assert.equal(late.cur, 't2');
  assert.equal(face(s, T + 5 * MIN).text, '07:00');
  assert.equal(s.cur, 't0', 'origineel blijft ongewijzigd');
  const stopped = go(show({ dur: MIN, auto: true }, {}), T, 'start');
  assert.equal(face(go(stopped, T + 30_000, 'pause'), T + 9 * MIN).title, 'T0');
});

test('volgende neemt lopen of stilstaan over', () => {
  let s = go(show({ dur: MIN }, { dur: 2 * MIN }), T, 'start');
  s = go(s, T + 10_000, 'step', 1);
  assert.equal(face(s, T + 20_000).text, '01:50');
  s = go(go(s, T + 20_000, 'pause'), T + 20_000, 'step', -1);
  assert.equal(face(s, T + 90_000).text, '01:00');
  assert.equal(go(s, T, 'step', -1).cur, 't0', 'voor het begin gebeurt niets');
});

test('tot een tijdstip, ook over middernacht', () => {
  let s = go(show({ mode: 'until', until: '10:30' }), T, 'start');
  assert.equal(face(s, T).text, '30:00');
  s = go(s, T + 5 * MIN, 'pause');
  assert.equal(face(s, T + 10 * MIN).text, '20:00', 'een tijdstip wacht niet');
  const late = new Date(2026, 11, 26, 23, 30).getTime();
  assert.equal(atTime('00:15', late) - late, 45 * MIN);
  const early = new Date(2026, 11, 27, 0, 5).getTime();
  assert.equal(atTime('23:50', early) - early, -15 * MIN);
  assert.equal(atTime('onzin', T), null);
});

test('optellen en huidige tijd', () => {
  const s = go(show({ mode: 'up', dur: 0 }), T, 'start');
  assert.equal(face(s, T + 65_000).text, '01:05');
  assert.equal(face(s, T + 2 * 60 * MIN).text, '2:00:00');
  assert.equal(face(show({ mode: 'clock' }), T).text, '10:00:00');
  assert.equal(face({ ...s, view: 'clock' }, T).text, '10:00:00');
  assert.equal(face({ ...s, view: 'black' }, T).tone, 'black');
});

test('planning en uitloop', () => {
  let s = show({ dur: 10 * MIN }, { dur: 20 * MIN }, { mode: 'until', until: '11:00' });
  s.begin = '09:55';
  assert.equal(clockText(plan(s, T).start.t1), '10:05');
  s.begin = '';
  assert.deepEqual(plan(s, T).start, {});
  const free = go(s, T, 'start');
  assert.equal(plan(free, T + 15 * MIN).late, null, 'zonder begintijd nooit "loopt uit"');
  assert.equal(clockText(plan(free, T + MIN).start.t2), '10:30');
  s.begin = '10:00';
  s = go(s, T, 'start');
  assert.equal(plan(s, T + MIN).late, 0);
  assert.equal(clockText(plan(s, T + 15 * MIN).start.t1), '10:15');
  assert.equal(plan(s, T + 15 * MIN).late, 0, 'de pauze tot 11:00 vangt het op');
  s = go(go(s, T + 15 * MIN, 'remove', 't2'), T + 15 * MIN, 'step', 1);
  assert.equal(plan(s, T + 15 * MIN).late, 5 * MIN);
});

test('klokweergave', () => {
  const s = show({});
  assert.equal(face({ ...s, view: 'clock', big: 'hm' }, T).text, '10:00');
  assert.equal(face({ ...s, view: 'clock', big: undefined }, T).text, '10:00:00');
  assert.deepEqual(['', false, true, 'hm', 'hms'].map((clock) => cornerText({ clock }, T)), ['', '', '10:00', '10:00', '10:00:00']);
});

test('wijzigen terwijl hij loopt', () => {
  let s = go(show({ dur: 10 * MIN }), T, 'start');
  s = go(s, T + MIN, 'save', { ...s.timers[0], dur: 20 * MIN });
  assert.equal(face(s, T + MIN).text, '19:00');
  assert.equal(elapsed(s, T + MIN), MIN);
  s = go(s, T + MIN, 'remove', 't0');
  assert.equal(s.cur, null);
  assert.equal(face(s, T).tone, 'clock', 'leeg draaiboek toont de klok');
  s = go(s, T, 'save', newTimer({ id: 'n', dur: MIN }));
  assert.equal(s.cur, 'n');
});

test('verslepen houdt de lopende timer vast', () => {
  let s = go(show({}, {}, {}), T, 'start');
  s = change(s, T, (c) => act.move(c, 't0', 2));
  assert.deepEqual(s.timers.map((t) => t.id), ['t1', 't2', 't0']);
  assert.equal(s.cur, 't0');
});

test('opnieuw beginnen wist de loop, niet het draaiboek', () => {
  let s = go(go(show({}, {}), T, 'start'), T + MIN, 'step', 1);
  s = go(s, T, 'say', 'Hallo');
  const r = change(s, T, (c) => act.restart(c));
  assert.deepEqual([r.cur, r.begun, r.crew.length, r.timers.length], ['t0', null, 0, 2]);
  assert.equal(r.rev, s.rev + 1);
});

test('tijdsduur lezen', () => {
  assert.equal(parseDur('20'), 20 * MIN);
  assert.equal(parseDur('1,5'), 90_000);
  assert.equal(parseDur('12:30'), 750_000);
  assert.equal(parseDur('1:00:00'), 60 * MIN);
  for (const x of ['', 'abc', '1:75', '-5']) assert.equal(parseDur(x), null);
  assert.equal(durText(90_000), '01:30');
});

test('ingelezen draaiboek: gepland naast verwacht', () => {
  const s0 = change(show({}), T, (c) => act.load(c, T, [
    newTimer({ id: 'a', dur: 10 * MIN, at: '10:00' }), newTimer({ id: 'b', dur: 30 * MIN, at: '10:10' }), newTimer({ id: 'c', dur: 20 * MIN, at: '10:50' }),
  ], '10:00'));
  assert.equal(s0.cur, 'a');
  const text = (p) => ['a', 'b', 'c'].map((id) => `${clockText(p.planned[id].s)}-${clockText(p.planned[id].e)}`);
  assert.deepEqual(text(plan(s0, T)), ['10:00-10:10', '10:10-10:40', '10:50-11:10']);
  const s = go(s0, T + 4 * MIN, 'start');
  const p = plan(s, T + 5 * MIN);
  assert.deepEqual(text(p), ['10:00-10:10', '10:10-10:40', '10:50-11:10'], 'gepland blijft staan');
  assert.deepEqual(['a', 'b', 'c'].map((id) => clockText(p.start[id])), ['10:04', '10:14', '10:50']);
  assert.equal(p.late, 0, 'het gat van tien minuten vangt het op');
  assert.equal(plan(s, T + 30 * MIN).late, 10 * MIN);
});

test('draaiboek na middernacht en erachter plakken', () => {
  const late = new Date(2026, 11, 26, 22, 0).getTime();
  let s = change(show({}), late, (c) => act.load(c, late, [newTimer({ id: 'a', dur: 90 * MIN, at: '23:00' }), newTimer({ id: 'b', dur: 30 * MIN, at: '00:30' })], '23:00'));
  assert.equal(plan(s, late).planned.b.s - plan(s, late).planned.a.s, 90 * MIN);
  s = change(s, late, (c) => act.load(c, late, [newTimer({ id: 'c' })], null, true));
  assert.deepEqual(s.timers.map((t) => t.id), ['a', 'b', 'c']);
  assert.equal(s.begin, '23:00');
});
