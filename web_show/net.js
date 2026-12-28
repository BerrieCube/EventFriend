// ShowFriend: de show delen tussen schermen.
//
// Twee wegen tegelijk, met dezelfde berichten:
// - BroadcastChannel: vensters op dezelfde computer, werkt zonder internet;
// - het live-kanaal van Supabase: andere apparaten. Er wordt niets in een
//   database bewaard.
//
// Wie mag bedienen heeft de geheime sleutel. De naam van het kanaal is een
// afdruk van de openbare sleutel. Elk scherm controleert daarmee zelf of een
// bericht echt van de bediening komt: met alleen een kijklink kun je de show
// niet veranderen.

import { diverged, running, sameClock } from './core.js';

const EC = { name: 'ECDSA', namedCurve: 'P-256' }, SIG = { name: 'ECDSA', hash: 'SHA-256' };
const enc = new TextEncoder();

export const b64 = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf))).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
export const unb64 = (s) => Uint8Array.from(atob(s.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0));

export async function idOf(pub) {
  return b64(await crypto.subtle.digest('SHA-256', unb64(pub))).slice(0, 22);
}

export async function newKeys() {
  const k = await crypto.subtle.generateKey(EC, true, ['sign', 'verify']);
  const pub = b64(await crypto.subtle.exportKey('raw', k.publicKey));
  const { d } = await crypto.subtle.exportKey('jwk', k.privateKey);
  return { id: await idOf(pub), pub, d };
}

/** Bedienlink: geheime en openbare sleutel in één stuk tekst. */
export const packKeys = (k) => `${k.d}.${k.pub}`;
export async function unpackKeys(text) {
  const [d, pub] = text.split('.');
  const keys = { d, pub, id: await idOf(pub) };
  const probe = await sign(keys, { probe: 1 });
  if (!(await open(probe, keys.id))) throw new Error('Deze bedienlink klopt niet.');
  return keys;
}

const privs = new Map();
function privKey({ d, pub }) {
  const name = `${d}.${pub}`;
  if (!privs.has(name)) {
    const raw = unb64(pub);
    privs.set(name, crypto.subtle.importKey('jwk',
      { kty: 'EC', crv: 'P-256', d, x: b64(raw.slice(1, 33)), y: b64(raw.slice(33)) }, EC, false, ['sign']));
  }
  return privs.get(name);
}

export async function sign(keys, body) {
  const d = JSON.stringify({ ...body, id: keys.id });
  return { p: keys.pub, d, s: b64(await crypto.subtle.sign(SIG, await privKey(keys), enc.encode(d))) };
}

const pubs = new Map();
/** Inhoud van een ondertekend bericht, of null als het niet van deze show is. */
export async function open(m, id) {
  try {
    if (!pubs.has(m.p)) {
      if ((await idOf(m.p)) !== id) return null;
      pubs.set(m.p, await crypto.subtle.importKey('raw', unb64(m.p), EC, false, ['verify']));
    }
    if (!(await crypto.subtle.verify(SIG, pubs.get(m.p), unb64(m.s), enc.encode(m.d)))) return null;
    const body = JSON.parse(m.d);
    return body.id === id ? body : null;
  } catch {
    return null;
  }
}

// ---------- Crewlink: alleen afvinken ----------
// De crew heeft een eigen geheim, afgeleid van de bediensleutel. Elke
// bediening kan het dus zelf uitrekenen, maar andersom kan niet. Een vinkje is
// een verzoek: de bediening controleert het en past de show aan.
const mac = (secret) => crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']);

export async function crewSecret(keys) {
  return b64(await crypto.subtle.sign('HMAC', await mac(keys.d), enc.encode('showfriend-crew'))).slice(0, 22);
}
export async function signTick(secret, body) {
  const d = JSON.stringify(body);
  return { t: 'tick', d, s: b64(await crypto.subtle.sign('HMAC', await mac(secret), enc.encode(d))) };
}
/** Inhoud van een vinkje, of null als het geheim niet klopt. */
export async function openTick(m, secret) {
  try {
    return (await crypto.subtle.verify('HMAC', await mac(secret), unb64(m.s), enc.encode(m.d))) ? JSON.parse(m.d) : null;
  } catch { return null; }
}

