// ShowFriend: shows in je account.
//
// Een show staat altijd eerst op het apparaat; dit bestand houdt de versie in
// het account gelijk. Per show twee rijen in de tabel records, met dezelfde id:
// - show: leesbaar draaiboek, zie toRecord;
// - showprive: de sleutels om te bedienen en de noodkopie (zie saveLive).
//   Apart, zodat iets dat alleen het draaiboek leest die nooit meekrijgt.
//
// Regels: niets wordt stil overschreven, en een show die is begonnen verandert
// nooit vanzelf.

import { change, clockText, COLORS, isDone, isTodo, modern, newShow, newTimer, plan, takeOf } from './core.js';

// ---------- Opbouw, versie 1 ----------
const MODES = ['down', 'up', 'until', 'clock', 'todo'], TIME = /^([01]\d|2[0-3]):[0-5]\d$/, DATE = /^\d{4}-\d{2}-\d{2}$/;
const KNOWN = ['v', 'name', 'date', 'jobKey', 'assistant', 'begin', 'sections', 'rows', 'messages', 'app'];
const text = (v, n) => (typeof v === 'string' ? v.slice(0, n) : ''), time = (v) => (TIME.test(v ?? '') ? v : '');
const ms = (v, or) => (Number.isFinite(v) && v >= 0 ? v : or), list = (v) => (Array.isArray(v) ? v.filter((x) => x && typeof x === 'object') : []);
const id = (v) => typeof v === 'string' && /^[\w-]{1,40}$/.test(v);
/** Zonder lege velden, zodat het leesbaar blijft. */
const lean = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v != null && v !== '' && v !== false));

/** Het draaiboek van een show, zoals het in het account komt. */
export function toRecord(show) {
  const s = modern(show), planned = plan(s, Date.now()).planned;
  return {
    ...s.more, v: 1, name: s.name, date: s.date || null, jobKey: s.jobKey || null,
    // Mag een eigen chatbot of assistent dit lezen? Een afspraak, geen slot.
    assistant: s.assist === true, begin: s.begin || null,
    sections: s.secs.map((x) => ({ id: x.id, name: x.name, color: x.color })),
    rows: s.timers.map((t) => {
      const p = planned[t.id], todo = isTodo(t), length = t.mode === 'down' || t.mode === 'up';
      return {
        id: t.id, section: t.sec || null, type: todo ? 'punt' : 'timer', title: t.title ?? '', who: t.speaker ?? '', note: t.note ?? '',
        // Bij een timer uitgerekend, alleen om te lezen.
        start: todo ? t.at || null : p ? clockText(p.s) : null, end: !todo && p && p.e > p.s ? clockText(p.e) : null,
        minutes: length ? t.dur / 60_000 : null, done: isDone(s, t),
        app: lean({ mode: todo ? null : t.mode, ms: t.dur, until: t.until, auto: t.auto, tod: t.tod, gap: t.gap, pin: !todo && t.pin && t.at ? t.at : null, was: t.was ?? null }),
      };
    }),
    messages: s.msgs.map((m) => ({ id: m.id, text: m.text, flash: !!m.flash })),
    app: { warnMs: s.warn, critMs: s.crit, clock: s.clock === true ? 'hm' : s.clock || '', big: s.big || 'hm', rev: s.rev },
  };
}

