import test from 'node:test';
import assert from 'node:assert/strict';
import { act, change, newSec, newShow, newTimer, newTodo } from '../core.js';
import { lists, parts, subtitle } from '../print.js';

const NOW = new Date(2027, 2, 18, 9, 0).getTime(), MIN = 60_000;
function show() {
  const a = newSec('Plenair'), b = newSec('Video'), c = newSec('Leeg');
  const s = { ...newShow('Congres'), date: '2027-03-18', begin: '09:30', secs: [a, b, c], timers: [
    newTimer({ title: 'Los punt', mode: 'todo' }),
    newTimer({ title: 'Opening', speaker: 'Spreker 1', note: 'Zaallicht half', dur: 10 * MIN, sec: a.id }), newTimer({ title: 'Lezing', dur: 90 * MIN, sec: a.id }), newTimer({ title: 'Kort', dur: 150_000, sec: a.id }),
    newTimer({ title: 'Pauze', mode: 'until', until: '12:00', sec: a.id }), newTimer({ title: 'Tijd', mode: 'clock', sec: a.id }),
    newTodo({ title: 'Beamer aan', at: '08:00', speaker: 'Video', done: true, sec: b.id }), newTodo({ title: 'Film testen', sec: b.id })] };
  s.msgs = [{ id: 'm', text: 'BERICHT-spreker', flash: false }]; s.stage = 'm';
  return { s: change(s, NOW, (x) => act.say(x, NOW, 'BERICHT-crew')), a, b, c };
}
const all = (s) => parts(s).map((p) => p.id);

test('keuzelijst: alle onderdelen in volgorde, losse regels apart, lege te herkennen', () => {
  const { s } = show();
  assert.deepEqual(parts(s).map((p) => [p.name, p.count]), [['Zonder onderdeel', 1], ['Plenair', 5], ['Video', 2], ['Leeg', 0]]);
  assert.deepEqual(parts(newShow()).map((p) => [p.id, p.name, p.count]), [['', 'Draaiboek', 1]]);
});

test('alleen aangevinkte onderdelen gaan mee, elk apart en in volgorde', () => {
  const { s, a, b, c } = show(), names = (ids) => lists(s, { ids }, NOW).map((x) => x.name);
  assert.deepEqual(names(all(s)), ['Zonder onderdeel', 'Plenair', 'Video'], 'een leeg onderdeel geeft geen leeg blad');
  assert.deepEqual(names([b.id, a.id]), ['Plenair', 'Video']);
  assert.deepEqual(names(['']), ['Zonder onderdeel']);
  assert.deepEqual(names([]), []); assert.deepEqual(names([c.id, 'bestaat niet meer']), []);
});

test('inhoud van een regel: tijden, duur, wie en notitie', () => {
  const { s, a, b } = show(), [p] = lists(s, { ids: [a.id] }, NOW), [v] = lists(s, { ids: [b.id] }, NOW);
  assert.deepEqual(p.rows[0], { todo: false, title: 'Opening', time: '09:30–09:40', dur: '10 min', who: 'Spreker 1', note: 'Zaallicht half' });
  assert.deepEqual(p.rows.map((r) => r.dur), ['10 min', '1 u 30 min', '02:30', 'tot 12:00', '']);
  assert.deepEqual(p.rows.map((r) => r.time).slice(3), ['11:12–12:00', '12:00'].map((x) => x));
  assert.deepEqual(p.cols, { todo: false, time: true, dur: true, who: true });
  assert.deepEqual(v.rows.map((r) => [r.todo, r.time]), [[true, '08:00'], [true, '']]);
  assert.deepEqual(v.cols, { todo: true, time: true, dur: false, who: true }, 'lege kolom valt weg');
});

test('duur, wie en notities zijn los uit te zetten', () => {
  const { s, a } = show();
  for (const k of ['dur', 'who', 'note']) {
    const [x] = lists(s, { ids: [a.id], [k]: false }, NOW), [y] = lists(s, { ids: [a.id] }, NOW);
    assert.ok(x.rows.every((r) => r[k] === '')); assert.ok(y.rows.some((r) => r[k]));
    if (k !== 'note') assert.equal(x.cols[k], false);
    assert.equal(x.rows[0].time, '09:30–09:40'); assert.equal(x.rows[0].title, 'Opening');
  }
});

test('geen berichten, sleutels of lopende klok; de show zelf verandert niet', () => {
  let { s } = show(); const plain = JSON.stringify(lists(s, { ids: all(s) }, NOW));
  assert.ok(!/BERICHT/.test(plain));
  s = change(s, NOW, (c) => act.play(c, NOW + 40 * MIN, c.timers[1].id));
  const before = JSON.stringify(s), late = lists(s, { ids: all(s) }, NOW + 50 * MIN);
  assert.equal(late[1].rows[0].time, '09:30–09:40', 'gepland, niet verwacht'); assert.equal(JSON.stringify(s), before);
});

test('zonder begintijd geen tijdkolom; oude show werkt ook', () => {
  const t = newTimer({ title: '', dur: 5 * MIN }), s = { ...newShow('X'), timers: [t], cur: t.id }, [x] = lists(s, { ids: [''] }, NOW);
  assert.equal(x.cols.time, false); assert.equal(x.rows[0].title, 'Timer');
  const old = { ...s, v: undefined, secs: undefined, timers: [{ ...s.timers[0], at: '10:00' }] };
  assert.equal(lists(old, { ids: [''] }, NOW)[0].rows[0].time, '10:00–10:05');
});

test('regel onder de naam', () => {
  assert.equal(subtitle(show().s), 'donderdag 18 maart 2027 · begin 09:30');
  assert.equal(subtitle(newShow()), ''); assert.equal(subtitle({ date: 'onzin', begin: '' }), '');
});
