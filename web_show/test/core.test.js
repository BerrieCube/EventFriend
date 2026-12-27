import test from 'node:test';
import assert from 'node:assert/strict';
import { act, atTime, change, clocks, clockText, cornerText, current, durText, elapsed, face, groups, isDone, isTodo, MIN, newSec, newShow, newTimer, newTodo, parseDur, plan, remaining, running, settle } from '../core.js';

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
  assert.equal(face(show({ mode: 'clock' }), T).text, '10:00');
  assert.equal(face({ ...s, view: 'clock' }, T).text, '10:00');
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
  const at = (x, tod) => face({ ...s, ...x, view: 'clock', timers: s.timers.map((t) => ({ ...t, tod })) }, T).text;
  assert.equal(at({}), '10:00', 'standaard zonder seconden');
  assert.equal(at({ big: 'hms' }), '10:00:00');
  assert.equal(at({ big: 'hm' }, 'hms'), '10:00:00', 'timer wijkt af');
  assert.equal(at({ big: 'hms' }, 'hm'), '10:00');
  assert.equal(at({ v: 1, big: 'hms' }), '10:00', 'oude show krijgt de nieuwe standaard');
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
  const s0 = change(show({}), T, (c) => act.load(c, T, { rows: [
    newTimer({ id: 'a', dur: 10 * MIN }), newTimer({ id: 'b', dur: 30 * MIN }), newTimer({ id: 'c', dur: 20 * MIN, gap: 10 * MIN }),
  ], begin: '10:00' }));
  assert.equal(s0.cur, 'a');
  assert.deepEqual(times(s0, T), ['a 10:00-10:10', 'b 10:10-10:40', 'c 10:50-11:10']);
  const s = go(s0, T + 4 * MIN, 'start');
  const p = plan(s, T + 5 * MIN);
  assert.deepEqual(times(s, T + 5 * MIN), ['a 10:00-10:10', 'b 10:10-10:40', 'c 10:50-11:10'], 'gepland blijft staan');
  assert.deepEqual(['a', 'b', 'c'].map((id) => clockText(p.start[id])), ['10:04', '10:14', '10:50']);
  assert.equal(p.late, 0, 'het gat van tien minuten vangt het op');
  assert.equal(plan(s, T + 30 * MIN).late, 10 * MIN);
});

/** Geplande tijden als leesbare tekst. */
function times(s, now) {
  const p = plan(s, now).planned;
  return clocks(s).map((t) => (p[t.id] ? `${t.id} ${clockText(p[t.id].s)}-${clockText(p[t.id].e)}` : `${t.id} -`));
}
const day = (...rows) => change(show({}), T, (c) => act.load(c, T, { rows: rows.map(([id, m, x]) => (m ? newTimer({ id, dur: m * MIN, ...x }) : newTodo({ id, ...x }))), secs: [], begin: '10:00' }));

test('verslepen: eigen duur, nieuwe tijden', () => {
  let s = day(['a', 30], ['b', 10], ['c', 20]);
  s = change(s, T, (c) => act.move(c, 'b', 0));
  assert.equal(s.cur, 'b', 'vóór de start staat de eerste klaar');
  assert.deepEqual(times(s, T), ['b 10:00-10:10', 'a 10:10-10:40', 'c 10:40-11:00']);
  s = change(s, T, (c) => act.move(c, 'b', 2));
  assert.deepEqual(times(s, T), ['a 10:00-10:30', 'c 10:30-10:50', 'b 10:50-11:00']);
});

test('andere duur, erbij of eraf: alles erna schuift op', () => {
  let s = day(['a', 30], ['b', 10], ['c', 20]);
  s = go(s, T, 'save', { ...s.timers[0], dur: 45 * MIN });
  assert.deepEqual(times(s, T), ['a 10:00-10:45', 'b 10:45-10:55', 'c 10:55-11:15']);
  s = go(s, T, 'insert', newTimer({ id: 'x', dur: 5 * MIN }));
  assert.deepEqual(times(s, T).slice(0, 2), ['a 10:00-10:45', 'x 10:45-10:50']);
  s = go(s, T, 'remove', 'a');
  assert.deepEqual(times(s, T), ['x 10:00-10:05', 'b 10:05-10:15', 'c 10:15-10:35']);
  // +1 min tijdens de show verandert de planning niet.
  s = go(go(s, T, 'start'), T, 'add', MIN);
  assert.equal(times(s, T)[1], 'b 10:05-10:15');
  assert.equal(clockText(plan(s, T).start.b), '10:06');
});