/** Terug naar de velden van een show. Vreemde waarden worden overgeslagen. */
export function fromRecord(d) {
  const secs = list(d.sections).filter((x) => id(x.id)).slice(0, 100).map((x, i) => ({ id: x.id, name: text(x.name, 60) || 'Onderdeel', color: /^#[\da-f]{6}$/i.test(x.color) ? x.color : COLORS[i % COLORS.length] }));
  const known = new Set(secs.map((x) => x.id)), seen = new Set(), app = d.app ?? {};
  return {
    v: 2, name: text(d.name, 80) || 'Show', date: DATE.test(d.date ?? '') ? d.date : '', jobKey: typeof d.jobKey === 'string' ? d.jobKey.slice(0, 300) : null, assist: d.assistant === true, begin: time(d.begin), secs,
    timers: list(d.rows).filter((r) => id(r.id) && !seen.has(r.id) && seen.add(r.id)).slice(0, 300).map((r) => {
      const a = r.app ?? {}, todo = r.type === 'punt', w = a.was;
      const t = newTimer({
        id: r.id, title: text(r.title, 120), speaker: text(r.who, 80), note: text(r.note, 500), sec: known.has(r.section) ? r.section : '',
        mode: todo ? 'todo' : MODES.includes(a.mode) && a.mode !== 'todo' ? a.mode : 'down',
        dur: ms(a.ms, r.minutes > 0 ? r.minutes * 60_000 : 600_000), until: time(a.until) || '12:00', auto: a.auto === true && !todo, done: r.done === true,
      });
      if (a.tod === 'hm' || a.tod === 'hms') t.tod = a.tod;
      if (todo) t.at = time(r.start);
      else if (time(a.pin)) { t.pin = true; t.at = a.pin; } else if (ms(a.gap, 0)) t.gap = a.gap;
      if (todo && w && MODES.includes(w.mode) && w.mode !== 'todo') t.was = { mode: w.mode, auto: !!w.auto, pin: !!w.pin };
      return t;
    }),
    msgs: list(d.messages).filter((m) => id(m.id)).slice(0, 40).map((m) => ({ id: m.id, text: text(m.text, 160), flash: m.flash === true })),
    warn: ms(app.warnMs, 120_000), crit: ms(app.critMs, 30_000), clock: ['hm', 'hms'].includes(app.clock) ? app.clock : '', big: app.big === 'hms' ? 'hms' : 'hm',
    more: Object.fromEntries(Object.entries(d).filter(([k]) => !KNOWN.includes(k))),
  };
}

const sorted = (v) => (Array.isArray(v) ? v.map(sorted) : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sorted(v[k])])) : v);
/** Korte afdruk van de inhoud; gelijk = hetzelfde draaiboek. */
export function printOf(record, ticks = true) {
  const r = toRecord({ ...newShow(), ...fromRecord(record) });
  delete r.app.rev;
  if (!ticks) for (const x of r.rows) delete x.done;
  let a = 0x811c9dc5, b = 0x1000193;
  for (const c of JSON.stringify(sorted(r))) { const n = c.codePointAt(0); a = Math.imul(a ^ n, 0x01000193); b = Math.imul(b ^ n, 0x5bd1e995) + 1; }
  return (a >>> 0).toString(36) + (b >>> 0).toString(36);
}
/** Beide afdrukken: met en zonder vinkjes. */
const prints = (record) => ({ print: printOf(record), base: printOf(record, false) });

/**
 * Draaiboek uit het account overnemen in een show. Het versienummer wordt hoger
 * dan dat van het draaiboek zelf: anders houdt een telefoon die het al live had
 * gekregen, vast aan zijn eigen stand.
 */
export function adopt(s, now, record) {
  const c = change(s, now, (x) => {
    Object.assign(x, fromRecord(record));
    if (x.begun == null) x.cur = null; // change zet de eerste timer klaar
  });
  c.rev = Math.max(c.rev, ms(record.app?.rev, 0) + 1);
  return c;
}

/**
 * Een open show [rec] volgt of hij in het account staat, met read() als wat er nu
 * is bewaard. Anders merkt een open venster niet dat een ander venster hem naar
 * het account bracht, en blijven de wijzigingen van daar alleen op dit apparaat.
 */
export const follow = (rec, read) => Object.defineProperty(rec, 'acc', { get: () => read()?.acc, enumerable: true, configurable: true });

/** Is deze show begonnen? Dan nooit vanzelf aanpassen. */
const busy = (s) => s.begun != null || s.run?.start != null;

// ---------- Gelijk houden ----------
class Stop extends Error {
  constructor(status) { super(status); this.status = status; }
}

/**
 * store: de shows op dit apparaat (all, get, set, remove). Extra velden van een
 * show in het account:
 * - acc: van welk account; seen en upd: laatst geziene tijden van de server;
 * - print en base: afdruk van de laatst gelijke inhoud, met en zonder vinkjes; dirty: tijd van een eigen
 *   wijziging die nog weg moet; priv: afdruk van het bewaarde geheime deel;
 * - pend: nieuwere versie die klaarstaat terwijl de show is begonnen. Tot de
 *   gebruiker kiest, gaat er niets naar het account;
 * - gone: elders verwijderd, hier nog gehouden; del: moet nog overal weg.
 * open(id): de show die in dit venster openstaat ({ take(record) }), of null.
 * elsewhere(id): staat hij open in een ander venster?
 * fork(record of show, naam, tijd): maakt er een losse show van.
 */
