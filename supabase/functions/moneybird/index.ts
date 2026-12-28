// Tussenstap naar Moneybird, namens de eigenaar van deze database.
// De toegangssleutel staat alleen hier, als geheim van het project; de app
// krijgt hem nooit te zien.
//
// Kan maar vier dingen: kijken of de koppeling klaarstaat, contacten opzoeken,
// btw-tarieven en omzetcategorieën ophalen, en een conceptfactuur maken.
// Versturen, wijzigen en verwijderen zit er met opzet niet in.
//
// Geheimen (Supabase, Edge Functions, Secrets):
//   MONEYBIRD_TOKEN       persoonlijke sleutel, alleen met recht "sales_invoices"
//   MONEYBIRD_ADMINISTRATIE   nummer van de administratie
//   MONEYBIRD_GEBRUIKER   e-mailadres waarmee de eigenaar in EventFriend inlogt

const api = 'https://moneybird.com/api/v2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

// Een fout met wat dat zegt over een concept. De app beslist daarmee of
// opnieuw proberen veilig is:
//   niets      dit verzoek heeft niets gedaan
//   geweigerd  Moneybird heeft het verzoek bekeken en er is geen concept
//   onbekend   misschien gemaakt; opnieuw met hetzelfde nummer is veilig
//   nakijken   misschien gemaakt; eerst zelf in Moneybird kijken
class Fout extends Error {
  constructor(message, uitkomst = 'niets', status = 400) {
    super(message);
    this.uitkomst = uitkomst;
    this.status = status;
  }
}

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json; charset=utf-8' } });

const secret = (name) => (Deno.env.get(name) ?? '').trim();

