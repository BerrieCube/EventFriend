import { act, change, clockText, cornerText, current, durText, face, newId, newShow, newTimer, parseDur, plan, running, settle } from './core.js';
import { live } from './config.js';
import { build, FIELDS, findHeader, guessColumns, guessPair, hm, parseCsv, readFile, span } from './import.js';
import { newKeys, packKeys, Room, unpackKeys } from './net.js';
import { qrSvg } from './qr.js';

// ---------- Hulpjes ----------
const app = document.getElementById('app');

/** Element maken; tekst gaat altijd als tekst, nooit als HTML. */
function h(tag, props = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k in el && k !== 'list') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat().filter((x) => x != null && x !== false));
  return el;
}
const ICONS = {
  play: 'M7 4l13 8-13 8z', pause: 'M8 5v14M16 5v14', next: 'M5 5l10 7-10 7zM19 5v14', prev: 'M19 5L9 12l10 7zM5 5v14',
  reset: 'M4 12a8 8 0 108-8 8 8 0 00-6 3M5 3v5h5', plus: 'M12 5v14M5 12h14', back: 'M19 12H5M11 6l-6 6 6 6',
  gear: 'M12 9a3 3 0 100 6 3 3 0 000-6zM12 3v3M12 18v3M3 12h3M18 12h3M6 6l2 2M16 16l2 2M18 6l-2 2M8 16l-2 2',
  share: 'M12 15V4M8 8l4-4 4 4M5 13v7h14v-7', screen: 'M3 5h18v11H3zM9 20h6M12 16v4', grip: 'M9 6h.01M15 6h.01M9 12h.01M15 12h.01M9 18h.01M15 18h.01',
  clock: 'M12 3a9 9 0 100 18 9 9 0 000-18zM12 7v5l3 2', send: 'M4 12l16-8-5 16-3-7z', full: 'M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5',
  file: 'M6 3h8l4 4v14H6zM14 3v4h4M12 11v6M9 14l3 3 3-3',
  copy: 'M9 9h11v11H9zM5 15H4V4h11v1', trash: 'M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13',
};
function icon(n) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('class', 'i'); s.setAttribute('aria-hidden', 'true');
  p.setAttribute('d', ICONS[n]); s.append(p);
  return s;
}
const btn = (label, onclick, { ic, cls = '', title, ...x } = {}) =>
  h('button', { type: 'button', className: cls, onclick, title, 'aria-label': title, ...x }, ic && icon(ic), label && h('span', {}, label));

let toastTimer;
function toast(text, label, fn) {
  const el = document.getElementById('toast');
  const hide = () => el.classList.remove('on');
  el.replaceChildren(h('span', {}, text), label ? btn(label, () => { hide(); fn(); }) : '');
  el.classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(hide, label ? 8000 : 3000);
}

function dialog(title, body, foot) {
  const d = h('dialog', { 'aria-label': title, onclose: () => d.remove(), onclick: (e) => { if (e.target === d && !d.dataset.form) d.close(); } },
    h('h2', {}, title), body, h('div', { className: 'foot' }, foot?.(() => d.close()) ?? btn('Sluiten', () => d.close())));
  document.body.append(d);
  d.showModal();
  return d;
}
const ask = (title, text, ok, fn) => dialog(title, h('p', { className: 'mut' }, text),
  (close) => [btn('Annuleren', close), btn(ok, () => { close(); fn(); }, { cls: 'main' })]);
const field = (label, input) => h('label', { className: 'f' }, h('span', {}, label), input);
const check = (label, checked) => { const i = h('input', { type: 'checkbox', checked }); return [i, h('label', { className: 'c' }, i, label)]; };

// ---------- Bewaren (op dit apparaat) ----------
const KEY = 'showfriend.shows';
const saved = {
  all() { try { return JSON.parse(localStorage.getItem(KEY)) ?? {}; } catch { return {}; } },
  get(id) { return this.all()[id]; },
  put(id, x) {
    const a = this.all();
    a[id] = { ...a[id], ...x, used: Date.now() };
    try { localStorage.setItem(KEY, JSON.stringify(a)); } catch { toast('Bewaren op dit apparaat lukt niet.'); }
  },
  remove(id) { const a = this.all(); delete a[id]; localStorage.setItem(KEY, JSON.stringify(a)); },
};
const base = () => location.href.split('#')[0].split('?')[0];
const go = (hash) => { location.hash = hash; };

async function create(state) {
  const keys = await newKeys();
  saved.put(keys.id, { keys, master: true, offset: 0, state });
  // Vraag de browser je shows niet op te ruimen. Firefox toont hier een vraag
  // voor, dus alleen als er iets te bewaren is en nooit op een kijkscherm.
  navigator.storage?.persist?.().catch(() => {});
  return keys.id;
}

// ---------- Beeld aan houden ----------
let lock, wantLock = false;
async function awake(on = wantLock) {
  wantLock = on;
  if (!on) { lock?.release().catch(() => {}); lock = null; return; }
  if (document.visibilityState !== 'visible' || (lock && !lock.released)) return;
  try { lock = await navigator.wakeLock?.request('screen'); } catch {}
}
document.addEventListener('visibilitychange', () => { if (wantLock) awake(); room?.live?.nudge(); });
addEventListener('online', () => room?.live?.nudge());

// ---------- Klokbeeld ----------
function faceView() {
  const tt = h('div', { className: 'tt' }), big = h('div', { className: 'big' }), ms = h('div', { className: 'ms' }),
    tod = h('div', { className: 'tod' }), i = h('i'), bar = h('div', { className: 'bar' }, i), el = h('div', { className: 'face' }, tod, tt, big, ms, bar);
  const text = (n, v) => { if (n.textContent !== v) n.textContent = v; };
  return {
    el,
    draw(s, now) {
      const f = face(s, now), m = f.tone === 'black' ? null : s.msgs.find((x) => x.id === s.stage) ?? (s.stage?.text ? s.stage : null);
      el.className = `face t-${f.tone}${f.paused ? ' paused' : ''}${m ? ' msg2' : ''}`;
      text(big, f.text);
      big.style.setProperty('--n', Math.max(4.6, [...f.text].reduce((a, c) => a + (c === ':' ? 0.5 : 1.02), 0)));
      text(tt, [f.title, f.speaker].filter(Boolean).join(' · '));
      tt.hidden = !tt.textContent;
      ms.hidden = !m;
      if (m) { text(ms, m.text); ms.classList.toggle('flash', !!m.flash); ms.classList.toggle('long', m.text.length > 40); }
      tod.hidden = !s.clock || f.tone === 'black' || f.tone === 'clock';
      text(tod, cornerText(s, now));
      bar.hidden = f.part == null;
      if (f.part != null) i.style.width = `${Math.min(100, Math.max(0, f.part * 100))}%`;
    },
  };
}