export class Cloud {
  constructor({ account, store, meta, fork, open = () => null, elsewhere = async () => false, onChange = () => {}, now = Date.now }) {
    Object.assign(this, { account, store, meta, fork, open, elsewhere, onChange, now });
    this.status = 'ok';
    this.secrets = new Map(); // laatst gelezen geheime deel per show
    this.checked = new Set(); // shows die sinds het openen zijn nagekeken
    this.url = account.url.replace(/\/auth\/v1$/, '/rest/v1/records');
    this.host = new URL(account.url).host;
  }

  /** Wie is ingelogd, of null. */
  get acc() { const s = this.account.session(); return s ? `${this.host}|${s.user.id}` : null; }
  mine() { const acc = this.acc; return Object.entries(this.store.all()).filter(([, x]) => x.acc && x.acc === acc); }
  get waiting() { return this.mine().filter(([, x]) => x.dirty || x.del).length; }

  async api(method, query, body) {
    let a = await this.account.access(), res;
    for (let again = false; ; again = true) {
      if (a.error) throw new Stop(a.error);
      if (`${this.host}|${a.user}` !== this.who) throw new Stop('login');
      try {
        res = await this.account.fetch(`${this.url}?${query}`, {
          method, signal: AbortSignal.timeout(20_000), body: body && JSON.stringify(body),
          headers: { apikey: this.account.key, Authorization: `Bearer ${a.token}`, 'Content-Type': 'application/json', Prefer: 'return=representation' },
        });
      } catch { throw new Stop('offline'); }
      if (res.status !== 401) break;
      if (again) throw new Stop('login');
      a = await this.account.access(a.token);
    }
    let data = null;
    try { data = await res.json(); } catch { /* leeg antwoord */ }
    if (res.ok) return Array.isArray(data) ? data : [];
    if (data?.code === '23505') return null; // bestaat al
    if (data?.code === '23514') throw new Stop('soort');
    if (['PGRST205', '42P01', '42501'].includes(data?.code)) throw new Stop('tabel');
    throw new Stop('offline');
  }

  /** Alles ophalen en wegbrengen. Loopt er al een ronde, dan volgt er nog een. */
  run() {
    if (this.running) { this.again = true; return this.running; }
    return (this.running = this.rounds().finally(() => { this.running = null; this.onChange(); }));
  }

  async rounds() {
    this.who = this.acc;
    if (!this.who) return;
    try {
      let n = 0;
      do {
        this.again = false;
        await this.pull();
        await this.push();
      } while (this.again && ++n < 5);
      this.status = 'ok';
    } catch (e) {
      if (!(e instanceof Stop)) console.warn(e);
      this.status = e instanceof Stop ? e.status : 'offline';
    }
  }

  // ---------- Ophalen ----------
  async pull() {
    const m = this.meta.get(this.who), from = m.at ? new Date(Date.parse(m.at) - 10_000).toISOString() : null;
    let last = from, hold = false, reached = m.at;
    const priv = new Map();
    for (;;) {
      const rows = await this.api('GET', 'select=kind,id,data,deleted,updated_at,server_updated_at&kind=in.(show,showprive)'
        + (last ? `&server_updated_at=gt.${encodeURIComponent(last)}` : '') + '&order=server_updated_at&limit=100');
      for (const r of rows) if (r.kind === 'showprive') priv.set(r.id, r.data);
      for (const r of rows) {
        if (r.kind === 'show' && !(await this.receive(r, priv))) hold = true;
        last = r.server_updated_at;
        if (!hold) reached = last;
      }
      if (rows.length < 100) break;
    }
    await this.compare(priv);
    if (reached !== m.at) this.meta.set(this.who, { ...this.meta.get(this.who), at: reached });
    this.pulled = this.now();
  }

