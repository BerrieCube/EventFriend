// ShowFriend: het rekenwerk van een show. Geen scherm, geen netwerk.
// Alles hangt af van (show, tijdstip), dus elk scherm komt zelf op dezelfde
// stand uit, ook als de bediening even wegvalt.

export const MIN = 60_000;
const DAY = 86_400_000;

export const newId = () =>
  [...crypto.getRandomValues(new Uint8Array(6))].map((b) => b.toString(36).padStart(2, '0')).join('');

/**
 * Eén regel van het draaiboek.
 * mode: 'down' aftellen, 'up' optellen, 'until' tot een tijdstip, 'clock'
 * huidige tijd, of 'todo': een punt zonder klok, om af te vinken.
 * sec: onderdeel (zie secs); done: afgevinkt.
 * Geplande tijden worden uitgerekend vanaf de begintijd van de show. Alleen
 * uitzonderingen staan in de regel zelf: pin met at = vaste begintijd (punaise),
 * gap = bewust lege tijd ervoor. Bij een punt is at gewoon de tijd die erbij staat.
 */
export const newTimer = (x = {}) => ({
  id: newId(), title: '', speaker: '', note: '', mode: 'down', dur: 10 * MIN, until: '12:00', auto: false, ...x,
});

export const newShow = (name = 'Nieuwe show') => {
  const t = newTimer({ title: 'Timer 1' });
  return {
    v: 2, rev: 1, name, date: '', begin: '', secs: [], timers: [t], cur: t.id, run: idle(t, 0), begun: null, hist: {},
    view: 'timer', stage: null, crew: [],
    msgs: ['Graag afronden', 'Nog 1 vraag', 'Harder praten'].map((text) => ({ id: newId(), text, flash: false })),
    warn: 2 * MIN, crit: 30_000,
    clock: 'hm', // kleine klok in de hoek: '', 'hm' of 'hms'
    big: 'hm', // "Huidige tijd" groot in beeld: 'hm' of 'hms'; per timer aan te passen (tod)
  };
};

/** "HH:MM" als tijdstip dat het dichtst bij [now] past (ook na middernacht). */
export function atTime(hhmm, now) {
  const m = /^(\d{1,2}):(\d{2})$/.exec(hhmm || '');
  if (!m) return null;
  const d = new Date(now);
  d.setHours(+m[1], +m[2], 0, 0);
  let t = d.getTime();
  if (now - t > 6 * 60 * MIN) t = new Date(d.setDate(d.getDate() + 1)).getTime();
  else if (t - now > 18 * 60 * MIN) t = new Date(d.setDate(d.getDate() - 1)).getTime();
  return t;
}

const targetOf = (t, now) => (t.mode === 'until' ? atTime(t.until, now) : null);
const lengthOf = (t) => (t.mode === 'down' || t.mode === 'up' ? t.dur : 0);

function idle(t) {
  return { start: null, acc: 0, adj: 0, len: t ? lengthOf(t) : 0, target: null };
}

export const current = (s) => s.timers.find((t) => t.id === s.cur) ?? null;
const indexOf = (s) => s.timers.findIndex((t) => t.id === s.cur);
/** Volgende (1) of vorige (-1) regel met een klok. */
function near(s, d, from = indexOf(s)) {
  for (let i = from + d; i >= 0 && i < s.timers.length; i += d) if (s.timers[i].mode !== 'todo') return s.timers[i];
  return null;
}
export const running = (s) => s.run.start != null;

export const elapsed = (s, now) => s.run.acc + (running(s) ? Math.max(0, now - s.run.start) : 0);

/** Resterende tijd in ms (negatief = over tijd), null als dat niet bestaat. */
export function remaining(s, now) {
  const t = current(s);
  if (!t || t.mode === 'clock') return null;
  if (t.mode === 'until') {
    const target = s.run.target ?? targetOf(t, now);
    return target == null ? null : target + s.run.adj - now;
  }
  if (t.mode === 'up' && !s.run.len) return null;
  return s.run.len + s.run.adj - elapsed(s, now);
}

