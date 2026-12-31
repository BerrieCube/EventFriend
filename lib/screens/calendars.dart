import 'package:flutter/material.dart';

import '../format.dart';
import '../store.dart';
import 'common.dart';

/// Opent het venster om een (nieuwe) Rentman-agenda toe te voegen.
/// Overal in de app aan te roepen.
/// [newLink]: dezelfde agenda, alleen een andere link.
Future<void> showAddCalendar(BuildContext context,
    {CalendarSource? edit, bool newLink = false}) {
  return showDialog(
      context: context,
      barrierDismissible: false, // anders ben je je invoer kwijt
      builder: (_) => _CalendarDialog(edit: edit, newLink: newLink));
}

extension on AgendaShow {
  String get title => switch (this) {
        AgendaShow.all => 'Alles',
        AgendaShow.timed => 'Alleen afspraken met een tijd',
        AgendaShow.none => 'Niets',
      };
  String get explain => switch (this) {
        AgendaShow.all =>
          'Ook afspraken voor de hele dag komen op Vandaag en tellen mee bij dubbele boeking.',
        AgendaShow.timed =>
          'Afspraken voor de hele dag, zoals aanvragen, worden overgeslagen.',
        AgendaShow.none =>
          'Je krijgt van deze agenda ook geen meldingen of waarschuwingen.',
      };
}

class _CalendarDialog extends StatefulWidget {
  final CalendarSource? edit;
  final bool newLink;
  const _CalendarDialog({this.edit, this.newLink = false});

  @override
  State<_CalendarDialog> createState() => _CalendarDialogState();
}

class _CalendarDialogState extends State<_CalendarDialog> {
  late final _name = TextEditingController(text: widget.edit?.name ?? '');
  late final _url = TextEditingController(
      text: widget.newLink ? '' : widget.edit?.url ?? '');
  late bool _personal = widget.edit?.personal ?? false;
  AgendaShow? _show; // null = niet gekozen
  int? _color; // null = niet gewijzigd
  String? _error;
  bool _busy = false;

  int? get _shownColor =>
      _color ??
      (widget.edit == null ? null : store.calendarColor(widget.edit!.id));

  /// Een agenda die al persoonlijk was houdt zijn keuze. Een nieuwe slaat hele
  /// dagen over, tenzij je dezelfde link eerder anders had staan.
  AgendaShow get _shownShow =>
      _show ??
      (widget.edit?.personal == true
          ? store.agendaShow(widget.edit!.id)
          : widget.edit == null
              ? store.rememberedShow(_url.text) ?? AgendaShow.timed
              : AgendaShow.timed);

