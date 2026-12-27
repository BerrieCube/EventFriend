import test from 'node:test';
import assert from 'node:assert/strict';
import { deflateRawSync } from 'node:zlib';
import { build, combine, decodeText, findHeader, guessColumns, guessPair, hm, overview, parseCsv, readFile, sections, span, suggestPoints, times } from '../import.js';

const H = 3600, M = 60;
/** Leest tekst en rekent uit met de voorgestelde kolommen. */
const auto = (text, opt = {}) => {
  const rows = parseCsv(text), head = findHeader(rows), map = guessColumns(rows, head);
  return { rows, head, map, list: build(rows, head, map, { pair: guessPair(rows, head, map) ?? 'ms', ...opt }) };
};
const short = (l) => l.map((x) => [x.title, x.start == null ? null : hm(x.start), x.dur == null ? null : x.dur / 60]);

test('csv: scheidingsteken, aanhalingstekens, regeleindes', () => {
  assert.deepEqual(parseCsv('\uFEFFa;b\r\n"x;1";"zeg ""hoi""\nnu"\r\n\r\n'), [['a', 'b'], ['x;1', 'zeg "hoi"\nnu']]);
  assert.deepEqual(parseCsv('sep=,\na,b;c\n1,2'), [['a', 'b;c'], ['1', '2']]);
  assert.deepEqual(parseCsv('a\tb, c\n1\t2'), [['a', 'b, c'], ['1', '2']]);
  assert.deepEqual(parseCsv('a,,b\n1,,2'), [['a', 'b'], ['1', '2']], 'lege kolom weg');
  assert.equal(decodeText(Uint8Array.from([0x43, 0x61, 0x66, 0xe9])), 'Café');
});

test('kloktijden', () => {
  const t = (s) => times(s).map(hm);
  assert.deepEqual(t('09:30'), ['09:30']);
  assert.deepEqual([t('9.30'), t('9u30'), t('9:30 uur'), t('9 uur'), t('09:30:00')].flat(), ['09:30', '09:30', '09:30', '09:00', '09:30']);
  assert.deepEqual(t('09:30 - 10:15'), ['09:30', '10:15']);
  assert.deepEqual(t('9.30–10.15u'), ['09:30', '10:15']);
  assert.deepEqual([t('1:30 PM'), t('12:05 am')].flat(), ['13:30', '00:05']);
  assert.deepEqual([t('26-12-2026 14:00'), t('2026-12-26T14:00')].flat(), ['14:00', '14:00']);
  assert.deepEqual(t('0.395833333'), ['09:30']);
  assert.deepEqual([t('26.12.2026'), t('Keynote'), t('12'), t('25:00'), t('')].flat(), []);
});

test('duur', () => {
  for (const [s, v] of [['20', 20 * M], ['20 min', 20 * M], ["20'", 20 * M], ['1u30', 90 * M], ['1u 30m', 90 * M], ['1,5 uur', 90 * M], ['90 sec', 90], ['0:05:30', 330], ['12:30', 750], ['', null], ['lang', null], ['1:75', null]]) {
    assert.equal(span(s), v, s);
  }
  assert.equal(span('1:30', 'hm'), 90 * M);
});

test('begin- en eindtijd: duur, gat en rij zonder tijd', () => {
  const { map, head, list } = auto(`Congres Techniek;;;;
Van;Tot;Onderdeel;Wie;Techniek
Ochtendprogramma;;;;
09:30;09:40;Opening;Dagvoorzitter;Handheld 1
09:40;10:10;Keynote;Anna;Headset
10:15;10:45;Panel;4 sprekers;`);
  assert.equal(head, 1);
  assert.deepEqual(map, ['start', 'end', 'title', 'speaker', 'note']);
  assert.deepEqual([list[0].kind, list[0].title], ['head', 'Ochtendprogramma']);
  assert.equal(list.slice(1).every((x) => x.sec === 'Ochtendprogramma'), true, 'kop wordt onderdeel');
  assert.deepEqual(short(list.slice(1)), [['Opening', '09:30', 10], ['Keynote', '09:40', 30], ['Wissel', '10:10', 5], ['Panel', '10:15', 30]]);
  assert.equal(list.some((x) => x.warn), false);
  const zonder = auto('Van;Tot;Onderdeel\n9:00;9:10;A\n9:20;9:30;B', { gaps: false });
  assert.equal(zonder.list.length, 2);
});