/** Van de huidige timer naar [t]: vooruit is de oude klaar, terug niet. */
function leaveTimer(s, t, at) {
  const c = current(s), old = s.hist[s.cur];
  if (c && c.id !== t.id && old) {
    old.e ??= at;
    c.done = s.timers.indexOf(t) > s.timers.indexOf(c);
  }
  t.done = false;
}

function begin(s, t, at) {
  leaveTimer(s, t, at);
  s.cur = t.id;
  s.run = { ...idle(t), start: at, target: targetOf(t, at) };
  s.hist[t.id] = { s: at };
  s.begun ??= at;
}

/** Timers met "daarna automatisch door" die intussen klaar zijn. Past [s] aan. */
function settleInto(s, now) {
  for (let n = 0; n <= s.timers.length; n++) {
    const t = current(s), left = remaining(s, now), next = near(s, 1);
    if (!t || !t.auto || !next || left == null || left > 0 || !running(s)) return;
    begin(s, next, now + left);
  }
}

/** De stand op tijdstip [now]; [s] zelf blijft ongewijzigd. */
export function settle(s, now) {
  const t = current(s), left = t?.auto ? remaining(s, now) : null;
  if (left == null || left > 0 || !running(s)) return s;
  const c = structuredClone(s);
  settleInto(c, now);
  return c;
}

/** Zoveel springt het versienummer bij een overname. */
const TAKE = 100_000;

/** Alle bediening loopt hierlangs: een nieuwe versie van de show. */
export function change(s, now, fn) {
  const c = upgrade(structuredClone(s));
  settleInto(c, now);
  fn(c);
  sortRows(c);
  if (!current(c) || isTodo(current(c))) {
    const first = near(c, 1, -1);
    c.cur = first?.id ?? null;
    c.run = idle(first);
  }
  c.rev = s.rev + 1;
  if (takeOf(c)) c.take = takeOf(c);
  c.log = [...(s.log ?? []), newId().slice(0, 6)].slice(-100);
  return c;
}

// ---------- Onderdelen en punten ----------
export const COLORS = ['#EF9F27', '#5B9BE6', '#4CAF7A', '#E57399', '#B07CE8', '#3DBFB8', '#E5654B', '#D6C34A'];
export const newTodo = (x = {}) => newTimer({ mode: 'todo', done: false, ...x });
export const newSec = (name, n = 0) => ({ id: newId(), name, color: COLORS[n % COLORS.length] });

export const isTodo = (t) => t.mode === 'todo';
export const clocks = (s) => s.timers.filter((t) => !isTodo(t));
/** Afgevinkt? Oudere shows onthielden alleen dat een timer was afgelopen. */
export const isDone = (s, t) => t.done ?? !!s.hist[t.id]?.e;

/** Regels per onderdeel, in volgorde. Zonder onderdeel staat vooraan. */
export function groups(s) {
  const secs = s.secs ?? [], known = new Set(secs.map((x) => x.id));
  const loose = s.timers.filter((t) => !known.has(t.sec));
  return [...(loose.length || !secs.length ? [{ sec: null, rows: loose }] : []),
    ...secs.map((sec) => ({ sec, rows: s.timers.filter((t) => t.sec === sec.id) }))];
}

/** De lijst staat altijd in de volgorde van de onderdelen. */
function sortRows(s) {
  if (s.secs?.length) s.timers = groups(s).flatMap((g) => g.rows);
}

/** Show van vóór versie 2: losse begintijden omzetten. Past [s] aan. */
function upgrade(s) {
  if ((s.v ?? 1) >= 2) return s;
  s.v = 2;
  s.secs ??= [];
  s.big = 'hm'; // stond standaard op seconden, nooit bewust gekozen
  if (!s.begin && s.timers[0]?.at) s.begin = s.timers[0].at;
  let t = s.begin ? atTime(s.begin, s.begun ?? Date.now()) : null;
  for (const x of s.timers) {
    const at = x.at ? atTime(x.at, t ?? Date.now()) : null;
    delete x.at;
    if (at != null && (t == null || at < t)) {
      // Overlapte al, of zonder begintijd: precies zo laten staan.
      x.pin = true;
      x.at = clockText(at);
    } else if (at != null && at - t >= MIN) x.gap = at - t;
    if (at != null) t = at;
    if (t != null) t = x.mode === 'until' ? Math.max(t, atTime(x.until, t) ?? t) : t + lengthOf(x);
  }
  return s;
}
export const modern = (s) => ((s.v ?? 1) >= 2 ? s : upgrade(structuredClone(s)));

