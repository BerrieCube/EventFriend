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

/** Even brede rijen, zonder lege kolommen en zonder lege rijen aan het eind. */
function tidy(rows) {
  while (rows.length && !rows.at(-1).some(Boolean)) rows.pop();
  const width = rows.reduce((a, r) => Math.max(a, r.length), 0);
  const keep = [...Array(width).keys()].filter((c) => rows.some((r) => r[c]));
  return rows.map((r) => keep.map((c) => r[c] ?? ''));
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
    } else if (x.given) { x.dur = x.given; x.how = x.fixed ? 'zelf ingevuld' : 'duur'; } else if (x.start != null && follow?.start != null && follow.start > x.start) { x.dur = follow.start - x.start; x.how = 'tot het volgende'; }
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