/** Kaal live-kanaal (Phoenix-protocol van Supabase Realtime). */
export class Live {
  constructor({ url, key, topic, onMessage, onStatus, Socket = globalThis.WebSocket }) {
    Object.assign(this, { url, key, topic: 'realtime:' + topic, onMessage, onStatus, Socket });
    this.joined = false; this.closed = false; this.tries = 0; this.ref = 0;
    this.connect();
  }

  connect() {
    if (this.closed) return;
    clearTimeout(this.retry);
    const ws = (this.ws = new this.Socket(`${this.url}?apikey=${encodeURIComponent(this.key)}&vsn=1.0.0`));
    // Een verbinding die blijft hangen telt ook als weg.
    this.giveUp = setTimeout(() => this.drop(ws), 10_000);
    ws.onopen = () => {
      this.joinRef = this.push('phx_join', {
        config: { broadcast: { self: false, ack: false }, presence: { key: '' }, postgres_changes: [], private: false },
      });
    };
    ws.onmessage = (e) => {
      if (ws !== this.ws) return;
      this.heard = Date.now();
      let m; try { m = JSON.parse(e.data); } catch { return; }
      if (m.event === 'broadcast' && m.topic === this.topic) this.onMessage(m.payload?.payload);
      if (m.event === 'phx_reply' && m.ref === this.joinRef) {
        if (m.payload?.status !== 'ok') return this.drop(ws);
        clearTimeout(this.giveUp);
        this.joined = true; this.tries = 0;
        this.beat = setInterval(() => {
          if (Date.now() - this.heard > 45_000) return this.drop(ws);
          this.push('heartbeat', {}, 'phoenix');
        }, 20_000);
        this.onStatus(true);
      }
      if ((m.event === 'phx_error' || m.event === 'phx_close') && m.topic === this.topic) this.drop(ws);
    };
    ws.onclose = () => this.drop(ws);
    ws.onerror = () => {};
  }

  drop(ws) {
    if (ws !== this.ws) return;
    this.ws = null;
    clearTimeout(this.giveUp); clearInterval(this.beat);
    try { ws.close(); } catch {}
    const was = this.joined;
    this.joined = false;
    if (this.closed) return;
    this.retry = setTimeout(() => this.connect(), Math.min(15_000, 1000 * 2 ** this.tries++));
    if (was) this.onStatus(false);
  }

  /** Meteen opnieuw proberen (internet is terug). */
  nudge() { if (!this.ws && !this.closed) { this.tries = 0; this.connect(); } }

  push(event, payload, topic = this.topic) {
    const ref = String(++this.ref);
    if (this.ws?.readyState === 1) this.ws.send(JSON.stringify({ topic, event, payload, ref, join_ref: this.joinRef ?? ref }));
    return ref;
  }

  send(payload) { if (this.joined) this.push('broadcast', { type: 'broadcast', event: 'm', payload }); }

  close() { this.closed = true; clearTimeout(this.retry); if (this.ws) this.drop(this.ws); }
}

const HELLO = 25_000, GONE = 70_000;

/**
 * Eén show op dit scherm. role: 'ctl' (heeft keys), 'stage' of 'crew'
 * (met secret mag de crew punten afvinken).
 * master: de klok van dit apparaat is de klok van de show; andere apparaten
 * rekenen hun eigen klok daarop om.
 */
