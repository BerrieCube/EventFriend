import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../format.dart';
import '../invoice.dart';
import '../invoice_export.dart';
import '../moneybird.dart';
import '../store.dart';
import 'common.dart';

const _amber = Color(0xFFEF9F27);

/// Leesbare fout, ook als er iets onverwachts misgaat.
String _message(Object e) =>
    e is MoneybirdError ? e.message : 'Dat is niet gelukt. Probeer het opnieuw.';

void _say(BuildContext context, String t) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(t)));

Future<void> _open(BuildContext context, String link) async {
  final ok = await launchUrl(Uri.parse(link),
      mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) _say(context, 'Moneybird kon niet worden geopend.');
}

/// Vraagt het na en zet de klussen terug. Geeft true als het is gebeurd.
Future<bool> _undo(BuildContext context, Draft d) async {
  final jobs = count(d.marked.length, 'klus', 'klussen');
  if (!await confirm(
      context,
      'Ongedaan maken?',
      '${d.marked.isEmpty ? 'EventFriend vergeet dit concept.' : '$jobs ${d.marked.length == 1 ? 'gaat' : 'gaan'} terug naar "Te verwerken".'}\n\n'
          'Het concept in Moneybird blijft staan. Verwijder het daar zelf, '
          'anders krijg je later twee facturen.',
      ok: 'Terugzetten')) {
    return false;
  }
  await moneybird.undo(d);
  if (context.mounted) _say(context, 'Teruggezet. Verwijder het concept nog in Moneybird.');
  return true;
}

/// Instellingen, Klussen en reistijd, Moneybird.
class MoneybirdScreen extends StatefulWidget {
  const MoneybirdScreen({super.key});

  @override
  State<MoneybirdScreen> createState() => _MoneybirdScreenState();
}

class _MoneybirdScreenState extends State<MoneybirdScreen> {
  bool _busy = false;
  String? _error;

  static const _names = {
    'MONEYBIRD_TOKEN': 'de toegangssleutel (MONEYBIRD_TOKEN)',
    'MONEYBIRD_ADMINISTRATIE':
        'het nummer van de administratie (MONEYBIRD_ADMINISTRATIE)',
    'MONEYBIRD_GEBRUIKER':
        'het e-mailadres waarmee jij inlogt (MONEYBIRD_GEBRUIKER)',
  };

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      final missing = await moneybird.connect();
      if (missing.isNotEmpty) {
        error = 'Op je server ontbreekt nog: '
            '${missing.map((m) => _names[m] ?? m).join(', ')}.';
      }
    } catch (e) {
      error = _message(e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error == null) _say(context, 'De koppeling werkt.');
  }

  Widget _tile(Draft d) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${d.client} · ${centsText(d.subtotal)}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                  '${dateLong(d.created)} · ${count(d.jobs.length, 'klus', 'klussen')} · zonder btw',
                  style: const TextStyle(color: muted, fontSize: 13)),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(children: [
                  TextButton(
                      onPressed: () => _undo(context, d),
                      child: const Text('Ongedaan maken')),
                  if (d.link != null)
                    TextButton(
                        onPressed: () => _open(context, d.link!),
                        child: const Text('Openen in Moneybird')),
                ]),
              ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Moneybird')),
        body: StoreBuilder(builder: (context) {
          final drafts = moneybird.drafts, linked = moneybird.linked;
          final open = drafts.where((d) => !d.done), done = drafts.where((d) => d.done);
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(padding: const EdgeInsets.all(16), children: [
                const Text(
                    'EventFriend zet een conceptfactuur voor je klaar. Je '
                    'controleert en verstuurt hem zelf in Moneybird.',
                    style: TextStyle(color: muted)),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(linked ? 'Gekoppeld' : 'Niet gekoppeld',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(
                              linked
                                  ? 'Concepten gaan naar de administratie '
                                      '"${moneybird.adminName}".'
                                  : 'Je zet de toegangssleutel van Moneybird op '
                                      'je eigen server, niet in deze app. Is dat '
                                      'gedaan, controleer dan hier de verbinding.',
                              style: const TextStyle(color: muted)),
                          if (_error != null) ...[
                            const SizedBox(height: 8),
                            Text(_error!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                          ],
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 4, children: [
                            FilledButton(
                                onPressed: _busy ? null : _check,
                                child: Text(_busy
                                    ? 'Controleren…'
                                    : linked
                                        ? 'Opnieuw controleren'
                                        : 'Verbinding controleren')),
                            if (linked)
                              TextButton(
                                  onPressed: () async {
                                    if (await confirm(
                                        context,
                                        'Koppeling uitzetten?',
                                        'De knop voor Moneybird verdwijnt uit de app. '
                                            'De sleutel op je server en je concepten blijven staan.',
                                        ok: 'Uitzetten')) {
                                      await moneybird.unlink();
                                    }
                                  },
                                  child: const Text('Uitzetten')),
                          ]),
                        ]),
                  ),
                ),
                if (open.isNotEmpty) ...[
                  const SectionTitle('Nog niet zeker'),
                  for (final d in open) PendingDraft(d),
                ],
                if (done.isNotEmpty) ...[
                  const SectionTitle('Gemaakte concepten'),
                  for (final d in done) _tile(d),
                ],
              ]),
            ),
          );
        }),
      );
}

