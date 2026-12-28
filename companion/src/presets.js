// Kant-en-klare knoppen, om zo op je Stream Deck te slepen.
export function presets(label, C, timers, messages) {
  const v = (name) => `$(${label}:${name})`, out = {};
  const offline = { feedbackId: 'offline', options: {}, style: { bgcolor: C.grey, color: C.white } };
  const make = (id, name, text, actions = [], { size = '18', feedbacks = [], bgcolor = C.dark } = {}) => {
    out[id] = { type: 'simple', name, style: { text, size, color: C.white, bgcolor, show_topbar: false }, steps: [{ down: actions, up: [] }], feedbacks: [...feedbacks, offline] };
    return id;
  };
  const go = (actionId, options = {}) => [{ actionId, options }];
  const tones = [['ok', C.green, C.white], ['warn', C.amber, C.black], ['crit', C.red, C.white], ['over', C.red, C.white]].map(([tone, bgcolor, color]) => ({ feedbackId: 'tone', options: { tone }, style: { bgcolor, color } }));
  const on = (feedbackId, options, bgcolor, color = C.white) => ({ feedbackId, options, style: { bgcolor, color } });

  const clock = [
    make('time', 'Tijd, met start en pauze', `${v('time')}\\n${v('title')}`, go('toggle'), { size: '15', feedbacks: tones }),
    make('next_name', 'Volgende timer, met naam', `Volgende\\n${v('next')}`, go('next'), { size: '14' }),
    make('late', 'Uitloop', `Uitloop\\n${v('late')}`, [], { size: '14' }),
    make('now', 'Hoe laat is het', v('clock'), [], { size: '24' }),
  ];
  const control = [
    make('toggle', 'Start of pauze', 'Start\\nPauze', go('toggle'), { feedbacks: [on('running', {}, C.green)] }),
    make('next', 'Volgende', 'Volgende', go('next'), { size: '14' }), make('previous', 'Vorige', 'Vorige', go('previous')), make('reset', 'Deze timer opnieuw', 'Opnieuw', go('reset'), { size: '14' }),
    make('plus', '1 minuut erbij', '+1 min', go('add', { seconds: 60 })), make('minus', '1 minuut eraf', '−1 min', go('add', { seconds: -60 })),
  ];
  const screen = [
    make('clockview', 'Huidige tijd tonen', 'Huidige\\ntijd', go('view', { what: 'clock', how: 'toggle' }), { feedbacks: [on('view', { what: 'clock' }, C.amber, C.black)] }),
    make('black', 'Zwart beeld', 'Zwart\\nbeeld', go('view', { what: 'black', how: 'toggle' }), { feedbacks: [on('view', { what: 'black' }, C.red)] }),
    make('hide', 'Bericht verbergen', 'Bericht\\nweg', go('hide')),
  ];
  // Teksten uit de show: een $( zou Companion als variabele lezen.
  const plain = (t) => t.replaceAll('$(', '$ (');
  const msgs = messages.slice(0, 40).map((m) => make('message_' + m.id, m.label, plain(m.label), go('message', { message: m.id, how: 'toggle' }), { size: '14', feedbacks: [on('message', { message: m.id }, C.amber, C.black)] }));
  const list = timers.slice(0, 100).map((t) => make('timer_' + t.id, t.label, plain(t.label), go('play', { timer: t.id }), { size: '14', feedbacks: [on('timer', { timer: t.id }, C.green)] }));
  const group = (id, name, ids, description) => ({ id, name, description, type: 'simple', presets: ids });
  const sections = [{ id: 'control', name: 'Klok bedienen', definitions: [group('time', 'Tijd en stand', clock), group('buttons', 'Bediening', control), group('screen', 'Beeld voor de spreker', screen)] }];
  const show = [msgs.length && group('messages', 'Berichten voor de spreker', msgs), list.length && group('timers', 'Timers starten', list, 'Een druk op de knop start die timer meteen.')].filter(Boolean);
  if (show.length) sections.push({ id: 'show', name: 'Uit deze show', description: 'Deze knoppen horen bij de show die nu is verbonden.', definitions: show });
  return { sections, presets: out };
}
