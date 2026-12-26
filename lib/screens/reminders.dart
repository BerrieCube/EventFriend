import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_mode.dart';
import '../device.dart';
import '../format.dart';
import '../store.dart';
import 'common.dart';

/// "vandaag 19:00", "morgen 09:00" of "ma 28 dec 09:00".
String reminderText(DateTime at) {
  final now = DateTime.now();
  final day = sameDay(at, now)
      ? 'vandaag'
      : sameDay(at, DateTime(now.year, now.month, now.day + 1))
          ? 'morgen'
          : dateShort(at);
  return '$day ${hm(at)}';
}

/// Kiest een herinnering voor een notitie. [job] is de gekoppelde klus.
Future<void> pickReminder(BuildContext context, String noteId,
    {Job? job}) async {
  final now = DateTime.now();
  final current = store.reminderFor(noteId);
  DateTime day(int days, int hour) =>
      DateTime(now.year, now.month, now.day + days, hour);
  final options = <(IconData, String, DateTime, int?)>[
    if (now.hour < 18) (Icons.nights_stay_outlined, 'Vanavond', day(0, 19), null),
    (Icons.wb_sunny_outlined, 'Morgenochtend', day(1, 9), null),
    (Icons.next_week_outlined, 'Volgende week', day(8 - now.weekday, 9), null),
    if (job != null)
      for (final (label, min) in const [
        ('Een uur voor de klus', 60),
        ('Een dag voor de klus', 24 * 60)
      ])
        if (job.start.subtract(Duration(minutes: min)).isAfter(now))
          (
            Icons.event_note_outlined,
            label,
            job.start.subtract(Duration(minutes: min)),
            min
          ),
  ];

  // (tijdstip, minuten voor de klus); null als tijdstip = verwijderen.
  final r = await showModalBottomSheet<(DateTime?, int?)>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Herinnering',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          for (final (icon, label, at, lead) in options)
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              trailing:
                  Text(reminderText(at), style: const TextStyle(color: muted)),
              onTap: () => Navigator.pop(c, (at, lead)),
            ),
          ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Datum en tijd kiezen'),
            onTap: () async {
              final base = current != null && current.isAfter(now)
                  ? current
                  : day(1, 9);
              final d = await showDatePicker(
                  context: c,
                  initialDate: base,
                  firstDate: DateTime(now.year, now.month, now.day),
                  lastDate: DateTime(now.year + 5));
              if (d == null || !c.mounted) return;
              final t = await showTimePicker(
                  context: c, initialTime: TimeOfDay.fromDateTime(base));
              if (t == null || !c.mounted) return;
              Navigator.pop(
                  c, (DateTime(d.year, d.month, d.day, t.hour, t.minute), null));
            },
          ),
          if (current != null)
            ListTile(
              leading: const Icon(Icons.notifications_off_outlined),
              title: const Text('Herinnering verwijderen'),
              onTap: () => Navigator.pop(c, (null, null)),
            ),
          if (kIsWeb)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                  'De melding komt op je telefoon, binnen ongeveer een '
                  'kwartier nadat je hem hier instelt.',
                  style: TextStyle(color: muted, fontSize: 12)),
            ),
        ]),
      ),
    ),
  );
  if (r == null || !context.mounted) return;
  final (at, lead) = r;
  final messenger = ScaffoldMessenger.of(context);
  if (at != null && !at.isAfter(DateTime.now())) {
    messenger.showSnackBar(
        const SnackBar(content: Text('Kies een tijdstip in de toekomst.')));
    return;
  }
  await store.setReminder(noteId, at, lead: lead);
  if (at != null && device.supported && !await device.requestPermission()) {
    messenger.showSnackBar(SnackBar(
        content: Text(
            'Sta meldingen toe voor $appName in de Android-instellingen, '
            'anders zie je de herinnering niet.')));
  }
}
