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

import { diverged, forClock, running, sameClock, takeOf } from './core.js';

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

// ---------- Kloklink: alleen de klok ----------
// De klok heeft een eigen kanaal met eigen sleutels, afgeleid van de
// bediensleutel. Elke bediening rekent dezelfde uit; terug kan niet. Wie de
// kloklink heeft, komt dus nooit bij het kanaal van de crew.
//
// De browser kan geen openbare sleutel uitrekenen bij een gekozen geheime
// sleutel. Daarom hier het rekenwerk van de kromme P-256 (Jacobi-coördinaten).
const P = 2n ** 256n - 2n ** 224n + 2n ** 192n + 2n ** 96n - 1n, N = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551n;
const G = [0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296n, 0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5n, 1n];
const mod = (a) => ((a % P) + P) % P;
function twice([x, y, z]) {
  const d = z * z % P, g = y * y % P, b = x * g % P, a = 3n * (x - d) * (x + d) % P, x3 = mod(a * a - 8n * b);
  return [x3, mod(a * (4n * b - x3) - 8n * g * g), mod(2n * y * z)];
}
function plus(p, q) { // p en q verschillen altijd: q is de basis, p een veelvoud van twee of meer
  if (!p) return q;
  const [x1, y1, z1] = p, [x2, y2, z2] = q, a = z1 * z1 % P, b = z2 * z2 % P, u = x1 * b % P, s = y1 * z2 * b % P, h = mod(x2 * a - u), r = mod(y2 * z1 * a - s), hh = h * h % P, hhh = h * hh % P, v = u * hh % P, x3 = mod(r * r - hhh - 2n * v);
  return [x3, mod(r * (v - x3) - s * hhh), h * z1 * z2 % P];
}
function power(a, e) { let r = 1n; for (; e; e >>= 1n, a = a * a % P) if (e & 1n) r = r * a % P; return r; }
const bytes = (n) => Uint8Array.from(n.toString(16).padStart(64, '0').match(/../g), (x) => parseInt(x, 16));

/** Sleutels van de kloklink bij deze show. */
export async function clockKeys(keys) {
  const raw = new Uint8Array(await crypto.subtle.sign('HMAC', await mac(keys.d), enc.encode('showfriend-klok')));
  const d = BigInt('0x' + [...raw].map((b) => b.toString(16).padStart(2, '0')).join('')) % (N - 1n) + 1n;
  let p = null;
  for (const bit of d.toString(2)) { p = p && twice(p); if (bit === '1') p = plus(p, G); }
  const i = power(p[2], P - 2n), i2 = i * i % P, pub = b64(Uint8Array.of(4, ...bytes(p[0] * i2 % P), ...bytes(p[1] * i2 % P * i % P)));
  return { d: b64(bytes(d)), pub, id: await idOf(pub) };
}

/**
 * Het bewaarde ondertekende bericht, maar alleen als het niet ouder is dan de
 * bewaarde show [state]. Anders zou een oude versie de show terugzetten.
 */
export function usable(packet, state) {
  try { return JSON.parse(packet.d).state.rev >= (state?.rev ?? 0) ? packet : null; } catch { return null; }
}

/** Kaal live-kanaal (Phoenix-protocol van Supabase Realtime). */
export class Live {
  /** pace: tijden korter maken, alleen voor tests. */
  constructor({ url, key, topic, onMessage, onStatus, Socket = globalThis.WebSocket, pace = 1 }) {
    Object.assign(this, { url, key, topic: 'realtime:' + topic, onMessage, onStatus, Socket, pace });
    this.joined = false; this.closed = false; this.tries = 0; this.ref = 0;
    this.connect();
  }