/**
 * Bouwt [next] niet voort op [mine]? Elke wijziging krijgt een eigen kenmerk en
 * de laatste honderd reizen mee. Zo is te zien of een ander apparaat verder ging
 * met deze stand, of los ervan (zonder internet) iets anders deed. Shows van
 * vóór deze regel: onbekend, dus niet.
 */
export const diverged = (mine, next) => !!mine.log?.length && !!next.log && !next.log.includes(mine.log.at(-1));
/** Staat de klok in beide gelijk? */
export const sameClock = (a, b) => a.cur === b.cur && ['start', 'acc', 'adj', 'len', 'target'].every((k) => a.run[k] === b.run[k]);

// ---------- Bediening (gebruik binnen change) ----------
export const act = {
  start(s, now) {
    const t = current(s);
    if (!t || running(s)) return;
    if (!s.hist[t.id] || s.hist[t.id].e != null) begin(s, t, now);
    else s.run.start = now;
    s.view = 'timer';
  },
  pause(s, now) {
    if (!running(s)) return;
    s.run.acc = elapsed(s, now);
    s.run.start = null;
  },
  toggle(s, now) { running(s) ? act.pause(s, now) : act.start(s, now); },
  play(s, now, id) {
    const t = s.timers.find((x) => x.id === id);
    if (t) { begin(s, t, now); s.view = 'timer'; }
  },
  select(s, now, id) {
    const t = s.timers.find((x) => x.id === id);
    if (!t) return;
    leaveTimer(s, t, now);
    delete s.hist[id];
    s.cur = id;
    s.run = idle(t);
  },
  reset(s, now) { if (s.cur) act.select(s, now, s.cur); },
  /** Volgende/vorige; loopt de klok, dan loopt de nieuwe timer ook meteen. */
  step(s, now, d) {
    const t = near(s, d);
    if (!t) return;
    running(s) ? act.play(s, now, t.id) : act.select(s, now, t.id);
  },
  add(s, now, ms) {
    const left = remaining(s, now);
    s.run.adj += ms < 0 && left > 0 ? Math.max(ms, -left) : ms;
  },
  /** Nieuwe of gewijzigde regel. Loopt de timer al, dan telt de nieuwe lengte meteen. */
  save(s, now, t) {
    const i = s.timers.findIndex((x) => x.id === t.id);
    if (i < 0) { s.timers.push(t); return; }
    const old = s.timers[i];
    if (s.cur === t.id && isTodo(t)) unselect(s, now, i);
    s.timers[i] = t;
    if (s.cur !== t.id) return;
    if (old.mode !== t.mode) {
      s.run = { ...s.run, len: lengthOf(t), adj: 0, target: running(s) ? targetOf(t, now) : null };
    } else {
      s.run.len = lengthOf(t);
      if (old.until !== t.until) s.run.target = running(s) ? targetOf(t, now) : null;
    }
  },
  /** Snel een timer erbij: direct na de huidige en de punten die daarbij horen. */
  insert(s, now, t) {
    const c = current(s);
    let i = c ? s.timers.indexOf(c) + 1 : 0;
    t.sec = c?.sec ?? s.secs.at(-1)?.id ?? '';
    if (c) while (s.timers[i] && isTodo(s.timers[i]) && s.timers[i].sec === c.sec) i++;
    else i = s.timers.length;
    s.timers.splice(i, 0, t);
  },
  remove(s, now, id) {
    const i = s.timers.findIndex((x) => x.id === id);
    if (i < 0) return;
    if (s.cur === id) unselect(s, now, i);
    s.timers.splice(i, 1);
    delete s.hist[id];
  },
  /** Punaise erop (op de geplande tijd) of eraf. */
  pin(s, now, id) {
    const t = clocks(s).find((x) => x.id === id);
    if (!t) return;
    if (t.pin) {
      if (clocks(s)[0] === t) s.begin = t.at;
      delete t.pin; delete t.at;
      return;
    }
    const p = schedule(s, atTime(s.begin, s.begun ?? now))[id];
    if (!p) return;
    t.pin = true;
    t.at = clockText(p.s);
    delete t.gap;
  },
  /** Afvinken. Zet een waarde in plaats van om te schakelen: twee keer mag. */
  tick(s, now, id, done) {
    const t = s.timers.find((x) => x.id === id);
    if (t) t.done = !!done;
  },
  /** Eén regel verplaatsen: vóór regel [before], of achteraan in [sec]. */
  place(s, now, id, before, sec) { keepFirst(s, () => {
    const i = s.timers.findIndex((x) => x.id === id);
    if (i < 0 || before === id) return;
    const [t] = s.timers.splice(i, 1);
    t.sec = sec ?? '';
    delete t.gap;
    const j = before ? s.timers.findIndex((x) => x.id === before) : -1;
    s.timers.splice(j < 0 ? s.timers.length : j, 0, t);
  }); },
  /** Timer naar plek [to] tussen de timers; zijn punten gaan mee. */
  move(s, id, to) { keepFirst(s, () => {
    const list = clocks(s), t = list.find((x) => x.id === id);
    if (!t || t.pin) return;
    const block = [t];
    for (let i = s.timers.indexOf(t) + 1; s.timers[i] && isTodo(s.timers[i]) && s.timers[i].sec === t.sec; i++) block.push(s.timers[i]);
    const rest = list.filter((x) => x !== t), next = rest[Math.max(0, to)], last = rest.at(-1);
    s.timers = s.timers.filter((x) => !block.includes(x));
    delete t.gap;
    let j = next ? s.timers.indexOf(next) : s.timers.length;
    if (!next && last) for (j = s.timers.indexOf(last) + 1; s.timers[j] && isTodo(s.timers[j]) && s.timers[j].sec === last.sec;) j++;
    for (const x of block) x.sec = (next ?? last ?? t).sec;
    s.timers.splice(j, 0, ...block);
  }); },
  saveSec(s, now, x) {
    const i = s.secs.findIndex((y) => y.id === x.id);
    i < 0 ? s.secs.push(x) : (s.secs[i] = x);
  },
  /** Onderdeel weg. De regels blijven, of gaan mee weg. */
  removeSec(s, now, id, rows) {
    for (const t of s.timers.filter((x) => x.sec === id)) rows ? act.remove(s, now, t.id) : (t.sec = '');
    s.secs = s.secs.filter((x) => x.id !== id);
  },
  /**
   * Timers van een onderdeel aan of uit. Uit: het worden punten met hun tijd
   * erbij. Aan: punten met een tijd worden (weer) timers. De geplande tijden
   * van de rest blijven staan.
   */
  secTimers(s, now, id, on) { keepFirst(s, () => {
    const old = schedule(s, atTime(s.begin, s.begun ?? now)), rows = s.timers.filter((t) => t.sec === id), want = {};
    for (const t of clocks(s)) if (old[t.id]) want[t.id] = clockText(old[t.id].s);
    const c = current(s);
    if (!on && c?.sec === id) {
      const i = s.timers.indexOf(c), n = [...s.timers.slice(i + 1), ...s.timers.slice(0, i).reverse()].find((t) => !isTodo(t) && t.sec !== id);
      if (n) act.select(s, now, n.id);
    }
    rows.forEach((t, i) => {
      if (!on && !isTodo(t)) {
        t.was = { mode: t.mode, auto: t.auto, pin: !!t.pin };
        Object.assign(t, { mode: 'todo', auto: false, at: want[t.id] ?? '' });
        delete t.pin; delete t.gap; delete want[t.id];
      } else if (on && isTodo(t) && (t.was || t.at)) {
        const next = rows.slice(i + 1).find((x) => x.at && isTodo(x)), a = atTime(t.at, now), d = next && a != null ? atTime(next.at, a) - a : 0;
        if (t.at) want[t.id] = t.at;
        if (!t.was) t.dur = d > 0 && d <= 12 * 60 * MIN ? d : 10 * MIN;
        Object.assign(t, t.was ?? { mode: 'down' });
        if (!t.pin) { delete t.pin; delete t.at; }
        delete t.was;
      }
    });
    keepTimes(s, now, want);
  }); },
  moveSec(s, now, id, d) {
    const i = s.secs.findIndex((x) => x.id === id), j = i + d;
    if (i < 0 || j < 0 || j >= s.secs.length) return;
    keepFirst(s, () => { [s.secs[i], s.secs[j]] = [s.secs[j], s.secs[i]]; });
  },
  /** [ticks]: ook de afgevinkte punten weer openzetten. */
  restart(s, ticks = true) {
    const first = near(s, 1, -1);
    s.cur = first?.id ?? null;
    s.run = idle(first);
    for (const t of s.timers) if (ticks || !isTodo(t)) t.done = false;
    s.begun = null;
    s.hist = {};
    s.stage = null;
    s.crew = [];
    s.view = 'timer';
  },
  /** Ingelezen draaiboek {rows, secs, begin}: vervangt alles of komt erachter. */
  load(s, now, { rows, secs = [], begin = null }, append) {
    if (append) {
      // Onderdeel met dezelfde naam: daar komt het bij.
      const same = {};
      for (const x of secs) {
        const old = s.secs.find((y) => y.name.toLowerCase() === x.name.toLowerCase());
        if (old) same[x.id] = old.id; else s.secs.push(x);
      }
      for (const t of rows) s.timers.push({ ...t, sec: same[t.sec] ?? t.sec });
      if (!s.begin && begin && !s.begun) s.begin = begin;
      return;
    }
    s.secs = secs;
    s.timers = rows;
    if (begin != null) s.begin = begin;
    act.restart(s);
  },
  say(s, now, text) {
    s.crew = [...s.crew, { id: newId(), text, at: now }].slice(-20);
  },
};