/// Een opdracht waarvan niet zeker is of hij is aangekomen.
class PendingDraft extends StatefulWidget {
  final Draft draft;
  final ValueChanged<Draft>? onMade;
  const PendingDraft(this.draft, {super.key, this.onMade});

  @override
  State<PendingDraft> createState() => _PendingDraftState();
}

class _PendingDraftState extends State<PendingDraft> {
  bool _busy = false;
  String? _error;

  Future<void> _retry() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await moneybird.retry(widget.draft);
      if (mounted) _say(context, 'Het concept staat in Moneybird.');
      widget.onMade?.call(d);
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _settle(bool exists) async {
    final d = widget.draft;
    if (!await confirm(
        context,
        exists ? 'Concept staat er?' : 'Concept staat er niet?',
        exists
            ? 'De klussen gaan uit "Te verwerken".'
            : 'EventFriend vergeet deze poging, dan kun je een nieuw concept maken. '
                'Kijk eerst goed bij de concepten in Moneybird, anders krijg je er twee.',
        ok: exists ? 'Staat er' : 'Staat er niet')) {
      return;
    }
    await moneybird.settle(d, exists: exists);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft, retry = d.canRetry(moneybird.now());
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.help_outline, size: 18, color: _amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${d.client} · ${centsText(d.subtotal)}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
                retry
                    ? 'Er kwam geen antwoord, dus het is niet zeker of dit concept '
                        'is gemaakt. Opnieuw proberen is veilig: je krijgt nooit een '
                        'dubbele factuur.'
                    : 'Het is niet zeker of dit concept is gemaakt. Kijk bij je '
                        'concepten in Moneybird of het er staat.',
                style: const TextStyle(color: muted)),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              if (retry)
                FilledButton(
                    onPressed: _busy ? null : _retry,
                    child: Text(_busy ? 'Bezig…' : 'Opnieuw proberen'))
              else ...[
                FilledButton(
                    onPressed: () => _open(context,
                        'https://moneybird.com/${d.admin}/sales_invoices'),
                    child: const Text('Kijken in Moneybird')),
                OutlinedButton(
                    onPressed: () => _settle(true),
                    child: const Text('Staat er')),
                OutlinedButton(
                    onPressed: () => _settle(false),
                    child: const Text('Staat er niet')),
              ],
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Contact kiezen, controleren en het concept maken. Sluit met true als het
/// concept er staat.
class MoneybirdDraftScreen extends StatefulWidget {
  final Invoice invoice;
  final String calId;
  const MoneybirdDraftScreen(
      {super.key, required this.invoice, required this.calId});

  @override
  State<MoneybirdDraftScreen> createState() => _MoneybirdDraftScreenState();
}

class _MoneybirdDraftScreenState extends State<MoneybirdDraftScreen> {
  ({List<MbTax> tax, List<MbLedger> ledgers})? _choices;
  ({String id, String name})? _contact;
  final _tax = <int, String>{};
  String? _ledger, _loadError, _error;
  bool _busy = false, _undone = false;
  Draft? _made;

  Invoice get _invoice => widget.invoice;
  List<String> get _jobs => [
        for (final s in _invoice.sections)
          if (s.lines.isNotEmpty) s.job.key
      ];

  @override
  void initState() {
    super.initState();
    _contact = moneybird.contactFor(widget.calId);
    _load();
  }

  List<MbTax> _options(int percent) => [
        for (final t in _choices!.tax)
          if (t.percent == percent) t
      ];

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final c = await moneybird.choices();
      if (!mounted) return;
      setState(() {
        _choices = c;
        // Eén mogelijkheid, of de vorige keuze: dan hoef je niets te doen.
        for (final (p, _, _) in _invoice.vat) {
          final o = _options(p), old = moneybird.taxFor(p);
          final id = o.length == 1
              ? o.first.id
              : o.any((t) => t.id == old)
                  ? old
                  : null;
          if (id != null) _tax[p] = id;
        }
        _ledger = c.ledgers.length == 1
            ? c.ledgers.first.id
            : c.ledgers.any((l) => l.id == moneybird.ledger)
                ? moneybird.ledger
                : null;
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = _message(e));
    }
  }