  connect() {
    if (this.closed) return;
    clearTimeout(this.retry);
    this.began = Date.now();
    const ws = (this.ws = new this.Socket(`${this.url}?apikey=${encodeURIComponent(this.key)}&vsn=1.0.0`));
    // Een verbinding die blijft hangen telt ook als weg.
    this.giveUp = setTimeout(() => this.drop(ws), 10_000 * this.pace);
    ws.onopen = () => {
      this.joinRef = this.push('phx_join', {
        config: { broadcast: { self: false, ack: false }, presence: { key: '' }, postgres_changes: [], private: false },
      });
    };
    ws.onmessage = (e) => {
      if (ws !== this.ws) return;
      this.heard = Date.now();
      clearTimeout(this.probe?.timer); this.probe = null;
      let m; try { m = JSON.parse(e.data); } catch { return; }
      if (m.event === 'broadcast' && m.topic === this.topic) this.onMessage(m.payload?.payload);
      if (m.event === 'phx_reply' && m.ref === this.joinRef) {
        if (m.payload?.status !== 'ok') return this.drop(ws);
        clearTimeout(this.giveUp);
        this.joined = true; this.tries = 0;
        this.beat = setInterval(() => this.check(10_000), 20_000 * this.pace);
        this.onStatus(true);
      }
      if ((m.event === 'phx_error' || m.event === 'phx_close') && m.topic === this.topic) this.drop(ws);
    };
    ws.onclose = () => this.drop(ws);
    ws.onerror = () => {};
  }

  /** [soon]: meteen opnieuw verbinden in plaats van steeds langer wachten. */
  drop(ws, soon) {
    if (ws !== this.ws) return;
    this.ws = null;
    clearTimeout(this.giveUp); clearTimeout(this.probe?.timer); this.probe = null; clearInterval(this.beat);
    try { ws.close(); } catch {}
    const was = this.joined;
    this.joined = false;
    if (this.closed) return;
    // Met een beetje toeval, zodat veel telefoons op één wifi niet tegelijk komen.
    if (soon) this.tries = 0;
    this.again(soon ? Math.random() * 400 : Math.min(10_000, 1000 * 2 ** this.tries++) * (0.5 + Math.random()));
    if (was) this.onStatus(false);
  }

  again(ms) { clearTimeout(this.retry); this.retry = setTimeout(() => this.connect(), ms * this.pace); }

  /**
   * Leeft de verbinding nog? Wisselt een telefoon van wifi naar 4G, dan lijkt de
   * oude verbinding nog open terwijl er niets meer aankomt. Daarom iets sturen
   * waar de server op antwoordt; blijft het [within] ms stil, dan opnieuw.
   */
  check(within = 3000) {
    if (this.closed) return;
    const ws = this.ws, now = Date.now(), limit = within * this.pace;
    if (!ws) { this.tries = 0; return this.again(Math.random() * 400); }
    if (!this.joined) { if (now - this.began > limit) this.drop(ws, true); return; }
    if (this.probe && this.probe.until <= now + limit) return; // loopt al
    clearTimeout(this.probe?.timer);
    this.push('heartbeat', {}, 'phoenix');
    this.probe = { until: now + limit, timer: setTimeout(() => { this.probe = null; if (this.heard < now) this.drop(ws, true); }, limit) };
  }

  push(event, payload, topic = this.topic) {
    const ref = String(++this.ref);
    if (this.ws?.readyState === 1) this.ws.send(JSON.stringify({ topic, event, payload, ref, join_ref: this.joinRef ?? ref }));
    return ref;
  }

  send(payload) { if (this.joined) this.push('broadcast', { type: 'broadcast', event: 'm', payload }); }

  close() { this.closed = true; clearTimeout(this.retry); if (this.ws) this.drop(this.ws); }
}

const tag = () => b64(crypto.getRandomValues(new Uint8Array(9)));
const HELLO = 25_000, GONE = 70_000, ASK = 2500, ASK_MAX = 5 * 60_000;

/** Is dit adres te bereiken? Alleen of er antwoord komt telt, niet welk. */
const reach = (url) => fetch(url, { method: 'HEAD', mode: 'no-cors', cache: 'no-store', signal: AbortSignal.timeout(6000) }).then(() => true, () => false);

/** Wie wint bij hetzelfde versienummer. Op de klok telt wat bij de bediening won. */
const order = (state, m) => state.tie ?? m.s;