test('alleen begintijden, ook over middernacht', () => {
  const { list } = auto('Tijd,Act\n22:30,Band A\n23:45,Ombouw\n00:15,DJ\n02:00,Einde');
  assert.deepEqual(short(list), [['Band A', '22:30', 75], ['Ombouw', '23:45', 30], ['DJ', '00:15', 105], ['Einde', '02:00', null]]);
  assert.equal(list[3].warn, 'Geen duur gevonden');
});

test('van-tot in één kolom', () => {
  assert.deepEqual(short(auto('Tijd;Programma\n09:00 - 09:20;Inloop\n09.20-10.00;Start').list), [['Inloop', '09:00', 20], ['Start', '09:20', 40]]);
});

test('alleen duur, en uren:minuten of min:sec', () => {
  const a = auto('Titel;Duur\nA;10\nB;5 min').list;
  assert.deepEqual(short(a), [['A', null, 10], ['B', null, 5]]);
  assert.deepEqual(short(auto('Titel;Duur\nA;0:20\nB;1:30').list), [['A', null, 20], ['B', null, 90]]);
  assert.deepEqual(short(auto('Titel;Duur\nA;10:00\nB;07:30').list), [['A', null, 10], ['B', null, 7.5]]);
});

test('begintijd en duur', () => {
  const { list } = auto('Start;Duur;Titel\n10:00;20;A\n10:20;15;B\n;5;C');
  assert.deepEqual(short(list), [['A', '10:00', 20], ['B', '10:20', 15], ['C', '10:35', 5]]);
});

test('wat niet klopt wordt gemeld, niet aangepast', () => {
  const { list } = auto('Van;Tot;Titel;Duur\n10:00;10:30;A;30\n10:20;10:40;B;20\n10:40;10:40;C;\n11:00;10:30;D;\n11:30;12:00;E;45');
  const item = (t) => list.find((x) => x.title === t);
  assert.match(item('B').warn, /Overlapt 10 min/);
  assert.equal(item('B').dur, 20 * M);
  assert.match(item('C').warn, /gelijk/);
  assert.match(item('D').warn, /vóór/);
  assert.match(item('E').warn, /45 min/);
  assert.equal(item('A').warn, '');
});

test('zelf invullen en weglaten', () => {
  const rows = parseCsv('Tijd;Titel;Wie\n10:00;A;\n;Lampen richten;Licht\n10:30;B;'), map = ['start', 'title', 'speaker'];
  let l = build(rows, 0, map);
  assert.deepEqual(l.map((x) => x.kind), ['item', 'todo', 'item'], 'zonder tijd is het een punt');
  l = build(rows, 0, map, { fix: { 1: 300, 2: 600 }, off: new Set([0]) });
  assert.deepEqual(l.filter((x) => x.kind === 'item').map((x) => [x.title, x.dur, x.how]), [['Lampen richten', 300, 'zelf ingevuld'], ['B', 600, 'zelf ingevuld']]);
});

test('zonder kopjes en zonder tijden', () => {
  assert.deepEqual(auto('09:00;09:30;Opening van de dag\n09:30;10:00;Keynote').map, ['start', 'end', 'title']);
  assert.deepEqual(auto('Opening\nKeynote').list.map((x) => [x.title, x.kind, x.warn]), [['Opening', 'todo', ''], ['Keynote', 'todo', '']], 'een gewone lijst wordt een checklist');
});

test('lijst uit Cubelist: categorie wordt onderdeel', () => {
  const csv = `begintijd,eindtijd,naam,veld2,notitie,categorie
17:00,17:30,Zaal openen,Techniek,Sleutel bij portier,Voorbereiding
17:30,18:15,Geluidscheck,Jan,,Voorbereiding
20:00,20:10,Welkomstwoord,Presentator,Microfoon 2,Programma
,,Rookmachine aan,Licht,,Programma
20:10,20:45,Eerste act,Band,,Programma`;
  const { map, list } = auto(csv, { points: new Set(['Voorbereiding']) });
  assert.deepEqual(map, ['start', 'end', 'title', 'speaker', 'note', 'sec']);
  assert.deepEqual(list.map((x) => [x.kind, x.title, x.sec]), [['todo', 'Zaal openen', 'Voorbereiding'], ['todo', 'Geluidscheck', 'Voorbereiding'],
    ['item', 'Welkomstwoord', 'Programma'], ['todo', 'Rookmachine aan', 'Programma'], ['item', 'Eerste act', 'Programma']], 'geen wissel tussen voorbereiding en programma');
  assert.equal(hm(list[0].start), '17:00');
  assert.deepEqual(sections(list), ['Voorbereiding', 'Programma']);
  assert.ok(auto(csv).list.some((x) => x.kind === 'gap'), 'met klok op alles wel');
});