  Future<void> _pick() async {
    final c = await showDialog<MbContact>(
        context: context,
        builder: (_) =>
            _ContactDialog(widget.calId == 'manual' ? '' : _invoice.client));
    if (c == null || !mounted) return;
    setState(() => _contact = (id: c.id, name: c.name));
    await moneybird.saveContact(widget.calId, c);
  }

  Future<void> _create() async {
    if (_busy) return;
    if (_contact == null) {
      return setState(() => _error = 'Kies eerst een contact.');
    }
    if (_invoice.vat.any((v) => !_tax.containsKey(v.$1))) {
      return setState(() => _error = 'Kies eerst het btw-tarief.');
    }
    if (_ledger == null && _choices!.ledgers.isNotEmpty) {
      return setState(() => _error = 'Kies eerst de omzetcategorie.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final earlier = moneybird.draftsWith(_jobs).where((d) => d.done);
      final processed = _jobs
          .map(store.job)
          .where((j) => j != null && store.isInvoiced(j))
          .length;
      if (earlier.isNotEmpty || processed > 0) {
        if (!await confirm(
            context,
            'Toch nog een concept maken?',
            earlier.isNotEmpty
                ? 'Een of meer van deze klussen staan al op een concept van '
                    '${dateLong(earlier.first.created)}. Dan krijg je ze dubbel.'
                : '${count(processed, 'klus is', 'klussen zijn')} al als '
                    'gefactureerd gemarkeerd.',
            ok: 'Toch maken')) {
          return;
        }
      }
      final d = await moneybird.create(_invoice,
          contact: _contact!.id, tax: _tax, ledger: _ledger, when: sectionWhen);
      if (mounted) setState(() => _made = d);
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String a, int cents, {bool bold = false}) {
    final style = bold
        ? const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(a, style: style)),
        const SizedBox(width: 12),
        Text(centsText(cents), style: style),
      ]),
    );
  }

  Widget _card(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children),
          ),
        ),
      );

  List<Widget> _form() => [
        Text('Naar de administratie "${moneybird.adminName}". Er wordt niets verstuurd.',
            style: const TextStyle(color: muted)),
        const SizedBox(height: 12),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.business_outlined),
            title: Text(_contact?.name ?? 'Kies een contact'),
            subtitle: const Text('Contact in Moneybird'),
            trailing: const Icon(Icons.edit_outlined),
            onTap: _busy ? null : _pick,
          ),
        ),
        const SizedBox(height: 12),
        for (final (p, _, _) in _invoice.vat)
          if (_options(p).isEmpty)
            _card([
              Text('In Moneybird staat geen actief btw-tarief van $p%.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error))
            ])
          else if (_options(p).length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonFormField<String>(
                initialValue: _tax[p],
                isExpanded: true,
                decoration: InputDecoration(
                    labelText: 'Welk tarief van $p% in Moneybird?'),
                items: [
                  for (final t in _options(p))
                    DropdownMenuItem(value: t.id, child: Text(t.name)),
                ],
                onChanged: (v) {
                  setState(() => _tax[p] = v!);
                  moneybird.saveTax(p, v!);
                },
              ),
            ),
        if (_choices!.ledgers.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: _ledger,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Omzetcategorie'),
              items: [
                for (final l in _choices!.ledgers)
                  DropdownMenuItem(value: l.id, child: Text(l.name)),
              ],
              onChanged: (v) {
                setState(() => _ledger = v);
                moneybird.saveLedger(v!);
              },
            ),
          ),
        _card([
          for (final s in _invoice.sections)
            if (s.lines.isNotEmpty) ...[
              Text(s.heading,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(sectionWhen(s),
                  style: const TextStyle(color: muted, fontSize: 13)),
              for (final l in s.lines)
                _row('${qtyText(l.qty)} ${l.unit}'.trim() + ' · ${l.text}',
                    l.amount ?? 0),
              const Divider(),
            ],
          _row('Totaal zonder btw', _invoice.subtotal),
          for (final (rate, _, vat) in _invoice.vat) _row('Btw $rate%', vat),
          _row('Totaal', _invoice.total, bold: true),
        ]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        SizedBox(
          height: 52,
          child: FilledButton(
              onPressed: _busy ? null : _create,
              child: Text(_busy ? 'Concept maken…' : 'Concept maken')),
        ),
      ];

  List<Widget> _done(Draft d) => [
        Row(children: [
          Icon(_undone ? Icons.undo : Icons.task_alt,
              color: _undone ? muted : const Color(0xFF4CAF7A)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                _undone ? 'Klussen teruggezet' : 'Concept staat in Moneybird',
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
            _undone
                ? 'Verwijder het concept nog in Moneybird.'
                : 'Nog niet verstuurd. Controleer het concept en verstuur het daar zelf.',
            style: const TextStyle(color: muted)),
        const SizedBox(height: 12),
        _card([
          _row('Totaal zonder btw', d.subtotal),
          _row('Btw', d.total - d.subtotal),
          _row('Totaal', d.total, bold: true),
          if (d.subtotal != _invoice.subtotal || d.total != _invoice.total) ...[
            const SizedBox(height: 6),
            Text(
                d.subtotal == _invoice.subtotal &&
                        (d.total - _invoice.total).abs() <= 5
                    ? 'Moneybird rondt de btw iets anders af. EventFriend kwam op '
                        '${centsText(_invoice.total)}.'
                    : 'Let op: EventFriend kwam op ${centsText(_invoice.subtotal)} '
                        'zonder btw en ${centsText(_invoice.total)} in totaal. '
                        'Controleer het concept goed.',
                style: const TextStyle(color: _amber)),
          ],
        ]),
        if (!_undone && d.marked.isNotEmpty)
          Text(
              '${count(d.marked.length, 'klus is', 'klussen zijn')} uit "Te verwerken" gehaald.',
              style: const TextStyle(color: muted)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (d.link != null)
            FilledButton.icon(
                onPressed: () => _open(context, d.link!),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Openen in Moneybird')),
          if (!_undone)
            OutlinedButton(
                onPressed: () async {
                  if (await _undo(context, d) && mounted) {
                    setState(() => _undone = true);
                  }
                },
                child: const Text('Ongedaan maken')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Klaar')),
        ]),
      ];

  @override
  Widget build(BuildContext context) => PopScope(
        // Terug na het maken sluit ook het voorbeeld; tijdens het maken wachten.
        canPop: !_busy && _made == null,
        onPopInvokedWithResult: (done, _) {
          if (!done && _made != null) Navigator.pop(context, true);
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('Concept in Moneybird')),
          body: StoreBuilder(builder: (context) {
            final pending =
                moneybird.draftsWith(_jobs).where((d) => !d.done).toList();
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    children: [
                      Text(_invoice.client,
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      if (_made != null)
                        ..._done(_made!)
                      else if (pending.isNotEmpty && !_busy) ...[
                        const Text(
                            'Van deze klussen is al een poging gedaan. Maak die '
                            'eerst af.',
                            style: TextStyle(color: muted)),
                        const SizedBox(height: 12),
                        for (final d in pending)
                          PendingDraft(d, key: ValueKey(d.id), onMade: (d) {
                            if (mounted) setState(() => _made = d);
                          }),
                      ] else if (_choices != null)
                        ..._form()
                      else if (_loadError != null) ...[
                        Text(_loadError!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton(
                              onPressed: _load,
                              child: const Text('Opnieuw proberen')),
                        ),
                      ] else
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                    ]),
              ),
            );
          }),
        ),
      );
}

