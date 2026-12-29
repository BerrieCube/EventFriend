import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../format.dart';
import '../invoice.dart';
import '../invoice_export.dart';
import '../invoice_source.dart';
import '../moneybird.dart';
import '../receipts.dart';
import '../store.dart';
import '../travel.dart';
import 'common.dart';
import 'expenses.dart';
import 'moneybird.dart';
import 'rates.dart';

/// Voorbeeldfactuur voor klussen van één opdrachtgever. Wat je hier aanpast
/// geldt alleen voor dit voorbeeld; klussen en tarieven veranderen niet.
class InvoiceScreen extends StatefulWidget {
  final String client;
  final List<Job> jobs;
  const InvoiceScreen({super.key, required this.client, required this.jobs});

  @override
  State<InvoiceScreen> createState() => _InvoiceScreenState();
}

class _InvoiceScreenState extends State<InvoiceScreen> {
  late Invoice _invoice = invoiceFor(widget.client, widget.jobs);
  bool _edited = false;
  bool _filling = false;
  String? _filled; // wat er vanzelf is ingevuld

  @override
  void initState() {
    super.initState();
    if (store.autoTravel && store.homeAddress.isNotEmpty) _fill();
  }

  /// Lege kilometers en onbekende reistijd vanzelf laten invullen.
  Future<void> _fill() async {
    _filling = true;
    var n = (km: 0, travel: 0);
    try {
      n = await fillTravel(widget.jobs).timeout(const Duration(seconds: 60));
    } catch (_) {
      // Te traag of geen internet: bij de klus staat wat er ontbreekt.
    }
    if (!mounted) return;
    setState(() => _filling = false);
    if (n.km == 0 && n.travel == 0) return;
    final what = [
      if (n.km > 0) 'kilometers bij ${count(n.km, 'klus', 'klussen')}',
      if (n.travel > 0) 'reistijd bij ${count(n.travel, 'klus', 'klussen')}',
    ].join(' en ');
    setState(() => _filled = 'Vanzelf ingevuld: $what. Kijk het even na.'
        '${_edited ? ' Tik rechtsboven op opnieuw berekenen om het mee te nemen.' : ''}');
    if (!_edited) await _rebuild(ask: false);
  }

  /// Kilometers en reistijd van een klus invullen, en dan opnieuw rekenen.
  Future<void> _travel(Job job) async {
    List<Object?> now() => [
          store.meta(job.key).toMap().toString(),
          for (final j in widget.jobs) ...[
            store.kmFor(j),
            store.zeroKm(j.key),
            store.travelFor(j)?.minutes
          ],
        ];
    final before = now();
    await editExpenses(context, job);
    if (!mounted || listEquals(before, now())) return;
    await _rebuild(ask: _edited);
  }

  void _change(VoidCallback f) => setState(() {
        f();
        _edited = true;
      });

  /// Bij meer agenda's met dezelfde naam: de eerste.
  String get _calId => widget.jobs.first.calId;

  bool get _noRates => ratesFor(_calId).base == null;

  Future<void> _rates() async {
    await editRates(context, _calId, widget.client);
    if (mounted) await _rebuild(ask: _edited);
  }

  Future<void> _rebuild({bool ask = true}) async {
    if (ask &&
        !await confirm(context, 'Opnieuw berekenen?',
            'Wat je in dit voorbeeld zelf hebt aangepast, vervalt.',
            ok: 'Opnieuw berekenen')) {
      return;
    }
    if (!mounted) return;
    final off = {for (final s in _invoice.all) if (!s.included) s.job.key};
    setState(() {
      _invoice = invoiceFor(widget.client, widget.jobs);
      for (final s in _invoice.all) {
        s.included = !off.contains(s.job.key);
      }
      _edited = false;
    });
  }

