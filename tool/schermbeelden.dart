/// Alleen voor de schermbeelden op de presentatiepagina's (web_start/):
/// start de app met verzonnen gegevens en zonder verbinding met de database.
///
///   flutter run -d chrome -t tool/schermbeelden.dart
///   flutter run -d chrome -t tool/schermbeelden.dart --dart-define=NOTES=true
library;

import 'package:eventfriend/app_mode.dart';
import 'package:eventfriend/main.dart';
import 'package:eventfriend/main_notes.dart' show NoteFriendApp;
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

Future<void> main() async {
  const notes = bool.fromEnvironment('NOTES');
  if (notes) appMode = AppMode.noteFriend;
  WidgetsFlutterBinding.ensureInitialized();
  applySystemBars();
  await store.init();
  await _fill(notes ? 'nf_' : '');
  await store.setSkipLogin(true);
  runApp(notes ? const NoteFriendApp() : const EventFriendApp());
}

Future<void> _fill(String prefix) async {
  final now = DateTime.now();
  DateTime day(int d, int h, [int m = 0]) =>
      DateTime(now.year, now.month, now.day + d, h, m);

  Future<void> put(String box, String id, Map<String, dynamic> v) =>
      Hive.box('$prefix$box').put(id, v);

  const clients = {'a': 'Lumen Events', 'b': 'Podium Noord', 'c': 'StageWorks'};
  for (final c in clients.entries) {
    await put(
        'calendars',
        c.key,
        CalendarSource(
                id: c.key,
                name: c.value,
                url: 'https://example.com/${c.key}.ics',
                lastSync: now)
            .toMap());
  }

  final jobs = [
    ('a', 'Jaarcongres Zorg & Techniek', 'Congrescentrum De Haven', 0, 8, 19),
    ('b', 'Theateravond: opbouw', 'Schouwburg Noord', 1, 10, 18),
    ('b', 'Theateravond: show', 'Schouwburg Noord', 2, 15, 23),
    ('c', 'Productpresentatie', 'Studio 4', 5, 9, 17),
    ('a', 'Personeelsfeest LED-wall', 'Evenementenhal Zuid', 8, 12, 23),
    ('c', 'Livestream symposium', 'Aula Campus', -2, 9, 17),
    ('a', 'Beursstand opbouw', 'Expohal 3', -4, 8, 18),
    ('b', 'Muziekfestival, dag 1', 'Stadspark', -6, 11, 23),
  ];
  for (final (i, (cal, title, place, d, from, to)) in jobs.indexed) {
    final key = '$cal|demo$i';
    await put(
        'jobs',
        key,
        Job(
                key: key,
                calId: cal,
                title: title,
                location: place,
                description: 'Functie: Videotechnicus',
                start: day(d, from),
                end: day(d, to))
            .toMap());
    if (d < 0) {
      await put(
          'hours',
          'u$i',
          TimeEntry(
                  id: 'u$i',
                  start: day(d, from),
                  end: day(d, to),
                  pauseMin: 45,
                  km: 40.0 + 12 * i,
                  jobKey: key,
                  jobTitle: title)
              .toMap());
    }
  }

  final notes = [
    ('Paklijst video', 'HDMI 10 m, 2 stuks\nSDI-kabels\nConverter en voeding\nGaffertape', 'work', true, ['materiaal']),
    ('Instellingen LED-processor', 'Uitgang 1: 1920 × 1080\nHelderheid 40%\nTestbeeld: raster', 'work', false, ['LED']),
    ('Nog uitzoeken', 'Reserve-clicker aanschaffen\nOude kabels nalopen', 'work', false, <String>[]),
    ('Lijn naar regie', 'Glasvezel langs de linkerkant van de zaal, 80 meter.', 'work', false, ['kabels']),
    ('Tips projectie', 'Eerst scherpstellen op het midden, daarna de hoeken.', 'work', false, <String>[]),
    ('Vragen voor de klant', 'Aantal sprekers?\nEigen laptop of via ons?\nGeluid uit video?', 'work', false, <String>[]),
  ];
  for (final (i, (title, text, space, pin, tags)) in notes.indexed) {
    final t = now.subtract(Duration(hours: 5 * i + 1));
    await put(
        'notes',
        'n$i',
        Note(
                id: 'n$i',
                title: title,
                text: text,
                space: space,
                pinned: pin,
                tags: tags,
                created: t,
                updated: t)
            .toMap());
  }
}
