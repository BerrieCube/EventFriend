import { InstanceBase, InstanceStatus } from '@companion-module/base';
import { cleanCode, newCode, PORT } from '../../web_show/companion.js';
import { EMPTY, ShowLink } from './link.js';
import { presets } from './presets.js';

// Knoppen die als "Linked" zijn geplaatst volgen een nieuwe kleur vanzelf. Van een
// "Copy" geeft Companion de kleuren niet door, dus die kan een script niet wijzigen.
export const UpgradeScripts = [];

const STATUS = { ok: InstanceStatus.Ok, warn: InstanceStatus.UnknownWarning, busy: InstanceStatus.Connecting, bad: InstanceStatus.BadConfig };
const NAMES = {
  time: 'Tijd op de klok', title: 'Naam van de timer', speaker: 'Spreker', next: 'Volgende timer', next_start: 'Verwachte start van de volgende', late: 'Uitloop', length: 'Ingestelde duur',
  clock: 'Huidige tijd', show: 'Naam van de show', state: 'Stand (loopt, pauze of klaar)', message: 'Bericht dat nu in beeld is', link: 'Verbinding',
};
const COLOR = { white: 0xffffff, black: 0x000000, green: 0x143d26, amber: 0xef9f27, red: 0xb3261e, dim: 0x808080 };
const HOW = { type: 'dropdown', id: 'how', label: 'Wat doet de knop?', default: 'toggle', choices: [{ id: 'toggle', label: 'Wisselen' }, { id: 'on', label: 'Aan' }, { id: 'off', label: 'Uit' }] };

export default class ShowFriend extends InstanceBase {
  /** Voor tests: ander live-kanaal. */
  static live = undefined;

  async init(config, isFirst, secrets) {
    this.sent = {}; this.look = ''; this.shape = '';
    this.setVariableDefinitions(Object.fromEntries(Object.entries(NAMES).map(([k, name]) => [k, { name }])));
    this.setVariableValues(EMPTY);
    this.show = new ShowLink({
      ...(ShowFriend.live ? { live: ShowFriend.live } : {}), onState: () => this.refresh(),
      onStatus: (kind, text) => { this.updateStatus(STATUS[kind], text); this.refresh(); },
    });
    this.define();
    this.ticker = setInterval(() => this.refresh(), 100);
    await this.connect(config, secrets);
  }

  async configUpdated(config, secrets) { await this.connect(config, secrets); }

  async destroy() {
    clearInterval(this.ticker);
    this.show?.close();
  }

  async connect(config, secrets) {
    const link = (secrets?.link ?? '').trim();
    // Versie 0.1 kende alleen de bedienlink.
    const mode = config?.mode ?? (link ? 'internet' : 'local');
    let code = cleanCode(config?.code);
    if (code.length < 6 || !config?.mode) {
      if (code.length < 6) code = newCode();
      this.saveConfig({ port: PORT, network: false, ...config, mode, code }, undefined);
    }
    const port = Number(config?.port) || PORT, network = !!config?.network, sign = JSON.stringify(mode === 'local' ? [mode, code, port, network] : [mode, link]);
    if (sign === this.sign && (this.show.room || this.show.local)) return;
    this.sign = sign;
    if (mode === 'local') return this.show.listen({ code, port, network });
    if (!link) { this.show.close(); return this.show.say('bad', 'Plak eerst de bedienlink uit ShowFriend'); }
    await this.show.open(link);
  }

  getConfigFields() {
    const local = "$(options:mode) == 'local'", internet = "$(options:mode) == 'internet'";
    return [
      { type: 'dropdown', id: 'mode', width: 12, label: 'Waar staat ShowFriend open?', default: 'local', choices: [{ id: 'local', label: 'Op deze computer (werkt zonder internet)' }, { id: 'internet', label: 'Ergens anders, via internet' }] },
      { type: 'static-text', id: 'info1', width: 12, label: 'Zo verbind je', value: 'Open je show in ShowFriend, kies "Link delen" en dan "Companion". Vul daar de code hieronder in. Vraagt je browser of dat mag, kies dan Toestaan.', isVisibleExpression: local },
      { type: 'textinput', id: 'code', width: 6, label: 'Code', description: 'Maak het vak leeg en sla op voor een nieuwe code.', isVisibleExpression: local },
      { type: 'number', id: 'port', width: 6, label: 'Poort', default: PORT, min: 1024, max: 65535, isVisibleExpression: local },
      { type: 'checkbox', id: 'network', width: 12, label: 'Ook vanaf een andere computer op dit netwerk', default: false, description: 'Alleen als ShowFriend daar in Chrome of Edge openstaat. De gegevens gaan onversleuteld over je netwerk, dus gebruik dit niet op een openbaar netwerk.', isVisibleExpression: local },
      { type: 'static-text', id: 'info2', width: 12, label: 'Zo verbind je', value: 'Open je show in ShowFriend, kies "Link delen" en kopieer de link onder "Bedienen". Plak hem hieronder.', isVisibleExpression: internet },
      { type: 'secret-text', id: 'link', width: 12, label: 'Bedienlink', description: 'Wie deze link heeft, kan je show bedienen. Deel hem dus niet, ook niet in een export van Companion.', isVisibleExpression: internet },
    ];
  }