  void _say(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  /// Een onvolledig voorbeeld delen geeft een te laag totaal: eerst afmaken.
  bool _ready() {
    if (_filling) {
      _say('Kilometers en reistijd worden nog opgezocht. Even geduld.');
      return false;
    }
    if (_invoice.lines.isEmpty) {
      _say('Er staan geen regels op dit voorbeeld.');
      return false;
    }
    if (_invoice.incomplete) {
      _say('Er mist nog een tarief. Vul het in of haal die regel weg.');
      return false;
    }
    return true;
  }

  String get _fileName {
    final safe =
        widget.client.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    return 'Voorbeeldfactuur ${safe.isEmpty ? 'klussen' : safe}';
  }

  Future<void> _share(String kind) async {
    if (!_ready()) return;
    try {
      switch (kind) {
        case 'pdf':
          await Printing.sharePdf(
              bytes: await invoicePdf(_invoice), filename: '$_fileName.pdf');
        case 'xlsx':
          final uri = await FilePicker.saveFile(
              fileName: '$_fileName.xlsx',
              bytes: invoiceXlsx(_invoice),
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
          if (uri != null && mounted) _say('Excel-bestand bewaard');
        case 'copy':
          await Clipboard.setData(ClipboardData(text: invoiceText(_invoice)));
          if (mounted) _say('Regels gekopieerd');
      }
    } catch (e) {
      if (mounted) _say('Dat is niet gelukt: $e');
    }
  }

  Future<void> _moneybird() async {
    if (!_ready()) return;
    if (_invoice.vatUnknown) {
      _say('Kies eerst bij elk bonnetje het btw-tarief.');
      return;
    }
    final made = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => MoneybirdDraftScreen(invoice: _invoice, calId: _calId)));
    if (made != true || !mounted) return;
    // Het concept staat er: dit voorbeeld is klaar.
    setState(() => _edited = false);
    await Future<void>.delayed(Duration.zero); // eerst mag de pagina weer dicht
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _title(InvoiceSection s) async {
    final project = TextEditingController(text: s.project);
    final title = TextEditingController(text: s.title);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Kop van deze klus'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: project,
                autofocus: s.project == null,
                decoration: const InputDecoration(
                    labelText: 'Projectnummer', hintText: 'mag leeg blijven')),
            const SizedBox(height: 12),
            TextField(
                controller: title,
                decoration: const InputDecoration(labelText: 'Omschrijving')),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Annuleren')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Opslaan')),
        ],
      ),
    );
    if (ok == true && mounted) {
      _change(() {
        s.project = project.text.trim();
        if (title.text.trim().isNotEmpty) s.title = title.text.trim();
      });
    }
  }

  Future<void> _line(InvoiceSection s, [InvoiceLine? line]) async {
    final job = store.job(s.job.key);
    final r = await showDialog<_LineResult>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _LineDialog(line, ratesFor(job?.calId)));
    if (r == null || !mounted) return;
    _change(() {
      if (line != null) {
        final i = s.lines.indexOf(line);
        r.line == null ? s.lines.removeAt(i) : s.lines[i] = r.line!;
      } else if (r.line != null) {
        s.lines.add(r.line!);
      }
    });
  }

  /// Het btw-tarief van de bon; bij een bonnetje ook daar onthouden.
  Future<void> _vat(InvoiceLine l, ReceiptVat vat) async {
    _change(() => l.setPriceVat(vat.percent ?? 0));
    final job = l.receipt == null
        ? null
        : widget.jobs
            .expand((j) => store.receiptsFor(j.key))
            .where((r) => r.id == l.receipt)
            .firstOrNull;
    if (job != null) await store.saveReceipt(job..vat = vat);
  }

  Widget _amount(int? cents, {TextStyle? style}) => Text(centsText(cents),
      textAlign: TextAlign.right,
      style: (style ?? const TextStyle()).copyWith(
          fontFeatures: const [FontFeature.tabularFigures()]));

  Widget _lineTile(InvoiceSection s, InvoiceLine l) {
    final error = Theme.of(context).colorScheme.error;
    return InkWell(
      onTap: () => _line(s, l),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.text),
                l.price == null
                    ? Text('${qtyText(l.qty)} ${l.unit}: tarief ontbreekt',
                        style: TextStyle(color: error))
                    : Text(
                        '${qtyText(l.qty)}${l.unit.isEmpty ? '' : ' ${l.unit}'}'
                        ' × ${centsText(l.price)} · btw ${l.vat}%',
                        style: const TextStyle(color: muted, fontSize: 13)),
              ]),
            ),
            const SizedBox(width: 12),
            _amount(l.amount, style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
          if (l.vatUnknown) ...[
            const SizedBox(height: 6),
            const Text(
                'Zit er btw in dit bedrag? Kies het tarief van de bon, dan wordt '
                'het bedrag zonder btw uitgerekend.',
                style: TextStyle(color: Color(0xFFEF9F27), fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final v in ReceiptVat.values)
                ActionChip(label: Text(v.label), onPressed: () => _vat(l, v)),
            ]),
          ],
        ]),
      ),
    );
  }

  /// Waarom kilometers of reistijd ontbreken, met de kortste weg erheen.
  Widget _missing(InvoiceSection s) {
    final job = widget.jobs.where((j) => j.key == s.job.key).firstOrNull;
    if (job == null) return const SizedBox.shrink();
    final place = job.location.trim();
    final why = place.isEmpty
        ? 'Deze klus heeft geen locatie, dus de app kan niets opzoeken.'
            '${s.travelMissing ? ' Reistijd kun je hieronder als regel toevoegen.' : ''}'
        : placeUnsure(job)
            ? 'De app weet niet zeker welke plek "$place" is.'
            : null;
    final what = [
      if (s.kmMissing) 'kilometers',
      if (s.travelMissing && place.isNotEmpty) 'reistijd',
    ].join(' en ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(36, 0, 14, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (why != null)
          Text(why, style: const TextStyle(color: muted, fontSize: 13)),
        if (what.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton.icon(
                onPressed: _filling ? null : () => _travel(job),
                icon: const Icon(Icons.directions_car_outlined, size: 18),
                label: Text(
                    '${what[0].toUpperCase()}${what.substring(1)} invullen')),
          ),
      ]),
    );
  }

  Widget _section(InvoiceSection s) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Checkbox(
                  value: s.included,
                  semanticLabel: 'Klus op de factuur',
                  onChanged: (v) => setState(() => s.included = v!)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.heading,
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: s.included ? null : muted)),
                        Text(sectionWhen(s),
                            style: const TextStyle(color: muted, fontSize: 13)),
                      ]),
                ),
              ),
              IconButton(
                  tooltip: 'Kop en projectnummer wijzigen',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: s.included ? () => _title(s) : null),
            ]),
            if (s.included) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
                child: Text(
                    [
                      s.source,
                      if (s.project == null) 'Geen projectnummer gevonden',
                    ].join(' · '),
                    style: const TextStyle(color: muted, fontSize: 13)),
              ),
              for (final n in [
                ...s.notes,
                if (s.kmMissing) 'Er zijn geen kilometers ingevuld.',
              ])
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 2),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline,
                            size: 16, color: Color(0xFFEF9F27)),
                        const SizedBox(width: 6),
                        Expanded(
                            child: Text(n, style: const TextStyle(fontSize: 13))),
                      ]),
                ),
              if (s.kmMissing || s.travelMissing) _missing(s),
              for (final l in s.lines) _lineTile(s, l),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                child: TextButton.icon(
                    onPressed: () => _line(s),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Regel toevoegen')),
              ),
            ],
          ]),
        ),
      );

  Widget _totals() {
    Widget row(String a, int c, {TextStyle? style}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: style)),
            _amount(c, style: style),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_invoice.incomplete)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                  'Nog niet compleet: er mist een tarief. Regels zonder '
                  'tarief tellen nog niet mee.',
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          row('Totaal zonder btw', _invoice.subtotal),
          for (final (rate, base, vat) in _invoice.vat)
            row('Btw $rate% over ${centsText(base)}', vat),
          const Divider(),
          row('Totaal', _invoice.total,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_edited,
        onPopInvokedWithResult: (done, _) async {
          if (done) return;
          final nav = Navigator.of(context);
          if (await confirm(context, 'Voorbeeld sluiten?',
              'Wat je hier hebt aangepast wordt niet bewaard. Deel het eerst als pdf of Excel als je het wilt houden.',
              ok: 'Sluiten')) {
            setState(() => _edited = false);
            nav.pop();
          }
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('Voorbeeldfactuur'), actions: [
            IconButton(
                tooltip: 'Tarieven van ${widget.client}',
                icon: const Icon(Icons.euro),
                onPressed: _rates),
            IconButton(
                tooltip: 'Opnieuw berekenen',
                icon: const Icon(Icons.refresh),
                onPressed: () => _rebuild(ask: _edited)),
          ]),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  children: [
                    Text(widget.client,
                        style: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    const Text(
                        '$sampleTitle. Alle prijzen zijn zonder btw. Tik op een '
                        'regel om hem aan te passen.',
                        style: TextStyle(color: muted)),
                    const SizedBox(height: 12),
                    if (_filling)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Row(children: [
                          SizedBox(
                              width: 16,
                              height: 16,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2)),
                          SizedBox(width: 10),
                          Expanded(
                              child: Text('Kilometers en reistijd opzoeken…')),
                        ]),
                      )
                    else if (_filled != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(_filled!),
                      ),
                    if (_noRates)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Er is nog geen tarief ingevuld',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 4),
                                  const Text(
                                      'Zonder tarief kan de app geen bedrag uitrekenen. '
                                      'Vul in wat je per dag of per uur rekent.',
                                      style: TextStyle(color: muted)),
                                  const SizedBox(height: 10),
                                  FilledButton(
                                      onPressed: _rates,
                                      child: const Text('Tarieven invullen')),
                                ]),
                          ),
                        ),
                      ),
                    for (final s in _invoice.all) _section(s),
                    _totals(),
                    if (moneybird.linked) ...[
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 52,
                        child: FilledButton.icon(
                            onPressed: _moneybird,
                            icon: const Icon(Icons.cloud_upload_outlined,
                                size: 20),
                            label: const Text('Concept maken in Moneybird')),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton.icon(
                          onPressed: () => _share('pdf'),
                          icon: const Icon(Icons.picture_as_pdf_outlined,
                              size: 18),
                          label: const Text('Delen als pdf')),
                      OutlinedButton.icon(
                          onPressed: () => _share('xlsx'),
                          icon: const Icon(Icons.table_view_outlined, size: 18),
                          label: const Text('Excel-bestand')),
                      OutlinedButton.icon(
                          onPressed: () => _share('copy'),
                          icon: const Icon(Icons.copy, size: 18),
                          label: const Text('Regels kopiëren')),
                    ]),
                  ]),
            ),
          ),
        ),
      );
}

