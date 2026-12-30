import 'package:flutter/material.dart';

import '../device.dart';
import '../format.dart';
import '../store.dart';
import 'backup.dart';
import 'common.dart';

/// Op Vandaag: de laatste reservekopie van dit apparaat is ouder dan een
/// maand. Alleen op de telefoon.
class BackupCard extends StatelessWidget {
  /// Alleen voor tests: doen alsof dit een telefoon is.
  final bool? phone;
  const BackupCard({super.key, this.phone});

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: _card);

  Widget _card(BuildContext context) {
    if (!(phone ?? device.supported) || !store.backupDue(DateTime.now())) {
      return const SizedBox.shrink();
    }
    final last = store.lastBackup;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
          child: Column(children: [
            Row(children: [
              Icon(Icons.save_outlined,
                  color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(last == null
                    ? 'Je hebt op deze telefoon nog geen reservekopie gemaakt.'
                    : 'Je laatste reservekopie is van ${dateShort(last)}'
                        '${last.year == DateTime.now().year ? '' : ' ${last.year}'}.'),
              ),
              const SizedBox(width: 8),
            ]),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(children: [
                TextButton(
                    onPressed: () => store.snoozeBackup(DateTime.now()),
                    child: const Text('Volgende week')),
                TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => const BackupScreen())),
                    child: const Text('Nu maken')),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
