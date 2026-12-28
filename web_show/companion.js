// ShowFriend: bedienen vanuit Companion (Stream Deck).
//
// Rechtstreeks, zonder internet: de module in Companion wacht op deze computer
// op een verbinding, en ShowFriend maakt die. Companion krijgt de stand van de
// show en stuurt opdrachten terug; de sleutel om te bedienen krijgt hij niet.
//
// Beide kanten bewijzen eerst dat ze de code kennen, zonder hem te versturen.
// De module gebruikt dit bestand ook (companion/src), zodat beide hetzelfde
// bedoelen.

import { act } from './core.js';

export const PORT = 16790;

// ---------- Opdrachten ----------
const HOW = ['toggle', 'on', 'off'], text = (v, n) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, n) : null);
/** Per opdracht: de controle van de waarden, en wat er gebeurt. */
const DO = {
  toggle: [() => true, (c, now) => act.toggle(c, now)],
  start: [() => true, (c, now) => act.start(c, now)],
  pause: [() => true, (c, now) => act.pause(c, now)],
  next: [() => true, (c, now) => act.step(c, now, 1)],
  previous: [() => true, (c, now) => act.step(c, now, -1)],
  reset: [() => true, (c, now) => act.reset(c, now)],
  add: [(n) => Number.isFinite(n) && n !== 0 && Math.abs(n) <= 3600, (c, now, n) => act.add(c, now, n * 1000)],
  play: [(id) => text(id, 40), (c, now, id) => act.play(c, now, id)],
  view: [(what, how) => ['black', 'clock'].includes(what) && HOW.includes(how), (c, now, what, how) => {
    const on = how === 'toggle' ? c.view !== what : how === 'on';
    if (on) c.view = what; else if (c.view === what) c.view = 'timer';
  }],
  message: [(id, how) => text(id, 40) && HOW.includes(how), (c, now, id, how) => {
    if (!c.msgs.some((m) => m.id === id)) return;
    const on = how === 'toggle' ? c.stage !== id : how === 'on';
    if (on) c.stage = id; else if (c.stage === id) c.stage = null;
  }],
  hide: [() => true, (c) => { c.stage = null; }],
  crew: [(t) => text(t, 300), (c, now, t) => act.say(c, now, text(t, 300))],
};
/** Opdracht van een knop als wijziging van de show, of null als hij niet klopt. */
export function command(name, args = []) {
  const x = Object.hasOwn(DO, name) && Array.isArray(args) ? DO[name] : null;
  return x && x[0](...args) ? (c, now) => x[1](c, now, ...args) : null;
}

// ---------- Code ----------
const ABC = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // zonder 0/O en 1/I
export const newCode = () => [...crypto.getRandomValues(new Uint8Array(8))].map((b) => ABC[b % 32]).join('');
export const cleanCode = (t) => String(t ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');
export const showCode = (c) => cleanCode(c).replace(/^(.{4})(.+)$/, '$1-$2');
export const nonce = () => [...crypto.getRandomValues(new Uint8Array(16))].map((b) => b.toString(16).padStart(2, '0')).join('');
const enc = new TextEncoder();
/** Bewijs dat je de code kent. [who]: 'show' of 'companion', zodat een antwoord nooit teruggespeeld kan worden. */
export async function proof(code, who, a, b) {
  const k = await crypto.subtle.importKey('raw', enc.encode('showfriend ' + cleanCode(code)), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return [...new Uint8Array(await crypto.subtle.sign('HMAC', k, enc.encode(`${who} ${a} ${b}`)))].map((x) => x.toString(16).padStart(2, '0')).join('');
}

/** Wat Companion van de show krijgt: genoeg voor klok, planning en knoppen. */
export function forCompanion(s) {
  const { log, crew, more, jobKey, ...rest } = s;
  return { ...rest, timers: s.timers.map(({ note, ...t }) => t) };
}

// ---------- Kant van ShowFriend ----------
/**
 * Verbinding met de module in Companion. Status:
 * 'off'; 'busy': zoeken of wachten op toestemming; 'on'; 'code': code klopt
 * niet; 'taken': een ander venster heeft het overgenomen; 'none': Companion
 * niet gevonden; 'denied': de browser houdt het tegen.
 */
export class Companion {
  constructor({ snapshot, onCommand, onStatus, Socket = globalThis.WebSocket, pace = 1 }) {
    Object.assign(this, { snapshot, onCommand, onStatus, Socket, pace, status: 'off', cfg: null });
  }

  set(status) { if (this.status !== status) { this.status = status; this.onStatus(status); } }

  /** cfg: { host, port, code } of null om te stoppen. */
  use(cfg) {
    this.cfg = cfg?.code ? cfg : null; this.tries = 0;
    clearTimeout(this.retry); this.drop();
    if (this.cfg) { this.set('busy'); this.connect(); } else this.set('off');
  }

  drop() { const ws = this.ws; this.ws = null; this.ok = false; try { ws?.close(); } catch { /* al dicht */ } }

  connect() {
    const cfg = this.cfg, mine = nonce();
    let ws;
    clearTimeout(this.retry);
    try { ws = new this.Socket(`ws://${cfg.host || '127.0.0.1'}:${cfg.port || PORT}`); } catch { return this.set('denied'); } // bijvoorbeeld een netwerkadres in Firefox
    this.ws = ws;
    ws.onmessage = async (e) => {
      let m; try { m = JSON.parse(e.data); } catch { return; }
      if (ws !== this.ws) return;
      if (m.t === 'hello' && typeof m.n === 'string') {
        this.theirs = m.n;
        ws.send(JSON.stringify({ t: 'code', n: mine, p: await proof(cfg.code, 'show', m.n, mine) }));
      } else if (m.t === 'ok' && !this.ok) {
        // Pas iets van de show sturen als dit echt onze Companion is.
        if (m.p !== await proof(cfg.code, 'companion', this.theirs, mine) || ws !== this.ws) return this.stop('code');
        this.ok = true; this.tries = 0; this.set('on'); this.push();
      } else if (m.t === 'no') this.stop('code');
      else if (m.t === 'taken') this.stop('taken');
      else if (m.t === 'do' && this.ok) { const fn = command(m.a, m.v); if (fn) this.onCommand(fn); }
    };
    ws.onclose = () => {
      if (ws !== this.ws) return;
      this.ws = null; this.ok = false;
      this.set('none');
      // Companion staat misschien nog uit. Rustig blijven proberen.
      this.retry = setTimeout(() => this.connect(), Math.min(20_000, 2000 * 2 ** this.tries++) * this.pace);
    };
    ws.onerror = () => {};
  }

  /** Stoppen tot de gebruiker iets kiest. */
  stop(status) { clearTimeout(this.retry); this.drop(); this.set(status); }

  /** Laatste stand sturen. */
  push() {
    if (!this.ok || this.ws?.readyState !== 1) return;
    const { state, now } = this.snapshot();
    this.ws.send(JSON.stringify({ t: 'state', state: forCompanion(state), now }));
  }

  close() { this.cfg = null; clearTimeout(this.retry); this.drop(); }
}
