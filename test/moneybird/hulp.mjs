// Draait de echte serverfunctie in Node, tegen een nagemaakte Moneybird.
// Los te starten, voor de tests van de app:  node hulp.mjs
// Verzoeken naar elk ander adres dan de nagemaakte servers mislukken: zo komt
// er tijdens tests nooit iets bij het echte Moneybird terecht.
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';

const listen = (handler, port = 0) => new Promise((ok) => {
  const s = createServer(handler);
  s.listen(port, '127.0.0.1', () => ok({ server: s, url: `http://127.0.0.1:${s.address().port}` }));
});
const read = async (r) => { let t = ''; for await (const c of r) t += c; return t; };
const real = globalThis.fetch;

/** Nagemaakt volgens de openbare beschrijving op developer.moneybird.com. */
export class NepMoneybird {
  token = 'nep-sleutel';
  admin = '123456789012345678';
  invoices = [];
  log = [];
  /** Eenmalig: (req) => 'weg' | 'na' | { status, body, headers }. */
  next = [];
  keys = new Map();
  delay = 0;
  contacts = [
    { id: '507773494784690098', company_name: 'Voorbeeld Events B.V.', firstname: null, lastname: null, city: 'Utrecht', email: 'geheim@example.com', bank_account: 'NIET-DOORGEVEN' },
    { id: '507773494784690099', company_name: '', firstname: 'Sam', lastname: 'Voorbeeld', city: null },
  ];
  rates = [
    { id: '900000000000000021', name: '21% btw', percentage: '21.0', tax_rate_type: 'sales_invoice', active: true, country: null },
    { id: '900000000000000009', name: '9% btw', percentage: '9.0', tax_rate_type: 'sales_invoice', active: true, country: null },
    { id: '900000000000000001', name: '0% btw', percentage: '0.0', tax_rate_type: 'sales_invoice', active: true, country: null },
    { id: '900000000000000002', name: 'Btw verlegd', percentage: '0.0', tax_rate_type: 'sales_invoice', active: true, country: null },
    { id: '900000000000000121', name: '21% inkoop', percentage: '21.0', tax_rate_type: 'purchase_invoice', active: true, country: null },
    { id: '900000000000000221', name: '21% België', percentage: '21.0', tax_rate_type: 'sales_invoice', active: true, country: 'BE' },
  ];
  ledgers = [
    { id: '800000000000000001', name: 'Omzet', account_type: 'revenue', active: true, allowed_document_types: ['sales_invoice'] },
    { id: '800000000000000002', name: 'Algemene kosten', account_type: 'expenses', active: true, allowed_document_types: ['purchase_invoice'] },
  ];

  async start() { Object.assign(this, await listen((q, s) => this.handle(q, s))); return this; }

  /** Rekent in hele centen; een half gaat van nul af. */
  create({ sales_invoice: v }) {
    const known = ['contact_id', 'reference', 'currency', 'prices_are_incl_tax', 'details_attributes'];
    const line = ['description', 'price', 'amount', 'tax_rate_id', 'ledger_account_id', 'row_order'];
    const odd = [...Object.keys(v).filter((k) => !known.includes(k)), ...v.details_attributes.flatMap((d) => Object.keys(d).filter((k) => !line.includes(k)))];
    if (odd.length) return { status: 400, body: { error: `onbekend veld ${odd}` } };
    if (!this.contacts.some((c) => c.id === v.contact_id)) return { status: 404, body: { error: 'Contact not found', symbolic: { contact_id: 'not_found' } } };
    const c = (s) => { if (!/^-?\d+\.\d\d$/.test(s)) throw new Error(`geen bedrag: ${s}`); return BigInt(s.replace('.', '')); };
    const half = (a, b) => (a < 0n ? -((-2n * a + b) / (2n * b)) : (2n * a + b) / (2n * b));
    const per = new Map(); let excl = 0n;
    for (const d of v.details_attributes) {
      const rate = this.rates.find((r) => r.id === d.tax_rate_id);
      if (!rate) return { status: 422, body: { error: { 'details.tax_rate_id': ['is ongeldig'] } } };
      const a = half(c(d.price) * c(d.amount), 100n);
      excl += a; per.set(rate, (per.get(rate) ?? 0n) + a);
    }
    let incl = excl;
    for (const [r, a] of per) incl += half(a * BigInt(Math.round(Number(r.percentage))), 100n);
    const money = (n) => { const t = String(n < 0n ? -n : n).padStart(3, '0'); return `${n < 0n ? '-' : ''}${t.slice(0, -2)}.${t.slice(-2)}`; };
    const row = { id: String(600000000000000001n + BigInt(this.invoices.length)), state: 'draft', ...v, total_price_excl_tax: money(excl), total_price_incl_tax: money(incl) };
    this.invoices.push(row);
    return { status: 201, body: row };
  }

