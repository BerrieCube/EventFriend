import 'package:flutter/material.dart';

import '../store.dart';
import 'common.dart';
import 'job_detail.dart';

/// Wat er in Rentman is gewijzigd of vervallen, tot je op "Gezien" tikt.
class ChangesCard extends StatelessWidget {
  const ChangesCard({super.key});

  // Luistert zelf naar de opslag: als const-widget wordt hij anders niet
  // opnieuw opgebouwd als er een wijziging binnenkomt.
  @override
  Widget build(BuildContext context) => StoreBuilder(builder: _card);

  Widget _card(BuildContext context) {
    final changes = store.jobChanges;
    if (changes.isEmpty) return const SizedBox.shrink();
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
              Icon(Icons.edit_calendar_outlined, color: primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    changes.length == 1
                        ? 'Wijziging in je planning'
                        : '${changes.length} wijzigingen in je planning',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              TextButton(
                  onPressed: () => store.dismissChanges(),
                  child: const Text('Gezien')),
            ]),
            for (final c in changes.take(5))
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: c.cancelled ? null : () => openJob(context, c.jobKey),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 8, 6),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                            [
                              if (store.calendar(c.calId) case final cal?)
                                cal.name,
                              c.cancelled ? 'vervallen' : 'gewijzigd'
                            ].join(' · '),
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.cancelled
                                    ? Theme.of(context).colorScheme.error
                                    : primary)),
                        Text(c.title,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        Text(c.text, style: const TextStyle(color: muted)),
                      ]),
                ),
              ),
            if (changes.length > 5)
              Text('+ ${changes.length - 5} meer',
                  style: const TextStyle(color: muted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}