  /** Alles wat zichtbaar is bijwerken; alleen doorgeven wat echt anders is. */
  refresh() {
    const v = this.show.values(), changed = Object.fromEntries(Object.entries(v).filter(([k, x]) => this.sent[k] !== x));
    if (Object.keys(changed).length) { this.sent = v; this.setVariableValues(changed); }
    const look = JSON.stringify([this.show.marks(), this.show.ready]);
    if (look !== this.look) { this.look = look; this.checkFeedbacks('tone', 'running', 'view', 'message', 'timer', 'offline'); }
    const shape = JSON.stringify([this.show.timers(), this.show.messages()]);
    if (shape !== this.shape) { this.shape = shape; clearTimeout(this.later); this.later = setTimeout(() => this.define(), 200); }
  }

  press(name, ...args) {
    const why = this.show.press(name, ...args);
    if (why) this.log('warn', `Knop deed niets: ${why}`);
  }

  define() {
    const timers = this.show.timers(), messages = this.show.messages(), first = (list) => list[0]?.id ?? '';
    const pick = (id, label, choices) => ({ type: 'dropdown', id, label, choices, default: first(choices), allowCustom: true });
    const simple = (name, id) => ({ name, options: [], callback: () => this.press(id) });
    this.setActionDefinitions({
      toggle: simple('Start of pauze', 'toggle'), start: simple('Start', 'start'), pause: simple('Pauze', 'pause'),
      next: simple('Volgende timer', 'next'), previous: simple('Vorige timer', 'previous'), reset: simple('Deze timer opnieuw', 'reset'),
      add: { name: 'Tijd erbij of eraf', options: [{ type: 'number', id: 'seconds', label: 'Seconden (min is eraf)', default: 60, min: -3600, max: 3600 }], callback: (e) => this.press('add', Number(e.options.seconds)) },
      play: { name: 'Bepaalde timer starten', options: [pick('timer', 'Timer', timers)], callback: (e) => this.press('play', String(e.options.timer)) },
      view: { name: 'Huidige tijd of zwart beeld', options: [{ type: 'dropdown', id: 'what', label: 'Beeld', default: 'black', choices: [{ id: 'black', label: 'Zwart beeld' }, { id: 'clock', label: 'Huidige tijd' }] }, HOW], callback: (e) => this.press('view', e.options.what, e.options.how) },
      message: { name: 'Bericht voor de spreker', options: [pick('message', 'Bericht', messages), HOW], callback: (e) => this.press('message', String(e.options.message), e.options.how) },
      hide: simple('Bericht verbergen', 'hide'),
      crew: { name: 'Bericht naar de crew', options: [{ type: 'textinput', id: 'text', label: 'Tekst', default: '' }], callback: (e) => this.press('crew', String(e.options.text ?? '')) },
    });
    const flag = (name, defaultStyle, options, test) => ({ type: 'boolean', name, defaultStyle, options, callback: (f) => test(this.show.marks(), f.options) });
    this.setFeedbackDefinitions({
      tone: flag('Kleur van de tijd', { bgcolor: COLOR.amber, color: COLOR.black }, [{ type: 'dropdown', id: 'tone', label: 'Als de tijd', default: 'warn', choices: [{ id: 'ok', label: 'ruim genoeg is (groen)' }, { id: 'warn', label: 'bijna om is (oranje)' }, { id: 'crit', label: 'heel krap is (rood)' }, { id: 'over', label: 'om is' }] }], (m, o) => m.tone === o.tone),
      running: flag('Klok loopt', { bgcolor: COLOR.green, color: COLOR.white }, [], (m) => m.running),
      view: flag('Huidige tijd of zwart beeld staat aan', { bgcolor: COLOR.red, color: COLOR.white }, [{ type: 'dropdown', id: 'what', label: 'Beeld', default: 'black', choices: [{ id: 'black', label: 'Zwart beeld' }, { id: 'clock', label: 'Huidige tijd' }] }], (m, o) => m.view === o.what),
      message: flag('Bericht is in beeld', { bgcolor: COLOR.amber, color: COLOR.black }, [pick('message', 'Bericht', messages)], (m, o) => !!m.stage && m.stage === o.message),
      timer: flag('Deze timer is aan de beurt', { bgcolor: COLOR.green, color: COLOR.white }, [pick('timer', 'Timer', timers)], (m, o) => !!m.cur && m.cur === o.timer),
      offline: { type: 'boolean', name: 'Geen verbinding met de show', defaultStyle: { bgcolor: COLOR.black, color: COLOR.dim }, options: [], callback: () => !this.show.ready },
    });
    const p = presets(this.label, COLOR, timers, messages);
    this.setPresetDefinitions(p.sections, p.presets);
    this.checkFeedbacks('message', 'timer');
  }
}
