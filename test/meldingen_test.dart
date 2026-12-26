import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:eventfriend/calc/calc.dart';
import 'package:eventfriend/calc/defs.dart';
import 'package:eventfriend/contacts.dart';
import 'package:eventfriend/format.dart';
import 'package:eventfriend/ical.dart';
import 'package:eventfriend/keep_import.dart';
import 'package:eventfriend/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('telefoonnummers', () {
    List<String> find(String t) =>
        [for (final c in findContacts(t)) '${c.name}|${c.number}'];
    test('projectnummer, datum en tijd zijn geen nummer', () {
      expect(
          find('Projectnummer 2026-000412\nOrder 0612345678\n'
              '01-02-2026 08:00\nKvK: 0123456789\nBudget 1000000000'),
          isEmpty);
    });
    test('namen en schrijfwijzen', () {
      expect(find('Contact: Projectleider 06-00000001'),
          ['Projectleider|0600000001']);
      expect(findContacts('Projectleider: Sam 0612345678').single.role,
          'Projectleider');
      expect(find('Jan (tel. 06 12 34 56 78) / Piet: +31 (0)6 87654321'),
          ['Jan|0612345678', 'Piet|+31687654321']);
      expect(find('Bel 020-1234567 of 0031612345678'),
          ['|0201234567', '|+31612345678']);
      expect(find('Mobiel: 0612345678\nTel 0612345678'), ['|0612345678']);
    });
  });

  test('getallen', () {
    const want = {
      '1.500': 1500.0,
      '1.500,50': 1500.5,
      '1,500.50': 1500.5,
      '12,5': 12.5,
      '12.5': 12.5,
      '0.500': 0.5,
      '1.234.567': 1234567.0,
      '€ 5': 5.0,
      '-3': -3.0,
    };
    want.forEach((k, v) => expect(parseNum(k), v, reason: k));
    for (final x in ['', 'abc', '7:30', '1,2,3', '--1', '1e5']) {
      expect(parseNum(x), isNull, reason: x);
    }
    expect([parseAmount(''), parseAmount('-2'), parseAmount('x')],
        [0, null, null]);
  });

  test('rekentools weigeren negatief, behalve waar het kan', () {
    const allowed = {'bridle.dh', 'delay.t', 'db.l1', 'db.l2'};
    for (final c in calculators) {
      for (final f in c.fields.whereType<NumField>()) {
        final choices = {
          for (final x in c.fields.whereType<ChoiceField>()) x.id: x.def
        };
        if (!(f.visibleIf?.call(choices) ?? true)) continue;
        final o = c.computeWith({f.id: -1});
        final name = '${c.id}.${f.id}';
        if (allowed.contains(name)) {
          expect(o.error, isNull, reason: name);
        } else {
          expect(o.error, isNotNull, reason: name);
        }
      }
    }
  });

  test('bridle: geen waarschuwing bij precies 90°', () {
    final c = calculators.firstWhere((c) => c.id == 'bridle');
    expect(c.computeWith({'d': 4, 'dh': 1, 'x': 2, 'angle': 90}).warnings,
        isEmpty);
    expect(c.computeWith({'d': 4, 'dh': 1, 'x': 2, 'angle': 91}).warnings,
        hasLength(1));
  });

  test('agenda uit een andere tijdzone', () {
    final e = parseIcal('BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:1\n'
            'DTSTART;TZID=America/New_York:20270110T090000\n'
            'DTEND;TZID="America/New_York":20270110T170000\nSUMMARY:x\n'
            'END:VEVENT\nEND:VCALENDAR')
        .single;
    expect(e.start.toUtc(), DateTime.utc(2027, 1, 10, 14));
    expect(e.end.toUtc(), DateTime.utc(2027, 1, 10, 22));
    expect(e.start.isUtc, isFalse);
  });

  group('opslag', () {
    late Directory dir;
    setUp(() async {
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('ef_m');
      await store.init(path: dir.path);
    });
    tearDown(() async {
      await store.close();
      await dir.delete(recursive: true);
    });

    group('wijzigingen in Rentman', () {
      late HttpServer server;
      var body = '';
      late CalendarSource cal;
      String event(String uid, String title, String from, String to,
              [String loc = 'Utrecht']) =>
          'BEGIN:VEVENT\r\nUID:$uid\r\nDTSTART:209901${from}00Z\r\n'
          'DTEND:209901${to}00Z\r\nSUMMARY:$title\r\nLOCATION:$loc\r\n'
          'END:VEVENT\r\n';
      Future<void> feed(List<String> events) async {
        body = 'BEGIN:VCALENDAR\r\n${events.join()}END:VCALENDAR\r\n';
        await store.syncCalendar(cal);
      }

      setUp(() async {
        server = await HttpServer.bind('127.0.0.1', 0);
        server.listen((r) => r.response
          ..add(utf8.encode(body))
          ..close());
        body = 'BEGIN:VCALENDAR\r\n${event('1', 'Gala', '10T0800', '10T1700')}'
            '${event('2', 'Congres', '12T0800', '12T1700')}END:VCALENDAR\r\n';
        cal = await store.addCalendar(
            'Klant', 'http://127.0.0.1:${server.port}/');
      });
      tearDown(() => server.close(force: true));

      test('eerste keer en ongewijzigd: niets', () async {
        expect(store.jobChanges, isEmpty);
        await store.syncCalendar(cal);
        expect(store.jobChanges, isEmpty);
      });

      test('tijd, locatie, vervallen en weer terug', () async {
        await feed([
          event('1', 'Gala', '10T0730', '10T1700'),
          event('2', 'Congres', '12T0800', '12T1700', 'Amsterdam')
        ]);
        var c = store.jobChanges;
        expect(c.map((x) => x.heading),
            ['Gewijzigd: Gala', 'Gewijzigd: Congres']);
        expect(c[0].text, contains(' wordt '));
        expect(c[1].text, 'Locatie: Utrecht wordt Amsterdam');

        await store.markNotified(c);
        // Nog een keer gewijzigd: één melding, van oud naar nieuwst.
        await feed([
          event('1', 'Gala', '10T0700', '10T1700'),
          event('2', 'Congres', '12T0800', '12T1700', 'Amsterdam')
        ]);
        c = store.jobChanges;
        expect(c, hasLength(2));
        expect(c[0].from.start.toUtc().hour, 8);
        expect(c[0].to!.start.toUtc().hour, 7);
        expect([c[0].notified, c[1].notified], [false, true]);

        // Gala weer zoals het was, congres vervalt.
        await feed([event('1', 'Gala', '10T0800', '10T1700')]);
        c = store.jobChanges;
        expect(c.single.heading, 'Vervallen: Congres');
        expect(c.single.text, startsWith('Stond op '));
        await store.dismissChanges();
        expect(store.jobChanges, isEmpty);
      });

      test('zelfde klus met een nieuw nummer is niet vervallen', () async {
        await feed([
          event('9', 'Gala', '10T0900', '10T1700'),
          event('2', 'Congres', '12T0800', '12T1700')
        ]);
        expect(store.jobChanges.single.heading, 'Gewijzigd: Gala');
      });

      test('andere link of ineens leeg: geen meldingen', () async {
        await feed([]);
        expect(store.jobChanges, isEmpty);
        cal.url = 'http://127.0.0.1:${server.port}/nieuw';
        await store.updateCalendar(cal);
        await feed([event('7', 'Anders', '20T0800', '20T1700')]);
        expect(store.jobChanges, isEmpty);
      });

      test('herinnering vóór de klus schuift mee', () async {
        final key = '${cal.id}|1', start = store.job(key)!.start;
        await store.saveNote(Note(
            id: 'n',
            text: 'x',
            jobKey: key,
            created: DateTime(2026),
            updated: DateTime(2026)));
        await store.setReminder('n', start.subtract(const Duration(hours: 1)),
            lead: 60);
        await feed([
          event('1', 'Gala', '10T0600', '10T1700'),
          event('2', 'Congres', '12T0800', '12T1700')
        ]);
        expect(store.reminderFor('n')!.toUtc(), DateTime.utc(2099, 1, 10, 5));
        expect(store.reminderLead('n'), 60);
      });
    });

    test('herinnering: notitie zelf blijft ongewijzigd', () async {
      await store.saveNote(Note(
          id: 'n',
          text: 'x',
          created: DateTime(2026),
          updated: DateTime(2026)));
      final before = jsonEncode(store.localRecord('note', 'n'));
      final at = DateTime(2030, 5, 6, 9);
      await store.setReminder('n', at);
      expect(store.reminderFor('n'), at);
      expect(jsonEncode(store.localRecord('note', 'n')), before);
      expect(store.dirty.keys, contains('setting|remind_n'));
      await store.purgeNote('n');
      expect(store.reminderFor('n'), isNull);
    });

    test('overlappende uren', () async {
      TimeEntry t(String id, int a, int b) => TimeEntry(
          id: id, start: DateTime(2026, 1, 1, a), end: DateTime(2026, 1, 1, b));
      await store.saveEntry(t('a', 8, 12));
      expect(store.overlapping(t('b', 11, 13)).single.id, 'a');
      expect(store.overlapping(t('b', 12, 13)), isEmpty);
      expect(store.overlapping(t('a', 9, 10)), isEmpty);
    });

    test('Keep opnieuw importeren verdubbelt niet', () async {
      final json = utf8.encode(jsonEncode({
        'title': 'Boodschappen',
        'textContent': 'melk',
        'createdTimestampUsec': 1700000000000000,
      }));
      final r = parseKeep([('a.json', Uint8List.fromList(json))]);
      final k = r.notes.single;
      // Eerder geïmporteerd met een ander berekend nummer.
      await store.saveNote(Note(
          id: 'keep_${k.created.microsecondsSinceEpoch}_999',
          title: 'Boodschappen',
          text: 'oud',
          created: k.created,
          updated: k.updated));
      await importKeep(r);
      await importKeep(r);
      expect(store.notes, hasLength(1));
      expect(store.notes.single.text.trim(), 'melk');
    });
  });
}
