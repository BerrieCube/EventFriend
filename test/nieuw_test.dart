import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/background.dart';
import 'package:eventfriend/calc/defs.dart';
import 'package:eventfriend/contacts.dart';
import 'package:eventfriend/route.dart';
import 'package:eventfriend/screens/notes.dart' show privateUnlocked;
import 'package:eventfriend/screens/search.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/travel.dart';
import 'package:eventfriend/updates.dart';
import 'package:eventfriend/year.dart';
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

  group('jaaroverzicht', () {
    test('geklokt gaat voor gepland, per maand en opdrachtgever', () async {
      await calendar('1', 'LichtWerk');
      await calendar('2', 'Podium');
      final a = await job('1|a', 'A'), b = await job('2|b', 'B & <C>', day: 2);
      await store.saveEntry(TimeEntry(
          id: 'u',
          start: a.start,
          end: a.start.add(const Duration(hours: 10)),
          pauseMin: 30,
          jobKey: a.key));
      await store.saveEntry(TimeEntry(
          id: 'los',
          start: DateTime(2026, 3, 1, 9),
          end: DateTime(2026, 3, 1, 11)));
      await store.saveMeta(JobMeta(id: b.key, km: 84.5, parking: 24, costs: 6));
      final y = yearOverview(2026);
      expect(y.total.jobs, 2);
      expect(y.total.hours, const Duration(hours: 17, minutes: 30));
      expect(y.total.planned, const Duration(hours: 8));
      expect(y.loose, const Duration(hours: 2));
      expect(y.months[4].jobs, 2);
      expect([y.clients['Podium']!.km, y.clients['Podium']!.costs], [84.5, 30]);
      expect(y.clients.keys.first, 'LichtWerk', reason: 'meeste uren eerst');
      expect(yearOverview(2025).total.jobs, 0);
      final out = Platform.environment['XLSX_UIT'];
      if (out != null) File(out).writeAsBytesSync(yearXlsx(y));
      expect(yearXlsx(y).length, greaterThan(1000));
    });
  });

  group('nieuwe versie', () {
    Map rel(String tag, {bool apk = true, bool draft = false}) => {
          'tag_name': tag,
          'draft': draft,
          'assets': [
            {'name': apk ? 'EventFriend.apk' : 'iets.txt'}
          ]
        };
    test('alleen melden wat nieuwer en compleet is', () {
      expect(parseRelease(rel('v0.1.26'), '0.1.25')!.version, '0.1.26');
      expect(parseRelease(rel('v0.1.100'), '0.1.99'), isNotNull);
      expect(parseRelease(rel('v0.1.25'), '0.1.25'), isNull);
      expect(parseRelease(rel('v0.1.24'), '0.1.25'), isNull);
      expect(parseRelease(rel('v0.1.26', apk: false), '0.1.25'), isNull);
      expect(parseRelease(rel('v0.1.26', draft: true), '0.1.25'), isNull);
      expect(parseRelease(rel('v0.1.26'), 'ontwikkelversie'), isNull);
      expect(parseRelease({'message': 'rate limit'}, '0.1.25'), isNull);
    });
  });

  group('nieuwe rekentools', () {
    Map<String, String> run(String id, Map<String, double> n,
        [Map<String, String> c = const {}]) {
      final o = calculators.firstWhere((x) => x.id == id).computeWith(n, c);
      return o.error != null
          ? {'fout': o.error!}
          : {for (final r in o.results) r.label: r.value};
    }

    test('LED-poorten', () {
      // 192 x 192 = 36.864 px; 650.000 / 36.864 = 17 panelen; 5 kolommen van 3.
      var r = run('ledports', {});
      expect([r['Poorten nodig'], r['Panelen per poort']],
          ['2', '15 (5 kolommen)']);
      r = run('ledports', {}, {'run': 'free'});
      expect(r['Poorten nodig'], '2');
      // 10 bit, 120 Hz: 260.000 px, 7 panelen, 2 kolommen.
      r = run('ledports', {'hz': 120}, {'bits': '10'});
      expect([r['Poorten nodig'], r['Panelen per poort']],
          ['3', '6 (2 kolommen)']);
      // Hele kolom past niet: losse verdeling.
      r = run('ledports', {'rows': 20});
      expect(r['Poorten nodig'], '8'); // 120 / 17
      expect(run('ledports', {'pxw': 2000, 'pxh': 2000})['fout'], isNotNull);
    });

    test('stroomgroepen', () {
      // 180 / (230 x 0,95) = 0,824 A; 12,8 A per groep = 15 apparaten.
      final r = run('groups', {});
      expect([r['Groepen nodig'], r['Per groep']], ['2', '9']);
      expect(r['Fase L3'], '0,0 A');
      final one = run('groups', {'n': 45, 'w': 1000, 'pf': 1}, {'ph': '3'});
      expect(one['Groepen nodig'], '23'); // 4,35 A, 2 per groep
      // 23 hele groepen over drie fasen: 16, 15 en 14 apparaten.
      expect([one['Fase L1'], one['Fase L2'], one['Fase L3']],
          ['69,6 A', '65,2 A', '60,9 A']);
      expect(run('groups', {'w': 4000})['fout'], contains('per groep'));
      expect(run('groups', {'n': 1, 'w': 2300, 'pf': 1, 'a': 10, 'pct': 100})[
          'Groepen nodig'], '1', reason: 'precies vol mag');
    });
  });

  test('oude tabkeuze: dashboard wordt Vandaag', () async {
    await Hive.box('sync').put('tabs', ['dashboard', 'notes']);
    expect(store.enabledTabs, ['today', 'notes']);
    await Hive.box('sync').put('tabs', ['dashboard', 'today', 'jobs']);
    expect(store.enabledTabs, ['today', 'jobs']);
  });
}