test('punaise blijft staan en laat zien wat knelt', () => {
  const lunch = { pin: true, at: '11:00' };
  let s = day(['a', 30], ['b', 30], ['lunch', 60, lunch], ['w', 60]);
  assert.deepEqual(times(s, T), ['a 10:00-10:30', 'b 10:30-11:00', 'lunch 11:00-12:00', 'w 12:00-13:00']);
  const set = (m) => go(s, T, 'save', { ...s.timers[0], dur: m * MIN }), p = (x) => plan(x, T).planned.lunch;
  assert.deepEqual([p(set(15)).room, p(set(15)).over], [15 * MIN, 0]);
  assert.deepEqual([p(set(45)).room, p(set(45)).over], [0, 15 * MIN]);
  assert.equal(times(set(45), T)[3], 'w 12:00-13:00');
  // Iets van vóór naar ná de lunch.
  s = change(s, T, (c) => act.move(c, 'a', 3));
  assert.deepEqual(times(s, T), ['b 10:00-10:30', 'lunch 11:00-12:00', 'w 12:00-13:00', 'a 13:00-13:30']);
  // Een punaise zelf laat zich niet verslepen.
  assert.deepEqual(times(change(s, T, (c) => act.move(c, 'lunch', 0)), T), times(s, T));
  // Tijdens de show: te vroeg klaar is wachten op de lunch, uitlopen telt door.
  s = go(s, T, 'start');
  assert.equal(clockText(plan(s, T).start.lunch), '11:00');
  assert.equal(clockText(plan(s, T + 70 * MIN).start.lunch), '11:10');
  assert.equal(plan(s, T + 70 * MIN).late, 10 * MIN);
});

test('punten doen niet mee met de klok', () => {
  let s = day(['p', 0], ['a', 10, { auto: true }], ['q', 0], ['b', 10], ['r', 0]);
  assert.equal(s.cur, 'a');
  assert.deepEqual(times(s, T), ['a 10:00-10:10', 'b 10:10-10:20']);
  assert.equal(face(go(s, T, 'start'), T + 11 * MIN).title, '', 'automatisch over het punt heen');
  assert.equal(settle(go(s, T, 'start'), T + 11 * MIN).cur, 'b');
  assert.equal(go(s, T, 'step', 1).cur, 'b');
  assert.equal(go(go(s, T, 'step', 1), T, 'step', 1).cur, 'b', 'na de laatste gebeurt niets');
  s = go(s, T, 'insert', newTimer({ id: 'x' }));
  assert.deepEqual(s.timers.map((t) => t.id), ['p', 'a', 'q', 'x', 'b', 'r'], 'na de punten van de huidige');
  s = change(s, T, (c) => act.move(c, 'a', 2));
  assert.deepEqual(s.timers.map((t) => t.id), ['p', 'x', 'b', 'r', 'a', 'q'], 'punten gaan mee');
  // Alleen punten: gewoon de klok in beeld.
  const only = day(['p', 0], ['q', 0]);
  assert.equal(only.cur, null);
  assert.equal(face(only, T).tone, 'clock');
  assert.deepEqual(plan(only, T), { start: {}, planned: {}, late: null });
  const with1 = go(only, T, 'save', { ...only.timers[1], mode: 'down', dur: 5 * MIN });
  assert.equal(with1.cur, 'q', 'klok op een punt');
  assert.equal(go(with1, T, 'save', { ...with1.timers[1], mode: 'todo' }).cur, null);
});