const mins = (m) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)} u ${m % 60} min`);

/** Geplande tijd links, verwachte tijd rechts (alleen als die afwijkt). */
function timeCells() {
  const from = h('span'), to = h('small'), planned = h('span', { className: 'pl num', title: 'Gepland' }, from, to), expected = h('span', { className: 'at num', title: 'Verwacht' });
  const put = (n, v) => { if (n.textContent !== v) n.textContent = v; };
  return {
    planned, expected,
    draw(p, id) {
      const a = p.planned[id], b = p.start[id];
      planned.hidden = !a;
      if (a) { put(from, clockText(a.s)); put(to, a.e > a.s ? '–' + clockText(a.e) : ''); }
      // Op de minuut vergelijken: zo staan er nooit twee gelijke tijden.
      const d = a && b ? Math.floor(b / 60_000) - Math.floor(a.s / 60_000) : 0;
      put(expected, !b ? '' : !a ? clockText(b) : d ? '→ ' + clockText(b) : '');
      expected.classList.toggle('late', d > 0); expected.classList.toggle('early', d < 0);
    },
  };
}

// ---------- Schermen ----------
let room, ticker;
function leave() {
  clearInterval(ticker);
  room?.close();
  room = null;
  awake(false);
  document.querySelectorAll('dialog').forEach((d) => d.close());
  if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
}
addEventListener('pagehide', () => room?.send({ t: 'bye', c: room.me }));
addEventListener('pageshow', (e) => { if (e.persisted) { room?.live?.nudge(); room?.hello(); } });

function home() {
  document.title = 'ShowFriend';
  const shows = Object.entries(saved.all()).sort((a, b) => b[1].used - a[1].used);
  const make = async () => go('s=' + await create(newShow()));
  app.replaceChildren(h('div', { className: 'home' },
    h('header', {}, h('img', { src: 'icons/icon-192.png', alt: '' }), h('h1', { className: 'brand' }, 'ShowFriend')),
    h('p', { className: 'mut' }, 'Klok, timers en draaiboek op elk scherm. Jij bedient ze.'),
    h('div', { style: 'margin:18px 0 6px' }, btn('Nieuwe show', make, { ic: 'plus', cls: 'main' })),
    shows.map(([id, x]) => h('div', { className: 'item' },
      h('button', { className: 'open', type: 'button', onclick: () => go('s=' + id) }, h('span', {}, x.state.name),
        h('small', { className: 'mut', style: 'font-weight:400' }, `${x.state.timers.length} ${x.state.timers.length === 1 ? 'timer' : 'timers'}`)),
      btn('', async () => {
        const c = change(x.state, Date.now(), (s) => { act.restart(s); s.name += ' (kopie)'; });
        await create(c); home(); toast('Kopie gemaakt');
      }, { ic: 'copy', cls: 'ic', title: `Kopie maken van ${x.state.name}` }),
      btn('', () => ask('Show verwijderen?', `"${x.state.name}" verdwijnt van dit apparaat. Dit kan niet ongedaan worden gemaakt.`, 'Verwijderen', () => { saved.remove(id); home(); }),
        { ic: 'trash', cls: 'ic', title: `${x.state.name} verwijderen` }))),
    !shows.length && h('p', { className: 'mut small', style: 'margin-top:14px' }, 'Een show blijft op dit apparaat staan. Bedienen vanaf een ander apparaat kan met een bedienlink.')));
}

// ---------- Bediening ----------
function control(id) {
  const rec = saved.get(id);
  if (!rec) return home();
  awake(true);
  let s = rec.state, dragging = false;
  // Net binnen met een bedienlink: pas bedienen als de show er is.
  const wait = h('div', { className: 'wait', style: 'position:fixed;z-index:5' }, h('b', { className: 'brand' }, 'ShowFriend'), h('p', {}, 'Show ophalen…'),
    h('p', { className: 'mut small' }, 'Laat de show op je andere apparaat even open staan.'), btn('Alle shows', () => go('')));
  room = new Room({
    id, role: 'ctl', keys: rec.keys, master: rec.master, offset: rec.offset ?? 0, live, packet: rec.packet,
    onState(state, packet) {
      if (state.closed) { saved.remove(id); leave(); return problem('Deze show is op een ander apparaat van nieuwe links voorzien. Open de nieuwe bedienlink.'); }
      s = state; saved.put(id, { state, packet }); wait.remove(); render();
    },
    onChange: status, onOffset: (offset) => saved.put(id, { offset }),
  });
  const r = room;
  // Eigen laatste stand is leidend zolang er niets nieuwers binnenkomt.
  r.ready.then(() => { if (rec.state.rev && (!r.state || r.state.rev < rec.state.rev)) return r.publish(rec.state).then(() => saved.put(id, { packet: r.packet })); });

  const apply = (fn) => {
    const now = r.now();
    s = change(s, now, (c) => fn(c, now));
    saved.put(id, { state: s });
    render();
    r.publish(s).then(() => { if (r.state === s) saved.put(id, { packet: r.packet }); });
  };
  const on = (name, ...a) => () => apply((c, now) => act[name](c, now, ...a));

  const pv = faceView(), name = h('button', { className: 'name', type: 'button', onclick: () => settings() }),
    net = h('span', { className: 'small mut', role: 'status' }), tod = h('span', { className: 'num' }), late = h('span'), list = h('div'), msgs = h('div'), log = h('div', { className: 'log' }),
    goBtn = h('button', { className: 'go main', type: 'button', onclick: on('toggle') }),
    clockBtn = btn('Huidige tijd', () => apply((c) => { c.view = c.view === 'clock' ? 'timer' : 'clock'; }), { cls: 'half', ic: 'clock' }),
    blackBtn = btn('Zwart beeld', () => apply((c) => { c.view = c.view === 'black' ? 'timer' : 'black'; }), { cls: 'half danger' });

  const free = h('input', { placeholder: 'Bericht voor de spreker', maxLength: 160, 'aria-label': 'Bericht voor de spreker' }),
    floor = h('input', { placeholder: 'Bericht voor de vloer', maxLength: 300, 'aria-label': 'Bericht voor de vloer' });
  const send = (input, fn) => (e) => { e.preventDefault(); const t = input.value.trim(); if (t) { fn(t); input.value = ''; } };

  app.replaceChildren(h('div', { className: 'ctl' },
    h('div', { className: 'top' },
      btn('', () => go(''), { ic: 'back', cls: 'ic', title: 'Alle shows' }), name, net, h('span', { className: 'spacer' }), tod,
      btn('', () => settings(), { ic: 'gear', cls: 'ic', title: 'Instellingen van de show' }),
      btn('Tweede scherm', () => second(id), { ic: 'screen', cls: 'txt', title: 'Klok op je tweede scherm' }),
      btn('Link delen', () => share(id, rec), { ic: 'share', cls: 'main txt', title: 'Link delen' })),
    h('div', { className: 'cols' },
      h('section', {}, h('div', { className: 'pv' }, pv.el),
        h('div', { className: 'keys' }, goBtn,
          btn('−1 min', on('add', -60_000)), btn('+1 min', on('add', 60_000)),
          btn('', on('step', -1), { ic: 'prev', title: 'Vorige timer' }), btn('', on('reset'), { ic: 'reset', title: 'Terug naar het begin van deze timer' }),
          btn('Volgende', on('step', 1), { ic: 'next', cls: 'half' }), clockBtn, blackBtn)),
      h('section', {}, h('div', { className: 'lb' }, 'DRAAIBOEK', late, h('span', { className: 'spacer' }),
          btn('Importeren', () => importer(s, loadList), { ic: 'file', cls: 'txt', title: 'Draaiboek importeren uit Excel of CSV' }),
          btn('Timer', () => edit(), { ic: 'plus', title: 'Timer toevoegen' })), list,
        btn('Draaiboek opnieuw beginnen', () => ask('Opnieuw beginnen?', 'Alle tijden en berichten naar de vloer worden gewist. Je timers blijven staan.', 'Opnieuw beginnen', () => apply((c) => act.restart(c))), { ic: 'reset', cls: 'small', style: 'margin-top:6px' })),
      h('section', {}, h('div', { className: 'lb' }, 'OP HET SCHERM VAN DE SPREKER'),
        h('form', { className: 'say', onsubmit: send(free, (text) => apply((c) => { const m = { id: newId(), text, flash: false }; c.msgs.unshift(m); c.msgs = c.msgs.slice(0, 40); c.stage = m.id; })) }, free, btn('Toon', null, { type: 'submit' })),
        msgs, h('div', { className: 'lb', style: 'margin-top:14px' }, 'NAAR DE VLOER'),
        h('form', { className: 'say', onsubmit: send(floor, (text) => apply((c, now) => act.say(c, now, text))) }, floor, btn('', null, { type: 'submit', ic: 'send', title: 'Versturen naar de vloer' })), log))));

  function status() {
    if (room !== r) return;
    const n = [...r.peers.values()].filter((p) => p.role !== 'ctl').length;
    net.replaceChildren(h('i', { className: `dot ${n ? 'on' : r.online ? '' : 'off'}` }),
      n ? `${n} ${n === 1 ? 'scherm' : 'schermen'}` : 'Geen schermen', r.online ? '' : ' · offline');
    net.title = r.online ? 'Verbonden met internet' : 'Geen internet: je tweede scherm werkt gewoon, links wachten';
  }

  function render() {
    if (room !== r) return;
    name.textContent = s.name;
    document.title = s.name + ' – ShowFriend';
    clockBtn.classList.toggle('on', s.view === 'clock'); clockBtn.setAttribute('aria-pressed', s.view === 'clock');
    blackBtn.classList.toggle('on', s.view === 'black'); blackBtn.setAttribute('aria-pressed', s.view === 'black');
    msgs.replaceChildren(...s.msgs.map((m) => h('div', { className: 'msg' },
      h('button', { className: 'open', type: 'button', title: 'Bericht wijzigen', onclick: () => editMsg(m) }, m.text),
      btn(s.stage === m.id ? 'Verberg' : 'Toon', () => apply((c) => { c.stage = c.stage === m.id ? null : m.id; }), { cls: 'show' + (s.stage === m.id ? ' main' : '') }))));
    log.replaceChildren(...[...s.crew].reverse().map((m) => h('div', {}, h('span', { className: 'mut num' }, clockText(m.at) + '  '), m.text)));
    if (!dragging) rows();
    status(); tick();
  }

  let drawn = {};
  function rows() {
    drawn = {};
    list.replaceChildren(...s.timers.map((t, i) => {
      const when = timeCells();
      const row = h('div', { className: 'row' },
        h('span', { className: 'grip', title: 'Versleep om te ordenen', onpointerdown: (e) => drag(e, row, t.id) }, icon('grip')), when.planned,
        h('button', { className: 'open', type: 'button', title: 'Timer wijzigen', onclick: () => edit(t) }, h('b', {}, t.title || `Timer ${i + 1}`),
          h('small', {}, [t.speaker, t.auto && 'daarna automatisch door'].filter(Boolean).join(' · '))),
        when.expected, h('span', { className: 'len num' }, t.mode === 'until' ? 'tot ' + t.until : t.mode === 'clock' ? 'klok' : t.mode === 'up' ? '↑' + (t.dur ? ' ' + durText(t.dur) : '') : durText(t.dur)),
        btn('', on('play', t.id), { ic: 'play', cls: 'ic', title: `${t.title || 'Timer ' + (i + 1)} nu starten` }));
      drawn[t.id] = { row, when };
      return row;
    }));
    if (!s.timers.length) list.append(h('p', { className: 'mut' }, 'Nog geen timers. Voeg er een toe.'));
  }

  function drag(e, row, id) {
    e.preventDefault();
    dragging = true;
    row.classList.add('drag');
    const grip = e.currentTarget, startY = e.clientY, all = [...list.querySelectorAll('.row')], from = all.indexOf(row);
    const mid = all.map((x) => { const b = x.getBoundingClientRect(); return b.top + b.height / 2; });
    const scroll0 = scrollY;
    let to = from;
    grip.setPointerCapture(e.pointerId);
    const move = (ev) => {
      const dy = ev.clientY - startY + (scrollY - scroll0), y = mid[from] + dy, height = row.offsetHeight + 7;
      to = mid.filter((m, i) => i !== from && m < y).length;
      all.forEach((x, i) => { x.style.transform = x === row ? `translateY(${dy}px)` : i > from && i <= to ? `translateY(${-height}px)` : i < from && i >= to ? `translateY(${height}px)` : ''; });
    };
    const end = (ev) => {
      grip.removeEventListener('pointermove', move);
      dragging = false;
      if (ev.type === 'pointerup' && to !== from) apply((c) => act.move(c, id, to)); else render();
    };
    grip.addEventListener('pointermove', move);
    grip.addEventListener('pointerup', end, { once: true });
    grip.addEventListener('pointercancel', end, { once: true });
  }

  function loadList(timers, begin, append) {
    const old = structuredClone(s);
    apply((c, now) => act.load(c, now, timers, begin, append));
    toast(`${timers.length} ${timers.length === 1 ? 'timer' : 'timers'} ingelezen`, 'Ongedaan', () => apply((c) => {
      for (const k of ['timers', 'begin', 'cur', 'run', 'begun', 'hist', 'view', 'stage', 'crew']) c[k] = old[k];
    }));
  }

  let wasRunning, wasPaused;
  function tick() {
    if (room !== r) return;
    const now = r.now(), e = settle(s, now), p = plan(s, now), run = running(e), has = !!e.hist[e.cur] && !run;
    pv.draw(s, now);
    const c = clockText(now, true);
    if (tod.textContent !== c) tod.textContent = c;
    if (run !== wasRunning || has !== wasPaused) {
      wasRunning = run; wasPaused = has;
      goBtn.replaceChildren(icon(run ? 'pause' : 'play'), h('span', {}, run ? 'Pauze' : has ? 'Verder' : 'Start'));
    }
    const i = e.timers.findIndex((t) => t.id === e.cur);
    e.timers.forEach((t, n) => {
      const d = drawn[t.id];
      if (!d) return;
      d.row.classList.toggle('cur', n === i); d.row.classList.toggle('run', n === i && run); d.row.classList.toggle('done', n !== i && !!e.hist[t.id]?.e);
      d.when.draw(p, t.id);
    });
    const m = p.late == null ? 0 : Math.trunc(p.late / 60_000);
    late.className = m > 0 ? 'late' : m < 0 ? 'early' : '';
    const lt = p.late == null ? '' : m > 0 ? `loopt ${mins(m)} uit` : m < 0 ? `${mins(-m)} voor` : 'op schema';
    if (late.textContent !== lt) late.textContent = lt;
  }

  function edit(t) {
    const x = t ?? newTimer({ title: '' }), err = h('p', { className: 'err small', role: 'alert' });
    const title = h('input', { value: x.title, maxLength: 80 }), speaker = h('input', { value: x.speaker, maxLength: 80 }), note = h('textarea', { value: x.note, rows: 2, maxLength: 500 });
    const mode = h('select', {}, [['down', 'Aftellen'], ['until', 'Aftellen tot een tijdstip'], ['up', 'Optellen'], ['clock', 'Huidige tijd']].map(([v, l]) => h('option', { value: v, selected: v === x.mode }, l)));
    const dur = h('input', { value: durText(x.dur), inputMode: 'text' }), until = h('input', { type: 'time', value: x.until }), at = h('input', { type: 'time', value: x.at ?? '' });
    const [auto, autoL] = check('Daarna automatisch door naar de volgende', x.auto);
    const durF = field('Tijd (minuten, of min:sec)', dur), untilF = field('Tot', until);
    const sync = () => { durF.hidden = !['down', 'up'].includes(mode.value); untilF.hidden = mode.value !== 'until'; autoL.hidden = mode.value === 'clock'; };
    mode.onchange = sync; sync();
    const save = () => {
      const ms = parseDur(dur.value);
      if (!durF.hidden && (ms == null || (!ms && mode.value === 'down'))) { err.textContent = 'Vul een tijd in, bijvoorbeeld 20 of 12:30.'; return dur.focus(); }
      if (!untilF.hidden && !until.value) { err.textContent = 'Vul een tijdstip in.'; return until.focus(); }
      const n = { ...x, title: title.value.trim(), speaker: speaker.value.trim(), note: note.value.trim(), mode: mode.value, dur: ms ?? x.dur, until: until.value || x.until, at: at.value, auto: auto.checked && mode.value !== 'clock' };
      apply((c, now) => act.save(c, now, n));
      d.close();
    };
    const form = h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Titel', title), field('Spreker', speaker),
      h('div', { className: 'two' }, field('Soort', mode), durF, untilF), field('Gepland begin (mag leeg)', at), autoL, field('Notitie (ook te zien voor de vloer)', note), err, h('button', { type: 'submit', hidden: true }));
    const d = dialog(t ? 'Timer wijzigen' : 'Timer toevoegen', form, (close) => [
      t && btn('Verwijderen', () => {
        close();
        const at = s.timers.findIndex((y) => y.id === t.id);
        apply((c, now) => act.remove(c, now, t.id));
        toast('Timer verwijderd', 'Ongedaan', () => apply((c) => { if (!c.timers.some((y) => y.id === t.id)) c.timers.splice(at, 0, t); }));
      }, { cls: 'danger' }), h('span', { className: 'spacer' }), btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
    if (!t) title.focus();
  }

  function editMsg(m) {
    const text = h('input', { value: m.text, maxLength: 160 }), [flash, flashL] = check('Laten knipperen', m.flash);
    const save = () => { const v = text.value.trim(); if (v) apply((c) => { const y = c.msgs.find((q) => q.id === m.id); if (y) { y.text = v; y.flash = flash.checked; } }); d.close(); };
    const d = dialog('Bericht', h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Tekst', text), flashL), (close) => [
      btn('Verwijderen', () => { close(); apply((c) => { c.msgs = c.msgs.filter((q) => q.id !== m.id); if (c.stage === m.id) c.stage = null; }); }, { cls: 'danger' }),
      h('span', { className: 'spacer' }), btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
  }

  function settings() {
    const err = h('p', { className: 'err small', role: 'alert' }), n = h('input', { value: s.name, maxLength: 80 }), b = h('input', { type: 'time', value: s.begin }),
      warn = h('input', { value: durText(s.warn) }), crit = h('input', { value: durText(s.crit) }), 
      pick = (value, options) => h('select', {}, options.map(([v, l]) => h('option', { value: v, selected: v === value }, l))),
      big = pick(s.big ?? 'hms', [['hms', '14:30:05 (met seconden)'], ['hm', '14:30 (zonder seconden)']]),
      corner = pick(s.clock === true ? 'hm' : s.clock || '', [['', 'Niet tonen'], ['hm', '14:30'], ['hms', '14:30:05']]);
    const save = () => {
      const w = parseDur(warn.value), k = parseDur(crit.value);
      if (w == null || k == null) { err.textContent = 'Vul tijden in als 2 of 0:30.'; return; }
      apply((c) => { c.name = n.value.trim() || c.name; c.begin = b.value; c.warn = w; c.crit = k; c.big = big.value; c.clock = corner.value; });
      d.close();
    };
    const d = dialog('Instellingen van de show', h('form', { onsubmit: (e) => { e.preventDefault(); save(); } }, field('Naam', n), field('Geplande begintijd (dan zie je ook of je uitloopt)', b),
      field('Knop "Huidige tijd" toont', big), field('Kleine klok in de hoek', corner),
      h('div', { className: 'two' }, field('Oranje vanaf (min:sec)', warn), field('Rood vanaf (min:sec)', crit)), err, h('button', { type: 'submit', hidden: true })),
    (close) => [btn('Annuleren', close), btn('Opslaan', save, { cls: 'main' })]);
    d.dataset.form = '1';
  }

  control.keys = (e) => {
    if (e.ctrlKey || e.metaKey || e.altKey || e.repeat || !s.rev || document.querySelector('dialog') || /INPUT|TEXTAREA|SELECT/.test(e.target.tagName)) return;
    const f = { ' ': on('toggle'), ArrowRight: on('step', 1), ArrowLeft: on('step', -1), '+': on('add', 60_000), '=': on('add', 60_000), '-': on('add', -60_000), k: () => clockBtn.click(), z: () => blackBtn.click() }[e.key];
    if (!f || (e.key === ' ' && e.target.tagName === 'BUTTON')) return;
    e.preventDefault(); f();
  };
  if (!s.rev) app.append(wait);
  render();
  ticker = setInterval(tick, 100);
}
addEventListener('keydown', (e) => { if (location.hash.startsWith('#s=')) control.keys?.(e); });

/** Losse klok voor een extra scherm aan deze computer; werkt zonder internet. */
async function second(id) {
  const url = base() + '#k=' + id;
  // Meteen openen (anders houdt de browser het venster tegen), dan pas verplaatsen.
  const w = open(url, 'showfriend-' + id, 'popup,width=960,height=540');
  if (!w) return toast('De browser hield het venster tegen. Sta pop-ups toe voor deze pagina.');
  if (!window.getScreenDetails) return toast('Sleep het venster naar je tweede scherm en dubbelklik erop.');
  try {
    const d = await window.getScreenDetails(), o = d.screens.find((x) => x !== d.currentScreen);
    if (!o) return toast('Geen tweede scherm gevonden. Zet je beeldscherm op "uitbreiden".');
    w.moveTo(o.availLeft, o.availTop); w.resizeTo(o.availWidth, o.availHeight); w.focus();
    toast('Dubbelklik op de klok voor schermvullend.');
  } catch { toast('Sleep het venster naar je tweede scherm en dubbelklik erop.'); }
}

/** Draaiboek inlezen in drie stappen: bestand, kolommen, controle. */
function importer(show, done) {
  const REMEMBER = 'showfriend.import';
  let file = '', sheets = [], sheet = 0, head = -1, map = [], pair = null, gaps = true, fix = {}, off = new Set();
  const body = h('div'), foot = h('div', { className: 'foot' });
  const d = dialog('Draaiboek importeren', body, () => []);
  d.classList.add('wide');
  d.dataset.form = '1'; // niet per ongeluk sluiten met een klik ernaast
  d.querySelector('.foot').replaceWith(foot);
  const screen = (title, parts, buttons) => {
    d.querySelector('h2').textContent = title;
    body.replaceChildren(...parts.flat().filter(Boolean)); foot.replaceChildren(...buttons.flat().filter(Boolean)); d.scrollTop = 0;
  };
  const rows = () => sheets[sheet].rows;
  const recall = () => { try { return JSON.parse(localStorage.getItem(REMEMBER)) ?? {}; } catch { return {}; } };
  const key = () => (head < 0 ? null : rows()[head].map((x) => x.toLowerCase()).join('|'));

  function guess(keepHead) {
    if (!keepHead) head = findHeader(rows());
    const old = key() && recall()[key()];
    map = Array.isArray(old) && old.length === rows()[0].length ? [...old] : guessColumns(rows(), head);
    pair = guessPair(rows(), head, map); fix = {}; off = new Set();
  }

  function pick(message) {
    const err = h('p', { className: 'err', role: 'alert' }, message ?? '');
    const load = async (get) => {
      err.textContent = '';
      try {
        sheets = (await get()).filter((x) => x.rows.length);
        if (!sheets.length) throw new Error('Hier staan geen gegevens in.');
        sheet = 0; guess(); columns();
      } catch (e) { console.warn(e); err.textContent = /^(Dit|Hier|In dit)/.test(e.message) ? e.message : 'Dit bestand kan niet worden gelezen. Sla het op als .xlsx of CSV, of plak de tabel hieronder.'; }
    };
    const open = (f) => f && load(async () => { file = f.name; if (f.size > 30e6) throw new Error('Dit bestand is te groot.'); return readFile(f.name, await f.arrayBuffer()); });
    const input = h('input', { type: 'file', accept: '.xlsx,.xlsm,.csv,.tsv,.txt', hidden: true, onchange: () => open(input.files[0]) });
    const area = h('textarea', { rows: 5, placeholder: 'Kopieer de cellen in Excel of Google Spreadsheets en plak ze hier', 'aria-label': 'Geplakte cellen' });
    const usePaste = () => { if (area.value.trim()) load(async () => { file = 'Geplakt'; return [{ name: 'Geplakt', rows: parseCsv(area.value) }]; }); else err.textContent = 'Plak eerst de cellen in het vak.'; };
    const drop = h('div', { className: 'drop' }, icon('file'), h('b', {}, 'Sleep je draaiboek hierheen'), h('span', { className: 'mut small' }, 'Excel (.xlsx) of CSV. Het bestand blijft op dit apparaat.'), btn('Bestand kiezen', () => input.click(), { cls: 'main' }), input);
    d.ondragover = (e) => { e.preventDefault(); drop.classList.add('over'); };
    d.ondragleave = () => drop.classList.remove('over');
    d.ondrop = (e) => { e.preventDefault(); drop.classList.remove('over'); if (drop.isConnected) open(e.dataTransfer.files[0]); };
    screen('1. Draaiboek kiezen', [drop, h('p', { className: 'mut small', style: 'margin:14px 0 6px' }, 'Of plak de tabel:'), area, err], [btn('Annuleren', () => d.close()), btn('Geplakte tabel gebruiken', usePaste)]);
  }

  const choose = (options, value, onchange, label) => h('select', { 'aria-label': label, onchange: (e) => onchange(e.target.value) }, options.map(([v, l]) => h('option', { value: v, selected: String(v) === String(value) }, l)));

  function columns() {
    const all = rows(), err = h('p', { className: 'err small', role: 'alert' });
    const set = (c, v) => {
      // Elk soort één keer, behalve notities.
      if (v !== 'skip' && v !== 'note') map = map.map((m) => (m === v ? 'skip' : m));
      map[c] = v; fix = {}; off = new Set(); pair = guessPair(all, head, map); columns();
    };
    const next = () => {
      if (!map.includes('title')) { err.textContent = 'Kies in welke kolom de titel staat.'; return; }
      if (key()) { const m = recall(); m[key()] = map; localStorage.setItem(REMEMBER, JSON.stringify(Object.fromEntries(Object.entries(m).slice(-20)))); }
      check();
    };
    const show = all.slice(Math.max(0, head), Math.max(0, head) + 7);
    screen('2. Wat staat waar?', [
      h('p', { className: 'mut small' }, `${file} · ${all.length} rijen`),
      h('div', { className: 'two', style: 'margin-top:10px' },
        sheets.length > 1 && field('Blad', choose(sheets.map((x, i) => [i, x.name]), sheet, (v) => { sheet = +v; guess(); columns(); }, 'Blad')),
        field('Kopjes staan op', choose([[-1, 'Geen kopjes'], ...all.slice(0, 20).map((r, i) => [i, `Rij ${i + 1}: ${r.filter(Boolean).join(', ').slice(0, 40) || '(leeg)'}`])], head, (v) => { head = +v; guess(true); columns(); }, 'Rij met kopjes'))),
      h('div', { className: 'tbl' }, h('table', {},
        h('thead', {}, h('tr', {}, map.map((m, c) => h('th', { className: m === 'skip' ? 'skip' : '' }, choose(Object.entries(FIELDS), m, (v) => set(c, v), `Kolom ${c + 1}`))))),
        h('tbody', {}, show.map((r, i) => h('tr', { className: head >= 0 && i === 0 ? 'head' : '' }, r.map((x, c) => h('td', { className: map[c] === 'skip' ? 'skip' : '' }, x.length > 60 ? x.slice(0, 60) + '…' : x))))))),
      err,
    ], [btn('Terug', () => pick()), btn('Verder', next, { cls: 'main' })]);
  }

  function check() {
    const list = build(rows(), head, map, { pair: pair ?? 'ms', gaps, fix, off });
    const items = list.filter((x) => x.kind === 'item' || x.kind === 'gap'), missing = items.filter((x) => x.dur == null), odd = items.filter((x) => x.warn && x.dur != null);
    const first = items[0]?.start, last = items.at(-1);
    const minutes = h('input', { inputMode: 'text', value: '10', style: 'width:90px', 'aria-label': 'Minuten' });
    const len = (x) => {
      if (x.kind !== 'item') return x.dur == null ? '' : durText(x.dur * 1000);
      if (x.dur != null && fix[x.row] == null) return h('button', { type: 'button', className: 'plain num', title: 'Duur wijzigen', onclick: () => { fix[x.row] = x.dur; check(); } }, durText(x.dur * 1000));
      const i = h('input', { className: 'num', value: x.dur == null ? '' : durText(x.dur * 1000), placeholder: 'min', 'aria-label': `Duur van ${x.title || 'onderdeel'}`, onchange: () => { const v = parseDur(i.value); if (v) { fix[x.row] = v / 1000; } else if (!i.value.trim()) delete fix[x.row]; check(); } });
      return i;
    };
    const line = (x) => {
      const planned = x.start == null ? '' : hm(x.start) + (x.dur ? '–' + hm(x.start + x.dur) : '');
      const side = x.kind === 'gap' ? null : x.kind === 'item'
        ? btn('', () => { off.add(x.row); check(); }, { ic: 'trash', cls: 'ic', title: `${x.title || 'Rij'} weglaten` })
        : btn('', () => { off.delete(x.row); if (x.kind === 'text') fix[x.row] ??= 300; check(); }, { ic: 'plus', cls: 'ic', title: `${x.title || 'Rij'} toevoegen` });
      const why = x.warn || (x.kind === 'text' ? 'Geen tijd, wordt overgeslagen' : x.kind === 'off' ? 'Weggelaten' : x.how);
      return h('tr', { className: `k-${x.kind}${x.warn && x.kind === 'item' ? ' odd' : ''}` }, h('td', { className: 'num' }, planned), h('td', {}, x.title || '(geen titel)', x.speaker && h('small', {}, x.speaker)), h('td', {}, len(x)), h('td', { className: 'why' }, why), h('td', {}, side));
    };
    const finish = (append) => {
      const timers = items.map((x) => newTimer({ title: x.title, speaker: x.speaker, note: x.note, dur: x.dur * 1000, at: x.start == null ? '' : hm(x.start) }));
      d.close();
      done(timers, append ? null : first == null ? '' : hm(first), append);
    };
    const can = items.length && !missing.length && items.length <= 200, gapLabel = tick2('Gaten opvullen met een timer "Wissel"', gaps, (v) => { gaps = v; check(); });
    const from = first == null ? '' : ` · ${hm(first)} tot ${last.dur == null ? '?' : hm(last.start + last.dur)}`;
    screen('3. Klopt dit?', [
      h('p', { className: 'mut small' }, `${items.length} ${items.length === 1 ? 'timer' : 'timers'}${from}`, odd.length ? ` · ${odd.length} om naar te kijken` : ''),
      h('div', { style: 'margin-top:10px' }, map.includes('start') && gapLabel,
        pair && field('Een duur als 1:30 betekent', choose([['hm', '1 uur en 30 minuten'], ['ms', '1 minuut en 30 seconden']], pair, (v) => { pair = v; check(); }, 'Betekenis van de duur')),
        missing.length > 0 && h('div', { className: 'fill' }, h('span', { className: 'late' }, `${missing.length} zonder duur. Overal`), minutes, h('span', {}, 'minuten'),
          btn('Invullen', () => { const v = parseDur(minutes.value); if (v) { for (const x of missing) fix[x.row] = v / 1000; check(); } }))),
      h('div', { className: 'tbl list' }, h('table', {}, h('thead', {}, h('tr', { className: 'head' }, ['Gepland', 'Titel', 'Duur', '', ''].map((x) => h('td', {}, x)))), h('tbody', {}, list.map(line)))),
      items.length > 200 && h('p', { className: 'err' }, 'Er passen 200 timers in een show. Laat rijen weg of splits het bestand.'),
      show.run.start != null && h('p', { className: 'late small' }, 'Er loopt nu een timer. Bij "Draaiboek vervangen" stopt die.'),
    ], [btn('Terug', columns), show.timers.length > 0 && btn('Achteraan toevoegen', () => finish(true), { disabled: !can }), btn('Draaiboek vervangen', () => finish(false), { cls: 'main', disabled: !can })]);
  }
  pick();
}
function tick2(label, checked, fn) { const [i, l] = check(label, checked); i.onchange = () => fn(i.checked); return l; }

function share(id, rec) {
  const block = (title, text, link) => {
    const q = h('div', { className: 'qr', hidden: true });
    return h('div', { className: 'share' }, h('b', {}, title), h('p', { className: 'mut small' }, text), h('div', { className: 'r' },
      btn('Kopiëren', async () => { try { await navigator.clipboard.writeText(link); toast('Link gekopieerd'); } catch { prompt('Kopieer deze link:', link); } }, { ic: 'copy', cls: 'main' }),
      navigator.share && matchMedia('(pointer:coarse)').matches && btn('Versturen', () => navigator.share({ url: link }).catch(() => {}), { ic: 'share' }),
      btn('QR-code', () => { if (!q.firstChild) q.innerHTML = qrSvg(link); q.hidden = !q.hidden; }), btn('Openen', () => open(link, '_blank', 'noopener'))), q);
  };
  const d = dialog('Link delen', h('div', {},
    block('Klok', 'Voor het scherm van de spreker. Kan alleen kijken.', base() + '#k=' + id),
    block('Vloer', 'Voor de crew: klok, draaiboek en jouw berichten. Kan alleen kijken.', base() + '#v=' + id),
    block('Bedienen', 'Voor je eigen telefoon of laptop. Wie deze link heeft, kan alles bedienen. Deel hem dus niet.', base() + '#b=' + packKeys(rec.keys)),
    h('div', { className: 'share' }, h('b', {}, 'Links intrekken'), h('p', { className: 'mut small' }, 'De oude links stoppen, ook op je eigen andere apparaten. Daarna deel je nieuwe.'),
      h('div', { className: 'r' }, btn('Nieuwe links maken', () => { d.close(); ask('Links intrekken?', 'Alle schermen die nu meekijken stoppen.', 'Intrekken', renew); }, { cls: 'danger' })))));
  async function renew() {
    const old = room, state = old.state ?? rec.state;
    const next = await create(state);
    await old.publish({ ...state, rev: state.rev + 1, closed: true });
    await new Promise((r) => setTimeout(r, 300));
    saved.remove(id);
    go('s=' + next);
    toast('Nieuwe links zijn klaar');
  }
}

// ---------- Kijkschermen ----------
function watch(id, role) {
  if (!/^[\w-]{22}$/.test(id)) return problem('Deze link klopt niet. Vraag om een nieuwe.');
  const key = 'showfriend.kijk.' + id;
  let s = null, packet = null;
  try { packet = JSON.parse(localStorage.getItem(key)); } catch {}
  const wait = h('div', { className: 'wait' }, h('b', { className: 'brand' }, 'ShowFriend'), h('p', {}, 'Verbinden met de show…'), h('p', { className: 'mut small' }, 'Dit scherm start vanzelf zodra de bediening open staat.'));
  const view = role === 'stage' ? stage(wait) : crew(wait);
  awake(true);
  room = new Room({
    id, role, live, packet,
    onState(state, p) {
      s = state;
      try { localStorage.setItem(key, JSON.stringify(p)); } catch {}
      if (s.closed) { localStorage.removeItem(key); leave(); return problem('Deze link is ingetrokken.'); }
      document.title = s.name + ' – ShowFriend';
      wait.hidden = true;
      view.state(s);
      view.tick(s, room.now());
    },
    onChange() { view.net?.(room); },
  });
  const r = room;
  view.net?.(r);
  let n = 0;
  ticker = setInterval(() => {
    if (room !== r) return;
    if (s) view.tick(s, r.now());
    if (role === 'stage' && ++n % 10 === 0) view.net(r);
  }, 100);
}

function stage(wait) {
  const f = faceView(), net = h('span', { className: 'small mut' });
  const full = () => { document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen?.().catch(() => {}); awake(true); };
  const out = h('div', { className: 'out', ondblclick: full }, f.el, wait, h('div', { className: 'tools' }, btn('Schermvullend', full, { ic: 'full', cls: 'main' }), net));
  let idle;
  const wake = () => { out.classList.remove('idle'); clearTimeout(idle); idle = setTimeout(() => out.classList.add('idle'), 3500); };
  out.addEventListener('pointermove', wake); out.addEventListener('pointerdown', wake); wake();
  app.replaceChildren(out);
  return {
    state() {}, tick: (s, now) => f.draw(s, now),
    net: (r) => { const t = r.linked ? 'Verbonden' : 'Geen verbinding, de klok loopt door'; if (net.textContent !== t) net.textContent = t; },
  };
}

function crew(wait) {
  const f = faceView(), title = h('b'), net = h('span', { className: 'small mut' }), news = h('div'), list = h('div'), older = h('div', { className: 'log' }), tod = h('span', { className: 'num' });
  let last, first = true, cells = {};
  app.replaceChildren(h('div', { className: 'crew' }, h('div', { style: 'display:flex;gap:12px;align-items:center' }, title, net, h('span', { className: 'spacer' }), tod),
    news, h('div', { className: 'pv' }, f.el), h('div', { className: 'lb' }, 'DRAAIBOEK'), list, older), wait);
  wait.style.position = 'fixed';
  return {
    state(s) {
      title.textContent = s.name;
      const m = s.crew.at(-1);
      if (m?.id !== last) {
        news.replaceChildren(...(m ? [h('div', { className: 'new' + (first ? '' : ' fresh'), role: 'alert' }, h('small', {}, `Bericht van ${clockText(m.at)}`), m.text)] : []));
        if (m && !first) navigator.vibrate?.([200, 100, 200]);
        last = m?.id;
      }
      first = false;
      const rest = s.crew.slice(0, -1).reverse();
      older.replaceChildren(...(rest.length ? [h('p', { className: 'lb' }, 'EERDERE BERICHTEN')] : []), ...rest.map((x) => h('div', {}, h('span', { className: 'mut num' }, clockText(x.at) + '  '), x.text)));
      cells = {};
      list.replaceChildren(...s.timers.map((t, i) => {
        const when = timeCells();
        const row = h('div', { className: 'row' }, when.planned, h('div', { style: 'flex:1;min-width:0' }, h('b', {}, t.title || `Timer ${i + 1}`), t.speaker && h('div', { className: 'mut small' }, t.speaker), t.note && h('div', { className: 'note small' }, t.note)),
          when.expected, h('span', { className: 'len num' }, t.mode === 'until' ? 'tot ' + t.until : t.mode === 'clock' ? '' : t.dur ? durText(t.dur) : ''));
        cells[t.id] = { row, when };
        return row;
      }));
    },
    tick(s, now) {
      f.draw({ ...s, stage: null, view: s.view === 'black' ? 'timer' : s.view }, now);
      const e = settle(s, now), p = plan(s, now), c = clockText(now, true);
      if (tod.textContent !== c) tod.textContent = c;
      for (const [id, x] of Object.entries(cells)) {
        x.row.classList.toggle('cur', id === e.cur); x.row.classList.toggle('run', id === e.cur && running(e)); x.row.classList.toggle('done', id !== e.cur && !!e.hist[id]?.e);
        x.when.draw(p, id);
      }
    },
    net: (r) => { net.replaceChildren(h('i', { className: 'dot ' + (r.online ? 'on' : 'off') }), r.online ? 'verbonden' : 'geen verbinding'); },
  };
}

function problem(text) {
  app.replaceChildren(h('div', { className: 'home' }, h('h1', { className: 'brand' }, 'ShowFriend'), h('p', { style: 'margin:14px 0' }, text), btn('Naar mijn shows', () => go(''))));
}

// ---------- Route ----------
async function route() {
  leave();
  const [k, v] = [location.hash.slice(1, 2), decodeURIComponent(location.hash.slice(3))];
  if (location.hash.startsWith('#nieuw=')) {
    const name = decodeURIComponent(location.hash.slice(7)).slice(0, 80);
    const id = await create(newShow(name || undefined));
    return location.replace(base() + '#s=' + id);
  }
  if (k === 'k') return watch(v, 'stage');
  if (k === 'v') return watch(v, 'crew');
  if (k === 's') return control(v);
  if (k === 'b') {
    try {
      const keys = await unpackKeys(v), old = saved.get(keys.id);
      if (!old) saved.put(keys.id, { keys, master: false, offset: 0, state: { ...newShow('Show laden…'), rev: 0 } });
      // De geheime sleutel meteen uit de adresbalk halen.
      return location.replace(base() + '#s=' + keys.id);
    } catch { return problem('Deze bedienlink klopt niet. Kopieer hem opnieuw.'); }
  }
  home();
}
addEventListener('hashchange', route);
route();

if ('serviceWorker' in navigator) navigator.serviceWorker.register('offline_sw.js').catch((e) => console.warn('Offline niet beschikbaar', e));