/// null als regel = weghalen.
class _LineResult {
  final InvoiceLine? line;
  const _LineResult(this.line);
}

class _LineDialog extends StatefulWidget {
  final InvoiceLine? line;
  final Rates rates;
  const _LineDialog(this.line, this.rates);

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late LineKind _kind = widget.line?.kind ?? LineKind.other;
  late final _text = TextEditingController(text: widget.line?.text);
  late final _qty = TextEditingController(
      text: widget.line == null ? '1' : qtyText(widget.line!.qty));
  late final _unit = TextEditingController(text: widget.line?.unit);
  late final _price = TextEditingController(
      text: widget.line?.price == null ? '' : nf(widget.line!.price! / 100, 2));
  late int _vat = widget.line?.vat ?? widget.rates.vat;
  String? _error;

  @override
  void dispose() {
    for (final c in [_text, _qty, _unit, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Snel een regel met je eigen tarief.
  void _preset(LineKind k, String text, String unit, int? price) =>
      setState(() {
        _kind = k;
        _text.text = text;
        _unit.text = unit;
        _price.text = price == null ? '' : nf(price / 100, 2);
      });

  void _save() {
    final qty = parseNum(_qty.text);
    final price = parseCents(_price.text, negative: true);
    if (_text.text.trim().isEmpty) {
      return setState(() => _error = 'Vul een omschrijving in.');
    }
    if (qty == null || (qty * 100 - (qty * 100).round()).abs() > 1e-6) {
      return setState(() => _error =
          'Vul het aantal in met hooguit twee cijfers achter de komma.');
    }
    if (!price.ok || price.cents == null) {
      return setState(() =>
          _error = 'Vul de prijs in hele centen in, bijvoorbeeld 12,50.');
    }
    final old = widget.line;
    Navigator.pop(
        context,
        _LineResult(InvoiceLine(
            kind: _kind,
            text: _text.text.trim(),
            unit: _unit.text.trim(),
            qty: toQty(qty),
            price: price.cents,
            vat: _vat,
            // Zelf een bedrag ingevuld: dat is zonder btw, zoals er staat.
            vatUnknown: old != null && old.vatUnknown && old.price == price.cents,
            receipt: old?.receipt)));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rates, hour = r.perHour;
    final work = widget.line?.kind == LineKind.work && !hour;
    return AlertDialog(
      title: Row(children: [
        Expanded(
            child: Text(widget.line == null ? 'Regel toevoegen' : 'Regel')),
        if (widget.line != null)
          IconButton(
              tooltip: 'Regel weghalen',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => Navigator.pop(context, const _LineResult(null))),
      ]),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.line == null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (k, name, text, unit, price) in [
                    (
                      LineKind.work, hour ? 'Uren' : 'Dag', 'Werkzaamheden',
                      hour ? 'uur' : 'dag', r.base //
                    ),
                    (LineKind.overtime, 'Overuren', 'Overuren', 'uur', r.overtime),
                    (LineKind.travel, 'Reistijd', 'Reistijd', 'uur', r.travel),
                    (LineKind.km, 'Kilometers', 'Kilometers', 'km', r.km),
                  ])
                    ActionChip(
                        label: Text(name),
                        onPressed: () => _preset(k, text, unit, price)),
                ]),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
                controller: _text,
                decoration: const InputDecoration(labelText: 'Omschrijving')),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                    controller: _qty,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true, signed: true),
                    decoration: const InputDecoration(labelText: 'Aantal')),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                    controller: _unit,
                    decoration: const InputDecoration(labelText: 'Eenheid')),
              ),
            ]),
            if (work) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(spacing: 6, children: [
                  ActionChip(
                      label: const Text('Halve dag'),
                      onPressed: () => setState(() {
                            _qty.text = '0,5';
                            _unit.text = 'dag';
                          })),
                  ActionChip(
                      label: const Text('Hele dag'),
                      onPressed: () => setState(() {
                            _qty.text = '1';
                            _unit.text = 'dag';
                          })),
                ]),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                decoration: const InputDecoration(
                    labelText: 'Prijs zonder btw', prefixText: '€ ')),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _vat,
              decoration:
                  const InputDecoration(labelText: 'Btw op de factuur'),
              items: [
                for (final v in vatRates)
                  DropdownMenuItem(value: v, child: Text('$v%')),
              ],
              onChanged: (v) => setState(() => _vat = v!),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuleren')),
        FilledButton(onPressed: _save, child: const Text('Opslaan')),
      ],
    );
  }
}