/** Zorgt dat timers op hun tijd ("HH:MM" in [want]) blijven staan. */
function keepTimes(s, now, want) {
  const list = clocks(s), first = list.find((t) => want[t.id]);
  if (!first) return;
  if (list[0] === first) s.begin = want[first.id];
  let t = atTime(s.begin, s.begun ?? now);
  for (const x of list) {
    const at = want[x.id] ? atTime(want[x.id], t ?? s.begun ?? now) : null;
    if (!x.pin) delete x.gap;
    if (at != null && !x.pin) {
      if (t == null || at - t <= -MIN) { x.pin = true; x.at = want[x.id]; } else if (at - t >= MIN) x.gap = at - t;
    }
    if (at != null && (x.pin || x.gap)) t = at;
    if (t != null) t = x.mode === 'until' ? Math.max(t, atTime(x.until, t) ?? t) : t + lengthOf(x);
  }
}

/** Vóór de start: stond de eerste timer klaar, dan na verslepen weer de eerste. */
function keepFirst(s, fn) {
  const first = s.begun == null && near(s, 1, -1)?.id === s.cur;
  fn();
  sortRows(s);
  const t = near(s, 1, -1);
  if (first && t && t.id !== s.cur) { s.cur = t.id; s.run = idle(t); }
}

/** De huidige timer verdwijnt: door naar de volgende, anders de vorige. */
function unselect(s, now, i) {
  const n = near(s, 1, i) ?? near(s, -1, i);
  if (n) act.select(s, now, n.id); else { s.cur = null; s.run = idle(null); }
}