  async handle(q, s) {
    const u = new URL(q.url, 'http://x'), text = await read(q), key = q.headers['idempotency-key'];
    this.log.push(`${q.method} ${u.pathname}`);
    if (this.delay) await new Promise((r) => setTimeout(r, this.delay));
    const send = ({ status = 200, body = null, headers = {} }) => {
      s.writeHead(status, { 'Content-Type': 'application/json', ...headers });
      s.end(typeof body === 'string' ? body : JSON.stringify(body));
    };
    const how = this.next.shift();
    if (how === 'weg') return q.socket.destroy(); // verzoek kwam niet aan
    if (how && how !== 'na') return send(how);
    if (q.headers.authorization !== `Bearer ${this.token}`) return send({ status: 401, body: { error: 'invalid token' } });
    if (u.pathname === '/api/v2/administrations.json') return send({ body: [{ id: this.admin, name: 'Testadministratie' }, { id: '999', name: 'Een andere' }] });
    const p = u.pathname.replace(`/api/v2/${this.admin}/`, '');
    if (p === u.pathname) return send({ status: 404, body: { error: 'record not found' } });
    if (q.method === 'GET' && p === 'contacts.json') {
      const z = (u.searchParams.get('query') ?? '').toLowerCase();
      return send({ body: this.contacts.filter((c) => JSON.stringify(c).toLowerCase().includes(z)) });
    }
    if (q.method === 'GET' && p === 'tax_rates.json') return send({ body: this.rates });
    if (q.method === 'GET' && p === 'ledger_accounts.json') return send({ body: this.ledgers });
    if (q.method === 'POST' && p === 'sales_invoices.json') {
      if (!key || key.length > 255) return send({ status: 400, body: { error: 'key' } });
      const old = this.keys.get(key);
      if (old && old.text !== text) return send({ status: 422, body: { error: 'reused', symbolic: { request: 'idempotency_key_reused' } } });
      const out = old?.out ?? this.create(JSON.parse(text));
      this.keys.set(key, { text, out });
      if (how === 'na') return q.socket.destroy(); // wel gemaakt, antwoord kwijt
      return send({ ...out, headers: old ? { 'Idempotent-Replayed': 'true' } : {} });
    }
    return send({ status: 405, body: { error: 'method not allowed' } });
  }
}

/** Start alles; [env] vult de geheimen aan of haalt ze weg (null). */
export async function start(env = {}, port = 0) {
  const mb = await new NepMoneybird().start();
  // Nagemaakte inlogcontrole: de sleutel is "Bearer <e-mailadres>", of een
  // sleutel van FakeSupabase (test/support), die hoort bij test@example.com.
  const auth = await listen((q, s) => {
    const t = (q.headers.authorization ?? '').replace('Bearer ', '');
    const email = t.includes('@') ? t : t.split('.').length === 3 ? 'test@example.com' : null;
    s.writeHead(email ? 200 : 401, { 'Content-Type': 'application/json' });
    s.end(JSON.stringify(email ? { id: 'u1', email } : { msg: 'nee' }));
  });
  const vars = { SUPABASE_URL: auth.url, SUPABASE_ANON_KEY: 'openbaar', MONEYBIRD_TOKEN: mb.token, MONEYBIRD_ADMINISTRATIE: mb.admin, MONEYBIRD_GEBRUIKER: 'Test@example.com', ...env };
  let serve;
  globalThis.Deno = { env: { get: (n) => vars[n] ?? undefined }, serve: (f) => { serve = f; } };
  globalThis.fetch = (url, o) => {
    const t = String(url).replace(/^https:\/\/moneybird\.com\//, `${mb.url}/`);
    if (!t.startsWith(mb.url) && !t.startsWith(auth.url)) throw new Error(`Test wilde naar buiten: ${t}`);
    return real(t, o);
  };
  // Elke start een eigen exemplaar van de functie.
  const code = readFileSync(new URL('../../supabase/functions/moneybird/index.ts', import.meta.url), 'utf8');
  await import(`data:text/javascript;base64,${Buffer.from(`${code}\n//${Math.random()}`).toString('base64')}`);
  const fn = await listen(async (q, s) => {
    const body = await read(q);
    if (q.url.startsWith('/ctl/')) { // bediening vanuit de app-tests
      if (body) {
        const b = JSON.parse(body);
        mb.next.push(...(b.next ?? []));
        if ('delay' in b) mb.delay = b.delay;
        Object.assign(vars, b.env ?? {});
      }
      s.writeHead(200, { 'Content-Type': 'application/json' });
      return s.end(JSON.stringify({ invoices: mb.invoices, log: mb.log }));
    }
    const headers = Object.fromEntries(Object.entries(q.headers).filter(([k]) => ['authorization', 'apikey', 'content-type'].includes(k)));
    const r = await serve(new Request(`http://x${q.url}`, { method: q.method, headers, body: ['GET', 'HEAD', 'OPTIONS'].includes(q.method) ? undefined : body }));
    s.writeHead(r.status, Object.fromEntries(r.headers));
    s.end(await r.text());
  }, port);
  return { mb, vars, url: fn.url, stop: () => { for (const x of [mb, auth, fn]) { x.server.closeAllConnections(); x.server.close(); } } };
}

if (process.argv[1] && import.meta.url.endsWith('/hulp.mjs') && process.argv[1].endsWith('hulp.mjs')) {
  const x = await start({}, Number(process.argv[2] ?? 0));
  console.log(x.url);
  process.stdin.resume().on('end', () => process.exit()); // stopt samen met de test
}
