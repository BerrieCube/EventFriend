// ShowFriend: het rekenwerk van een show. Geen scherm, geen netwerk.
// Alles hangt af van (show, tijdstip), dus elk scherm komt zelf op dezelfde
// stand uit, ook als de bediening even wegvalt.

export const MIN = 60_000;
const DAY = 86_400_000;

export const newId = () =>
  [...crypto.getRandomValues(new Uint8Array(6))].map((b) => b.toString(36).padStart(2, '0')).join('');

/** mode: 'down' aftellen, 'up' optellen, 'until' tot een tijdstip, 'clock' huidige tijd. */
export const newTimer = (x = {}) => ({
  id: newId(), title: '', speaker: '', note: '', mode: 'down', dur: 10 * MIN, until: '12:00', auto: false, ...x,
});

export const newShow = (name = 'Nieuwe show') => {
  const t = newTimer({ title: 'Timer 1' });
  return {
    v: 1, rev: 1, name, begin: '', timers: [t], cur: t.id, run: idle(t, 0), begun: null, hist: {},
    view: 'timer', stage: null, crew: [],
    msgs: ['Graag afronden', 'Nog 1 vraag', 'Harder praten'].map((text) => ({ id: newId(), text, flash: false })),
    warn: 2 * MIN, crit: 30_000,
    clock: 'hm', // kleine klok in de hoek: '', 'hm' of 'hms'
    big: 'hms', // "Huidige tijd" groot in beeld: 'hm' of 'hms'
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

function begin(s, t, at) {
  const old = s.hist[s.cur];
  if (old && old.e == null && s.cur !== t.id) old.e = at;
  s.cur = t.id;
  s.run = { ...idle(t), start: at, target: targetOf(t, at) };
  s.hist[t.id] = { s: at };
  s.begun ??= at;
}

/** Timers met "daarna automatisch door" die intussen klaar zijn. Past [s] aan. */
function settleInto(s, now) {
  for (let n = 0; n <= s.timers.length; n++) {
    const t = current(s), left = remaining(s, now), next = s.timers[indexOf(s) + 1];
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

/** Alle bediening loopt hierlangs: een nieuwe versie van de show. */
export function change(s, now, fn) {
  const c = structuredClone(s);
  settleInto(c, now);
  fn(c);
  if (!current(c)) {
    c.cur = c.timers[0]?.id ?? null;
    c.run = idle(c.timers[0]);
  }
  c.rev = s.rev + 1;
  return c;
}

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
    const old = s.hist[s.cur];
    if (old && old.e == null) old.e = now;
    delete s.hist[id];
    s.cur = id;
    s.run = idle(t);
  },
  reset(s, now) { if (s.cur) act.select(s, now, s.cur); },
  /** Volgende/vorige; loopt de klok, dan loopt de nieuwe timer ook meteen. */
  step(s, now, d) {
    const t = s.timers[indexOf(s) + d];
    if (!t) return;
    running(s) ? act.play(s, now, t.id) : act.select(s, now, t.id);
  },
  add(s, now, ms) {
    const left = remaining(s, now);
    s.run.adj += ms < 0 && left > 0 ? Math.max(ms, -left) : ms;
  },
  /** Een gewijzigde timer. Loopt hij al, dan telt de nieuwe lengte meteen. */
  save(s, now, t) {
    const i = s.timers.findIndex((x) => x.id === t.id);
    if (i < 0) { s.timers.push(t); if (!s.cur) { s.cur = t.id; s.run = idle(t); } return; }
    const old = s.timers[i];
    s.timers[i] = t;
    if (s.cur !== t.id) return;
    if (old.mode !== t.mode) {
      s.run = { ...s.run, len: lengthOf(t), adj: 0, target: running(s) ? targetOf(t, now) : null };
    } else {
      s.run.len = lengthOf(t);
      if (old.until !== t.until) s.run.target = running(s) ? targetOf(t, now) : null;
    }
  },
  remove(s, now, id) {
    const i = s.timers.findIndex((x) => x.id === id);
    if (i < 0) return;
    if (s.cur === id) {
      const n = s.timers[i + 1] ?? s.timers[i - 1];
      if (n) act.select(s, now, n.id); else { s.cur = null; s.run = idle(null); }
    }
    s.timers.splice(i, 1);
    delete s.hist[id];
  },
  move(s, id, to) {
    const i = s.timers.findIndex((x) => x.id === id);
    if (i < 0) return;
    const [t] = s.timers.splice(i, 1);
    s.timers.splice(Math.max(0, Math.min(to, s.timers.length)), 0, t);
  },
  restart(s) {
    s.cur = s.timers[0]?.id ?? null;
    s.run = idle(s.timers[0]);
    s.begun = null;
    s.hist = {};
    s.stage = null;
    s.crew = [];
    s.view = 'timer';
  },
  /** Ingelezen draaiboek: vervangt alles of komt erachter. */
  load(s, now, timers, begin, append) {
    if (append) { for (const t of timers) act.save(s, now, t); return; }
    s.timers = timers;
    if (begin != null) s.begin = begin;
    act.restart(s);
  },
  say(s, now, text) {
    s.crew = [...s.crew, { id: newId(), text, at: now }].slice(-20);
  },
};

// ---------- Planning ----------
/**
 * Hoe het gepland is: per timer {s, e}. Een timer uit een ingelezen draaiboek
 * heeft een eigen begintijd (at); de rest sluit aan op de vorige.
 */
function schedule(s, from) {
  let t = from;
  return s.timers.map((x) => {
    const begin = (x.at && atTime(x.at, t)) || t;
    const end = x.mode === 'until' ? Math.max(begin, atTime(x.until, begin) ?? begin) : begin + lengthOf(x);
    // Bewust een gat laten in het draaiboek: dan wordt er gewacht.
    const gap = x.at && begin - t >= MIN;
    t = Math.max(t, end);
    return { s: begin, e: end, gap };
  });
}

/**
 * planned: geplande tijden per timer (leeg zonder begintijd);
 * start: verwachte starttijd per timer;
 * late: hoeveel ms de show uitloopt (+) of voorligt (−), of null.
 */
export function plan(state, now) {
  const s = settle(state, now), i = indexOf(s), start = {}, planned = {};
  if (i < 0) return { start, planned, late: null };
  const ref = s.begun ?? now, zero = atTime(s.begin, ref) ?? atTime(s.timers[0].at, ref);
  // Zonder geplande begintijd is er geen schema om op uit te lopen.
  const sched = schedule(s, zero ?? ref);
  if (zero != null) s.timers.forEach((t, n) => { planned[t.id] = sched[n]; });
  if (s.begun == null) {
    if (zero != null) s.timers.forEach((t, n) => { start[t.id] = sched[n].s; });
    return { start, planned, late: null };
  }
  for (const t of s.timers) if (s.hist[t.id]) start[t.id] = s.hist[t.id].s;
  let at = now;
  if (s.hist[s.cur]) at += Math.max(0, remaining(s, now) ?? 0);
  s.timers.slice(s.hist[s.cur] ? i + 1 : i).forEach((t) => {
    const p = planned[t.id];
    if (p?.gap) at = Math.max(at, p.s);
    start[t.id] = at;
    at = t.mode === 'until' ? Math.max(at, atTime(t.until, at) ?? at) : at + lengthOf(t);
  });
  return { start, planned, late: zero == null ? null : at - Math.max(...sched.map((p) => p.e)) };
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
    return { text: clockText(now, s.big !== 'hm'), tone: 'clock', title: state.view === 'timer' && t ? t.title : '' };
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

function tone(s, left) {
  if (left == null) return 'ok';
  if (left <= 0) return 'over';
  if (left <= s.crit) return 'crit';
  return left <= s.warn ? 'warn' : 'ok';
}
