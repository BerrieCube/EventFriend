// Nagemaakte Supabase voor tests: inloggen met wisselende sleutels (10 seconden
// speling, zoals de echte) en de tabel records. Als module, of los te starten:
//   node test/hulp/server.mjs 55200
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';

const OLD = ['calendar', 'job', 'note', 'photo', 'hours', 'doc', 'app', 'jobmeta', 'setting'];

export class Fake {
  constructor({ kinds = [...OLD, 'show', 'showprive'], seconds = 3600, grace = 10_000 } = {}) {
    Object.assign(this, { kinds, seconds, grace, rows: new Map(), tokens: new Map(), log: [], refreshes: 0, refused: 0, n: 0, clock: 0, down: false, revoked: false });
  }
  stamp() { this.clock = Math.max(this.clock + 1, Date.now()); return new Date(this.clock).toISOString().replace('Z', '+00:00'); }
  session(user = 'u1') {
    const refresh = 'r' + ++this.n, exp = Math.floor(Date.now() / 1000) + this.seconds, b = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
    this.tokens.set(refresh, { user, used: 0 });
    return { access_token: `${b({ alg: 'HS256', typ: 'JWT' })}.${b({ sub: user, exp, n: this.n })}.c2ln`, token_type: 'bearer', expires_in: this.seconds, expires_at: exp, refresh_token: refresh,
      user: { id: user, aud: 'authenticated', email: `${user}@example.com`, app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' } };
  }
  data(kind, id, user = 'u1') { return this.rows.get(`${user}|${kind}|${id}`); }
  write(user, kind, id, values) {
    const k = `${user}|${kind}|${id}`, old = this.rows.get(k), row = { user_id: user, kind, id, data: null, deleted: false, ...old, ...structuredClone(values) };
    if (old && Date.parse(row.updated_at) < Date.parse(old.updated_at)) Object.assign(row, { data: old.data, deleted: old.deleted, updated_at: old.updated_at });
    row.server_updated_at = this.stamp();
    this.rows.set(k, row);
    return row;
  }
  /** Geeft [status, antwoord]. */
  handle(method, url, headers, body) {
    const u = new URL(url, 'http://x'), q = u.searchParams, p = u.pathname;
    this.log.push(`${method} ${p} ${q.get('grant_type') ?? q.get('kind') ?? body?.kind ?? ''}`);
    if (p === '/auth/v1/token') {
      if (q.get('grant_type') === 'password') { this.revoked = false; return [200, this.session(body.email?.split('@')[0] || 'u1')]; }
      const t = this.tokens.get(body.refresh_token);
      if (this.revoked || !t || (t.used && Date.now() - t.used > this.grace)) { this.refused++; this.revoked = true; return [400, { error_code: 'refresh_token_already_used' }]; }
      t.used ||= Date.now(); this.refreshes++;
      return [200, this.session(t.user)];
    }
    if (p === '/auth/v1/logout') return [204, null];
    if (p !== '/rest/v1/records') return [404, {}];
    let claims;
    try { claims = JSON.parse(Buffer.from(headers.authorization.split('.')[1], 'base64url')); } catch { return [401, { code: '42501' }]; }
    if (claims.exp * 1000 < Date.now()) return [401, { code: 'PGRST301', message: 'JWT expired' }];
    const user = claims.sub, back = /representation/.test(headers.prefer ?? '') || q.has('select');
    const hit = (r) => r.user_id === user && [...q].every(([k, v]) => {
      if (['select', 'order', 'limit', 'columns', 'offset'].includes(k)) return true;
      const i = v.indexOf('.'), op = v.slice(0, i), arg = v.slice(i + 1), c = String(r[k]), at = k.endsWith('_at');
      if (op === 'is') return c === arg;
      if (op === 'eq') return at ? Date.parse(c) === Date.parse(arg) : c === arg;
      if (op === 'gt') return Date.parse(c) > Date.parse(arg);
      if (op === 'in') return arg.slice(1, -1).split(',').map((x) => x.replace(/^"|"$/g, '')).includes(c);
      throw new Error('filter ' + v);
    });
    if (method === 'GET') return [200, structuredClone([...this.rows.values()].filter(hit).sort((a, b) => Date.parse(a.server_updated_at) - Date.parse(b.server_updated_at)).slice(0, +(q.get('limit') ?? 1000)))];
    if (method === 'POST') {
      if (!this.kinds.includes(body.kind)) return [400, { code: '23514', message: 'records_kind_check' }];
      if (this.rows.has(`${user}|${body.kind}|${body.id}`)) return [409, { code: '23505' }];
      return [201, back ? [structuredClone(this.write(user, body.kind, body.id, body))] : (this.write(user, body.kind, body.id, body), null)];
    }
    if (method === 'PATCH') { const r = [...this.rows.values()].filter(hit).map((x) => structuredClone(this.write(user, x.kind, x.id, body))); return [back ? 200 : 204, back ? r : null]; }
    return [405, {}];
  }
  /** Als fetch, voor tests zonder netwerk. */
  get fetch() {
    return async (url, o = {}) => {
      await new Promise((r) => setTimeout(r, 1));
      if (this.down) throw new TypeError('geen netwerk');
      const h = Object.fromEntries(Object.entries(o.headers ?? {}).map(([k, v]) => [k.toLowerCase(), v])), [s, b] = this.handle(o.method ?? 'GET', url, h, o.body ? JSON.parse(o.body) : null);
      return new Response(b == null ? null : JSON.stringify(b), { status: s });
    };
  }
  /** Live-kanaal: stuurt berichten door naar de anderen in dezelfde show. [nolive]: netwerk dat dit tegenhoudt. */
  live(req, sock) {
    sock.on('error', () => {});
    if (this.down || this.nolive) return sock.destroy();
    const key = createHash('sha1').update(req.headers['sec-websocket-key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
    sock.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${key}\r\n\r\n`);
    const send = (to, o) => {
      const d = Buffer.from(JSON.stringify(o)), n = d.length, h = n < 126 ? Buffer.from([0x81, n]) : n < 65536 ? Buffer.from([0x81, 126, n >> 8, n & 255]) : Buffer.from([0x81, 127, 0, 0, 0, 0, n >>> 24, (n >> 16) & 255, (n >> 8) & 255, n & 255]);
      if (!to.destroyed) to.write(Buffer.concat([h, d]));
    };
    this.socks ??= new Set(); this.socks.add(sock); sock.on('close', () => this.socks.delete(sock));
    let buf = Buffer.alloc(0), parts = [];
    sock.on('data', (c) => {
      buf = Buffer.concat([buf, c]);
      while (buf.length > 5) {
        let n = buf[1] & 127, at = 2;
        if (n === 126) { n = buf.readUInt16BE(2); at = 4; } else if (n === 127) { if (buf.length < 14) return; n = Number(buf.readBigUInt64BE(2)); at = 10; }
        if (buf.length < at + 4 + n) return;
        const mask = buf.subarray(at, at + 4), data = Buffer.from(buf.subarray(at + 4, at + 4 + n)), op = buf[0] & 15, last = buf[0] & 128;
        for (let i = 0; i < n; i++) data[i] ^= mask[i & 3];
        buf = buf.subarray(at + 4 + n);
        if (op === 8) return sock.destroy();
        if (op > 8) continue;
        parts.push(data); if (!last) continue;
        const m = JSON.parse(Buffer.concat(parts).toString()); parts = [];
        if (m.event === 'broadcast') { for (const x of this.socks) if (x !== sock && x.topic === m.topic) send(x, { topic: m.topic, event: 'broadcast', payload: m.payload, ref: null }); } else {
          if (m.event === 'phx_join') sock.topic = m.topic;
          send(sock, { topic: m.topic, event: 'phx_reply', ref: m.ref, payload: { status: 'ok', response: {} } });
        }
      }
    });
  }
  listen(port) {
    this.server = createServer(async (req, res) => {
      res.setHeader('Access-Control-Allow-Origin', '*'); res.setHeader('Access-Control-Allow-Methods', '*');
      res.setHeader('Access-Control-Allow-Headers', req.headers['access-control-request-headers'] ?? '*');
      if (req.method === 'OPTIONS') return res.end();
      let t = ''; for await (const c of req) t += c;
      const body = t ? JSON.parse(t) : null;
      if (req.url === '/ctl') { Object.assign(this, body); if (this.nolive || this.down) for (const x of this.socks ?? []) x.destroy(); res.setHeader('content-type', 'application/json'); return res.end(JSON.stringify({ rows: [...this.rows.values()], log: this.log, refreshes: this.refreshes, refused: this.refused })); }
      if (this.down) return req.socket.destroy();
      const [s, b] = this.handle(req.method, req.url, req.headers, body);
      res.statusCode = s; res.setHeader('content-type', 'application/json'); res.end(b == null ? '' : JSON.stringify(b));
    }).listen(port, '127.0.0.1');
    this.server.on('upgrade', (req, sock) => this.live(req, sock));
    return this;
  }
}
if (process.argv[1]?.endsWith('server.mjs') && process.argv[2]) new Fake().listen(+process.argv[2]);