test('afvinken: met de hand en vanzelf bij de volgende', () => {
  let s = day(['a', 10], ['p', 0], ['b', 10]);
  const done = () => s.timers.map((t) => isDone(s, t));
  s = go(go(s, T, 'tick', 'p', true), T, 'tick', 'p', true);
  assert.deepEqual(done(), [false, true, false]);
  s = go(go(s, T, 'start'), T, 'step', 1);
  assert.deepEqual(done(), [true, true, false]);
  s = go(s, T, 'step', -1);
  assert.deepEqual(done(), [false, true, false], 'terug: nog niet klaar');
  assert.deepEqual(change(s, T, (c) => act.restart(c, false)).timers.map((t) => !!t.done), [false, true, false]);
  assert.deepEqual(change(s, T, (c) => act.restart(c)).timers.map((t) => !!t.done), [false, false, false]);
  assert.equal(go(s, T, 'tick', 'weg', true).timers.length, 3);
});

test('onderdelen: volgorde, verplaatsen en verwijderen', () => {
  const A = { id: 'A', name: 'Opbouw' }, B = { id: 'B', name: 'Programma' };
  let s = change(show({}), T, (c) => act.load(c, T, { secs: [A, B], rows: [
    newTimer({ id: 'b1', sec: 'B' }), newTodo({ id: 'a1', sec: 'A' }), newTodo({ id: 'a2', sec: 'A' }), newTimer({ id: 'b2', sec: 'B' })] }));
  const ids = () => s.timers.map((t) => t.id).join(' ');
  assert.equal(ids(), 'a1 a2 b1 b2', 'lijst volgt de onderdelen');
  s = go(s, T, 'place', 'a1', 'b2', 'B');
  assert.equal(ids(), 'a2 b1 a1 b2');
  s = go(s, T, 'place', 'b2', null, 'A');
  assert.equal(ids(), 'a2 b2 b1 a1');
  s = go(s, T, 'moveSec', 'B', -1);
  assert.equal(ids(), 'b1 a1 a2 b2');
  s = go(s, T, 'removeSec', 'A', false);
  assert.deepEqual(groups(s).map((g) => [g.sec?.name ?? null, g.rows.length]), [[null, 2], ['Programma', 2]]);
  s = go(s, T, 'removeSec', 'B', true);
  assert.equal(ids(), 'a2 b2');
  assert.equal(s.cur, 'b2');
  // Erachter plakken: zelfde naam komt bij elkaar.
  s = go(s, T, 'saveSec', { id: 'C', name: 'Afbouw' });
  s = go(s, T, 'load', { secs: [{ id: 'Z', name: 'afbouw' }], rows: [newTodo({ id: 'z', sec: 'Z' })] }, true);
  assert.deepEqual([s.secs.length, s.timers.at(-1).sec], [1, 'C']);
});

test('show uit een vorige versie blijft kloppen', () => {
  const old = { ...show({ dur: 10 * MIN, at: '10:00' }, { dur: 30 * MIN, at: '10:10' }, { dur: 20 * MIN, at: '10:50' }, { dur: 10 * MIN, at: '11:05' }), v: 1, begin: '10:00' };
  delete old.secs;
  for (const x of old.timers) delete x.done;
  old.hist = { t0: { s: T, e: T + 9 * MIN } };
  const want = ['t0 10:00-10:10', 't1 10:10-10:40', 't2 10:50-11:10', 't3 11:05-11:15'];
  assert.deepEqual(times(old, T), want, 'kijkscherm met een oude stand');
  assert.equal(isDone(old, old.timers[0]), true);
  const s = change(old, T, () => {});
  assert.deepEqual([s.v, s.secs.length, s.timers[2].gap, s.timers[3].pin], [2, 0, 10 * MIN, true]);
  assert.deepEqual(times(s, T), want);
  assert.deepEqual(times(change(s, T, () => {}), T), want, 'tweede keer verandert niets');
  // Zonder tijden: ook na omzetten geen tijden.
  const plain = change({ ...show({}, {}), v: 1 }, T, () => {});
  assert.deepEqual(plan(plain, T).planned, {});
});