  /**
   * Is een show hier anders dan wat er het laatst gelijk was, zonder dat er een
   * wijziging klaarstaat? Dan het account erbij halen: ShowFriend 0.1.34 en
   * 0.1.35 konden na herladen terugvallen op een oude versie. receive beslist
   * welke de nieuwste is. Eén keer per show, na het openen.
   */
  async compare(priv) {
    const odd = [];
    for (const [showId, x] of this.mine()) {
      if (this.checked.has(showId) || x.dirty || x.del || x.gone || x.newer || x.pend || !x.seen || !x.print) continue;
      if (printOf(toRecord(x.state)) === x.print) this.checked.add(showId); else odd.push(showId);
    }
    for (const showId of odd) {
      const [r] = await this.api('GET', `select=kind,id,data,deleted,updated_at,server_updated_at&kind=eq.show&id=eq.${showId}`);
      if (!r || await this.elsewhere(showId)) continue;
      this.store.set(showId, { seen: null });
      if (!await this.receive(r, priv)) continue;
      this.checked.add(showId);
      // Hier nieuwer, en dit is het hoofdapparaat: dan brengt niemand anders het weg.
      const x = this.store.get(showId);
      if (x?.master && !x.dirty && !x.pend && !x.gone && !x.newer && printOf(toRecord(x.state)) !== x.print) this.touch(showId);
    }
  }

  /** Eén show uit het account verwerken. false: nu niet, later nog eens. */
  async receive(r, priv) {
    const x = this.store.get(r.id), seen = { seen: r.server_updated_at, upd: r.updated_at };
    if (x?.seen === r.server_updated_at || x?.del) return true;
    if (this.meta.get(this.who).hidden?.includes(r.id) && !x) return true;
    if (x && (await this.elsewhere(r.id))) return false; // dat venster doet het zelf
    if (r.deleted || !r.data) {
      if (!x?.acc) return true;
      if (busy(x.state) || x.dirty || this.open(r.id)) this.store.set(r.id, { ...seen, gone: true, dirty: null });
      else this.store.remove(r.id);
      return true;
    }
    if (r.data.v !== 1) { // van een nieuwere ShowFriend: afblijven
      if (x) this.store.set(r.id, { newer: true });
      return true;
    }
    if (!x) return this.add(r, priv, seen);
    const theirs = prints(r.data), ours = prints(toRecord(x.state)), base = { acc: this.who, ...seen, ...theirs, gone: null, newer: null };
    if (theirs.print === ours.print) { this.store.set(r.id, { ...base, dirty: null, pend: null }); return true; }
    const same = theirs.base === ours.base; // alleen andere vinkjes
    if (busy(x.state)) {
      // Begonnen: nooit vanzelf aanpassen. De gebruiker kiest.
      this.store.set(r.id, same ? { ...base, pend: null } : { acc: this.who, ...seen, pend: r.data, gone: null });
      return true;
    }
    if (x.dirty && ours.base !== x.base) {
      // Op twee plekken aangepast. De nieuwste blijft de show, de andere wordt
      // een losse show ernaast. Alleen andere vinkjes: dan geen kopie.
      if (Date.parse(x.dirty) >= Date.parse(r.updated_at)) {
        this.store.set(r.id, base);
        if (!same) await this.fork(r.data, x, Date.parse(r.updated_at));
        return true;
      }
      if (!same) await this.fork(toRecord(x.state), x, Date.parse(x.dirty));
    } else if (!x.dirty && x.print !== ours.print && !((r.data.app?.rev ?? 0) > x.state.rev)) {
      // Hier staat al iets nieuwers, live gekregen van het apparaat dat het
      // zelf nog wegbrengt.
      this.store.set(r.id, { ...base, dirty: x.acc ? null : new Date(this.now()).toISOString() });
      return true;
    }
    this.store.set(r.id, { ...base, dirty: null, pend: null });
    this.put(r.id, r.data);
    return true;
  }

  /** Draaiboek van het account op dit apparaat zetten. */
  put(showId, record) {
    const open = this.open(showId);
    if (open) open.take(record);
    else { const x = this.store.get(showId); this.store.set(showId, { state: adopt(x.state, this.now(), record), packet: null }); }
  }

  /** De klaargezette nieuwere versie toch overnemen; alleen als de klok stilstaat. */
  async takePending(showId) {
    const x = this.store.get(showId);
    if (!x?.pend || x.state.run.start != null) return false;
    // Hier zelf ook aan het draaiboek gewerkt? Dan blijft dat als losse show.
    const ours = toRecord(x.state);
    if (printOf(ours, false) !== x.base) await this.fork(ours, x, Date.parse(x.dirty) || this.now());
    this.store.set(showId, { ...prints(x.pend), pend: null, dirty: null });
    this.put(showId, x.pend);
    return true;
  }