  Future<void> _save() async {
    final name = _name.text.trim();
    final url = _url.text.trim();
    if (name.isEmpty) {
      setState(() =>
          _error = 'Geef de agenda een naam, bijvoorbeeld de opdrachtgever.');
      return;
    }
    final lower = url.toLowerCase();
    if (!(lower.startsWith('https://') ||
        lower.startsWith('http://') ||
        lower.startsWith('webcal://'))) {
      setState(() => _error =
          'Plak de volledige iCal-link (begint met https:// of webcal://).');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final e = widget.edit;
    if (e == null) {
      final c = await store.addCalendar(name, url, personal: _personal, show: _shownShow);
      if (_color != null) await store.setCalendarColor(c.id, _color!);
    } else {
      if (_personal && (_show != null || !e.personal)) {
        await store.setAgendaShow(e.id, _shownShow);
      }
      e.name = name;
      e.url = url;
      e.personal = _personal;
      await store.updateCalendar(e);
      if (_color != null) await store.setCalendarColor(e.id, _color!);
      await store.syncCalendar(e);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.newLink
          ? 'Link vervangen'
          : widget.edit == null
              ? 'Agenda toevoegen'
              : 'Agenda wijzigen'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (widget.newLink) ...[
            Text(
                'Plak de nieuwe link van "${widget.edit!.name}". Je afgelopen '
                'klussen blijven staan, met alles wat erbij hoort. Komende '
                'klussen die niet in de nieuwe link staan, verdwijnen.'),
            const SizedBox(height: 16),
          ] else ...[
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                  value: false,
                  label: Text('Opdrachtgever', maxLines: 1)),
              ButtonSegment(
                  value: true, label: Text('Persoonlijk', maxLines: 1)),
            ],
            // Zonder pictogrammen past "Opdrachtgever" op een smalle telefoon.
            showSelectedIcon: false,
            style: const ButtonStyle(
                padding: WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 6))),
            selected: {_personal},
            onSelectionChanged: (v) => setState(() => _personal = v.first),
          ),
          const SizedBox(height: 8),
          if (_personal)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline,
                  size: 18, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: 'Telt niet mee voor facturen. ',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(
                      text: 'Stuur je voor deze klussen een factuur? '
                          'Kies dan Opdrachtgever.'),
                ])),
              ),
            ])
          else
            const Text(
                'Klussen tellen mee in Factureren en in het overzicht per opdrachtgever.',
                style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
                labelText: 'Naam', hintText: 'Verhuurbedrijf X'),
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 12),
          ],
          TextField(
            controller: _url,
            autofocus: widget.newLink,
            decoration: const InputDecoration(
                labelText: 'iCal-link (Rentman of Google Agenda)',
                hintText: 'https://…/ical/…'),
            keyboardType: TextInputType.url,
            maxLines: 3,
            minLines: 1,
            // Een link van eerder brengt zijn keuze mee.
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Text(
            _personal
                ? 'Google Agenda: op een computer Instellingen, kies de agenda, '
                    '"Agenda integreren" en "Geheim adres in iCal-indeling". '
                    'Deel die link met niemand.'
                : 'Rentman: bij je profiel of agenda, onder agenda-synchronisatie. '
                    'Per opdrachtgever voeg je een eigen agenda toe.',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          if (_personal && !widget.newLink) ...[
            const SizedBox(height: 16),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Wat komt er op Vandaag?',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            RadioGroup<AgendaShow>(
              groupValue: _shownShow,
              onChanged: (v) => setState(() => _show = v),
              child: Column(children: [
                for (final v in AgendaShow.values)
                  RadioListTile<AgendaShow>(
                    value: v,
                    contentPadding: EdgeInsets.zero,
                    title: Text(v.title),
                    subtitle: Text(v.explain,
                        style: const TextStyle(color: muted, fontSize: 12)),
                  ),
              ]),
            ),
            const SizedBox(height: 4),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                  'Dit geldt ook voor Morgen, de widget, meldingen vooraf en '
                  'dubbele boeking. Bij Klussen en bij zoeken blijft alles staan.',
                  style: TextStyle(color: muted, fontSize: 12)),
            ),
          ],
          if (!_personal && !widget.newLink) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 10, runSpacing: 10, children: [
                for (final p in Store.clientColors)
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() => _color = p),
                    child: Semantics(
                      label: 'Kleur',
                      selected: p == _shownColor,
                      child: CircleAvatar(
                        radius: 15,
                        backgroundColor: Color(p),
                        child: p == _shownColor
                            ? const Icon(Icons.check,
                                size: 18, color: Colors.black)
                            : null,
                      ),
                    ),
                  ),
              ]),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.error, fontSize: 13)),
          ],
        ]),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Annuleren')),
        FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Opslaan')),
      ],
    );
  }
}