/**
 * Eén show op dit scherm. role: 'ctl' (heeft keys), 'stage' of 'crew'
 * (met secret mag de crew punten afvinken).
 * master: de klok van dit apparaat is de klok van de show; andere apparaten
 * rekenen hun eigen klok daarop om.
 */
export class Room {
  constructor({ id, role, keys, secret, master = false, offset = 0, packet = null, live, onState, onChange = () => {}, onOffset = () => {}, onTick, onLost = () => {}, reachable = reach, main }) {
    // secret: van de crewlink; onTick(regel, klaar): vinkje van de crew bij de bediening.
    this.main = main; // alleen bij Clock
    Object.assign(this, { id, role, keys, secret, master, offset, onState, onChange, onOffset, onTick, onLost, reachable });
    this.ticked = new Map(); this.asks = new Map(); this.pace = live?.pace ?? 1; this.downSince = Date.now(); this.ctlSeen = 0;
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
        onStatus: (on) => {
          this.trouble = null; this.downSince = on ? 0 : Date.now(); this.upSince = Date.now();
          if (on) {
            this.joinedAt = Date.now();
            this.hello();
            // Wat tijdens het wisselen is verstuurd, kan verloren zijn.
            if (this.role === 'ctl') this.echo();
            this.pump();
          }
          this.onChange();
        },
      });
    }
    this.ready = packet ? this.receive(packet, 'saved') : Promise.resolve();
    this.ready.then(() => this.hello());
    this.timer = setInterval(() => { this.hello(); this.sweep(); }, HELLO);
    this.pulse = setInterval(() => { this.pump(); this.diagnose(); }, ASK * this.pace);
    // De bediening houdt ook het kanaal van de kloklink bij.
    if (role === 'ctl' && !main) {
      this.clockReady = clockKeys(keys).then((k) => {
        if (!this.timer) return null;
        this.clock = new Clock({ id: k.id, role: 'ctl', keys: k, live, main: this, onState() {}, onChange: () => this.onChange() });
        if (this.packet) this.clock.show(this.state, this.packet.s, true);
        return this.clock;
      }).catch((e) => { console.warn('Kloklink werkt niet', e); return null; });
    }
  }

  get online() { return !!this.live?.joined; }
  /** Via internet, of met een venster op dezelfde computer. */
  get linked() { return this.online || Date.now() - (this.near ?? 0) < GONE; }
  now() { return Date.now() + this.offset; }
  /** Hoeveel schermen kijken er mee, ook via de kloklink? */
  get screens() { return [...this.peers.values(), ...(this.clock?.peers.values() ?? [])].filter((p) => p.role !== 'ctl').length; }

  /**
   * Hoe staat het met de verbinding?
   * 'ok'; 'alone': verbonden, maar geen bediening; 'busy': bezig met verbinden;
   * 'offline': geen internet; 'blocked': wel internet, maar het netwerk houdt de
   * live-verbinding tegen; 'unreachable': wel internet, maar de server van de
   * show is niet te bereiken.
   */
  get link() {
    const now = Date.now(), at = this.pace;
    if (this.online) return now - this.ctlSeen < GONE * at ? 'ok' : now - this.upSince < 5000 * at ? 'busy' : 'alone';
    if (now - (this.near ?? 0) < GONE) return 'ok';
    if (globalThis.navigator?.onLine === false) return 'offline';
    return this.trouble ?? 'busy';
  }

  /** Lukt verbinden al even niet, zoek dan uit waar het aan ligt. */
  async diagnose() {
    if (!this.live || this.online || Date.now() - this.downSince < 7000 * this.pace || Date.now() - (this.looked ?? 0) < 20_000 * this.pace) return;
    this.looked = Date.now();
    const host = this.live.url.replace(/^ws/, 'http').replace(/(\/\/[^/]+).*/, '$1');
    const trouble = (await this.reachable(host + '/auth/v1/health')) ? 'blocked' : (await this.reachable(globalThis.location?.href)) ? 'unreachable' : 'offline';
    if (this.online || !this.timer) return;
    this.trouble = trouble;
    this.onChange();
  }

  /** Laatste stand nog eens sturen; vragen veel schermen erom, dan samen. */
  echo() {
    if (this.echoing) { this.more = true; return; }
    if (!this.packet || !this.timer) return;
    this.send(this.packet);
    this.echoing = setTimeout(() => { this.echoing = null; if (this.more) { this.more = false; this.echo(); } }, 300);
  }

  /** Netwerk gewisseld, of terug in beeld: klopt de verbinding nog? */
  check() { this.live?.check(); this.clock?.check(); }

  send(m) { this.local?.postMessage(m); this.live?.send(m); }

  hello() {
    this.asked = Date.now();
    this.send({ t: 'hello', c: this.me, role: this.role, rev: this.state?.rev ?? 0, t0: this.asked });
  }

  /**
   * Nieuwe stand van de bediening: ondertekenen en overal laten zien. Kan het
   * versienummer in [state] meteen ophogen, zie Clock.
   */
  publish(state) {
    const far = this.clock?.seen;
    if (far && takeOf(far) === takeOf(state) && far.rev >= state.rev) state.rev = far.rev + 1;
    this.state = state;
    // Even niets gehoord? Dan nagaan of dit wel aankomt.
    if (this.live?.joined && Date.now() - this.live.heard > 5000 * this.pace) this.live.check(4000);
    this.queue = this.queue.catch(() => {}).then(async () => {
      this.packet = { t: 'state', ...(await sign(this.keys, { k: 'state', c: this.me, m: this.master, sent: this.now(), state })) };
      this.send(this.packet);
      this.clock?.show(state, this.packet.s);
    });
    return this.queue;
  }

  /**
   * Crew: vraag de bediening om regel [row] op [done] te zetten. Blijft proberen
   * tot de app hem uit asks haalt (de stand klopt) of onLost volgt, met 'alone'
   * (geen bediening gehoord), 'unsure' (wel gehoord, maar zij bevestigde het
   * vinkje niet), 'refused' (bevestigd, maar het staat nog niet in de show) of
   * 'late' (te lang geen verbinding). Elke poging
   * heeft hetzelfde nummer, zodat de bediening hem maar één keer verwerkt; alleen
   * zonder bevestiging volgt na een tijdje een nieuw nummer.
   */
  ask(row, done) {
    this.asks.set(row, { done, n: tag(), since: Date.now(), sent: 0, silent: 0 });
    this.pump();
  }

  pump() {
    const now = Date.now(), heard = Math.max(this.live?.heard ?? 0, this.near ?? 0);
    for (const [row, a] of this.asks) {
      const there = this.ctlSeen >= a.since; // sinds het afvinken nog gehoord
      if (there && !a.there) { a.there = true; a.silent = 0; } // net terug: opnieuw de tijd geven
      // Net zelf terug? Dan is de bediening misschien ook nog aan het verbinden.
      // Was die er kort geleden nog, dan is haar verbinding misschien stil weg:
      // dat merkt ze binnen een halve minuut.
      const patience = there ? 12 : now - this.ctlSeen < GONE * this.pace ? 16 : now - (this.joinedAt ?? 0) < 40_000 * this.pace ? 12 : 4;
      // Alleen meetellen als de verbinding aantoonbaar werkte: dan luistert er
      // echt niemand. Wisselt het netwerk, dan wacht het vinkje.
      if (a.sent && this.linked && heard >= a.sent) a.silent++;
      if (a.silent >= patience || now - a.since > ASK_MAX * this.pace) {
        this.asks.delete(row);
        this.onLost(row, a.silent < patience ? 'late' : a.got ? 'refused' : there ? 'unsure' : 'alone');
        continue;
      }
      if (a.sent) this.live?.check();
      if (!this.linked) continue;
      // Een laptop die nog op 0.1.35 draait, bevestigt niet en slaat een nummer dat
      // zij al zag voorgoed over, ook als ze daarna een andere stand overnam.
      if (!a.got && a.silent && a.silent % 4 === 0) a.n = tag();
      if (a.silent % 2) this.hello(); // is de bediening er, en is de stand hier de laatste?
      a.sent = now;
      // Ondertekenen met de tijd van nu: de bediening weigert oude vinkjes.
      signTick(this.secret, { id: this.id, n: a.n, at: this.now(), row, done: a.done }).then((m) => { if (this.asks.get(row) === a) this.send(m); });
    }
  }

  async onTickMessage(m) {
    this.secret ??= await crewSecret(this.keys);
    const b = await openTick(m, this.secret);
    if (!b || b.id !== this.id) return;
    // Altijd antwoorden, zodat de crew weet dat hier iemand is. Een oud vinkje
    // telt niet; loopt alleen de klok daar verkeerd, dan helpt de tijd van hier.
    const late = Math.abs(b.at - this.now()) > 120_000;
    this.send({ t: 'ack', ...(await sign(this.keys, { k: 'ack', n: b.n, late, now: this.now() })) });
    if (late) return;
    const before = this.ticked.get(b.n);
    if (before) {
      // Al verwerkt, maar blijkbaar kwam ons antwoord niet aan.
      if (Date.now() - before > 1000 * this.pace) this.echo();
      return;
    }
    this.ticked.set(b.n, Date.now());
    if (this.ticked.size > 1000) this.ticked = new Map([...this.ticked].slice(-500));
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
    if (m.t === 'hello' && m.role === 'ctl') this.ctlSeen = Date.now();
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
        if (this.role === 'ctl') this.echo();
        else {
          clearTimeout(this.relay);
          this.relay = setTimeout(() => { this.relay = null; this.send(this.packet); }, 600 + Math.random() * 1200);
        }
      }
    } else if (m.t === 'tick') {
      if (this.role === 'ctl' && this.onTick) await this.onTickMessage(m);
    } else if (m.t === 'ack') {
      const b = this.asks.size ? await open(m, this.id) : null, a = b?.k === 'ack' && [...this.asks.values()].find((x) => x.n === b.n);
      if (!a) return;
      this.ctlSeen = Date.now();
      if (b.late && !a.got) { this.setOffset(b.now - Date.now()); a.got = true; this.pump(); }
      a.got = true;
    } else if (m.t === 'bye') {
      if (this.peers.delete(m.c)) this.onChange();
      // De bediening ging dicht: is er nog een andere?
      if (m.role === 'ctl') { this.ctlSeen = 0; this.upSince = Date.now(); this.hello(); }
    } else if (m.t === 'pong') {
      const b = await open(m, this.id);
      if (b?.k !== 'pong') return;
      this.ctlSeen = Date.now();
      if (b.to !== this.me || this.master) return;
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
      const mine = this.state, over = mine && !b.state.closed ? takeOf(b.state) - takeOf(mine) : 0;
      if (this.role === 'ctl' || !mine || b.state.closed || over > 0 || (!over && b.state.rev >= mine.rev)) { clearTimeout(this.relay); this.relay = null; }
      // De bediening loopt achter op dit scherm: laten weten hoe het staat,
      // anders wordt alles wat ze daarna doet hier genegeerd.
      else this.relay ??= setTimeout(() => { this.relay = null; this.send(this.packet); }, 100 + Math.random() * 800);
      if (over < 0) { // van vóór een overname: laten weten hoe het nu staat
        if (this.role === 'ctl') this.echo();
        return;
      }
      if (over > 0) {
        // Een ander apparaat heeft de bediening overgenomen: dat is nu de baas.
        this.master = false;
        this.samples = [];
        setTimeout(() => this.timer && this.hello(), 50);
      } else if (mine?.run && b.state.run && !b.state.closed && !now && diverged(mine, b.state) && !sameClock(mine, b.state)) {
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
      if (mine && !over && b.state.rev <= mine.rev) {
        // Twee bedieningen tegelijk op dezelfde versie: overal wint dezelfde.
        // Wacht hier een vinkje, dan telt wat de bediening stuurt. Liep zij één
        // versie achter, dan kreeg haar antwoord hetzelfde nummer als de stand hier.
        const answer = this.role === 'crew' && this.asks.size > 0 && via !== 'saved' && m.s !== this.packet?.s;
        if (b.state.rev < mine.rev || !this.packet || (order(b.state, m) <= order(mine, this.packet) && !answer)) return;
      }
      clearTimeout(this.doubt); this.doubt = null;
      this.state = b.state;
      this.packet = m;
      this.clock?.show(b.state, m.s, true);
      this.ticked.clear(); // een vinkje van net staat hier misschien niet in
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

  bye() { this.send({ t: 'bye', c: this.me, role: this.role }); this.clock?.bye(); }

  close() {
    this.bye();
    this.clock?.close(); this.clock = null;
    clearInterval(this.timer); this.timer = null; clearInterval(this.pulse); clearTimeout(this.relay); clearTimeout(this.echoing); clearTimeout(this.doubt);
    // Een bericht dat nog in de wachtrij staat mag daarna niets meer versturen.
    this.live?.close(); this.local?.close(); this.local = null;
  }
}

/**
 * Het kanaal van de kloklink, aan de kant van de bediening: stuurt een kale
 * versie van de show door. Er komt nooit iets van terug in de show zelf.
 */
class Clock extends Room {
  get master() { return this.main.master; }
  set master(_) { /* volgt altijd de show */ }
  now() { return this.main.now(); }
  setOffset() { /* de klok van de show geldt */ }
  diagnose() { /* doet de show al */ }

  /**
   * [sig]: handtekening van de stand in de show; het begin ervan beslist bij gelijke
   * nummers. [late]: van een andere bediening gekregen, die het meestal zelf al
   * doorstuurt. Dan alleen sturen als de klok het nog niet heeft.
   */
  show(state, sig, late = false) {
    const thin = { ...forClock(state), tie: sig.slice(0, 8) };
    this.state = thin;
    if (this.live?.joined && Date.now() - this.live.heard > 5000 * this.pace) this.live.check(4000);
    return (this.queue = this.queue.catch(() => {}).then(async () => {
      const m = (this.packet = { t: 'state', ...(await sign(this.keys, { k: 'state', c: this.me, m: this.master, sent: this.now(), state: thin })) });
      if (!late) return this.send(m);
      setTimeout(() => { if (this.timer && this.packet === m && !(this.seen?.rev >= thin.rev && takeOf(this.seen) >= takeOf(thin))) this.send(m); }, 400 * this.pace);
    }));
  }

  async handle(m, via) {
    if (m?.t !== 'state') return super.handle(m, via);
    // Alleen onthouden hoe ver de klok is. Loopt deze bediening daarop achter en is
    // er niemand die de hele show nog heeft, dan zou de klok haar anders negeren.
    const b = await open(m, this.id), s = b?.k === 'state' && b.state;
    if (s && Number.isFinite(s.rev) && (!this.seen || takeOf(s) > takeOf(this.seen) || (takeOf(s) === takeOf(this.seen) && s.rev > this.seen.rev))) this.seen = { rev: s.rev, take: s.take };
    // Er is hier al iets gewijzigd dat de klok niet aannam. Even wachten of de show
    // zelf nog bijloopt; zo niet, dan opnieuw sturen met een hoger nummer.
    const behind = () => { const mine = this.main.state; return s && mine && !mine.closed && takeOf(s) === takeOf(mine) && s.rev > mine.rev && diverged(mine, s); };
    if (behind()) this.fix ??= setTimeout(() => {
      this.fix = null;
      if (!this.timer || !behind() || (this.main.live && !this.main.online)) return;
      const next = { ...this.main.state };
      this.main.publish(next).then(() => this.main.state === next && this.main.onState(next, this.main.packet));
    }, 2500 * this.pace);
  }

  close() { clearTimeout(this.fix); super.close(); }
}
