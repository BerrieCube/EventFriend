// Verbinding met één show via de bedienlink. Rekent met dezelfde code als
// ShowFriend zelf, zodat tijden en regels nooit uit elkaar lopen.
import { act, change, clocks, clockText, current, durText, face, plan, running, settle } from '../../web_show/core.js';
import { live as standard } from '../../web_show/config.js';
import { liveFor, unpackDb } from '../../web_show/db.js';
import { Room, unpackKeys } from '../../web_show/net.js';

/** Haalt sleutels en database uit de geplakte link. Gooit een leesbare fout. */
export async function readLink(text) {
  const part = /#([a-z]+)=(\S+)$/.exec((text ?? '').trim());
  if (!part) throw new Error('Plak de volledige bedienlink uit ShowFriend (Link delen, Bedienen).');
  if (part[1] !== 'b') throw new Error('Dit is geen bedienlink. Kies in ShowFriend bij Link delen de link onder Bedienen.');
  try {
    const { show, rec } = unpackDb(decodeURIComponent(part[2]));
    return { keys: await unpackKeys(show), rec };
  } catch { throw new Error('Deze bedienlink klopt niet. Kopieer hem opnieuw uit ShowFriend.'); }
}

const MIN = 60_000;
const mins = (ms) => Math.trunc(ms / MIN);
const reach = (url) => fetch(url ?? 'https://eventfriend.app/show/', { method: 'HEAD', signal: AbortSignal.timeout(6000) }).then(() => true, () => false);

/** Wat er op een knop kan staan als er nog geen show is. */
export const EMPTY = {
  time: '--:--', title: '', speaker: '', next: '', next_start: '', late: '', length: '', clock: '', show: '', state: 'geen show', message: '', link: 'niet verbonden',
};

export class ShowLink {
  /** onStatus(soort, tekst): 'ok', 'warn', 'busy' of 'bad'; onState(): andere show of stand. */
  constructor({ onStatus, onState, live = standard, reachable = reach }) {
    Object.assign(this, { onStatus, onState, standard: live, reachable, room: null, state: null, status: '' });
  }

  async open(text) {
    this.close();
    const turn = (this.turn = Symbol());
    this.say('busy', 'Verbinden…');
    let link;
    try { link = await readLink(text); } catch (e) { if (this.turn === turn) this.say('bad', e.message); return; }
    if (this.turn !== turn) return; // intussen een andere link gekozen
    const live = liveFor(link.rec, this.standard);
    if (!live) return this.say('bad', 'Deze show staat alleen op één apparaat. Zet in ShowFriend eerst links aan bij Link delen.');
    this.room = new Room({
      id: link.keys.id, role: 'ctl', keys: link.keys, live, reachable: this.reachable, onChange: () => this.check(),
      onState: (s) => { this.state = s; this.check(); this.onState(); },
    });
    this.timer = setInterval(() => this.check(), 1000);
  }

  close() {
    this.turn = null;
    clearInterval(this.timer);
    this.room?.close();
    this.room = null; this.state = null;
  }

  say(kind, text) {
    if (this.status === kind + text) return;
    this.status = kind + text; this.kind = kind; this.words = text;
    this.onStatus(kind, text);
  }

  check() {
    if (!this.room) return;
    if (this.state?.closed) return this.say('bad', 'De links van deze show zijn vernieuwd. Plak de nieuwe bedienlink.');
    const l = this.room.link;
    if (l === 'ok' && this.state) return this.say('ok', 'Verbonden');
    if (l === 'alone' && this.state) return this.say('warn', 'Verbonden, maar ShowFriend staat nergens open');
    this.say(l === 'busy' ? 'busy' : 'warn', {
      ok: 'Show ophalen…', busy: 'Verbinden…', alone: 'Open de show in ShowFriend', offline: 'Geen internet',
      blocked: 'Dit netwerk houdt de verbinding tegen', unreachable: 'De show is niet te bereiken',
    }[l]);
  }

  /** Kan er nu bediend worden? Zonder verbinding zou de klok uit elkaar lopen. */
  get ready() { return !!this.room?.online && !!this.state?.rev && !this.state.closed; }
  now() { return this.room?.now() ?? Date.now(); }

  /** Eén bediening. Geeft null als het gelukt is, anders waarom niet. */
  press(fn) {
    if (!this.ready) return this.words || 'Niet verbonden';
    const now = this.now(), next = change(this.state, now, (c) => fn(c, now));
    this.state = next;
    this.room.publish(next);
    this.onState();
    return null;
  }

  // ---------- Wat er te zien is ----------
  /** De klok zoals hij op het scherm staat, ook als het beeld nu zwart is. */
  face() { return face({ ...this.state, view: 'timer' }, this.now()); }

  values() {
    const s = this.state;
    if (!s?.rev) return { ...EMPTY, link: this.words ?? EMPTY.link };
    const now = this.now(), e = settle(s, now), f = this.face(), t = current(e), list = clocks(e), next = list[list.findIndex((x) => x === t) + 1], p = plan(s, now), late = p.late == null ? null : mins(p.late);
    const shown = s.msgs.find((m) => m.id === s.stage);
    return {
      time: f.text, title: t?.title ?? '', speaker: t?.speaker ?? '', next: next ? next.title || 'Timer' : '', next_start: next && p.start[next.id] ? clockText(p.start[next.id]) : '',
      late: late == null ? '' : late > 0 ? `+${late} min` : late < 0 ? `${late} min` : 'op schema', length: t && (t.mode === 'down' || t.mode === 'up') ? durText(t.dur) : '',
      clock: clockText(now), show: s.name, state: running(e) ? 'loopt' : e.hist[e.cur] ? 'pauze' : 'klaar', message: shown?.text ?? '', link: this.words ?? '',
    };
  }

  /** Kenmerken voor de kleuren van knoppen. */
  marks() {
    const s = this.state;
    if (!s?.rev) return { tone: '', running: false, view: '', stage: null, cur: null };
    const e = settle(s, this.now()), run = running(e);
    return { tone: this.face().tone, running: run, view: s.view, stage: s.stage, cur: e.cur };
  }

  timers() { return (this.state?.rev ? clocks(this.state) : []).map((t, i) => ({ id: t.id, label: `${i + 1}. ${t.title || 'Timer'}` })); }
  messages() { return (this.state?.rev ? this.state.msgs : []).map((m) => ({ id: m.id, label: m.text })); }
}

// ---------- Bedieningen ----------
export const DO = {
  toggle: (c, now) => act.toggle(c, now),
  start: (c, now) => act.start(c, now),
  pause: (c, now) => act.pause(c, now),
  next: (c, now) => act.step(c, now, 1),
  previous: (c, now) => act.step(c, now, -1),
  reset: (c, now) => act.reset(c, now),
  add: (seconds) => (c, now) => act.add(c, now, seconds * 1000),
  play: (id) => (c, now) => act.play(c, now, id),
  /** Huidige tijd of zwart beeld: aan, uit of wisselen. */
  view: (what, how) => (c) => { const on = how === 'toggle' ? c.view !== what : how === 'on'; if (on) c.view = what; else if (c.view === what) c.view = 'timer'; },
  message: (id, how) => (c) => { if (!c.msgs.some((m) => m.id === id)) return; const on = how === 'toggle' ? c.stage !== id : how === 'on'; if (on) c.stage = id; else if (c.stage === id) c.stage = null; },
  hide: (c) => { c.stage = null; },
  crew: (text) => (c, now) => act.say(c, now, text),
};
