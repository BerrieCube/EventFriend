import 'package:flutter/material.dart';

import '../format.dart';
import '../invoice.dart';
import '../invoice_source.dart';
import '../store.dart';
import 'common.dart';

/// Eén regel onder "Tarieven": wat je rekent.
String ratesStatus(String? calId) {
  final r = ratesFor(calId);
  if (r.base == null) return 'Nog niet ingevuld';
  return '${euro(r.base! / 100)} per ${r.perHour ? 'uur' : 'dag'}';
}

/// Standaardtarief en per opdrachtgever wat er anders is.
class RatesScreen extends StatelessWidget {
  const RatesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Tarieven')),
        body: StoreBuilder(builder: (context) {
          Widget tile(String title, String? calId) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    title: Text(title),
                    subtitle: Text([
                      ratesStatus(calId),
                      if (calId != null)
                        storedRates(calId).isEmpty
                            ? 'standaardtarief'
                            : 'eigen tarief',
                    ].join(' · ')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => editRates(context, calId, title),
                  ),
                ),
              );
          return ListView(padding: const EdgeInsets.all(16), children: [
            const Text(
                'Voor de voorbeeldfactuur. Alles zonder btw. Je tarieven staan '
                'bij je eigen gegevens.',
                style: TextStyle(color: muted)),
            const SizedBox(height: 12),
            tile('Standaardtarief', null),
            const SectionTitle('Per opdrachtgever'),
            for (final c in store.calendars)
              if (!c.personal) tile(c.name, c.id),
            tile('Eigen klussen', 'manual'),
          ]);
        }),
      );
}

Future<void> editRates(BuildContext context, String? calId, String title) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => _RatesForm(calId: calId, title: title)));

/// Een prijs in centen; leeg is null. Niet ok = onleesbaar, of delen van een
/// cent.
({bool ok, int? cents}) parseCents(String text, {bool negative = false}) {
  if (text.trim().isEmpty) return (ok: true, cents: null);
  final v = parseNum(text);
  if (v == null || (v < 0 && !negative)) return (ok: false, cents: null);
  final cents = (v * 100).round();
  return (ok: (v * 100 - cents).abs() < 1e-6, cents: cents);
}

class _RatesForm extends StatefulWidget {
  final String? calId;
  final String title;
  const _RatesForm({required this.calId, required this.title});

  @override
  State<_RatesForm> createState() => _RatesFormState();
}

class _RatesFormState extends State<_RatesForm> {
  late final _own = storedRates(widget.calId);
  late final Rates _standard = ratesFor(null);
  late bool? _perHour = _own['perHour'] as bool?;
  late bool? _perRide = _own['travelPerRide'] as bool?;
  late int? _vat = _own['vat'] as int?;
  late final _fields = {
    for (final k in const ['base', 'overtime', 'travel', 'km'])
      k: TextEditingController(
          text: _own[k] is num ? nf((_own[k] as num) / 100, 2) : ''),
    'dayMinutes': TextEditingController(
        text: _own['dayMinutes'] is num
            ? kmText((_own['dayMinutes'] as num) / 60)
            : ''),
    'travelFree': TextEditingController(
        text: _own['travelFree'] is num ? '${_own['travelFree']}' : ''),
  };
  String? _error;