// ---------- Planning ----------
/**
 * Hoe het gepland is: per timer {s, e}, en vóór een punaise ook
 * room (lege tijd) of over (zoveel past het niet). Een punaise blijft altijd
 * staan; alles erna telt daar weer vanaf.
 */
function schedule(s, from) {
  let t = from;
  const out = {};
  for (const x of clocks(s)) {
    const free = t;
    if (x.pin && x.at) t = atTime(x.at, t ?? s.begun ?? Date.now()) ?? t;
    else if (t != null) t += x.gap ?? 0;
    if (t == null) continue;
    const d = free == null ? 0 : t - free;
    const end = x.mode === 'until' ? Math.max(t, atTime(x.until, t) ?? t) : t + lengthOf(x);
    out[x.id] = { s: t, e: end, room: d >= MIN ? d : 0, over: d <= -MIN ? -d : 0 };
    t = end;
  }
  return out;
}

/**
 * planned: geplande tijden per timer (leeg zonder begintijd);
 * start: verwachte starttijd per timer;
 * late: hoeveel ms de show uitloopt (+) of voorligt (−), of null.
 */
export function plan(state, now) {
  const s = modern(settle(state, now)), list = clocks(s), i = list.findIndex((t) => t.id === s.cur), start = {};
  if (i < 0) return { start, planned: {}, late: null };
  // Zonder geplande begintijd is er geen schema om op uit te lopen.
  const zero = atTime(s.begin, s.begun ?? now), planned = schedule(s, zero);
  if (s.begun == null) {
    for (const t of list) if (planned[t.id]) start[t.id] = planned[t.id].s;
    return { start, planned, late: null };
  }
  for (const t of list) if (s.hist[t.id]) start[t.id] = s.hist[t.id].s;
  let at = now;
  if (s.hist[s.cur]) at += Math.max(0, remaining(s, now) ?? 0);
  for (const t of list.slice(s.hist[s.cur] ? i + 1 : i)) {
    const p = planned[t.id];
    // Bewust lege tijd in het draaiboek: dan wordt er gewacht.
    if (p?.room) at = Math.max(at, p.s);
    start[t.id] = at;
    at = t.mode === 'until' ? Math.max(at, atTime(t.until, at) ?? at) : at + lengthOf(t);
  }
  return { start, planned, late: zero == null ? null : at - Math.max(...Object.values(planned).map((p) => p.e)) };
}