class _ContactDialog extends StatefulWidget {
  final String query;
  const _ContactDialog(this.query);

  @override
  State<_ContactDialog> createState() => _ContactDialogState();
}

class _ContactDialogState extends State<_ContactDialog> {
  late final _query = TextEditingController(text: widget.query);
  List<MbContact>? _list;
  String? _error;
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final n = ++_n; // een trager eerder antwoord telt niet meer
    setState(() {
      _list = null;
      _error = null;
    });
    try {
      final list = await moneybird.contacts(_query.text.trim());
      if (mounted && n == _n) setState(() => _list = list);
    } catch (e) {
      if (mounted && n == _n) setState(() => _error = _message(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Contact kiezen'),
        content: SizedBox(
          width: 420,
          height: 380,
          child: Column(children: [
            TextField(
              controller: _query,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                  labelText: 'Zoeken in Moneybird',
                  suffixIcon: IconButton(
                      tooltip: 'Zoeken',
                      icon: const Icon(Icons.search),
                      onPressed: _search)),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _error != null
                  ? Text(_error!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error))
                  : _list == null
                      ? const Center(child: CircularProgressIndicator())
                      : _list!.isEmpty
                          ? const Text(
                              'Niets gevonden. Zoek op een deel van de naam. '
                              'Een nieuw contact maak je in Moneybird.',
                              style: TextStyle(color: muted))
                          : ListView(children: [
                              for (final c in _list!)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(c.name),
                                  subtitle:
                                      c.city.isEmpty ? null : Text(c.city),
                                  onTap: () => Navigator.pop(context, c),
                                ),
                            ]),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuleren')),
        ],
      );
}