test('gat niet opvullen en overlap worden onthouden', () => {
  const { list } = auto('Van;Tot;Titel\n10:00;10:30;A\n10:40;11:00;B\n10:50;11:10;C', { gaps: false });
  assert.deepEqual(list.map((x) => [x.free, x.clash]), [[0, false], [600, false], [0, true]]);
});

/** Klein xlsx-bestand maken: zip met gecomprimeerde onderdelen. */
function xlsx(files) {
  const parts = [], dir = [];
  let at = 0;
  for (const [name, text] of Object.entries(files)) {
    const n = Buffer.from(name), raw = Buffer.from(text), data = deflateRawSync(raw), h = Buffer.alloc(30), d = Buffer.alloc(46);
    h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(8, 8); h.writeUInt16LE(n.length, 26);
    d.writeUInt32LE(0x02014b50, 0); d.writeUInt16LE(8, 10); d.writeUInt32LE(data.length, 20); d.writeUInt32LE(raw.length, 24); d.writeUInt16LE(n.length, 28); d.writeUInt32LE(at, 42);
    parts.push(h, n, data); dir.push(d, n); at += 30 + n.length + data.length;
  }
  const size = dir.reduce((a, b) => a + b.length, 0), e = Buffer.alloc(22), k = Object.keys(files).length;
  e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(k, 8); e.writeUInt16LE(k, 10); e.writeUInt32LE(size, 12); e.writeUInt32LE(at, 16);
  return new Uint8Array(Buffer.concat([...parts, ...dir, e]));
}

test('excel: tijden, datums, gedeelde tekst, bladen en lege cellen', async () => {
  const ws = (rows) => `<worksheet xmlns="x"><sheetData>${rows}</sheetData></worksheet>`;
  const f = xlsx({
    'xl/workbook.xml': '<workbook><sheets><sheet name="Dag 1 &amp; 2" sheetId="1" r:id="rId1"/><sheet name="Geheim" sheetId="2" state="hidden" r:id="rId2"/><sheet name="Leeg" sheetId="3" r:id="rId3"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="rId1" Type="t" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="/xl/worksheets/sheet2.xml"/><Relationship Id="rId3" Target="worksheets/sheet3.xml"/></Relationships>',
    'xl/sharedStrings.xml': '<sst><si><t>Van</t></si><si><t>Titel</t></si><si><r><t>Key</t></r><r><t xml:space="preserve">note &lt;1&gt;</t></r></si><si><t>Duur</t></si><si><t>Datum</t></si></sst>',
    'xl/styles.xml': '<styleSheet><numFmts><numFmt numFmtId="164" formatCode="hh:mm;@"/><numFmt numFmtId="165" formatCode="[h]:mm"/><numFmt numFmtId="166" formatCode="dd/mm/yyyy\\ hh:mm"/><numFmt numFmtId="167" formatCode="&quot;Dag&quot; 0"/></numFmts><cellStyleXfs><xf numFmtId="20"/></cellStyleXfs><cellXfs><xf numFmtId="0"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="166"/><xf numFmtId="14"/><xf numFmtId="167"/></cellXfs></styleSheet>',
    'xl/worksheets/sheet1.xml': ws('<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c><c r="D1" t="s"><v>3</v></c><c r="E1" t="s"><v>4</v></c></row><row r="2"/><row r="3"><c r="A3" s="1"><v>0.39583333333333331</v></c><c r="B3" s="1"/><c r="C3" t="s"><v>2</v></c><c r="D3" s="2"><v>1.0416666666666667</v></c><c r="E3" s="4"><v>46382</v></c></row><row r="4"><c r="A4" s="3"><v>46382.416666666664</v></c><c r="C4" t="inlineStr"><is><t>Panel</t></is></c><c r="D4" s="5"><v>20</v></c></row>'),
    'xl/worksheets/sheet2.xml': ws('<row r="1"><c r="A1"><v>1</v></c></row>'), 'xl/worksheets/sheet3.xml': ws(''),
  });
  const sheets = await readFile('a.xlsx', f);
  assert.deepEqual(sheets.map((s) => s.name), ['Dag 1 & 2']);
  assert.deepEqual(sheets[0].rows, [['Van', 'Titel', 'Duur', 'Datum'], ['', '', '', ''], ['09:30', 'Keynote <1>', '25:00', '26-12-2026'], ['26-12-2026 10:00', 'Panel', '20', '']]);
});

