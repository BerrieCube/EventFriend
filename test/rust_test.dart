import 'dart:io';

import 'package:eventfriend/rest.dart';
import 'package:eventfriend/screens/clashes.dart';
import 'package:eventfriend/screens/jobs.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Dubbele boeking en te weinig rust, met verzonnen klussen.
void main() {
  RestJob job(String id, DateTime a, DateTime b,
          {bool personal = false, int? travel}) =>
      RestJob(id, id, a, b, personal: personal, travel: travel);
  DateTime d(int day, [int h = 0, int m = 0]) => DateTime(2027, 3, day, h, m);
  List<String> run(List<RestJob> l, {int min = 11 * 60}) => [
        for (final c in findClashes(l, minRest: min))
          '${c.first.key}-${c.second.key} ${c.kind.name}'
              '${c.kind == ClashKind.rest ? ' ${c.minutes}' : ''}'
      ];

  group('berekening', () {
    test('overlap, ook als de volgorde andersom is', () {
      final a = job('a', d(2, 8), d(2, 18)), b = job('b', d(2, 17), d(2, 23));
      expect(run([a, b]), ['a-b overlap']);
      expect(run([b, a]), ['a-b overlap']);
      expect(run([a, job('b', d(2, 18), d(2, 23))]), isEmpty,
          reason: 'sluit precies aan');
    });

    test('rust: minder dan 11 uur, precies 11 is genoeg', () {
      final a = job('a', d(2, 14), d(3, 1));
      expect(run([a, job('b', d(3, 8), d(3, 18))]), ['a-b rest 420']);
      expect(run([a, job('b', d(3, 12), d(3, 18))]), isEmpty);
      expect(run([a, job('b', d(3, 11, 59), d(3, 18))]), ['a-b rest 659']);
      expect(run([a, job('b', d(3, 8), d(3, 18))], min: 0), isEmpty);
      expect(run([a, job('b', d(2, 23), d(3, 5))], min: 0), ['a-b overlap']);
    });

    test('reistijd gaat van de rust af', () {
      final a = job('a', d(2, 10), d(2, 20), travel: 60);
      expect(run([a, job('b', d(3, 8), d(3, 18), travel: 30)]),
          ['a-b rest 630']);
      expect(run([a, job('b', d(3, 8), d(3, 18))]), isEmpty);
    });

    test('opbouw en show op dezelfde dag is geen nachtrust', () {
      expect(run([job('a', d(2, 9), d(2, 13)), job('b', d(2, 17), d(2, 23))]),
          isEmpty);
    });

    test('klus van meer dagen telt per dag: de nacht is vrij', () {
      final a = job('a', d(2, 8), d(4, 18));
      expect(run([a, job('b', d(2, 20), d(2, 23))]), ['b-a rest 540'],
          reason: 'niet tijdens de klus, wel weinig rust voor de dag erna');
      expect(run([a, job('b', d(3, 12), d(3, 14))]), ['a-b overlap']);
      expect(run([a, job('b', d(5, 8), d(5, 18))]), isEmpty);
    });

    test('zonder tijden: alleen dezelfde dag', () {
      final a = job('a', d(2), d(4)); // 2 en 3 maart
      expect(run([a, job('b', d(3, 9), d(3, 18))]), ['a-b sameDay']);
      expect(run([a, job('b', d(4, 1), d(4, 9))]), isEmpty);
      expect(run([a, job('b', d(3), d(4))]), ['a-b sameDay']);
    });

    test('persoonlijke agenda alleen bij overlap', () {
      final p = job('p', d(2, 20), d(2, 23), personal: true);
      expect(run([p, job('b', d(3, 6), d(3, 18))]), isEmpty);
      expect(run([p, job('b', d(2, 14), d(2, 21))]), ['b-p overlap']);
      expect(run([p, job('q', d(2, 21), d(2, 22), personal: true)]), isEmpty);
    });

    test('nacht waarin de klok verspringt', () {
      expect(
          run([
            job('a', DateTime(2027, 3, 27, 12), DateTime(2027, 3, 27, 22)),
            job('b', DateTime(2027, 3, 28, 9), DateTime(2027, 3, 28, 18)),
          ]),
          isEmpty);
    });
  });

  // ---------------------------------------------------------------- Opslag
  final now = DateTime.now();
  DateTime day(int d, int h) => DateTime(now.year, now.month, now.day + d, h);
  late Directory dir;

  Future<void> put(String cal, String id, DateTime a, DateTime b) =>
      store.applyRemote('job', '$cal|$id', {
        'key': '$cal|$id',
        'calId': cal,
        'title': id,
        'start': a.toIso8601String(),
        'end': b.toIso8601String(),
      });

  Future<void> open() async {
    dir = await Directory.systemTemp.createTemp('ef_rust');
    await store.init(path: dir.path);
    for (final (id, on, personal) in [
      ('A', true, false), ('B', true, false), //
      ('Uit', false, false), ('P', true, true)
    ]) {
      await store.applyRemote('calendar', id, {
        'id': id, 'name': 'Klant $id', 'url': 'https://example.com/$id', //
        'enabled': on, 'personal': personal
      });
    }
    await put('A', 'Gala', day(5, 14), day(6, 1));
    await put('B', 'Beurs', day(6, 8), day(6, 18));
    store.refresh();
  }

  Future<void> shut() async {
    await store.close();
    await dir.delete(recursive: true);
  }

  group('met de opslag', () {
    setUp(open);
    tearDown(shut);

    test('tekst bij beide klussen, met de opdrachtgever', () {
      final c = openClashes().single;
      expect(clashText(c, 'B|Beurs'), 'Maar 7 uur rust na Gala (Klant A)');
      expect(clashText(c, 'A|Gala'), 'Maar 7 uur rust voor Beurs (Klant B)');
    });

    test('is goed: weg, tot een van de twee verandert', () async {
      await store.acceptClashes([openClashes().single.mark]);
      expect(openClashes(), isEmpty);
      expect(store.dirty, isEmpty, reason: 'niets naar het account');
      await put('B', 'Beurs', day(6, 7), day(6, 18));
      store.refresh();
      expect(openClashes(), hasLength(1));
    });

    test('grens aanpassen en uitzetten; overlap blijft', () async {
      await store.setPref('minRest', 7);
      expect(openClashes(), isEmpty);
      await store.setPref('minRest', 8);
      expect(openClashes(), hasLength(1));
      await store.setPref('minRest', 0);
      expect(openClashes(), isEmpty);
      await put('A', 'Dubbel', day(6, 12), day(6, 15));
      store.refresh();
      expect(openClashes().single.kind, ClashKind.overlap);
    });

    test('uitgezette agenda, dubbele regel en verleden tellen niet', () async {
      await store.setPref('minRest', 0);
      await put('Uit', 'X', day(6, 9), day(6, 12));
      await put('B', 'Y', day(-6, 9), day(-6, 12));
      await put('A', 'Z', day(-6, 9), day(-6, 12));
      await store.applyRemote('job', 'B|2', {
        ...store.job('B|Beurs')!.toMap(),
        'key': 'B|2',
      });
      store.refresh();
      expect(openClashes(), isEmpty);
    });

    test('op Vandaag alleen de komende vier weken', () async {
      await put('A', 'Ver', day(40, 9), day(40, 12));
      await put('B', 'Ver weg', day(40, 9), day(40, 12));
      store.refresh();
      expect(openClashes(), hasLength(2));
      expect(soonClashes(), hasLength(1));
    });
  });

  testWidgets('kaartje en regel op telefoonbreedte, met Is goed', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(open);
    await t.pumpWidget(MaterialApp(
        theme: appTheme(),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: Scaffold(
            body: ListView(children: [
          const ClashCard(),
          JobCard(job: store.job('B|Beurs')!),
        ]))));
    await t.pump();
    expect(find.text('Let op je planning'), findsOneWidget);
    expect(find.text('Maar 7 uur rust na Gala (Klant A)'), findsNWidgets(2));
    await t.tap(find.text('Is goed'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(find.text('Let op je planning'), findsNothing);
    expect(find.textContaining('uur rust'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    var done = false;
    store.close().whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(done, isTrue, reason: 'opslag sluit');
    dir.deleteSync(recursive: true);
  });
}
