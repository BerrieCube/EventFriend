// Rechtstreeks verbinden: wacht op ShowFriend, op deze computer of (als dat
// aanstaat) op het netwerk.
import { WebSocketServer } from 'ws';
import { nonce, proof, showCode } from '../../web_show/companion.js';

/** Alleen ShowFriend zelf, geen willekeurige website in dezelfde browser. */
export const allowed = (origin) => /^(https:\/\/eventfriend\.app|http:\/\/(localhost|127\.0\.0\.1)(:\d+)?)$/.test(origin ?? '');
const equal = (a, b) => { if (typeof a !== 'string' || a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return !d; };

export class LocalLink {
  constructor({ onStatus, onState }) { Object.assign(this, { onStatus, onState, state: null, shift: 0, client: null, wrong: [] }); }

  open({ code, port, network }) {
    this.close();
    const wait = `Wacht op ShowFriend. Vul daar deze code in: ${showCode(code)}`, wss = (this.wss = new WebSocketServer({ host: network ? '0.0.0.0' : '127.0.0.1', port, maxPayload: 4e6, verifyClient: ({ origin }) => allowed(origin) }));
    this.wait = wait; this.code = code;
    wss.on('listening', () => wss === this.wss && this.onStatus('warn', wait));
    wss.on('error', (e) => wss === this.wss && this.onStatus('bad', e.code === 'EADDRINUSE' ? `Poort ${port} is al in gebruik. Kies een andere, ook in ShowFriend.` : 'Wachten op ShowFriend lukt niet.'));
    wss.on('connection', (ws) => this.greet(ws));
  }

  greet(ws) {
    const mine = nonce(), send = (o) => ws.readyState === 1 && ws.send(JSON.stringify(o)), late = setTimeout(() => ws.terminate(), 10_000);
    ws.on('error', () => {});
    ws.on('close', () => { clearTimeout(late); if (ws === this.client) { this.client = null; this.state = null; this.onStatus('warn', this.wait); this.onState(); } });
    ws.on('message', async (raw) => {
      let m; try { m = JSON.parse(raw); } catch { return; }
      if (m.t === 'code' && ws !== this.client) {
        // Raden heeft geen zin: na tien fouten een minuut dicht.
        const now = Date.now(); this.wrong = this.wrong.filter((x) => now - x < 60_000);
        const good = this.wrong.length < 10 && typeof m.n === 'string' && m.n.length < 100 && equal(m.p, await proof(this.code, 'show', mine, m.n));
        if (!good) { this.wrong.push(now); send({ t: 'no' }); return ws.close(); }
        clearTimeout(late);
        const old = this.client; this.client = ws; this.state = null;
        if (old) { old.send(JSON.stringify({ t: 'taken' })); old.close(); }
        send({ t: 'ok', p: await proof(this.code, 'companion', mine, m.n) });
      } else if (m.t === 'state' && ws === this.client && m.state?.run && Array.isArray(m.state.timers) && Array.isArray(m.state.msgs) && Number.isFinite(m.now)) {
        this.shift = m.now - Date.now();
        this.state = m.state;
        this.onStatus('ok', 'Verbonden');
        this.onState();
      }
    });
    send({ t: 'hello', n: mine });
  }

  get ready() { return !!this.state && this.client?.readyState === 1; }
  now() { return Date.now() + this.shift; }
  /** ShowFriend voert het uit en stuurt de nieuwe stand terug. */
  press(name, args) { this.client.send(JSON.stringify({ t: 'do', a: name, v: args })); }

  close() {
    const wss = this.wss; this.wss = null; this.client = null; this.state = null;
    for (const c of wss?.clients ?? []) c.terminate();
    wss?.close();
  }
}