test('andere bestanden geven een duidelijke melding', async () => {
  await assert.rejects(readFile('a.xls', Uint8Array.from([0xd0, 0xcf, 0x11])), /\.xlsx/);
  await assert.rejects(readFile('a.pdf', Uint8Array.from([0x25, 0x50])), /plak/);
  await assert.rejects(readFile('a.docx', xlsx({ 'word/document.xml': '<a/>' })), /geen Excel/);
  await assert.rejects(readFile('a.xlsx', Uint8Array.from([0x50, 0x4b, 3, 4])), /beschadigd/);
});

const sheet = (name, text) => ({ name, rows: parseCsv(text) });
const joined = (sheets) => {
  const o = overview(sheets), rows = combine(sheets, new Set(o.use.flatMap((x, i) => (x ? [i] : [])))), map = guessColumns(rows, 0);
  const all = build(rows, 0, map, { pair: 'ms' }), points = new Set(suggestPoints(all));
  return { o, rows, points: [...points], list: build(rows, 0, map, { points }) };
};
const brief = (l) => l.map((x) => [x.kind, x.sec, x.title, x.start == null ? '' : hm(x.start)].join('|'));

test('kolom Onderdeel is de groep als er ook namen zijn', () => {
  const m = (t) => auto(t).map;
  assert.deepEqual(m('Onderdeel;Begintijd;Eindtijd;Naam;Wie\nOpbouw;07:00;;Lossen;Crew\nOpbouw;08:00;;Truss;Licht\nProgramma;13:00;13:10;Opening;Anna\nProgramma;13:10;13:40;Keynote;Bob'), ['sec', 'start', 'end', 'title', 'speaker']);
  assert.deepEqual(m('Onderdeel;Tijd;Activiteit\nOpbouw;07:00;Lossen\n;08:00;Truss\nProgramma;13:00;Opening\n;13:10;Keynote'), ['sec', 'start', 'title'], 'samengevoegde cellen');
  assert.deepEqual(auto('Onderdeel;Tijd;Activiteit\nOpbouw;07:00;Lossen\n;08:00;Truss\nProgramma;13:00;Opening\n;13:10;Keynote').list.filter((x) => x.kind === 'item').map((x) => x.sec), ['Opbouw', 'Opbouw', 'Programma', 'Programma']);
  assert.deepEqual(m('Tijd;Onderdeel;Naam\n09:00;Opening;Anna\n09:10;Keynote;Bob\n09:40;Panel;Cor'), ['start', 'title', 'speaker'], 'zoals het was');
  assert.deepEqual(m('Tijd;Onderdeel;Naam\n09:00;Keynote;Anna\n09:10;Keynote;Bob\n09:40;Keynote;Cor'), ['start', 'title', 'speaker'], 'steeds dezelfde titel');
});

test('elk tabblad wordt een onderdeel, ook met andere kolommen', () => {
  const { o, points, list } = joined([
    sheet('Programma', 'Congres 2027;;;\nVan;Tot;Wat;Spreker\n13:00;13:10;Opening;Anna\n13:10;13:40;Keynote;Bob\n;;Stoelen weg;Crew'),
    sheet('Beursvloer', 'Wat;Tijd\nBeurs open;12:00\nDemo stand 12;14:15'),
    sheet('Opbouw', 'Tijd;Taak;Wie\n07:00;Lossen;Crew\n08:00;Truss;Licht'),
    sheet('Contact', 'Naam;Telefoon\nAnna;0612345678\nBob;0687654321')]);
  assert.deepEqual(o, { use: [true, true, true, false], join: true, many: true });
  assert.deepEqual(points, ['Beursvloer', 'Opbouw']);
  assert.deepEqual(brief(list), ['item|Programma|Opening|13:00', 'item|Programma|Keynote|13:10', 'todo|Programma|Stoelen weg|', 'todo|Beursvloer|Beurs open|12:00', 'todo|Beursvloer|Demo stand 12|14:15', 'todo|Opbouw|Lossen|07:00', 'todo|Opbouw|Truss|08:00']);
});

