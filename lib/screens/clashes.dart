import 'package:flutter/material.dart';

import '../format.dart';
import '../rest.dart';
import '../store.dart';
import 'common.dart';
import 'job_detail.dart';

/// Oranje regels bij een klus: dubbele boeking of te weinig rust.
class ClashLines extends StatelessWidget {
  final String jobKey;

  /// Met een knop om de waarschuwing weg te tikken.
  final bool dismiss;
  const ClashLines(this.jobKey, {super.key, this.dismiss = false});

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: (context) {
        final list = clashesFor(jobKey);
        final color = Theme.of(context).colorScheme.primary;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final c in list)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                Icon(Icons.warning_amber_rounded, size: 16, color: color),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(clashText(c, jobKey),
                        style: TextStyle(color: color, fontSize: 13))),
                if (dismiss)
                  TextButton(
                      onPressed: () => store.acceptClashes([c.mark]),
                      child: const Text('Is goed')),
              ]),
            ),
          if (dismiss) _SkipWholeDays(list),
        ]);
      });
}

/// Bij "Zelfde dag als" door een afspraak zonder tijd uit je eigen agenda:
/// zulke afspraken voortaan overslaan.
class _SkipWholeDays extends StatelessWidget {
  final List<Clash> list;
  const _SkipWholeDays(this.list);

  Future<void> _skip(BuildContext context, CalendarSource c) async {
    final messenger = ScaffoldMessenger.of(context);
    await store.setAgendaShow(c.id, AgendaShow.timed);
    messenger.showSnackBar(SnackBar(
      persist: false,
      duration: const Duration(seconds: 6),
      content: Text('Hele dagen uit "${c.name}" komen niet meer op Vandaag. '
          'Bij Klussen zie je ze nog wel.'),
      action: SnackBarAction(
          label: 'Terugdraaien',
          onPressed: () => store.setAgendaShow(c.id, AgendaShow.all)),
    ));
  }

  @override
  Widget build(BuildContext context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final c in wholeDayCalendars(list))
              TextButton.icon(
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: () => _skip(context, c),
                icon: const Icon(Icons.event_busy_outlined, size: 18),
                label: Text('Hele dagen uit "${c.name}" overslaan'),
              ),
          ]);
}

/// Op Vandaag, zolang er in de komende weken iets speelt.
class ClashCard extends StatelessWidget {
  const ClashCard({super.key});

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: _card);

  Widget _card(BuildContext context) {
    final list = soonClashes();
    if (list.isEmpty) return const SizedBox.shrink();
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: primary.withValues(alpha: 0.16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.warning_amber_rounded, color: primary, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Let op je planning',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              TextButton(
                  onPressed: () =>
                      store.acceptClashes([for (final c in list) c.mark]),
                  child: const Text('Is goed')),
            ]),
            for (final c in list.take(5))
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => openJob(context, c.second.key),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 8, 6),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                            '${dateShort(c.second.start)} · ${c.second.title}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        Text(clashText(c, c.second.key),
                            style: const TextStyle(color: muted)),
                      ]),
                ),
              ),
            if (list.length > 5)
              Text('+ ${list.length - 5} meer',
                  style: const TextStyle(color: muted, fontSize: 12)),
            _SkipWholeDays(list),
          ]),
        ),
      ),
    );
  }
}
