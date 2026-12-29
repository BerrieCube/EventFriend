// Een apparaat met de echte ShowFriend (web_show/cloud.js), voor de tests van de
// reservekopie: node test/shows/apparaat.mjs http://127.0.0.1:poort
// Leest opdrachten van stdin, één JSON per regel, en antwoordt met één regel.
// Stopt als stdin dichtgaat. Alleen voor de nagemaakte database.
import readline from 'node:readline';
import { Account } from '../../web_show/account.js';
import { adopt, Cloud, toRecord } from '../../web_show/cloud.js';
import { act, change, newShow, newTimer, newTodo } from '../../web_show/core.js';
import { newKeys, packKeys, unpackKeys } from '../../web_show/net.js';

const base = process.argv[2];
if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(base)) throw new Error('Alleen op deze computer');
const live = { url: base.replace('http', 'ws') + '/realtime/v1/websocket', key: 'openbaar' };
const copy = (x) => JSON.parse(JSON.stringify(x));

function device() {
  const map = new Map(), shows = {}, metas = {};
  const storage = { getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, v), removeItem: (k) => map.delete(k) };
  const store = { all: () => copy(shows), get: (id) => shows[id] && copy(shows[id]), set: (id, x) => { shows[id] = copy({ ...shows[id], ...x }); }, remove: (id) => { delete shows[id]; } };
  const account = new Account(live, { storage, Channel: null, locks: null, pause: 1 });
  const make = async (state) => { const keys = await newKeys(); store.set(keys.id, { keys, master: true, offset: 0, state, used: 1 }); cloud.join(keys.id); return keys.id; };
  const cloud = new Cloud({
    account, store, meta: { get: (a) => copy(metas[a] ?? {}), set: (a, v) => { metas[a] = v; } },
    fork: (record) => make(adopt(newShow(), Date.now(), { ...record, name: record.name + ' (versie van)' })),
  });
  return { account, store, cloud, make };
}
const devices = {};
const edit = (d, id, fn) => { const x = d.store.get(id), now = Date.now(); d.store.set(id, { state: change(x.state, now, (c) => fn(c, now)) }); d.cloud.touch(id); };

const run = {
  async login({ on }) { const d = (devices[on] = device()); await d.account.signIn('test@example.com', 'proef'); return !!d.cloud.acc; },
  async make({ on, name, titles }) {
    const timers = [...titles.map((title) => newTimer({ title, note: 'notitie bij ' + title })), newTodo({ title: 'Punt', at: '11:00' })];
    const s = { ...newShow(name), begin: '13:00', date: '2027-03-18', timers, cur: timers[0].id };
    const id = await devices[on].make(s); await devices[on].cloud.run(); return id;
  },
  async add({ on, id, title }) { edit(devices[on], id, (c) => c.timers.push(newTimer({ title }))); return true; },
  async tick({ on, id }) { edit(devices[on], id, (c) => { c.timers.at(-1).done = true; }); return true; },
  /** Klok starten; [save]: ook de noodkopie naar het account. */
  async start({ on, id, save }) { const d = devices[on]; edit(d, id, act.start); if (save) await d.cloud.saveLive(id, d.store.get(id).state); return true; },
  async restart({ on, id }) { const d = devices[on]; edit(d, id, (c) => act.restart(c)); await d.cloud.saveLive(id, null); return true; },
  async remove({ on, id }) { devices[on].store.set(id, { del: true }); return true; },
  async sync({ on }) { await devices[on].cloud.run(); return devices[on].cloud.status; },
  async shows({ on }) {
    const out = {};
    for (const [id, x] of Object.entries(devices[on].store.all())) {
      const keys = await unpackKeys(packKeys(x.keys)); // tekent en controleert echt
      out[id] = { name: x.state.name, titles: x.state.timers.map((t) => t.title), begun: x.state.begun != null, pend: !!x.pend, dirty: !!x.dirty, link: keys.id === id, d: x.keys.d, db: x.db === undefined ? 'standaard' : x.db, record: toRecord(x.state) };
    }
    return out;
  },
};
for await (const line of readline.createInterface({ input: process.stdin })) {
  const { do: what, ...args } = JSON.parse(line);
  let out;
  try { out = { ok: await run[what](args) }; } catch (e) { out = { error: String(e?.stack ?? e) }; }
  console.log(JSON.stringify(out));
}
process.exit(0);
