// ShowFriend: een draaiboek inlezen uit Excel (.xlsx), CSV of geplakte cellen.
// Alles gebeurt in de browser zelf, zonder internet en zonder extra pakketten.

// ---------- Bestanden lezen ----------
export function parseCsv(text) {
  text = text.replace(/^\uFEFF/, '');
  // "sep=;" bovenaan is een aanwijzing voor Excel, geen inhoud.
  const hint = /^sep=(.)\r?\n/i.exec(text);
  if (hint) text = text.slice(hint[0].length);
  const sep = hint?.[1] ?? guessSeparator(text);
  const rows = [[]];
  let cell = '', quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) {
      if (c !== '"') cell += c;
      else if (text[i + 1] === '"') { cell += '"'; i++; } else quoted = false;
    } else if (c === '"' && !cell.trim()) { quoted = true; cell = ''; }
    else if (c === sep) { rows.at(-1).push(cell.trim()); cell = ''; }
    else if (c === '\n') { rows.at(-1).push(cell.trim()); cell = ''; rows.push([]); }
    else if (c !== '\r') cell += c;
  }
  rows.at(-1).push(cell.trim());
  return tidy(rows);
}

function guessSeparator(text) {
  // Tekst tussen aanhalingstekens telt niet mee.
  const lines = text.replace(/"(?:[^"]|"")*"/g, '').split('\n').filter((l) => l.trim()).slice(0, 20);
  let best = ',', score = 0;
  for (const s of ['\t', ';', ',', '|']) {
    const n = lines.filter((l) => l.includes(s)).length * 100 + lines.reduce((a, l) => a + l.split(s).length - 1, 0);
    if (n > score) { best = s; score = n; }
  }
  return best;
}

/** Per tabel: de kolommen waar een lege kolom vóór stond (die is weggehaald). */
const blanks = new WeakMap();

/** Even brede rijen, zonder lege kolommen en zonder lege rijen aan het eind. */
function tidy(rows) {
  while (rows.length && !rows.at(-1).some(Boolean)) rows.pop();
  const width = rows.reduce((a, r) => Math.max(a, r.length), 0);
  const keep = [...Array(width).keys()].filter((c) => rows.some((r) => r[c]));
  const out = rows.map((r) => keep.map((c) => r[c] ?? ''));
  blanks.set(out, new Set(keep.flatMap((c, i) => (i && c - keep[i - 1] > 1 ? [i] : []))));
  return out;
}

export function decodeText(buf) {
  const b = new Uint8Array(buf);
  if (b[0] === 0xff && b[1] === 0xfe) return new TextDecoder('utf-16le').decode(b);
  try { return new TextDecoder('utf-8', { fatal: true }).decode(b); } catch { return new TextDecoder('windows-1252').decode(b); }
}

/** Bestand naar werkbladen: [{name, rows}]. Gooit een leesbare fout. */
export async function readFile(name, buf) {
  const b = new Uint8Array(buf);
  if (b[0] === 0x50 && b[1] === 0x4b) return readXlsx(b);
  if (b[0] === 0xd0 && b[1] === 0xcf) throw new Error('Dit is een oud of beveiligd Excel-bestand. Sla het in Excel op als .xlsx, zonder wachtwoord.');
  if (/\.(pdf|docx?|pages|numbers|ods)$/i.test(name) || b[0] === 0x25) throw new Error('Dit soort bestand kan niet. Kopieer de tabel en plak hem hieronder, of sla hem op als .xlsx of CSV.');
  return [{ name, rows: parseCsv(decodeText(b)) }];
}