  /** De eigen versie houden; de nieuwere komt ernaast te staan. */
  async keepMine(showId) {
    const x = this.store.get(showId);
    if (!x?.pend) return;
    await this.fork(x.pend, x, Date.parse(x.upd));
    this.store.set(showId, { pend: null });
    this.touch(showId);
  }

  /** Elders verwijderd, maar toch bewaren. */
  revive(showId) { this.store.set(showId, { gone: null, print: null, base: null, priv: null }); this.touch(showId); }

  async add(r, priv, seen) {
    if (!priv.has(r.id)) priv.set(r.id, (await this.api('GET', `select=data&kind=eq.showprive&id=eq.${r.id}`))[0]?.data);
    const p = priv.get(r.id), keys = p?.keys;
    if (typeof keys?.d !== 'string' || typeof keys.pub !== 'string') {
      // Zonder sleutels is hij niet te bedienen: verder als nieuwe show.
      await this.fork(r.data, null, null);
      await this.erase(r.id, r.updated_at, ['show']);
      return true;
    }
    const state = { ...adopt(newShow(), this.now(), r.data), rev: ms(r.data.app?.rev, 1) || 1 };
    this.store.set(r.id, {
      keys: { id: r.id, d: keys.d, pub: keys.pub }, master: false, offset: 0, state, used: Date.parse(r.updated_at) || this.now(),
      ...(p.db === 'standaard' ? {} : { db: p.db ?? null }), acc: this.who, ...seen, ...prints(r.data), priv: printPriv(p),
    });
    return true;
  }

  // ---------- Wegbrengen ----------
  async push() {
    for (const [showId, x] of this.mine()) {
      if (x.del) {
        await this.erase(showId, x.upd);
        this.store.remove(showId);
      } else if (x.dirty && !x.gone && !x.newer && !x.pend) await this.pushOne(showId, x);
    }
  }

  async erase(showId, upd, kinds = ['showprive', 'show']) {
    const at = new Date(Math.max(this.now(), (Date.parse(upd) || 0) + 1)).toISOString();
    for (const kind of kinds) await this.api('PATCH', `kind=eq.${kind}&id=eq.${showId}`, { data: null, deleted: true, updated_at: at });
  }

  async pushOne(showId, x) {
    const data = toRecord(x.state), p = prints(data);
    if (x.seen && p.print === x.print) { this.done(showId, x, {}); return; }
    const secret = { v: 1, keys: { d: x.keys.d, pub: x.keys.pub }, db: x.db === undefined ? 'standaard' : x.db }, sp = printPriv(secret);
    // Eerst het geheime deel: een show zonder sleutels is niet te bedienen.
    if (x.priv !== sp) {
      const row = { data: secret, deleted: false, updated_at: new Date(this.now()).toISOString() };
      const old = await this.api('PATCH', `kind=eq.showprive&id=eq.${showId}`, row);
      if (!old.length) await this.api('POST', '', { kind: 'showprive', id: showId, ...row });
      this.secrets.delete(showId);
      this.store.set(showId, { priv: sp });
    }
    // De server weigert een ouder tijdstip dan wat er al staat.
    const at = new Date(Math.max(Date.parse(x.dirty), (Date.parse(x.upd) || 0) + 1)).toISOString(), row = { data, deleted: false, updated_at: at };
    const rows = x.seen ? await this.api('PATCH', `kind=eq.show&id=eq.${showId}&server_updated_at=eq.${encodeURIComponent(x.seen)}`, row)
      : await this.api('POST', '', { kind: 'show', id: showId, ...row });
    if (rows?.length && Date.parse(rows[0].updated_at) === Date.parse(at)) this.done(showId, x, { seen: rows[0].server_updated_at, upd: at, ...p });
    else {
      // Een ander apparaat was eerder: ophalen, vergelijken en dan opnieuw.
      const [r] = await this.api('GET', `select=kind,id,data,deleted,updated_at,server_updated_at&kind=eq.show&id=eq.${showId}`);
      if (r) await this.receive(r, new Map()); else this.store.set(showId, { seen: null });
      this.again = true;
    }
  }

  /** Weggebracht. Intussen weer gewijzigd? Dan blijft hij klaarstaan. */
  done(showId, x, set) {
    const now = this.store.get(showId);
    if (now) this.store.set(showId, { ...set, ...(now.dirty === x.dirty ? { dirty: null } : {}) });
  }