// ---------- Tekst ----------
const two = (n) => String(n).padStart(2, '0');

export function clockText(ms, seconds = false) {
  const d = new Date(ms);
  return `${two(d.getHours())}:${two(d.getMinutes())}${seconds ? ':' + two(d.getSeconds()) : ''}`;
}

function hms(sec) {
  const h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60);
  return `${h ? h + ':' : ''}${two(m)}:${two(sec % 60)}`;
}
export const durText = (ms) => hms(Math.round(ms / 1000));

/** "20" = 20 minuten, "1:30" = 1 min 30, "1:00:00" = een uur. null = onleesbaar. */
export function parseDur(text) {
  const t = text.trim();
  if (/^\d+([.,]\d+)?$/.test(t)) return Math.round(parseFloat(t.replace(',', '.')) * 60) * 1000;
  if (!/^\d+(:\d{1,2}){1,2}$/.test(t)) return null;
  const p = t.split(':').map(Number);
  if (p.slice(1).some((x) => x > 59)) return null;
  return p.reduce((a, x) => a * 60 + x, 0) * 1000;
}

/** Kleine klok in de hoek, of '' als die uit staat. Oudere shows: true = aan. */
export const cornerText = (s, now) => (s.clock ? clockText(now, s.clock === 'hms') : '');

/** Wat het klokscherm toont: {text, tone, title, part}. */
export function face(state, now) {
  if (state.view === 'black') return { text: '', tone: 'black', title: '' };
  const s = settle(state, now), t = current(s);
  if (state.view === 'clock' || !t || t.mode === 'clock') {
    return { text: clockText(now, (t?.tod || ((s.v ?? 1) >= 2 ? s.big : 'hm')) === 'hms'), tone: 'clock', title: state.view === 'timer' && t ? t.title : '' };
  }
  const left = remaining(s, now), base = { title: t.title, speaker: t.speaker, paused: !running(s) };
  const over = left != null && left <= -1000;
  if (t.mode === 'up') {
    return { ...base, text: hms(Math.floor(elapsed(s, now) / 1000)), tone: tone(s, left), part: s.run.len ? 1 - left / (s.run.len + s.run.adj) : null };
  }
  if (left == null) return { ...base, text: '--:--', tone: 'ok' };
  const whole = t.mode === 'until' ? (s.run.start ? s.run.target + s.run.adj - s.run.start : 0) : s.run.len + s.run.adj;
  return {
    ...base, tone: tone(s, left),
    text: over ? '+' + hms(Math.floor(-left / 1000)) : hms(Math.max(0, Math.ceil(left / 1000))),
    part: whole > 0 ? 1 - left / whole : null,
  };
}