async function unzip(b) {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  let e = b.length - 22;
  while (e >= 0 && v.getUint32(e, true) !== 0x06054b50) e--;
  if (e < 0) throw new Error('Dit bestand is beschadigd.');
  const files = new Map();
  let p = v.getUint32(e + 16, true);
  for (let n = v.getUint16(e + 10, true); n > 0; n--) {
    const [method, size, full, nl, xl, cl, at] = [v.getUint16(p + 10, true), v.getUint32(p + 20, true), v.getUint32(p + 24, true), v.getUint16(p + 28, true), v.getUint16(p + 30, true), v.getUint16(p + 32, true), v.getUint32(p + 42, true)];
    files.set(new TextDecoder().decode(b.subarray(p + 46, p + 46 + nl)), { method, size, full, at });
    p += 46 + nl + xl + cl;
  }
  return async (name) => {
    const f = files.get(name);
    if (!f) return null;
    if (f.full > 80e6) throw new Error('Dit bestand is te groot.');
    const from = f.at + 30 + v.getUint16(f.at + 26, true) + v.getUint16(f.at + 28, true), data = b.subarray(from, from + f.size);
    if (f.method === 0) return new TextDecoder().decode(data);
    return new Response(new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw'))).text();
  };
}

const unxml = (s) => s.replace(/&(?:#x([\da-f]+)|#(\d+)|(\w+));/gi, (m, h, d, n) =>
  h ? String.fromCodePoint(parseInt(h, 16)) : d ? String.fromCodePoint(+d) : { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" }[n] ?? m);
const attr = (tag, name) => { const m = new RegExp(`\\s${name}="([^"]*)"`).exec(tag); return m ? unxml(m[1]) : null; };
/** Voorvoegsels als <x:c> weghalen, zodat elk Excel-programma gelijk leest. */
const plain = (x) => (x ?? '').replace(/<(\/?)[\w-]+:/g, '<$1');
const texts = (x) => unxml([...x.replace(/<rPh[\s\S]*?<\/rPh>/g, '').matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map((m) => m[1]).join('')).replace(/_x000D_/g, '').replace(/\r/g, '');

async function readXlsx(b) {
  const get = await unzip(b);
  const book = plain(await get('xl/workbook.xml'));
  if (!book) throw new Error('Dit is geen Excel-bestand. Sla het op als .xlsx of CSV, of plak de tabel hieronder.');
  const rels = {};
  for (const m of plain(await get('xl/_rels/workbook.xml.rels')).matchAll(/<Relationship\s[^>]*>/g)) rels[attr(m[0], 'Id')] = attr(m[0], 'Target');
  const strings = [...plain(await get('xl/sharedStrings.xml')).matchAll(/<si(?:\s[^>]*)?>([\s\S]*?)<\/si>|<si\s*\/>/g)].map((m) => texts(m[1] ?? ''));
  const kinds = cellKinds(plain(await get('xl/styles.xml'))), old = /date1904="(1|true)"/.test(book);
  const sheets = [];
  for (const m of book.matchAll(/<sheet\s[^>]*>/g)) {
    if (/state="(hidden|veryHidden)"/.test(m[0])) continue;
    const id = /\s(?:\w+:)?id="([^"]*)"/.exec(m[0])?.[1], target = rels[id];
    if (!target) continue;
    const xml = plain(await get(target.startsWith('/') ? target.slice(1) : 'xl/' + target.replace(/^\.\//, '')));
    const rows = sheetRows(xml, strings, kinds, old);
    if (rows.some((r) => r.some(Boolean))) sheets.push({ name: attr(m[0], 'name') ?? 'Blad', rows });
  }
  if (!sheets.length) throw new Error('In dit bestand staan geen gegevens.');
  return sheets;
}

/** Per celstijl: 'time', 'date', 'both', 'span' ([h]:mm) of null. */
function cellKinds(xml) {
  const custom = {};
  for (const m of xml.matchAll(/<numFmt\s[^>]*>/g)) custom[attr(m[0], 'numFmtId')] = attr(m[0], 'formatCode');
  const kind = (id) => {
    if ([18, 19, 20, 21, 45, 47].includes(id)) return 'time';
    if (id === 46) return 'span';
    if (id === 22) return 'both';
    if (id >= 14 && id <= 17) return 'date';
    const f = (custom[id] ?? '').replace(/"[^"]*"|\\.|\[\$[^\]]*\]|_./g, '').toLowerCase().split(';')[0];
    if (!f || f === 'general') return null;
    if (/\[(h+|m+|s+)\]/.test(f)) return 'span';
    const time = /h|s/.test(f), date = /[dy]/.test(f);
    return time && date ? 'both' : time ? 'time' : date || /mmm/.test(f) ? 'date' : null;
  };
  const xfs = /<cellXfs[\s\S]*?<\/cellXfs>/.exec(xml)?.[0] ?? '';
  return [...xfs.matchAll(/<xf\s[^>]*>/g)].map((m) => kind(+attr(m[0], 'numFmtId')));
}

function sheetRows(xml, strings, kinds, old) {
  const rows = [];
  for (const r of xml.matchAll(/<row(\s[^>]*?)?(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const n = +(attr(r[1] ?? '', 'r') ?? rows.length + 1);
    if (n > 5000) break;
    while (rows.length < n) rows.push([]);
    const row = rows[n - 1];
    for (const c of (r[2] ?? '').matchAll(/<c(\s[^>]*?)?(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const a = c[1] ?? '', ref = /^[A-Z]+/.exec(attr(a, 'r') ?? '')?.[0], body = c[2] ?? '';
      const col = ref ? [...ref].reduce((x, ch) => x * 26 + ch.charCodeAt(0) - 64, 0) - 1 : row.length;
      if (col > 200) continue;
      while (row.length < col) row.push('');
      const type = attr(a, 't'), v = unxml(/<v(?:\s[^>]*)?>([\s\S]*?)<\/v>/.exec(body)?.[1] ?? '');
      row[col] = (type === 's' ? strings[+v] ?? '' : type === 'inlineStr' ? texts(body) : type === 'e' ? ''
        : type === 'str' || type === 'd' ? v : type === 'b' ? (v === '1' ? 'ja' : 'nee') : number(v, kinds[+(attr(a, 's') ?? 0)], old)).trim();
    }
  }
  return tidy(rows);
}

const two = (n) => String(n).padStart(2, '0');
function number(v, kind, old) {
  if (v === '' || Number.isNaN(+v)) return v;
  if (!kind) return String(+(+v).toPrecision(12));
  const day = Math.floor(+v), all = Math.round((kind === 'span' ? +v : +v - day) * 86400);
  const time = `${two(Math.floor(all / 3600))}:${two(Math.floor(all / 60) % 60)}${all % 60 ? ':' + two(all % 60) : ''}`;
  if (kind === 'time' || kind === 'span' || (kind === 'both' && day === 0)) return time;
  const d = new Date(Date.UTC(1899, 11, 30) + (day + (old ? 1462 : 0)) * 86_400_000);
  const date = `${two(d.getUTCDate())}-${two(d.getUTCMonth() + 1)}-${d.getUTCFullYear()}`;
  return kind === 'date' ? date : `${date} ${time}`;
}

// ---------- Tijden lezen ----------
/** Alle kloktijden in een cel, in seconden vanaf middernacht. */
export function times(text) {
  let t = String(text ?? '').trim();
  // Losse breuk: een Excel-tijd zonder opmaak.
  if (/^0[.,]\d{3,}$/.test(t)) return [Math.round(parseFloat(t.replace(',', '.')) * 86400) % 86400];
  // Datum ervoor weghalen, anders lijkt 26.12 op een tijd.
  t = t.replace(/(?<![\d.:])\d{1,4}([-/.])\d{1,2}\1\d{2,4}(?!\d)/g, ' ').replace(/(\d)T(\d)/, '$1 $2');
  const out = [];
  for (const m of t.matchAll(/(?<![\d:.])(\d{1,2})(?:\s*[:.hu]\s*(\d{2})(?::(\d{2}))?(?![\d])\s*(am|pm)?|\s*(am|pm|u(?:ur)?\b))/gi)) {
    let h = +m[1];
    const half = (m[4] ?? m[5] ?? '').toLowerCase();
    if (half === 'pm' && h < 12) h += 12;
    if (half === 'am' && h === 12) h = 0;
    if (h > 24 || +(m[2] ?? 0) > 59 || +(m[3] ?? 0) > 59) continue;
    out.push((h * 3600 + +(m[2] ?? 0) * 60 + +(m[3] ?? 0)) % 86400);
  }
  return out;
}

const PAIR = /^(\d{1,3}):(\d{2})$/;

/** Duur in seconden. [pair]: "1:30" is uren:minuten ('hm') of minuten:seconden ('ms'). */
export function span(text, pair = 'ms') {
  const t = String(text ?? '').trim().toLowerCase().replace(',', '.');
  if (!t) return null;
  let m = PAIR.exec(t);
  if (m) return +m[2] > 59 ? null : pair === 'hm' ? +m[1] * 3600 + +m[2] * 60 : +m[1] * 60 + +m[2];
  m = /^(\d{1,3}):(\d{2}):(\d{2})$/.exec(t);
  if (m) return +m[1] * 3600 + +m[2] * 60 + +m[3];
  if (/^\d+(\.\d+)?$/.test(t)) return Math.round(+t * 60);
  m = /^(\d+)\s*(?:uur|uren|u|h)\s*(\d{1,2})$/.exec(t); // 1u30
  if (m) return +m[2] > 59 ? null : +m[1] * 3600 + +m[2] * 60;
  m = /^(?:(\d+(?:\.\d+)?)\s*(?:uur|uren|u|hours?|hrs?|h)\b\.?)?\s*(?:en\s*)?(?:(\d+(?:\.\d+)?)\s*(?:minuten|minuut|minutes?|mins?|m|'|’)\.?)?\s*(?:(\d+)\s*(?:seconden|seconde|seconds?|sec|s|"|”)\.?)?$/.exec(t);
  if (!m || (m[1] == null && m[2] == null && m[3] == null)) return null;
  return Math.round(+(m[1] ?? 0) * 3600 + +(m[2] ?? 0) * 60 + +(m[3] ?? 0));
}

// ---------- Kolommen herkennen ----------
export const FIELDS = { skip: 'Overslaan', start: 'Begintijd', end: 'Eindtijd', dur: 'Duur', title: 'Titel', speaker: 'Spreker of wie', note: 'Notitie', sec: 'Onderdeel' };
const WORDS = {
  start: /^(begin|begintijd|start|starttijd|start time|van|vanaf|aanvang|tijd|tijden|tijdstip|time|from|in)$/,
  end: /^(eind|einde|eindtijd|end|end time|tot|tot en met|t\/m|until|to|stop|uit)$/,
  dur: /^(duur|tijdsduur|duration|lengte|length|minuten|min|aantal minuten|duur .*|duration .*)$/,
  title: /^(titel|title|onderdeel|programma|programmaonderdeel|item|activiteit|wat|sessie|session|onderwerp|omschrijving|description|act|cue|programma onderdeel|taak|punt)$/,
  speaker: /^(spreker|sprekers|speaker|speakers|wie|presentator|door|artiest|host|naam|presentatie door|gast|gasten|veld 2|veld2|discipline|afdeling|verantwoordelijke)$/,
  note: /^(notitie|notities|opmerking|opmerkingen|techniek|note|notes|remarks|bijzonderheden|audio|geluid|video|licht|toelichting|details|info)$/,
  sec: /^(categorie|category|groep|group|blok|block|dagdeel|sectie|section|fase|hoofdstuk)$/,
};
const clean = (s) => String(s).toLowerCase().replace(/[().:*_]/g, ' ').replace(/\s+/g, ' ').trim();
const fieldOf = (head) => Object.keys(WORDS).find((k) => WORDS[k].test(clean(head))) ?? null;

/** Rij met kopjes (index), of -1 als die er niet is. */
export function findHeader(rows) {
  let best = -1, score = 1;
  rows.slice(0, 20).forEach((r, i) => {
    const n = new Set(r.map(fieldOf).filter(Boolean)).size;
    if (n > score) { best = i; score = n; }
  });
  return best;
}

/** Voorstel per kolom. Elk soort één keer, behalve notities. */
export function guessColumns(rows, header) {
  const width = rows[0]?.length ?? 0, map = Array(width).fill('skip'), used = new Set();
  const take = (c, f) => { if (map[c] === 'skip' && (f === 'note' || !used.has(f))) { map[c] = f; used.add(f); } };
  if (header >= 0) rows[header].forEach((h, c) => { const f = fieldOf(h); if (f) take(c, f); });
  // "Naam" is de spreker, tenzij er verder geen titel is (zoals in Cubelist).
  const name = header < 0 ? -1 : rows[header].findIndex((h) => clean(h) === 'naam');
  if (name >= 0 && !used.has('title')) {
    map[name] = 'title';
    used.add('title');
    const who = rows[header].findIndex((h, c) => c !== name && fieldOf(h) === 'speaker');
    if (who >= 0) map[who] = 'speaker'; else used.delete('speaker');
  }
  const body = rows.slice(header + 1, header + 40);
  if (header >= 0) splitGroup(rows[header].map(clean), body, map, used);
  const share = (c, test) => { const v = body.map((r) => r[c]).filter(Boolean); return v.length ? v.filter(test).length / v.length : 0; };
  for (let c = 0; c < width; c++) {
    if (map[c] === 'skip' && header < 0 && share(c, (v) => times(v).length > 0 && v.length < 24) > 0.6) take(c, used.has('start') ? 'end' : 'start');
  }
  if (!used.has('title')) {
    // Langste tekstkolom die nog over is.
    const size = (c) => body.reduce((a, r) => a + (/[a-z]{2}/i.test(r[c] ?? '') ? Math.min(r[c].length, 60) : 0), 0);
    const c = [...Array(width).keys()].filter((x) => map[x] === 'skip').sort((a, b) => size(b) - size(a))[0];
    if (c != null && size(c)) take(c, 'title');
  }
  return map;
}

// Namen waaraan je ziet of er tijdens de show een klok bij hoort.
const BACK = /opbouw|op- en afbouw|afbouw|inrichten|load.?(in|out)|build|strike|get.?in|laden|lossen|transport|logistiek|beurs|expo|stand|foyer|catering|crew|repetitie|rehearsal|sound ?check|voorbereiding|hotel/i;
const STAGE = /programma|program|plenair|show|presentatie|podium|main ?stage|sessie|congres|voorstelling/i;

/**
 * "Onderdeel" is meestal de titel, maar staat er ook een kolom met namen en
 * herhaalt "Onderdeel" zich (of is het samengevoegd), dan is het de groep.
 */
function splitGroup(heads, body, map, used) {
  if (used.has('sec')) return;
  const titles = heads.flatMap((x, c) => (WORDS.title.test(x) ? [c] : [])), name = heads.indexOf('naam');
  const filled = (c) => body.map((r) => r[c]).filter(Boolean);
  const group = titles.find((c) => {
    const v = filled(c), n = new Set(v).size, most = Math.max(...heads.map((_, i) => filled(i).length));
    return v.length && most > 2 && (n <= v.length / 2 || v.length <= most / 2 || v.every((x) => BACK.test(x) || STAGE.test(x)));
  });
  if (group == null) return;
  let title = titles.find((c) => c !== group);
  const who = heads.findIndex((x, c) => c !== name && WORDS.speaker.test(x));
  // "Naam" kan ook de spreker zijn: alleen de titel als het echt een groep is.
  if (title == null && name >= 0 && (who >= 0 || filled(group).some((x) => BACK.test(x)))) title = name;
  if (title == null) return;
  for (const c of [group, title, who]) if (c >= 0 && map[c] !== 'note') map[c] = 'skip';
  if (title === name && who < 0) used.delete('speaker');
  map[group] = 'sec'; map[title] = 'title';
  if (who >= 0) { map.forEach((m, c) => { if (m === 'speaker') map[c] = 'skip'; }); map[who] = 'speaker'; used.add('speaker'); }
  used.add('sec'); used.add('title');
}

/** Samengevoegde cellen: alleen de eerste is gevuld, de rest hoort erbij. */
function fillDown(v) {
  if (v.every(Boolean) || v.some((x, i) => x && x === v[i + 1])) return v;
  let last = '';
  return v.map((x) => (last = x || last));
}

// ---------- Tabbladen en losse tabellen samenvoegen ----------
const isTimed = (m) => m === 'start' || m === 'end' || m === 'dur';

const noTimes = (r) => !r.some((x) => times(x).length);
/** Eén tekst in een rij (verder leeg): de naam van een tabel of een tussenkop. */
const nameIn = (r) => { const c = r.filter(Boolean); return c.length === 1 && !times(c[0]).length && /[a-z]{2}/i.test(c[0]) ? c[0].replace(/\s+/g, ' ').slice(0, 60) : ''; };
const known = (r) => r.map(fieldOf);
const hasText = (r) => r.some((x) => x && !isTimed(fieldOf(x)));

/** Zijn dit de kopjes van twee losse tabellen? [apart]: er zit een lege kolom tussen. */
function twoTables(a, b, apart) {
  const fa = known(a), fb = known(b);
  if (!hasText(a) || !hasText(b)) return false;
  if (fa.includes('start') && fb.includes('start')) return true;
  // Een lijstje zonder tijden ernaast: alleen als een kopje letterlijk terugkomt.
  return apart && fa.includes('title') && fb.includes('title') && [...fa, ...fb].some(isTimed) && a.some((x, i) => fa[i] && b.some((y) => clean(y) === clean(x)));
}

/** Kolommen waar in kopjesrij [n] een volgende tabel begint; leeg als het er één is. */
function cutsIn(rows, n, gaps) {
  const r = rows[n], out = [];
  if (!noTimes(r)) return out;
  const apart = (c) => gaps.has(c) || rows.slice(n, n + 6).every((x) => !x[c - 1]);
  const words = (from, to) => r.slice(from, to).filter(Boolean).map(clean);
  for (let b = r.findIndex(Boolean); b >= 0;) {
    const ok = [];
    for (let c = b + 1; c < r.length; c++) if (r[c] && twoTables(r.slice(b, c), r.slice(c), apart(c))) ok.push(c);
    // Precies dezelfde kopjes nog een keer, anders na een lege kolom, anders bij de volgende begintijd.
    const same = ok.find((c) => { const w = words(b, c); return w.every((x, i) => x === words(c)[i]); });
    const cut = same ?? ok.find(apart) ?? ok.find((c) => clean(r[c]) === clean(r[b])) ?? ok.find((c) => fieldOf(r[c]) === 'start');
    if (cut == null) break;
    out.push(cut);
    b = cut;
  }
  return out;
}

/** Rijen opdelen in stroken, geknipt vóór de kolommen in [cuts]. */
const slices = (r, cuts) => [0, ...cuts].map((c, i) => r.slice(c, cuts[i]));

/** Naam in de laatste gevulde rij boven rij [n], per strook. */
function namesAbove(rows, n, cuts) {
  let at = n - 1;
  while (at >= 0 && !rows[at].some(Boolean)) at--;
  const parts = at < 0 ? [] : slices(rows[at], cuts);
  const fits = parts.length && noTimes(rows[at]) && parts.every((x) => x.filter(Boolean).length < 2);
  return fits ? { at, names: parts.map(nameIn) } : { at: n, names: [0, ...cuts].map(() => '') };
}

/** Onderdelen op volgorde van begintijd, zodat de afbouw na het programma komt. Na middernacht hoort bij de avond ervoor. */
function byTime(rows) {
  const list = [];
  for (const r of rows) {
    if (list.at(-1)?.sec !== r[0]) list.push({ sec: r[0], rows: [], at: null });
    const g = list.at(-1), t = times(r[1])[0];
    g.rows.push(r);
    if (t != null) g.at ??= t < 5 * 3600 ? t + DAY : t;
  }
  // Zonder tijd: achteraan.
  return list.sort((a, b) => (a.at ?? 9 * DAY) - (b.at ?? 9 * DAY)).flatMap((g) => g.rows);
}

/** Tabellen naast elkaar, elk als eigen onderdeel. */
function sideBySide(parts) {
  // Alleen links een naam: dat is de titel van het hele blad.
  if (parts[0].name && parts.slice(1).every((p) => !p.name)) parts[0].name = '';
  for (const p of parts) {
    // "Tijd | Zaal A": het kopje zelf is de naam.
    const f = known(p.rows[0]), own = f.includes('title') || p.rows[0].some((x) => clean(x) === 'naam') ? '' : p.rows[0].find((x, i) => x && !f[i]);
    p.name ||= (own ?? '').replace(/\s+/g, ' ').slice(0, 60);
    p.read = readTables(p.rows, p.name, true);
  }
  // Zonder namen: loopt de tijd rechts gewoon door, dan is het één lijst.
  const starts = parts.map((p) => p.read.rows.map((r) => times(r[1])[0]).filter((x) => x != null));
  const on = starts.every((x, i) => !i || !x.length || !starts[i - 1].length || x[0] >= Math.max(...starts[i - 1]));
  const used = {};
  parts.forEach((p, i) => {
    if (!p.name && !(on && parts.every((x) => !x.name))) { p.name = `Tabel ${i + 1}`; for (const r of p.read.rows) r[0] ||= p.name; }
    for (const n of new Set(p.read.rows.map((r) => r[0]))) (used[n.toLowerCase()] ??= new Set()).add(i);
  });
  // Dezelfde tussenkop in twee tabellen: naam van de tabel ervoor.
  for (const p of parts) for (const r of p.read.rows) if (r[0] && p.name && r[0] !== p.name && used[r[0].toLowerCase()].size > 1) r[0] = `${p.name}: ${r[0]}`.slice(0, 60);
  return { rows: byTime(parts.flatMap((p) => p.read.rows)), tables: parts.reduce((a, p) => a + p.read.tables, 0), timed: parts.some((p) => p.read.timed) };
}

/** Alle regels van een blad, ook met meerdere tabellen onder of naast elkaar. */
function readSheet(rows, gaps = blanks.get(rows) ?? new Set(), part = false) {
  const join = (list) => ({ rows: list.flatMap((x) => x.rows), tables: list.reduce((a, x) => a + x.tables, 0), timed: list.some((x) => x.timed) });
  for (let n = 0; n < rows.length; n++) {
    const cuts = cutsIn(rows, n, gaps);
    if (!cuts.length) continue;
    const { at, names } = namesAbove(rows, n, cuts), out = [];
    // Tot aan een volgende tabel die niet in één strook past.
    let end = rows.length;
    for (let j = n + 1; j < rows.length; j++) {
      const r = rows[j], f = known(r).filter(Boolean);
      if (!noTimes(r) || new Set(f).size < 2 || !f.some(isTimed) || slices(r, cuts).filter((x) => x.some(Boolean)).length < 2) continue;
      if (String(cutsIn(rows, j, gaps)) === String(cuts)) continue;
      end = j;
      break;
    }
    const below = end < rows.length ? namesAbove(rows, end, cutsIn(rows, end, gaps)).at : end;
    if (at > 0) { const top = readSheet(rows.slice(0, at), gaps, true); if (top.timed) out.push(top); }
    const body = rows.slice(n, below).map((r) => slices(r, cuts));
    out.push(sideBySide(names.map((name, i) => ({ name, rows: body.map((r) => r[i]) }))));
    if (below < rows.length) out.push(readSheet(rows.slice(below), gaps, true));
    return join(out);
  }
  // Naast elkaar, maar de ene tabel begint lager dan de andere.
  for (const c of gaps) {
    const parts = [rows.map((r) => r.slice(0, c)), rows.map((r) => r.slice(c))], heads = parts.map(findHeader);
    if (heads.includes(-1) || heads[0] === heads[1] || !twoTables(parts[0][heads[0]], parts[1][heads[1]], true)) continue;
    return sideBySide(parts.map((p, i) => ({ name: namesAbove(p, heads[i], []).names[0], rows: p.slice(heads[i]) })));
  }
  // Boven of onder tabellen die naast elkaar staan: dan telt de naam erboven.
  const h = part ? findHeader(rows) : -1;
  return h < 0 ? readTables(rows) : readTables(rows.slice(h), namesAbove(rows, h, []).names[0], true);
}

/** Tabellen onder elkaar. [name]: naam van de tabel; [top]: de eerste rij is de kopjesrij. */
function readTables(rows, name = '', top = false) {
  const first = top ? 0 : findHeader(rows);
  const heads = rows.flatMap((r, i) => {
    if (i === first) return [i];
    const f = r.filter(Boolean).map(fieldOf);
    return first >= 0 && new Set(f.filter(Boolean)).size > 1 && f.some(isTimed) && !r.some((x) => times(x).length) ? [i] : [];
  });
  const tables = heads.length ? heads.map((x, i) => [x, heads[i + 1] ?? rows.length]) : [[-1, rows.length]];
  const out = [];
  let head = name, any = false;
  const title = nameIn;
  // Titel van het hele blad telt niet, de naam boven een tabel wel.
  if (tables.length > 1) for (const r of rows.slice(0, heads[0])) head = title(r) || head;
  for (const [h, end] of tables) {
    const part = rows.slice(Math.max(0, h), end), map = guessColumns(part, h < 0 ? -1 : 0), body = part.slice(h < 0 ? 0 : 1).filter((r) => r.some(Boolean));
    const get = (r, f) => map.flatMap((m, c) => (m === f && r[c] ? [r[c]] : [])).join('\n'), sec = fillDown(body.map((r) => get(r, 'sec')));
    const clock = (r) => times(get(r, 'start')).length || times(get(r, 'end')).length || span(get(r, 'dur')) != null;
    const has = body.some(clock);
    any ||= has;
    body.forEach((r, i) => {
      if (has && title(r) && map.length > 1) { head = title(r); return; }
      out.push([sec[i] || head, get(r, 'start'), get(r, 'end'), get(r, 'dur'), get(r, 'title'), get(r, 'speaker'), get(r, 'note')]);
    });
  }
  return { rows: out, tables: tables.length, timed: any };
}

/** Wat er op de bladen staat: use = doet standaard mee, join = samen inlezen ligt voor de hand. */
export function overview(sheets) {
  const all = sheets.map((x) => readSheet(x.rows));
  const use = all.map((x, i) => x.timed || (BACK.test(sheets[i].name) || STAGE.test(sheets[i].name)));
  // Een blad per dag is niet één show.
  const days = sheets.filter((x, i) => use[i] && /\b(dag|day)\b|\d{1,2}[-/. ](\d{1,2}|jan|feb|m(aa)?rt|apr|mei|jun|jul|aug|sep|okt|nov|dec)|(maan|dins|woens|donder|vrij|zater|zon)dag/i.test(x.name)).length;
  return { use, join: days < 2 && (use.filter(Boolean).length > 1 || (sheets.length === 1 && all[0].tables > 1)), many: sheets.length > 1 || all[0].tables > 1 };
}

/** Bladen (nummers in [pick]) samen als één tabel. Een blad is een onderdeel, behalve als er al onderdelen in staan. */
export function combine(sheets, pick) {
  const parts = sheets.map((x, i) => ({ name: /^(blad|sheet|tabelle|werkblad) ?\d*$/i.test(x.name.trim()) || sheets.length === 1 ? '' : x.name.trim(), rows: pick.has(i) ? readSheet(x.rows).rows : [] }));
  const seen = {};
  parts.forEach((p, i) => { for (const n of new Set(p.rows.map((r) => r[0]).filter(Boolean))) (seen[n.toLowerCase()] ??= new Set()).add(i); });
  const rows = parts.flatMap((p) => p.rows.map(([sec, ...x]) => [!sec ? p.name : seen[sec.toLowerCase()].size > 1 && p.name && p.name.toLowerCase() !== sec.toLowerCase() ? `${p.name}: ${sec}` : sec, ...x]));
  const head = ['Groep', 'Begintijd', 'Eindtijd', 'Duur', 'Titel', 'Wie', 'Notitie'], keep = head.map((_, c) => c === 4 || rows.some((r) => r[c]));
  return [head, ...rows].map((r) => r.filter((_, c) => keep[c]));
}

/** Onderdelen die tegelijk lopen met een eerder onderdeel: er is maar één klok. */
function parallel(items, names) {
  const at = (x) => ((x.start % DAY) + DAY) % DAY, keep = [], out = [];
  for (const n of [...names].sort((a, b) => STAGE.test(b) - STAGE.test(a))) {
    const mine = items.filter((x) => x.sec === n && x.start != null);
    const end = (x) => at(x) + (x.dur || 1800), hit = (x) => keep.some((y) => at(x) < end(y) && at(y) < end(x)); // zonder duur: half uur
    if (mine.length && mine.filter(hit).length > mine.length / 2) out.push(n); else keep.push(...mine);
  }
  return out;
}

/** Onderdelen die beter punten kunnen worden dan timers (opbouw, beursvloer, tweede zaal). */
export function suggestPoints(list) {
  const items = list.filter((x) => x.kind === 'item'), names = sections(items);
  if (names.length < 2) return [];
  const stage = names.some((n) => STAGE.test(n) && !BACK.test(n));
  const out = names.filter((n) => {
    if (BACK.test(n)) return true;
    if (!stage || STAGE.test(n)) return false;
    const mine = items.filter((x) => x.sec === n);
    return mine.filter((x) => x.how === 'begin en eind' || x.how === 'duur').length < mine.length / 2;
  });
  const rest = names.filter((n) => !out.includes(n));
  return rest.length ? [...out, ...parallel(items, rest)] : [];
}

/** Hoe "1:30" in de duurkolom bedoeld is, of null als dat niet speelt. */
export function guessPair(rows, header, map) {
  const c = map.indexOf('dur');
  if (c < 0) return null;
  const v = rows.slice(header + 1).map((r) => PAIR.exec(r[c] ?? '')).filter(Boolean).map((m) => +m[1] * 60 + +m[2]).sort((a, b) => a - b);
  if (!v.length) return null;
  // Als min:sec zou de helft korter dan vijf minuten duren: dan uren:minuten.
  return v[Math.floor(v.length / 2)] < 300 ? 'hm' : 'ms';
}

// ---------- Draaiboek uitrekenen ----------
const DAY = 86400;
export const hm = (sec) => { const s = ((sec % DAY) + DAY) % DAY; return `${two(Math.floor(s / 3600))}:${two(Math.floor(s / 60) % 60)}`; };

/**
 * Rijen naar regels van het draaiboek. Elke regel: {row, kind, title, speaker, note, sec, start, dur, how, warn}
 * - row: volgnummer van de rij; fix: {row: seconden} zelf ingevuld, off: weggelaten rijen
 * - kind 'item' (met klok), 'todo' (punt om af te vinken), 'gap' (toegevoegde
 *   wissel), 'head' (tussenkop, begint een onderdeel) of 'off'
 * - sec: naam van het onderdeel; points: onderdelen die geen klok krijgen
 * - start in seconden (telt door na middernacht) of null, dur in seconden of null
 * - free: lege tijd ervoor die niet is opgevuld; clash: overlapt met het vorige
 * - how: waar de duur vandaan komt; warn: wat niet klopt
 */
export function build(rows, header, map, { pair = 'ms', gaps = true, fix = {}, off = new Set(), points = new Set() } = {}) {
  const cols = (f) => map.flatMap((m, c) => (m === f ? [c] : []));
  const [cs, ce, cd, ct, cp, cg] = ['start', 'end', 'dur', 'title', 'speaker', 'sec'].map((f) => cols(f)[0]), cn = cols('note');
  const cut = (s, n) => (s ?? '').replace(/[ \t]+/g, ' ').trim().slice(0, n), one = (s, n, j = ' ') => cut(s, n).replace(/\s*\n\s*/g, j);
  const body = rows.slice(header + 1).filter((r) => map.some((m, c) => m !== 'skip' && r[c]));
  const list = body.map((r, row) => {
    const a = cs == null ? [] : times(r[cs]), b = ce == null ? [] : times(r[ce]);
    return {
      row, kind: 'item', title: one(r[ct], 120), speaker: one(r[cp], 80, ', '), note: cut(cn.map((c) => r[c]).filter(Boolean).join('\n'), 500), sec: one(r[cg], 60),
      start: a[0] ?? null, end: b[0] ?? a[1] ?? null, given: cd == null ? null : span(r[cd], pair), dur: null, how: '', warn: '', free: 0, clash: false,
    };
  });
  if (cg != null) fillDown(list.map((x) => x.sec)).forEach((v, i) => { list[i].sec = v; });
  const timed = (x) => x.start != null || x.end != null || x.given != null, any = list.some(timed);
  let head = '';
  for (const x of list) {
    const cells = body[x.row].filter(Boolean);
    // Tussenkop ("Ochtendprogramma"): één gevulde cel tussen rijen met tijden.
    if (any && !timed(x) && cells.length === 1 && cg == null && fix[x.row] == null) {
      x.kind = 'head';
      if (!off.has(x.row)) head = x.sec = one(cells[0], 60);
      x.title = one(cells[0], 60);
      if (off.has(x.row)) x.kind = 'off';
      continue;
    }
    if (cg == null) x.sec = head;
    if (!x.title) x.title = one(cells.find((v) => !times(v).length && /[a-z]{2}/i.test(v)), 120);
    if (fix[x.row] != null) Object.assign(x, { given: fix[x.row], end: null, fixed: true });
    if (off.has(x.row)) x.kind = 'off';
    else if (!timed(x) || (points.has(x.sec) && !x.fixed)) x.kind = 'todo';
  }
  const items = list.filter((x) => x.kind === 'item');

  // Doortellen na middernacht.
  let last = null;
  for (const x of items) {
    if (x.start == null) continue;
    if (last != null) while (x.start < last - DAY / 4) x.start += DAY;
    last = x.start;
  }
  let clock = null;
  items.forEach((x, i) => {
    const follow = items[i + 1];
    if (x.start == null && clock != null) x.start = clock;
    if (x.start != null && x.end != null) {
      const d = (((x.end - x.start) % DAY) + DAY) % DAY;
      if (!d) x.warn = 'Begin en eind zijn gelijk';
      else if (d > DAY / 2) x.warn = 'Eindtijd ligt vóór de begintijd';
      else { x.dur = d; x.how = 'begin en eind'; if (x.given && Math.abs(x.given - d) >= 60) x.warn = `Duur in het bestand is ${Math.round(x.given / 60)} min`; }
    } else if (x.given) { x.dur = x.given; x.how = x.fixed ? 'zelf ingevuld' : 'duur'; } else if (x.start != null && follow?.start != null && follow.start > x.start && (follow.sec === x.sec || follow.start - x.start <= DAY / 2)) { x.dur = follow.start - x.start; x.how = 'tot het volgende'; }
    if (x.dur == null && !x.warn) x.warn = 'Geen duur gevonden';
    if (clock != null && x.start < clock - 59) { x.warn ||= `Overlapt ${Math.round((clock - x.start) / 60)} min met het vorige`; x.clash = true; }
    if (clock != null && x.start - clock >= 60) x.free = x.start - clock;
    clock = x.start != null && x.dur != null ? x.start + x.dur : null;
  });

  const out = [];
  for (const { end: _, given: __, fixed: ___, ...x } of list) {
    if (gaps && x.free) {
      out.push({ kind: 'gap', title: 'Wissel', speaker: '', note: '', sec: x.sec, start: x.start - x.free, dur: x.free, how: 'gat in het draaiboek', warn: '', free: 0, clash: false });
      x.free = 0;
    }
    out.push(x);
  }
  return out;
}

/** Namen van de onderdelen, in volgorde; '' voor regels zonder. */
export const sections = (list) => [...new Set(list.filter((x) => x.kind !== 'off' && x.kind !== 'head').map((x) => x.sec))];