  // ---------- Noodkopie ----------
  /** De rij met het geheime deel, of null als die er (nog) niet is. */
  async secret(showId) {
    const [row] = await this.api('GET', `select=data,updated_at,server_updated_at&kind=eq.showprive&id=eq.${showId}&deleted=is.false`);
    if (row?.data) this.secrets.set(showId, row); else this.secrets.delete(showId);
    return row?.data ? row : null;
  }

  /** De laatst bewaarde stand van een begonnen show: { live, at } of null. */
  async readLive(showId) {
    this.who = this.acc;
    if (!this.who) return null;
    const row = await this.secret(showId), live = row?.data.live;
    return live?.state?.run && Array.isArray(live.state.timers) ? { live, at: Date.parse(row.server_updated_at) } : null;
  }

  /**
   * Stand van een begonnen show bewaren; [state] null haalt hem weg. clock()
   * geeft de tijd van de show op het moment van versturen: het verschil met de
   * servertijd vertelt een ander apparaat later hoe de klokken verschillen.
   * Geeft { at, mid } (tijd van de server en hier), of { lost } als een ander
   * apparaat de bediening intussen overnam: dan is er niets bewaard.
   */
  async saveLive(showId, state, take = takeOf(state), clock = null) {
    this.who = this.acc;
    if (!this.who || this.store.get(showId)?.acc !== this.who) return {};
    for (let n = 0; n < 3; n++) {
      let row = this.secrets.get(showId) ?? await this.secret(showId);
      if (!row) { // staat nog niet in het account
        await this.run();
        if (!(row = await this.secret(showId))) return {};
      }
      if (takeOf(row.data.live?.state) > take) {
        // Kan een oude lezing zijn: zeker weten.
        row = await this.secret(showId);
        if (takeOf(row?.data.live?.state) > take) return { lost: row.data.live };
        continue;
      }
      await this.account.access(); // zo nodig nu vernieuwen, niet tussen meten en versturen
      const t0 = this.now(), live = state && { state, sent: clock ? clock() : null, at: new Date(t0).toISOString() };
      const [done] = await this.api('PATCH', `kind=eq.showprive&id=eq.${showId}&server_updated_at=eq.${encodeURIComponent(row.server_updated_at)}`,
        { data: { ...row.data, live }, deleted: false, updated_at: new Date(Math.max(t0, (Date.parse(row.updated_at) || 0) + 1)).toISOString() });
      if (done) { this.secrets.set(showId, done); return { at: Date.parse(done.server_updated_at), mid: (t0 + this.now()) / 2 }; }
      this.secrets.delete(showId); // iemand was eerder: opnieuw lezen
    }
    throw new Stop('offline');
  }

  /**
   * Bediening opeisen met de noodkopie [found]. Geeft hoeveel ms de klok van dit
   * apparaat voorloopt op die van het vorige, of null als een ander eerder was.
   */
  async claim(showId, found, by) {
    const { live, at } = found, out = await this.saveLive(showId, { ...live.state, take: takeOf(live.state) + 1, boss: by }, takeOf(live.state));
    if (out.lost) return null;
    const shift = out.at && Number.isFinite(live.sent) ? Math.round((out.mid - out.at) - (live.sent - at)) : 0;
    return Math.abs(shift) < 1500 ? 0 : shift; // kleiner is niet te onderscheiden van traag internet
  }

  // ---------- Vanuit de schermen ----------
  /** Eigen wijziging: moet naar het account. */
  touch(showId) { this.store.set(showId, { dirty: new Date(this.now()).toISOString() }); }
  /** Een losse show naar het account. */
  join(showId, fields = {}) { this.store.set(showId, { ...fields, packet: null, acc: this.acc, seen: null, print: null, base: null, priv: null, gone: null, pend: null, dirty: new Date(this.now()).toISOString() }); }
  hide(showId) { const m = this.meta.get(this.acc); this.meta.set(this.acc, { ...m, hidden: [...(m.hidden ?? []), showId] }); this.store.remove(showId); }
  unhide() { this.meta.set(this.acc, {}); }
}
const printPriv = (p) => JSON.stringify([p?.keys?.d?.slice(0, 6), p?.keys?.pub?.slice(0, 6), p?.db ?? null]);