/** Alleen de eigenaar: een geldige inlog, en precies het ingestelde adres. */
async function checkOwner(req) {
  const authorization = req.headers.get('Authorization');
  const base = Deno.env.get('SUPABASE_URL');
  if (!authorization || !base) throw new Fout('Log eerst in.', 'niets', 401);
  const res = await fetch(`${base}/auth/v1/user`, {
    headers: { authorization, apikey: req.headers.get('apikey') ?? Deno.env.get('SUPABASE_ANON_KEY') ?? '' },
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) {
    await res.body?.cancel();
    throw new Fout('Log eerst in.', 'niets', 401);
  }
  const user = await res.json();
  const owner = secret('MONEYBIRD_GEBRUIKER').toLowerCase();
  return owner !== '' && String(user?.email ?? '').toLowerCase() === owner;
}

/** Antwoord van Moneybird als leesbare tekst, zonder technische rommel. */
function reason(body) {
  const e = body?.error ?? body?.errors;
  if (typeof e === 'string') return e.slice(0, 300);
  if (e && typeof e === 'object') {
    return Object.entries(e).map(([k, v]) => `${k}: ${[v].flat().join(', ')}`).join('; ').slice(0, 300);
  }
  return '';
}

async function moneybird(path, { key, body } = {}) {
  let res, data;
  try {
    res = await fetch(`${api}/${path}`, {
      method: body ? 'POST' : 'GET',
      headers: {
        Authorization: `Bearer ${secret('MONEYBIRD_TOKEN')}`,
        Accept: 'application/json',
        ...(body ? { 'Content-Type': 'application/json', 'Idempotency-Key': key } : {}),
      },
      body: body && JSON.stringify(body),
      redirect: 'error', // de sleutel gaat nooit mee naar een ander adres
      signal: AbortSignal.timeout(25_000),
    });
    const text = await res.text();
    try { data = JSON.parse(text); } catch { data = null; }
  } catch {
    throw new Fout('Moneybird gaf geen antwoord.', body ? 'onbekend' : 'niets', 502);
  }
  if (res.ok) {
    // Een geslaagd antwoord dat niet te lezen is: het concept kan er zijn.
    if (data === null) throw new Fout('Moneybird gaf een onleesbaar antwoord.', body ? 'onbekend' : 'niets', 502);
    return data;
  }
  const s = res.status, what = data?.symbolic?.request, retry = res.headers.get('Should-Retry');
  if (s === 401 || s === 403) throw new Fout('Moneybird accepteert de toegangssleutel niet. Is hij ingetrokken, of mist het recht op facturen?', 'niets', 502);
  if (s === 429) throw new Fout('Moneybird krijgt even te veel verzoeken. Probeer het over een paar minuten opnieuw.', 'niets', 502);
  if (what === 'idempotency_key_in_progress') throw new Fout('Moneybird is nog met dit concept bezig. Probeer het zo opnieuw.', 'onbekend', 502);
  if (what === 'idempotency_key_outcome_unknown' || what === 'idempotency_key_reused') {
    throw new Fout('Moneybird weet niet zeker of het concept is gemaakt.', 'nakijken', 502);
  }
  if (s === 409) throw new Fout('Moneybird is nog met dit concept bezig. Probeer het zo opnieuw.', 'onbekend', 502);
  if (s >= 500) {
    throw new Fout('Er ging iets mis bij Moneybird.', retry === 'true' ? 'niets' : retry === 'false' ? 'nakijken' : 'onbekend', 502);
  }
  if (s === 404) throw new Fout('Moneybird kan dit niet vinden. Klopt het nummer van de administratie, en bestaat het contact nog?', 'geweigerd', 502);
  throw new Fout(`Moneybird neemt dit niet aan${reason(data) ? `: ${reason(data)}` : '.'}`, 'geweigerd', 502);
}

/** Nummers van Moneybird zijn te groot voor een gewoon getal: altijd tekst. */
const number = (v, name) => {
  if (typeof v !== 'string' || !/^\d{1,20}$/.test(v)) throw new Fout(`${name} klopt niet.`);
  return v;
};
const text = (v, max, name) => {
  if (typeof v !== 'string' || v.length > max) throw new Fout(`${name} klopt niet.`);
  return v;
};
/** Honderdsten naar tekst: -1050 wordt "-10.50". Zo telt er nooit een rond. */
const hundredths = (v, name) => {
  if (!Number.isSafeInteger(v) || Math.abs(v) > 1e11) throw new Fout(`${name} klopt niet.`);
  const a = Math.abs(v);
  return `${v < 0 ? '-' : ''}${Math.floor(a / 100)}.${String(a % 100).padStart(2, '0')}`;
};

const contactName = (c) =>
  String(c.company_name || [c.firstname, c.lastname].filter(Boolean).join(' ') || c.id);

const actions = {
  /** Welke administratie? De app laat de naam zien, zodat je weet waar het heen gaat. */
  async status(_, admin) {
    const all = await moneybird('administrations.json');
    const a = all.find((x) => String(x.id) === admin);
    if (!a) throw new Fout('De sleutel hoort niet bij deze administratie. Kijk het nummer na.');
    return { klaar: true, administratie: { id: admin, naam: String(a.name ?? '') } };
  },

  async contacten({ zoek }, admin) {
    const q = text(zoek ?? '', 100, 'De zoektekst').trim();
    const list = await moneybird(`${admin}/contacts.json?per_page=50${q ? `&query=${encodeURIComponent(q)}` : ''}`);
    return { contacten: list.map((c) => ({ id: String(c.id), naam: contactName(c), plaats: String(c.city ?? '') })) };
  },

  async keuzes(_, admin) {
    const [rates, ledgers] = await Promise.all([
      moneybird(`${admin}/tax_rates.json?per_page=100&filter=${encodeURIComponent('tax_rate_type:sales_invoice,active:true')}`),
      moneybird(`${admin}/ledger_accounts.json`),
    ]);
    return {
      btw: rates
        .filter((r) => r.active !== false && r.tax_rate_type === 'sales_invoice' && !r.country && r.percentage != null)
        .map((r) => ({ id: String(r.id), naam: String(r.name ?? ''), procent: Number(r.percentage) })),
      omzet: ledgers
        .filter((l) => l.active !== false && l.account_type === 'revenue' &&
          (!Array.isArray(l.allowed_document_types) || l.allowed_document_types.includes('sales_invoice')))
        .map((l) => ({ id: String(l.id), naam: String(l.name ?? '') })),
    };
  },

  async concept(d, admin) {
    if (typeof d.nummer !== 'string' || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(d.nummer)) {
      throw new Fout('Het opdrachtnummer klopt niet.');
    }
    if (!Array.isArray(d.regels) || !d.regels.length || d.regels.length > 300) throw new Fout('De regels kloppen niet.');
    const omzet = d.omzet == null ? null : number(d.omzet, 'De omzetcategorie');
    const invoice = {
      contact_id: number(d.contact, 'Het contact'),
      reference: text(d.kenmerk ?? '', 250, 'Het kenmerk'),
      currency: 'EUR',
      prices_are_incl_tax: false,
      details_attributes: d.regels.map((r, i) => ({
        description: text(r?.tekst, 2000, 'Een omschrijving'),
        price: hundredths(r.prijs, 'Een prijs'),
        amount: hundredths(r.aantal, 'Een aantal'),
        tax_rate_id: number(r.btw, 'Een btw-tarief'),
        ...(omzet ? { ledger_account_id: omzet } : {}),
        row_order: i,
      })),
    };
    const made = await moneybird(`${admin}/sales_invoices.json`, { key: d.nummer, body: { sales_invoice: invoice } });
    if (made.id == null) throw new Fout('Moneybird gaf een onleesbaar antwoord.', 'onbekend', 502);
    return {
      id: String(made.id),
      link: `https://moneybird.com/${admin}/sales_invoices/${made.id}`,
      zonderBtw: String(made.total_price_excl_tax ?? ''),
      totaal: String(made.total_price_incl_tax ?? ''),
    };
  },
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    if (req.method !== 'POST') throw new Fout('Alleen POST.', 'niets', 405);
    const owner = await checkOwner(req);
    const raw = await req.text();
    if (raw.length > 500_000) throw new Fout('Het verzoek is te groot.');
    let body;
    try { body = JSON.parse(raw); } catch { throw new Fout('Het verzoek is niet te lezen.'); }
    const action = typeof body?.actie === 'string' && Object.hasOwn(actions, body.actie) ? actions[body.actie] : null;
    if (!action) throw new Fout('Deze actie bestaat niet.');

    const missing = ['MONEYBIRD_TOKEN', 'MONEYBIRD_ADMINISTRATIE', 'MONEYBIRD_GEBRUIKER'].filter((n) => !secret(n));
    if (missing.length) {
      if (body.actie === 'status') return json({ klaar: false, ontbreekt: missing });
      throw new Fout('De koppeling met Moneybird is nog niet ingesteld.');
    }
    if (!owner) throw new Fout('Deze koppeling hoort bij een andere inlog.', 'niets', 403);
    const admin = secret('MONEYBIRD_ADMINISTRATIE');
    if (!/^\d{1,20}$/.test(admin)) throw new Fout('Het nummer van de administratie klopt niet. Het bestaat alleen uit cijfers.');
    // Contacten en tarieven horen bij één administratie: niet door elkaar halen.
    if (body.actie !== 'status' && body.administratie !== admin) {
      throw new Fout('De server gebruikt nu een andere administratie. Controleer de koppeling opnieuw.', 'niets', 409);
    }
    return json(await action(body, admin));
  } catch (e) {
    if (e instanceof Fout) return json({ fout: e.message, uitkomst: e.uitkomst }, e.status);
    // Onverwacht. Alles wat al bij Moneybird was, is hierboven afgevangen,
    // behalve een fout ná een geslaagd antwoord: dus voorzichtig.
    console.error(e instanceof Error ? e.name : 'fout');
    return json({ fout: 'Er ging iets mis op de server.', uitkomst: 'onbekend' }, 500);
  }
});