export class Room {
  constructor({ id, role, keys, secret, master = false, offset = 0, packet = null, live, onState, onChange = () => {}, onOffset = () => {}, onTick }) {
    // secret: van de crewlink; onTick(regel, klaar): vinkje van de crew bij de bediening.
    Object.assign(this, { id, role, keys, secret, master, offset, onState, onChange, onOffset, onTick });
    this.ticked = new Set();
    this.me = b64(crypto.getRandomValues(new Uint8Array(6)));
    this.peers = new Map(); this.samples = []; this.state = null; this.packet = null; this.queue = Promise.resolve();
    if (globalThis.BroadcastChannel) {
      this.local = new BroadcastChannel('showfriend-' + id);
      this.local.onmessage = (e) => this.receive(e.data, 'local');
    }
    if (live) {
      this.live = new Live({
        ...live, topic: 'show-' + id,
        onMessage: (m) => this.receive(m, 'live'),
        onStatus: (on) => { if (on) this.hello(); this.onChange(); },
      });
    }
    this.ready = packet ? this.receive(packet, 'saved') : Promise.resolve();
    this.ready.then(() => this.hello());
    this.timer = setInterval(() => { this.hello(); this.sweep(); }, HELLO);
  }

  get online() { return !!this.live?.joined; }
  /** Via internet, of met een venster op dezelfde computer. */
  get linked() { return this.online || Date.now() - (this.near ?? 0) < GONE; }
  now() { return Date.now() + this.offset; }

  send(m) { this.local?.postMessage(m); this.live?.send(m); }

  hello() {
    this.asked = Date.now();
    this.send({ t: 'hello', c: this.me, role: this.role, rev: this.state?.rev ?? 0, t0: this.asked });
  }

  /** Nieuwe stand van de bediening: ondertekenen en overal laten zien. */
  publish(state) {
    this.state = state;
    this.queue = this.queue.then(async () => {
      this.packet = { t: 'state', ...(await sign(this.keys, { k: 'state', c: this.me, m: this.master, sent: this.now(), state })) };
      this.send(this.packet);
    });
    return this.queue;
  }

  /** Crew: vraag de bediening om regel [row] op [done] te zetten. */
  async tick(row, done) {
    this.send(await signTick(this.secret, { id: this.id, n: b64(crypto.getRandomValues(new Uint8Array(9))), at: this.now(), row, done }));
  }

  async onTickMessage(m) {
    this.secret ??= await crewSecret(this.keys);
    const b = await openTick(m, this.secret);
    // Oud, van een andere show of al gehad (komt langs twee wegen binnen).
    if (!b || b.id !== this.id || Math.abs(b.at - this.now()) > 120_000 || this.ticked.has(b.n)) return;
    this.ticked.add(b.n);
    if (this.ticked.size > 1000) this.ticked = new Set([...this.ticked].slice(-500));
    const go = () => this.timer && this.onTick(b.row, !!b.done);
    // Staan er meer bedieningen open, dan doet het hoofdapparaat het.
    if (this.master) go(); else setTimeout(go, 500);
  }

  receive(m, via) {
    // Eén voor één, zodat een oudere stand een nieuwere nooit inhaalt.
    return (this.inbox = (this.inbox ?? Promise.resolve()).then(() => this.handle(m, via)).catch((e) => console.warn(e)));
  }