class CalendarsScreen extends StatelessWidget {
  const CalendarsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Agenda\'s'), actions: [
        StoreBuilder(
            builder: (_) => IconButton(
                tooltip: 'Alles verversen',
                onPressed: store.syncing ? null : store.syncAll,
                icon: const Icon(Icons.refresh))),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showAddCalendar(context),
        icon: const Icon(Icons.add),
        label: const Text('Agenda toevoegen'),
      ),
      body: StoreBuilder(builder: (context) {
        final cals = store.calendars;
        if (cals.isEmpty) {
          return const Center(
            child: EmptyHint(
              icon: Icons.event_available_outlined,
              title: 'Koppel je eerste agenda',
              body:
                  'Plak de iCal-link die je als crewlid van een opdrachtgever krijgt. '
                  'Je kunt er zoveel toevoegen als je wilt.',
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          itemCount: cals.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final c = cals[i];
            final count = store.jobs.where((j) => j.calId == c.id).length;
            return Card(
              child: ListTile(
                contentPadding: const EdgeInsets.only(left: 16, right: 4),
                leading: Icon(
                    c.error == null
                        ? Icons.event_available
                        : Icons.error_outline,
                    color: c.error == null
                        ? Color(store.calendarColor(c.id))
                        : Theme.of(context).colorScheme.error),
                title: Text(c.name,
                    style: TextStyle(color: c.enabled ? null : muted)),
                subtitle: Text(c.personal && c.enabled && c.error == null
                    ? 'Persoonlijk · $count afspraken · telt niet mee voor facturen\n'
                        'Op Vandaag: ${store.agendaShow(c.id).title.toLowerCase()}'
                    : !c.enabled
                        ? 'Uit: verborgen in je planning; afgelopen klussen blijven in Factureren en het overzicht'
                        : c.error ??
                            (c.lastSync == null
                                ? 'Nog niet gesynchroniseerd'
                                : '$count klussen · bijgewerkt ${dateShort(c.lastSync!)} ${hm(c.lastSync!)}')),
                isThreeLine: c.error != null || !c.enabled,
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Switch(
                    value: c.enabled,
                    onChanged: (v) => store.setCalendarEnabled(c, v),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'sync') store.syncCalendar(c);
                      if (v == 'edit') showAddCalendar(context, edit: c);
                      if (v == 'del') await _askRemove(context, c);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'sync', child: Text('Nu verversen')),
                      PopupMenuItem(value: 'edit', child: Text('Wijzigen')),
                      PopupMenuItem(value: 'del', child: Text('Verwijderen')),
                    ],
                  ),
                ]),
              ),
            );
          },
        );
      }),
    );
  }
}

/// Verwijderen maakt alles los van de komende klussen. Vaak is een nieuwe link
/// van hetzelfde bedrijf de bedoeling, dus die keuze staat voorop.
Future<void> _askRemove(BuildContext context, CalendarSource c) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Agenda verwijderen?'),
      content: SingleChildScrollView(
        child: Text(c.personal
            ? 'Heb je een nieuwe link van dezelfde agenda? Kies dan "Link '
                'vervangen".\n\n'
                'Verwijder je "${c.name}", dan verdwijnen alle afspraken uit '
                'deze agenda. Wat je erbij hebt gezet, zoals notities en '
                'foto\'s, raakt los.'
            : 'Heb je een nieuwe link van hetzelfde bedrijf? Kies dan '
                '"Link vervangen". Alles blijft dan bij je klussen staan.\n\n'
                'Verwijder je "${c.name}", dan blijven je afgelopen klussen '
                'staan, met alles wat erbij hoort.\n\n'
                'De komende klussen verdwijnen. Wat je daar al bij hebt gezet '
                'raakt los: uren, notities, foto\'s, bonnetjes, kilometers en '
                '"gefactureerd". Voeg je later precies dezelfde link weer toe '
                'op dit apparaat, dan hoort alles weer bij elkaar.'),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(d), child: const Text('Annuleren')),
        TextButton(
            onPressed: () => Navigator.pop(d, 'remove'),
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(d).colorScheme.error),
            child: const Text('Toch verwijderen')),
        FilledButton(
            onPressed: () => Navigator.pop(d, 'link'),
            child: const Text('Link vervangen')),
      ],
    ),
  );
  if (choice == 'remove') await store.removeCalendar(c.id);
  if (choice == 'link' && context.mounted) {
    await showAddCalendar(context, edit: c, newLink: true);
  }
}