  bool get _client => widget.calId != null;
  bool get _hour => _perHour ?? (_client && _standard.perHour);

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final out = <String, Object?>{
      'perHour': _perHour,
      'travelPerRide': _perRide,
      'vat': _vat,
    };
    for (final k in const ['base', 'overtime', 'travel', 'km']) {
      final v = parseCents(_fields[k]!.text);
      if (!v.ok) {
        setState(() => _error =
            'Vul bedragen in hele centen in, bijvoorbeeld 12,50 of 0,25.');
        return;
      }
      out[k] = v.cents;
    }
    final day = _fields['dayMinutes']!.text, free = _fields['travelFree']!.text;
    if (day.trim().isNotEmpty) {
      final h = parseAmount(day);
      if (h == null || h <= 0 || h > 24) {
        setState(() => _error = 'Een dag duurt tussen 0 en 24 uur.');
        return;
      }
      out['dayMinutes'] = (h * 60).round();
    }
    if (free.trim().isNotEmpty) {
      final m = parseAmount(free);
      if (m == null) {
        setState(() => _error = 'Vul de gratis reistijd in hele minuten in.');
        return;
      }
      out['travelFree'] = m.round();
    }
    await saveRates(widget.calId, out);
    if (mounted) Navigator.pop(context);
  }

  Widget _field(String key, String label, String standard,
          {String? prefix, String? suffix, String? helper}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: _fields[key],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
              labelText: label,
              prefixText: prefix,
              suffixText: suffix,
              helperText: [
                if (helper != null) helper,
                if (standard.isNotEmpty) standard,
              ].join(' '),
              helperMaxLines: 3),
        ),
      );

  /// Wat er geldt als je het veld leeg laat.
  String _empty(int? cents) => !_client
      ? ''
      : cents == null
          ? 'Leeg: standaardtarief, dat is nog niet ingevuld.'
          : 'Leeg: standaardtarief, ${euro(cents / 100)}.';

  Widget _choice<T>(String label, T? value, Map<T, String> names, T standard,
          ValueChanged<T?> onChanged) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<T?>(
          initialValue: _client ? value : value ?? standard,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            if (_client)
              DropdownMenuItem(child: Text('Standaard (${names[standard]})')),
            for (final e in names.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => onChanged(v)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = _standard;
    final unitDiffers = _client && _hour != s.perHour;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: [
        TextButton(onPressed: _save, child: const Text('Opslaan')),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(
            _client
                ? 'Vul alleen in wat anders is dan je standaardtarief. Alles zonder btw.'
                : 'Geldt voor elke opdrachtgever zonder eigen tarief. Alles zonder btw. '
                    'Vul 0 in voor wat je nooit rekent.',
            style: const TextStyle(color: muted)),
        const SectionTitle('Werk'),
        _choice<bool>('Ik reken per', _perHour,
            const {false: 'Dag', true: 'Uur'}, s.perHour, (v) => _perHour = v),
        _field(
            'base',
            _hour ? 'Uurtarief' : 'Dagtarief',
            unitDiffers
                ? 'Vul dit in: je standaardtarief is per ${s.perHour ? 'uur' : 'dag'}.'
                : _empty(s.base),
            prefix: '€ '),
        _field(
            'dayMinutes',
            _hour ? 'Overuren na' : 'Een dag duurt',
            _client
                ? 'Leeg: standaard, ${kmText(s.dayMinutes / 60)} uur.'
                : 'Leeg: 10 uur.',
            suffix: 'uur',
            helper: _hour ? null : 'Alles daarna zijn overuren.'),
        _field('overtime', 'Overuur', _empty(s.overtime),
            prefix: '€ ', suffix: 'per uur'),
        const SectionTitle('Reizen'),
        _field('travel', 'Reistijd', _empty(s.travel),
            prefix: '€ ', suffix: 'per uur'),
        _field(
            'travelFree',
            'Gratis reistijd',
            _client
                ? 'Leeg: standaard, ${s.travelFree} minuten.'
                : 'Leeg: 60 minuten, het eerste uur.',
            suffix: 'min'),
        _choice<bool>(
            'Gratis reistijd geldt voor',
            _perRide,
            const {true: 'Elke rit apart', false: 'Heen en terug samen'},
            s.travelPerRide,
            (v) => _perRide = v),
        _field('km', 'Kilometer', _empty(s.km),
            prefix: '€ ', suffix: 'per km'),
        const SectionTitle('Btw op je factuur'),
        _choice<int>('Btw', _vat, {for (final v in vatRates) v: '$v%'}, s.vat,
            (v) => _vat = v),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 4),
        SizedBox(
            height: 52,
            child: FilledButton(onPressed: _save, child: const Text('Opslaan'))),
        if (_client && _own.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextButton(
              onPressed: () async {
                if (!await confirm(context, 'Eigen tarief weghalen?',
                    'Voor ${widget.title} geldt daarna je standaardtarief.',
                    ok: 'Weghalen')) {
                  return;
                }
                await saveRates(widget.calId, {});
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Eigen tarief weghalen')),
        ],
      ]),
    );
  }
}
