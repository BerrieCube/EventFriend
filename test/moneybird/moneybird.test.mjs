import { afterEach, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { start } from './hulp.mjs';

// Alle namen en bedragen zijn verzonnen.
let x;
beforeEach(async () => { x = await start(); });
afterEach(() => x.stop());

const call = async (body, who = 'test@example.com') => {
  const r = await real(x.url, { method: 'POST', headers: { ...(who ? { authorization: `Bearer ${who}` } : {}), apikey: 'openbaar' }, body: JSON.stringify({ administratie: x.mb.admin, ...body }) });
  return { status: r.status, ...(await r.json()) };
};
const real = globalThis.fetch;
const draft = (extra = {}) => ({
  actie: 'concept', nummer: '6f1c3c1e-9a4b-4d7a-8f2e-2b9d1f0c5a7e', contact: '507773494784690098', kenmerk: '2026-000412', omzet: '800000000000000001',
  regels: [
    { tekst: 'Werkzaamheden, per dag', aantal: 100, prijs: 30000, btw: '900000000000000021' },
    { tekst: 'Kilometers, per km', aantal: 8450, prijs: 25, btw: '900000000000000021' },
    { tekst: 'Korting', aantal: 100, prijs: -1050, btw: '900000000000000021' },
  ],
  ...extra,
});

test('status: naam van de administratie, en wat er ontbreekt', async () => {
  assert.deepEqual(await call({ actie: 'status' }), { status: 200, klaar: true, administratie: { id: x.mb.admin, naam: 'Testadministratie' } });
  x.vars.MONEYBIRD_TOKEN = ''; x.mb.log.length = 0;
  assert.deepEqual(await call({ actie: 'status' }), { status: 200, klaar: false, ontbreekt: ['MONEYBIRD_TOKEN'] });
  assert.equal((await call(draft())).uitkomst, 'niets');
  assert.deepEqual(x.mb.log, [], 'zonder sleutel geen verzoek naar Moneybird');
});

test('alleen de eigenaar komt erdoor', async () => {
  assert.equal((await call({ actie: 'contacten' }, null)).status, 401);
  assert.equal((await call({ actie: 'contacten' }, 'openbaar')).status, 401, 'openbare sleutel van het project');
  for (const actie of ['status', 'contacten', 'keuzes', 'concept']) assert.equal((await call({ ...draft(), actie }, 'ander@example.com')).status, 403);
  assert.deepEqual(x.mb.log, []);
  assert.equal((await call({ actie: 'contacten' }, 'TEST@example.com')).status, 200, 'hoofdletters maken niet uit');
});

test('de sleutel komt nooit in een antwoord, contacten alleen met naam en plaats', async () => {
  for (const b of [{ actie: 'status' }, { actie: 'contacten' }, { actie: 'keuzes' }, draft()]) {
    assert.ok(!JSON.stringify(await call(b)).includes(x.mb.token));
  }
  assert.deepEqual((await call({ actie: 'contacten', zoek: 'voorbeeld' })).contacten, [
    { id: '507773494784690098', naam: 'Voorbeeld Events B.V.', plaats: 'Utrecht' }, { id: '507773494784690099', naam: 'Sam Voorbeeld', plaats: '' }]);
  assert.deepEqual((await call({ actie: 'contacten', zoek: 'bestaat niet & zo' })).contacten, []);
});

test('keuzes: alleen binnenlandse btw voor verkoop en omzetcategorieën', async () => {
  const k = await call({ actie: 'keuzes' });
  assert.deepEqual(k.btw.map((b) => [b.naam, b.procent]), [['21% btw', 21], ['9% btw', 9], ['0% btw', 0], ['Btw verlegd', 0]]);
  assert.deepEqual(k.omzet, [{ id: '800000000000000001', naam: 'Omzet' }]);
});

test('concept: hele centen, volgorde en link', async () => {
  const r = await call(draft());
  // 300 + 21,125 → 21,13 − 10,50 = 310,63; btw 65,2323 → 65,23
  assert.deepEqual(r, { status: 200, id: '600000000000000001', link: `https://moneybird.com/${x.mb.admin}/sales_invoices/600000000000000001`, zonderBtw: '310.63', totaal: '375.86' });
  const v = x.mb.invoices[0];
  assert.deepEqual(v.details_attributes.map((d) => [d.amount, d.price, d.row_order]), [['1.00', '300.00', 0], ['84.50', '0.25', 1], ['1.00', '-10.50', 2]]);
  assert.equal(v.state, 'draft'); assert.equal(v.contact_id, '507773494784690098', 'groot nummer blijft heel');
  assert.deepEqual([...new Set(x.mb.log)], [`POST /api/v2/${x.mb.admin}/sales_invoices.json`]);
});

test('zelfde nummer: hooguit één factuur, ook na een weggevallen antwoord', async () => {
  x.mb.next.push('na');
  assert.equal((await call(draft())).uitkomst, 'onbekend');
  assert.equal(x.mb.invoices.length, 1);
  assert.equal((await call(draft())).id, '600000000000000001');
  const both = await Promise.all([call(draft()), call(draft())]);
  assert.deepEqual(both.map((b) => b.id), ['600000000000000001', '600000000000000001']);
  assert.equal(x.mb.invoices.length, 1);
  assert.equal((await call(draft({ kenmerk: 'anders' }))).uitkomst, 'nakijken', 'zelfde nummer, andere inhoud');
});

test('elke storing zegt eerlijk wat er bekend is', async () => {
  const cases = [
    ['weg', 'onbekend'],
    [{ status: 401 }, 'niets'], [{ status: 403 }, 'niets'], [{ status: 429 }, 'niets'],
    [{ status: 409, body: { symbolic: { request: 'idempotency_key_in_progress' } } }, 'onbekend'],
    [{ status: 409, body: { symbolic: { request: 'idempotency_key_outcome_unknown' } } }, 'nakijken'],
    [{ status: 422, body: { error: { contact: ['bestaat niet'] } } }, 'geweigerd'],
    [{ status: 402, body: { error: 'limiet' } }, 'geweigerd'], [{ status: 404 }, 'geweigerd'],
    [{ status: 503, headers: { 'Should-Retry': 'true' } }, 'niets'], [{ status: 500, headers: { 'Should-Retry': 'false' } }, 'nakijken'],
    [{ status: 502, body: '<html>' }, 'onbekend'],
    [{ status: 201, body: '<html>' }, 'onbekend'], [{ status: 201, body: {} }, 'onbekend'],
    [{ status: 301, headers: { Location: 'https://example.com/' } }, 'onbekend'],
  ];
  for (const [next, expected] of cases) {
    x.mb.next.push(next);
    const r = await call(draft());
    assert.equal(r.uitkomst, expected, JSON.stringify(next)); assert.ok(r.fout && r.status >= 400);
  }
  assert.equal(x.mb.invoices.length, 0);
});

test('vreemde invoer komt niet bij Moneybird', async () => {
  const line = draft().regels[0];
  for (const extra of [
    { nummer: 'x' }, { nummer: null }, { contact: 507773494784690098 }, { contact: '1/../../2' }, { regels: [] }, { regels: [null] }, { regels: Array(301).fill(line) },
    { regels: [{ ...line, prijs: 12.5 }] }, { regels: [{ ...line, prijs: '300' }] }, { regels: [{ ...line, aantal: NaN }] }, { regels: [{ ...line, btw: null }] },
    { regels: [{ ...line, tekst: 'x'.repeat(2001) }] }, { omzet: 'a' }, { kenmerk: 5 }, { actie: 'verwijderen' }, { actie: 'toString' }, { administratie: '999' },
  ]) {
    const r = await call(draft(extra));
    assert.ok(r.status >= 400, JSON.stringify(extra).slice(0, 80)); assert.equal(r.uitkomst, 'niets');
  }
  assert.deepEqual(x.mb.log, []);
});

test('onbekend contact: geen factuur, met uitleg', async () => {
  const r = await call(draft({ contact: '1' }));
  assert.equal(r.uitkomst, 'geweigerd'); assert.match(r.fout, /contact/);
  assert.equal(x.mb.invoices.length, 0);
});

test('verkeerd nummer van de administratie wordt herkend', async () => {
  x.vars.MONEYBIRD_ADMINISTRATIE = '5';
  assert.match((await call({ actie: 'status' })).fout, /hoort niet bij deze administratie/);
  x.vars.MONEYBIRD_ADMINISTRATIE = 'mijn bedrijf';
  assert.match((await call({ actie: 'status' })).fout, /alleen uit cijfers/);
});

test('versturen, wijzigen en verwijderen zit niet in de functie', () => {
  const code = readFileSync(new URL('../../supabase/functions/moneybird/index.ts', import.meta.url), 'utf8');
  assert.ok(!/PATCH|DELETE|PUT|send_invoice/.test(code));
});
