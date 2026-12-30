// ShowFriend: draaiboek op papier. Wat er op elk blad komt; de opmaak staat in
// app.js en style.css. Alleen het plan: geen berichten, links of lopende klok.

import { clockText, durText, groups, isTodo, modern, plan } from './core.js';

/** Onderdelen om uit te kiezen: { id, name, count }. Losse regels hebben id ''. */
export function parts(show) {
  const s = modern(show), some = s.secs?.length > 0;
  return groups(s).map(({ sec, rows }) => ({ id: sec?.id ?? '', name: sec ? sec.name : some ? 'Zonder onderdeel' : 'Draaiboek', count: rows.length }));
}

/** Lengte van een timer: "10 min", "1 u 30 min", "2:30" of "tot 12:00". */
function length(t) {
  if (isTodo(t) || t.mode === 'clock') return '';
  if (t.mode === 'until') return 'tot ' + t.until;
  if (!t.dur) return '';
  const m = t.dur / 60_000, h = Math.floor(m / 60);
  return m % 1 ? durText(t.dur) : h ? `${h} u${m % 60 ? ` ${m % 60} min` : ''}` : `${m} min`;
}

/**
 * Lijst per gekozen onderdeel, elk voor een nieuw blad. [ids]: gekozen
 * onderdelen; dur, who en note: moet dat erbij? Een kolom waar niets in staat,
 * valt weg (cols).
 */
export function lists(show, { ids, dur = true, who = true, note = true }, now) {
  const s = modern(show), planned = plan(s, now).planned, names = new Map(parts(s).map((p) => [p.id, p.name]));
  return groups(s).filter((g) => g.rows.length && ids.includes(g.sec?.id ?? '')).map((g) => {
    const rows = g.rows.map((t) => {
      const p = planned[t.id], todo = isTodo(t);
      return {
        todo, title: t.title || (todo ? 'Punt' : 'Timer'),
        time: todo ? t.at || '' : !p ? '' : clockText(p.s) + (p.e > p.s ? '–' + clockText(p.e) : ''),
        dur: dur ? length(t) : '', who: who ? t.speaker ?? '' : '', note: note ? (t.note ?? '').trim() : '',
      };
    });
    const has = (k) => rows.some((r) => r[k]);
    return { name: names.get(g.sec?.id ?? ''), rows, cols: { todo: has('todo'), time: has('time'), dur: has('dur'), who: has('who') } };
  });
}

/** Regel onder de naam van de show: datum en begintijd, voor zover bekend. */
export function subtitle(s) {
  const d = /^\d{4}-\d{2}-\d{2}$/.test(s.date ?? '') ? new Date(s.date + 'T12:00') : null;
  return [d && !Number.isNaN(+d) && d.toLocaleDateString('nl-NL', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }), s.begin && 'begin ' + s.begin].filter(Boolean).join(' · ');
}
