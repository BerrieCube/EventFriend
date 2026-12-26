import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/background.dart';
import 'package:eventfriend/contacts.dart';
import 'package:eventfriend/route.dart';
import 'package:eventfriend/screens/notes.dart' show privateUnlocked;
import 'package:eventfriend/screens/search.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/travel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ef_n');
    await store.init(path: dir.path);
    privateUnlocked = false;
  });
  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  Note note(String id, String title, String text, {String space = 'work'}) =>
      Note(
          id: id,
          title: title,
          text: text,
          space: space,
          created: DateTime(2026),
          updated: DateTime(2026));
  String list(List<(String, bool)> l) => jsonEncode([
        for (final (t, c) in l) ...[
          {'insert': t},
          {
            'insert': '\n',
            'attributes': {'list': c ? 'checked' : 'unchecked'}
          }
        ]
      ]);

  Future<void> calendar(String id, String name) => Hive.box('calendars')
      .put(id, CalendarSource(id: id, name: name, url: 'x').toMap());
  Future<Job> job(String key, String title,
      {String desc = '', String loc = '', int day = 1}) async {
    final j = Job(
        key: key,
        calId: key.split('|').first,
        title: title,
        location: loc,
        description: desc,
        start: DateTime(2026, 5, day, 9),
        end: DateTime(2026, 5, day, 17));
    await Hive.box('jobs').put(key, j.toMap());
    return j;
  }

  group('afvinken vanaf de melding', () {
    test('juiste punt, ook als de lijst intussen anders is', () async {
      final n = note('n', 'Lijst', '')
        ..content = list([('Laptop', false), ('Loupe', false), ('Gaffa', true)]);
      await store.saveNote(n);
      final items = Store.openItems(store.note('n')!);
      expect(items.map((i) => i.$2), ['Laptop', 'Loupe']);
      // Assistent zet er iets boven voordat er wordt getikt.
      await store.saveNote(store.note('n')!
        ..content = list([('Pasje', false), ('Laptop', false), ('Loupe', false)]));
      await runNoteAction('check|${items.first.$1}|n');
      expect(Store.openItems(store.note('n')!).map((i) => i.$2),
          ['Pasje', 'Loupe']);
      expect(store.note('n')!.text, contains('☑ Laptop'));
      // Nog eens tikken of een onbekend punt: niets.
      final before = jsonEncode(store.note('n')!.toMap());
      await runNoteAction('check|${items.first.$1}|n');
      await runNoteAction('check|5|n');
      await runNoteAction('check|5|weg');
      expect(jsonEncode(store.note('n')!.toMap()), before);
    });
  });

  group('eerdere versies', () {
    test('wijziging van buiten altijd, eigen getyp gebundeld', () async {
      await store.saveNote(note('n', 'A', 'een'));
      expect(await store.versionsOf('n'), isEmpty);
      await store.saveNote(store.note('n')!..text = 'twee');
      await store.saveNote(store.note('n')!..text = 'twee drie');
      expect((await store.versionsOf('n')).map((v) => v.text), ['een']);
      await store.applyRemote('note', 'n',
          {...store.note('n')!.toMap(), 'text': 'door assistent'});
      final l = await store.versionsOf('n');
      expect(l.map((v) => v.text), ['twee drie', 'een']);
      expect(l.first.remote, isTrue);
      // Alleen vastzetten is geen nieuwe versie.
      await store.saveNote(store.note('n')!..pinned = true);
      expect(await store.versionsOf('n'), hasLength(2));
      expect(store.localRecord('note', 'n')!.keys, isNot(contains('versions')));
      await store.purgeNote('n');
      expect(await store.versionsOf('n'), isEmpty);
    });

    test('hooguit twintig', () async {
      await store.saveNote(note('n', 'A', 'begin'));
      for (var i = 0; i < 30; i++) {
        await store.applyRemote(
            'note', 'n', {...store.note('n')!.toMap(), 'text': 'v$i'});
      }
      final l = await store.versionsOf('n');
      expect(l, hasLength(20));
      expect(l.first.text, 'v28');
    });
  });

  group('zoeken', () {
    test('elk woord, in alles, privé alleen als het open is', () async {
      await calendar('1', 'LichtWerk');
      await job('1|a', 'Muziekgala',
          loc: 'Kromhouthal', desc: 'Projectleider: Sam 0612345678');
      await store.saveNote(note('w', 'Lens', 'voor de muziekgala'));
      await store.saveNote(note('p', 'Lens privé', 'geheim', space: 'private'));
      await store.addLink('Handleiding lens', 'https://example.com');
      await store.saveEntry(TimeEntry(
          id: 'u', start: DateTime(2026, 5, 1), jobTitle: 'Muziekgala'));

      expect(searchAll('l'), isNull);
      var r = searchAll('muziekgala')!;
      expect([r.jobs.length, r.notes.length, r.hours.length], [1, 1, 1]);
      expect(searchAll('lichtwerk kromhout')!.jobs, hasLength(1));
      expect(searchAll('lichtwerk ahoy')!.isEmpty, isTrue);
      expect(searchAll('mei 2026 gala')!.jobs, hasLength(1));
      expect(searchAll('sam')!.contacts.single.$2.contact.role, 'Projectleider');

      r = searchAll('lens')!;
      expect([r.notes.length, r.docs.length, r.locked], [2, 1, false]);
      await store.setPin('1234');
      r = searchAll('lens')!;
      expect([r.notes.length, r.locked], [1, true]);
    });
  });

  group('contacten', () {
    test('uit klussen, zonder dubbele nummers, bewaard gaat voor', () async {
      await calendar('1', 'LichtWerk');
      await job('1|a', 'Oud', desc: 'Sam 0612345678');
      await job('1|b', 'Nieuw', desc: 'Sam +31 6 12345678\nRobin 0687654321', day: 9);
      var l = store.contactsOf('1');
      expect(l.map((c) => c.contact.name), ['Sam', 'Robin']);
      expect(l.first.job!.title, 'Nieuw');
      await store.saveContacts('1',
          [const SavedContact(name: 'Sam de Groot', phone: '06-12345678')]);
      l = store.contactsOf('1');
      expect(l.map((c) => (c.contact.name, c.saved)),
          [('Sam de Groot', true), ('Robin', false)]);
      expect(store.dirty.keys, contains('setting|contacts_1'));
    });
  });

  group('vertrektijd', () {
    test('starttijd min reistijd min speling', () async {
      final j = await job('1|a', 'A', loc: 'Kromhouthal');
      expect(departureFor(j), isNull);
      await store.setPref('home', 'Domplein');
      await store.setPlace('Domplein', const Place('D', 52.1, 5.1));
      await store.setPlace('Kromhouthal', const Place('K', 52.4, 4.9));
      await store.setTravel(j, const Travel(65, 56.7));
      expect(departureFor(j), DateTime(2026, 5, 1, 7, 40));
      expect(store.travelFor(j)!.text, '1 u 05');
      await store.setPref('travelMargin', 0);
      expect(departureFor(j), DateTime(2026, 5, 1, 7, 55));
      // Andere plek gekozen: oude reistijd telt niet meer.
      await store.setPlace('Kromhouthal', const Place('K2', 51.4, 5.4));
      expect(departureFor(j), isNull);
    });
  });

  test('oude tabkeuze: dashboard wordt Vandaag', () async {
    await Hive.box('sync').put('tabs', ['dashboard', 'notes']);
    expect(store.enabledTabs, ['today', 'notes']);
    await Hive.box('sync').put('tabs', ['dashboard', 'today', 'jobs']);
    expect(store.enabledTabs, ['today', 'jobs']);
  });
}