/**
 * Wat er naar de kloklink gaat: precies genoeg voor face(), en verder niets. Dus
 * geen draaiboek, notities, crewberichten of klaargezette berichten. Loopt een
 * timer die automatisch doorgaat, dan gaat ook mee wat er vanzelf op volgt: de
 * klok loopt immers door als de bediening wegvalt.
 */
export function forClock(s) {
  const base = { v: s.v, rev: s.rev, take: s.take, log: s.log, name: s.name, only: 'klok' };
  if (s.closed) return { ...base, closed: true };
  const rows = [], seen = s.view === 'timer', msg = s.view === 'black' ? null : (s.msgs ?? []).find((x) => x.id === s.stage) ?? (s.stage?.text ? s.stage : null);
  if (s.timers && s.run) for (let t = current(s); t; t = t.auto && running(s) ? near(s, 1, s.timers.indexOf(t)) : null) rows.push(t);
  return {
    ...base, secs: [], crew: [], hist: {}, begun: null, begin: '', cur: rows[0]?.id ?? null, run: s.run ?? idle(null),
    timers: rows.map((t) => ({ id: t.id, title: seen ? t.title : '', speaker: seen ? t.speaker : '', mode: t.mode, dur: t.dur, until: t.until, auto: t.auto, tod: t.tod })),
    msgs: msg ? [{ id: 'm', text: msg.text, flash: !!msg.flash }] : [], stage: msg ? 'm' : null,
    view: s.view, warn: s.warn, crit: s.crit, clock: s.clock, big: s.big,
  };
}

function tone(s, left) {
  if (left == null) return 'ok';
  if (left <= 0) return 'over';
  if (left <= s.crit) return 'crit';
  return left <= s.warn ? 'warn' : 'ok';
}

// ---------- Noodkopie: verder op een ander apparaat ----------
/**
 * Hoe vaak is de bediening overgenomen? Een hoger getal wint altijd, ook van een
 * apparaat dat intussen los verder ging. Een show die opnieuw uit het account
 * komt, kent het getal niet meer; het is dan af te lezen aan het versienummer.
 */
export const takeOf = (s) => Math.max(s?.take ?? 0, Math.floor((s?.rev ?? 0) / TAKE));
/** Liep de show uit de noodkopie [live] verder dan de stand [mine] van hier? */
export const ahead = (mine, live) => live?.begun != null && takeOf(live) >= takeOf(mine) && !!live.log?.length && !mine.log?.includes(live.log.at(-1));

/**
 * Neem de bediening over met stand [base]. [shift]: zoveel ms loopt de klok van
 * dit apparaat voor op de klok waarmee [base] is gemaakt; de tijden schuiven
 * mee. Een "tot 12:00" blijft gewoon 12:00.
 */
export function takeOver(base, now, { by, shift = 0, restart = false, rev = 0 }) {
  const c = structuredClone(base), move = (v) => (v == null ? v : v + shift);
  if (shift) {
    c.run.start = move(c.run.start);
    c.begun = move(c.begun);
    for (const x of Object.values(c.hist)) { if (x.s != null) x.s = move(x.s); if (x.e != null) x.e = move(x.e); }
    for (const x of c.crew ?? []) x.at = move(x.at);
  }
  const s = change(c, now, (x) => { if (restart) act.restart(x); x.take = takeOf(base) + 1; x.boss = by; });
  // Ruime sprong, zodat ook schermen met een oudere ShowFriend volgen.
  s.rev = Math.max(base.rev, rev) + TAKE;
  return s;
}
