import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/calc/calc.dart';
import 'package:eventfriend/calc/defs.dart';
import 'package:eventfriend/format.dart';
import 'package:eventfriend/pdf_export.dart';
import 'package:eventfriend/route.dart';
import 'package:eventfriend/store.dart';
import 'package:flutter_test/flutter_test.dart';

CalcOutput bridleCalc(Map<String, double> n) {
  final c = calculators.firstWhere((c) => c.id == 'bridle');
  return c.compute(Inputs(
    {for (final f in c.fields) if (f is NumField) f.id: f.def, ...n},
    {for (final f in c.fields) if (f is ChoiceField) f.id: f.def},
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async {
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('ef_b');
    await store.init(path: dir.path);
  });
  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  group('verkeerd ingevulde gegevens', () {
    const ok = {
      'id': 'a',
      'text': 'goed',
      'created': '2026-01-01',
      'updated': '2026-01-01'
    };
    final variants = <String, Map<String, dynamic>>{
      'zonder datums': {'id': 'b', 'text': 'x'},
      'tags als tekst': {...ok, 'tags': 'LED, Regie'},
      'datum onleesbaar': {...ok, 'updated': 'gisteren'},
      'zonder id': {...ok}..remove('id'),
      'titel als getal': {...ok, 'title': 5},
      'onbekende omgeving': {...ok, 'space': 'werk'},
      'inhoud als lijst': {
        ...ok,
        'content': [
          {'insert': 'x\n'}
        ]
      },
      'volgorde als tekst': {...ok, 'order': '3'},
    };
    for (final v in variants.entries) {
      test(v.key, () async {
        await store.applyRemote('note', 'a', ok);
        await store.applyRemote('note', 'b', v.value,
            at: '2026-05-04T10:00:00Z');
        expect(store.notes.map((n) => n.id).toSet(), {'a', 'b'});
        expect(store.notes.every((n) => n.space == 'work'), isTrue);
        final b = store.note('b')!;
        if (v.key == 'zonder datums') expect(b.created.year, 2026);
        if (v.key == 'tags als tekst') expect(b.tags, ['LED', 'Regie']);
        // Bewerken en opslaan werkt ook.
        await store.saveEdited(b..title = 'nieuw', store.note('b')!.toMap());
        expect(store.note('b')!.title, 'nieuw');
      });
    }

    test('onleesbare klus en uren: rest blijft staan', () async {
      await store.applyRemote('job', 'manual|1', {
        'key': 'manual|1',
        'calId': 'manual',
        'title': 'Goed',
        'start': '2026-01-01T08:00',
        'end': '2026-01-01T17:00'
      });
      await store.applyRemote('job', 'manual|2', {'title': 'Zonder tijd'});
      await store.applyRemote(
          'hours', 'u', {'start': '2026-01-01T08:00', 'end': 'laat'});
      expect(store.jobs.map((j) => j.title), ['Goed']);
      expect(store.running, isNull, reason: 'geen lopende klok verzinnen');
      expect(store.unreadable, hasLength(2));
      await store.applyRemote('job', 'manual|2',
          {'title': 'Nu goed', 'start': '2026-01-02T08:00'});
      expect(store.jobs, hasLength(2));
      expect(store.unreadable, hasLength(1));
    });
  });

  group('agenda', () {
    late HttpServer server;
    var body = '';
    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) {
        r.response.headers.set('content-type', 'text/calendar');
        r.response
          ..add(utf8.encode(body))
          ..close();
      });
    });
    tearDown(() => server.close(force: true));

    String event(String uid, String title) => 'BEGIN:VEVENT\r\nUID:$uid\r\n'
        'DTSTART:20990101T080000Z\r\nDTEND:20990101T170000Z\r\n'
        'SUMMARY:$title\r\nEND:VEVENT\r\n';
    String cal(String events) =>
        'BEGIN:VCALENDAR\r\n${events}END:VCALENDAR\r\n';

    test('ineens leeg wist niets, één vervallen klus wel', () async {
      body = cal(event('1', 'Café') + event('2', 'Tweede'));
      final c =
          await store.addCalendar('Klant', 'http://127.0.0.1:${server.port}/a');
      expect(store.jobs.map((j) => j.title), containsAll(['Café', 'Tweede']));

      body = cal('');
      await store.syncCalendar(c);
      expect(store.jobs, hasLength(2));
      expect(store.calendar(c.id)!.error, contains('ineens leeg'));

      body = cal(event('1', 'Café'));
      await store.syncCalendar(c);
      expect(store.jobs.single.title, 'Café');
      expect(store.calendar(c.id)!.error, isNull);

      body = 'BEGIN:VCALENDAR\r\n'; // afgebroken download
      await store.syncCalendar(c);
      expect(store.jobs, hasLength(1));
      expect(store.calendar(c.id)!.error, isNotNull);
    });
  });

  test('kilometers: halve blijven staan en nooit dubbel', () async {
    expect(kmText(84.5), '84,5');
    expect(kmText(85), '85');
    expect(kmText(100), '100');
    expect(kmText(12.25), '12,25');
    expect(parseNum(kmText(84.5)), 84.5);
    final j = Job(
        key: 'manual|1',
        calId: 'manual',
        title: 'K',
        location: '',
        description: '',
        start: DateTime(2026),
        end: DateTime(2026, 1, 2));
    await store.saveEntry(
        TimeEntry(id: 'u', start: DateTime(2026), jobKey: j.key, km: 12.5));
    expect(store.kmFor(j), 12.5);
    await store.saveMeta(JobMeta(id: j.key, km: 84.5));
    expect(store.kmFor(j), 84.5);
  });

  test('bridle: onmogelijke hoek geeft een melding', () {
    final fout = bridleCalc({'d': 4, 'dh': 2, 'x': 2, 'angle': 150});
    expect(fout.error, contains('135,0°'));
    expect(fout.results, isEmpty);
    expect(bridleCalc({'d': 4, 'dh': -2, 'x': 2, 'angle': 150}).error,
        contains('135,0°'));
    expect(bridleCalc({'d': 4, 'dh': 2, 'x': 2, 'angle': 120}).error, isNull);
    expect(bridleCalc({'d': 4, 'dh': 0, 'x': 2, 'angle': 150}).error, isNull);
  });

  test('pdf van een heel lange notitie', () async {
    final j = Job(
        key: 'k',
        calId: 'manual',
        title: 'K',
        location: '',
        description: '',
        start: DateTime(2026),
        end: DateTime(2026));
    for (final text in [
      List.generate(2000, (i) => 'Regel $i').join('\n'),
      'Eén lange alinea zonder regeleinde. ' * 600,
      'Zie https://example.com\n${'regel\n' * 200}',
    ]) {
      final n = Note(
          id: 'n',
          title: 'Titel',
          text: text,
          created: DateTime(2026),
          updated: DateTime(2026));
      final pdf = await buildJobPdf(j, [n, n], []);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(pdf)).length,
          greaterThan(1));
    }
  });

  group('plekken', () {
    test('zaal en dock vallen weg', () {
      expect(placeQueries('Jaarbeurs Utrecht, Hal 7'),
          ['Jaarbeurs Utrecht, Hal 7', 'Jaarbeurs Utrecht']);
      expect(placeQueries('MECC Maastricht (dock 4)'),
          ['MECC Maastricht (dock 4)', 'MECC Maastricht']);
      // Een straat die op "hal" lijkt blijft heel.
      expect(placeQueries('Hallumerweg 3, Hallum'),
          ['Hallumerweg 3, Hallum', 'Hallum', 'Hallumerweg 3']);
    });
    test('naam met plaats: de plaats telt mee', () {
      expect(placeQueries('Evenemententerrein, Biddinghuizen'), [
        'Evenemententerrein, Biddinghuizen',
        'Biddinghuizen',
        'Evenemententerrein'
      ]);
      expect(
          placeMatches('Evenemententerrein, Biddinghuizen',
              'Evenemententerrein, Vleuterweide, Vleuten, Utrecht'),
          isFalse);
    });
    test('coördinaten en Google Maps-links', () {
      expect(placeFromText('52.0894, 5.1077')!.lat, 52.0894);
      final p = placeFromText('https://www.google.com/maps/place/X/'
          '@52.1,5.2,17z/data=!3m1!4b1!3d52.3!4d5.4')!;
      expect((p.lat, p.lon), (52.3, 5.4));
      expect(placeFromText('Jaarbeursplein 6, Utrecht'), isNull);
    });
    test('alleen zeker als elk woord klopt', () {
      expect(placeMatches('RAI Amsterdam', 'RAI Amsterdam, Europaplein'), isTrue);
      expect(placeMatches('Taets Zaandam', 'Event Park, Zaandam'), isFalse);
    });
    test('gekozen plek wordt onthouden', () async {
      await store.setPlace('Van Nelle ', const Place('Van Nelle', 51.9, 4.4));
      expect(store.placeFor('van nelle')!.lat, 51.9);
      expect(store.dirty, isEmpty, reason: 'blijft op dit apparaat');
    });
  });
}