  async handle(m, via) {
    const now = via === 'wait'; // gewacht, en niets nieuwers gekregen
    if (!m || typeof m !== 'object') return;
    if (via === 'local') this.near = Date.now();
    if (m.t === 'hello' && m.c !== this.me) {
      const known = this.peers.has(m.c);
      if (this.peers.size < 500 || known) this.peers.set(m.c, { role: m.role, seen: Date.now(), via: via === 'local' || this.peers.get(m.c)?.via === 'local' ? 'local' : 'live' });
      if (!known) {
        this.onChange();
        // Nieuwe bediening: meteen melden dat dit scherm er is.
        if (m.role === 'ctl') setTimeout(() => this.timer && this.hello(), 100 + Math.random() * 700);
      }
      if (this.role === 'ctl' && Number.isFinite(m.t0)) {
        this.send({ t: 'pong', ...(await sign(this.keys, { k: 'pong', to: m.c, t0: m.t0, t1: this.now(), m: this.master })) });
      }
      if (this.packet && (m.rev ?? 0) < this.state.rev) {
        // De bediening antwoordt meteen; een ander scherm alleen als dat uitblijft.
        const packet = this.packet;
        if (this.role === 'ctl') this.send(packet);
        else {
          clearTimeout(this.relay);
          this.relay = setTimeout(() => this.send(this.packet), 600 + Math.random() * 1200);
        }
      }
    } else if (m.t === 'tick') {
      if (this.role === 'ctl' && this.onTick) await this.onTickMessage(m);
    } else if (m.t === 'bye') {
      if (this.peers.delete(m.c)) this.onChange();
    } else if (m.t === 'pong') {
      const b = await open(m, this.id);
      if (b?.k !== 'pong' || b.to !== this.me || this.master) return;
      // Bediening onderling: alleen de klok van het hoofdapparaat telt.
      if (this.role === 'ctl' && !b.m) return;
      const back = Date.now(), trip = back - b.t0;
      if (trip < 0 || trip > 5000 || b.t0 !== this.asked) return;
      this.samples = [...this.samples, { trip, off: b.t1 - (b.t0 + back) / 2, m: b.m }].slice(-6);
      const pool = this.samples.some((x) => x.m) ? this.samples.filter((x) => x.m) : this.samples;
      this.setOffset(pool.reduce((a, x) => (x.trip < a.trip ? x : a)).off);
    } else if (m.t === 'state') {
      const b = await open(m, this.id);
      if (b?.k !== 'state' || !b.state || typeof b.state.rev !== 'number') return;
      clearTimeout(this.relay);
      const mine = this.state;
      if (mine?.run && b.state.run && !b.state.closed && !now && diverged(mine, b.state) && !sameClock(mine, b.state)) {
        // Een versie die los van deze is ontstaan, mag de klok niet verzetten.
        // Het hoofdapparaat beslist; is dat er niet, dan wie de show laat lopen.
        if (this.role !== 'ctl') {
          if (running(mine) && !b.m) {
            // Kijkscherm: even wachten of de bediening dit rechtzet.
            this.held = m;
            this.doubt ??= setTimeout(() => { this.doubt = null; if (this.timer) this.receive(this.held, 'wait'); }, 2500);
            return;
          }
        } else if (this.master ? mine.begun != null : running(mine) && !running(b.state) && !b.m) {
          if (b.state.rev >= mine.rev) {
            await this.publish({ ...mine, rev: b.state.rev + 1 });
            this.onState(this.state, this.packet);
          }
          return;
        }
      }
      if (mine && b.state.rev <= mine.rev) {
        // Twee bedieningen tegelijk op dezelfde versie: overal wint dezelfde.
        if (b.state.rev < mine.rev || !this.packet || m.s <= this.packet.s) return;
      }
      clearTimeout(this.doubt); this.doubt = null;
      this.state = b.state;
      this.packet = m;
      // Nog geen meting: een vers bericht geeft een goede eerste schatting.
      if (!this.master && !this.samples.length && via !== 'saved' && !this.offset && Math.abs(b.sent - Date.now()) > 2000 && this.peers.get(b.c)) this.setOffset(b.sent - Date.now());
      this.onState(b.state, m);
    }
  }

  setOffset(v) {
    if (Math.abs(v - this.offset) < 30) return;
    this.offset = v;
    this.onOffset(v);
    this.onChange();
  }

  sweep() {
    let n = 0;
    for (const [k, p] of this.peers) if (Date.now() - p.seen > GONE) { this.peers.delete(k); n++; }
    if (n) this.onChange();
  }

  close() {
    this.send({ t: 'bye', c: this.me });
    clearInterval(this.timer); this.timer = null; clearTimeout(this.relay); clearTimeout(this.doubt);
    this.live?.close(); this.local?.close();
  }
}