test('draaiboek na middernacht', () => {
  const late = new Date(2026, 11, 26, 22, 0).getTime();
  const s = change(show({}), late, (c) => act.load(c, late, { rows: [newTimer({ id: 'a', dur: 90 * MIN }), newTimer({ id: 'b', dur: 30 * MIN, pin: true, at: '00:45' })], begin: '23:00' }));
  const p = plan(s, late).planned;
  assert.equal(p.b.s - p.a.s, 105 * MIN);
  assert.equal(p.b.room, 15 * MIN);
});

test('timers per onderdeel aan en uit, tijden van de rest blijven staan', () => {
  const now = new Date(2026, 11, 27, 6, 0).getTime(), at = (s) => Object.fromEntries(clocks(s).map((t) => { const p = plan(s, now).planned[t.id]; return [t.title, p && clockText(p.s)]; }));
  const T = (title, sec, min, x) => newTimer({ title, sec, dur: min * MIN, ...x }), P = (title, sec, at) => newTodo({ title, sec, at });
  const a = newSec('Opbouw'), b = newSec('Programma', 1), c = newSec('Afbouw', 2);
  let s = change(newShow('x'), now, (d) => act.load(d, now, { secs: [a, b, c], begin: '13:00', rows: [P('Lossen', a.id, '07:00'), P('Truss', a.id, '08:30'), T('Opening', b.id, 10), T('Keynote', b.id, 30, { gap: 5 * MIN }), P('Los punt', b.id, ''), P('Podium leeg', c.id, '17:00')] }));
  const start = at(s);
  assert.deepEqual(start, { Opening: '13:00', Keynote: '13:15' });
  s = change(s, now, (d) => act.secTimers(d, now, a.id, true));
  assert.deepEqual(at(s), { Lossen: '07:00', Truss: '08:30', ...start });
  assert.equal(current(s).title, 'Lossen');
  s = change(s, now, (d) => act.secTimers(d, now, c.id, true));
  assert.equal(at(s)['Podium leeg'], '17:00');
  s = change(s, now, (d) => act.secTimers(d, now, a.id, false));
  s = change(s, now, (d) => act.secTimers(d, now, c.id, false));
  assert.deepEqual(at(s), start);
  assert.equal(current(s).title, 'Opening');
  assert.deepEqual(s.timers.filter(isTodo).map((t) => [t.title, t.at]), [['Lossen', '07:00'], ['Truss', '08:30'], ['Los punt', ''], ['Podium leeg', '17:00']]);
  // Programma zelf uit en weer aan: alles terug zoals het was.
  s = change(s, now, (d) => act.secTimers(d, now, b.id, false));
  assert.equal(clocks(s).length, 0);
  assert.equal(current(s), null);
  s = change(s, now, (d) => act.secTimers(d, now, b.id, true));
  assert.deepEqual(at(s), start);
  assert.deepEqual(clocks(s).map((t) => t.dur / MIN), [10, 30]);
  assert.equal(current(s).title, 'Opening');
});

test('punaise op de geplande tijd: de rest schuift, deze niet', () => {
  let s = change(newShow('x'), T, (c) => act.load(c, T, { begin: '13:00', rows: [newTimer({ id: 'a', dur: 10 * MIN }), newTimer({ id: 'p', dur: 30 * MIN }), newTimer({ id: 'z', dur: 5 * MIN })] }));
  const at = (id) => clockText(plan(s, T).planned[id].s);
  s = change(s, T, (c) => act.pin(c, T, 'p'));
  assert.deepEqual([s.timers[1].pin, s.timers[1].at], [true, '13:10']);
  s = change(s, T, (c) => { c.timers[0].dur = 25 * MIN; });
  assert.deepEqual([at('p'), at('z'), plan(s, T).planned.p.over / MIN], ['13:10', '13:40', 15]);
  s = change(s, T, (c) => act.pin(c, T, 'p'));
  assert.deepEqual([at('p'), at('z'), 'pin' in s.timers[1]], ['13:25', '13:55', false]);
  s = change(s, T, (c) => { act.pin(c, T, 'a'); act.pin(c, T, 'a'); });
  assert.equal(at('a'), '13:00');
  s = change(show({}), T, (c) => act.pin(c, T, 't0'));
  assert.equal(s.timers[0].pin, undefined, 'zonder geplande tijd gebeurt er niets');
});