test('meerdere tabellen met eigen kopjes op één blad', () => {
  const { o, points, list } = joined([sheet('Blad1', `Callsheet congres;;;
Opbouw;;;
Tijd;Wat;Wie;
07:00;Lossen;Crew;
08:00;Truss;Licht;
Programma;;;
Van;Tot;Titel;Spreker
13:00;13:10;Opening;Anna
13:10;13:40;Keynote;Bob
Afbouw;;;
Tijd;Wat;Wie;
17:00;Podium leeg;Crew;`)]);
  assert.equal(o.join, true);
  assert.deepEqual(points, ['Opbouw', 'Afbouw']);
  assert.deepEqual(brief(list), ['todo|Opbouw|Lossen|07:00', 'todo|Opbouw|Truss|08:00', 'item|Programma|Opening|13:00', 'item|Programma|Keynote|13:10', 'todo|Afbouw|Podium leeg|17:00']);
});

test('een blad per dag wordt niet samengevoegd, dubbele namen krijgen het blad erbij', () => {
  const day = 'Tijd;Wat\nOchtend;\n09:00;A\n10:00;B\nMiddag;\n13:00;C\n14:00;D';
  const days = [sheet('Dag 1', day), sheet('Dag 2', day)];
  assert.equal(overview(days).join, false);
  assert.deepEqual([...new Set(combine(days, new Set([0, 1])).slice(1).map((r) => r[0]))], ['Dag 1: Ochtend', 'Dag 1: Middag', 'Dag 2: Ochtend', 'Dag 2: Middag']);
  assert.equal(overview([sheet('Blad1', 'Tijd;Wat\n09:00;A\n10:00;B')]).join, false, 'gewoon draaiboek blijft zoals het was');
  assert.deepEqual(suggestPoints(auto('Tijd;Wat\nOchtend;\n09:00;A\n10:00;B\nMiddag;\n13:00;C\n14:00;D').list), [], 'ochtend en middag houden allebei een klok');
});

const side = (text) => joined([sheet('Blad1', text)]);

test('twee tabellen naast elkaar, elk een eigen onderdeel', () => {
  const { o, points, list } = side(`Callsheet congres;;;;;;;
;;;;;;;
Opbouw;;;;Programma;;;
Tijd;Wat;Wie;;Van;Tot;Titel;Spreker
07:00;Lossen;Crew;;13:00;13:10;Opening;Anna
08:00;Truss;Licht;;13:10;13:40;Keynote;Bob
;;;;13:40;14:00;Panel;Cor`);
  assert.deepEqual(o, { use: [true], join: true, many: true });
  assert.deepEqual(points, ['Opbouw']);
  assert.deepEqual(brief(list), ['todo|Opbouw|Lossen|07:00', 'todo|Opbouw|Truss|08:00', 'item|Programma|Opening|13:00', 'item|Programma|Keynote|13:10', 'item|Programma|Panel|13:40']);
  assert.deepEqual(list.map((x) => x.speaker), ['Crew', 'Licht', 'Anna', 'Bob', 'Cor']);
});

test('twee zalen tegelijk: één krijgt de klok, de andere wordt punten', () => {
  const rooms = ['item|Zaal A|Opening|09:00', 'item|Zaal A|Keynote|09:30', 'todo|Zaal B|Workshop|09:00', 'todo|Zaal B|Demo|09:45'];
  const a = side('Tijd;Zaal A;;Tijd;Zaal B\n09:00;Opening;;09:00;Workshop\n09:30;Keynote;;09:45;Demo');
  assert.deepEqual(a.points, ['Zaal B']);
  assert.deepEqual(brief(a.list), rooms, 'naam van de zaal als kopje');
  assert.deepEqual(brief(side('Zaal A;;Zaal B;\nTijd;Wat;Tijd;Wat\n09:00;Opening;09:00;Workshop\n09:30;Keynote;09:45;Demo').list), rooms, 'zonder lege kolom ertussen');
  assert.deepEqual(suggestPoints(auto('Tijd;Wat;Categorie\n09:00;A;Zaal 1\n09:10;B;Zaal 2\n09:20;C;Zaal 1\n09:30;D;Zaal 2').list), [], 'om en om is niet tegelijk');
});

test('naast elkaar: zonder namen, kolommen in andere volgorde en samengevoegde kopjes', () => {
  const secs = (t) => [...new Set(side(t).rows.slice(1).map((r) => r[0]))];
  assert.equal(side('Tijd;Wat;;Tijd;Wat\n09:00;A;;13:00;C\n10:00;B;;14:00;D').rows[0][0], 'Begintijd', 'loopt door: geen onderdelen');
  assert.deepEqual(secs('Tijd;Wat;;Tijd;Wat\n09:00;A;;09:00;C\n10:00;B;;10:00;D'), ['Tabel 1', 'Tabel 2']);
  assert.deepEqual(brief(side('X1 links;;;X2 rechts;;\nTijd;Wat;;Wie;Tijd;Wat\n09:00;A;;Bob;13:00;C').list).length, 2);
  assert.equal(side('Links;;;Rechts;;\nTijd;Wat;;Wie;Tijd;Wat\n09:00;A;;Bob;13:00;C').list[1].speaker, 'Bob', 'kolom na de lege kolom hoort rechts');
  assert.deepEqual(side('Links;;;;Rechts;;;\nTijd;Wat;;Wie;Tijd;Wat;;Wie\n09:00;A;;Bob;13:00;C;;Cor').list.map((x) => x.speaker), ['Bob', 'Cor'], 'samengevoegd kopje');
  assert.deepEqual(secs('Links;;;Rechts;\nTijd;Wat;;Tijd;Wat\nOchtend;;;Ochtend;\n09:00;A;;09:00;C'), ['Links: Ochtend', 'Rechts: Ochtend']);
});

test('naast elkaar: lager begonnen, drie tabellen, lijstje zonder tijd en tabellen eronder', () => {
  assert.deepEqual(brief(side('Opbouw;;;;\nTijd;Wat;;;\n07:00;Lossen;;Programma;\n08:00;Truss;;Tijd;Titel\n09:00;Licht;;13:00;Opening\n;;;13:30;Keynote').list),
    ['todo|Opbouw|Lossen|07:00', 'todo|Opbouw|Truss|08:00', 'todo|Opbouw|Licht|09:00', 'item|Programma|Opening|13:00', 'item|Programma|Keynote|13:30']);
  assert.deepEqual([...new Set(side('Zaal 1;;;Zaal 2;;;Zaal 3;\nTijd;Wat;;Tijd;Wat;;Tijd;Wat\n09:00;x;;11:00;y;;13:00;z').list.map((x) => x.sec))], ['Zaal 1', 'Zaal 2', 'Zaal 3']);
  assert.deepEqual(brief(side('Programma;;;;Klussen;\nTijd;Wat;Wie;;Taak;Wie\n09:00;Opening;Anna;;Accu\'s laden;Bob').list), ['item|Programma|Opening|09:00', "todo|Klussen|Accu's laden|"]);
  const mix = side(`Opbouw;;;Programma;
Tijd;Wat;;Tijd;Wat
07:00;Lossen;;13:00;Opening
08:00;Truss;;13:30;Keynote
;;;;
Afbouw;;;;
Tijd;Wat;Wie;Notitie;
17:00;Podium leeg;Crew;Let op;`);
  assert.deepEqual([...new Set(mix.list.map((x) => x.sec))], ['Opbouw', 'Programma', 'Afbouw']);
  assert.equal(mix.list.at(-1).note, 'Let op');
});

test('naast elkaar: de afbouw onder de opbouw komt na het programma', () => {
  assert.deepEqual([...new Set(side('Opbouw;;;Programma;\nTijd;Wat;;Tijd;Wat\n07:00;Lossen;;13:00;Opening\n08:00;Truss;;13:30;Keynote\nAfbouw;;;;\nTijd;Wat;;;\n00:30;Laden;;;').list.map((x) => x.sec))], ['Opbouw', 'Programma', 'Afbouw']);
});

test('één tabel blijft één tabel, ook met lege of dubbele kolommen', () => {
  for (const t of ['Tijd;;Wat;;Wie\n09:00;;A;;Bob\n10:00;;B;;Cor', 'Tijd;Onderdeel;;Omschrijving;Wie\n09:00;A;;Lang;Bob\n10:00;B;;Kort;Cor', 'Van;Tot;Van;Tot;Titel\n09:00;10:00;09:05;10:05;A\n10:00;11:00;10:05;11:05;B',
    'Tijd;Wat;Licht;;Geluid;Video\n09:00;A;x;;y;z\n10:00;B;x;;y;z', 'Tijd;Onderdeel;;Duur;Omschrijving\n09:00;A;;10;x\n10:00;B;;10;y'])
    assert.deepEqual(overview([sheet('Blad1', t)]), { use: [true], join: false, many: false }, t);
});
