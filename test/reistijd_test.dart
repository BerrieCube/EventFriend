import 'dart:async';
import 'dart:io';

import 'package:eventfriend/backup.dart';
import 'package:eventfriend/invoice.dart';
import 'package:eventfriend/invoice_source.dart';
import 'package:eventfriend/route.dart';
import 'package:eventfriend/screens/expenses.dart';
import 'package:eventfriend/screens/invoice.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:eventfriend/travel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Zelf ingevulde en opgezochte reistijd en kilometers. De kaartdiensten zijn
/// nagemaakt; alle namen en plekken zijn verzonnen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late List<String> asked;
  var routes = 0;
  // Lang geleden: buiten de drie dagen die altijd al werden opgezocht.
  final start = DateTime(2026, 6, 1, 8);
  var number = 0;

  Future<Job> add(String key, String location, [int day = 0]) async {
    final s = start.add(Duration(days: day));
    await store.saveManualJob(Job(
        key: 'manual|$key',
        calId: 'manual',
        title: 'Klus $key',
        location: location,
        description: '',
        start: s,
        end: s.add(const Duration(hours: 10))));
    return store.job('manual|$key')!;
  }

  Future<void> open({bool auto = true}) async {
    dir = await Directory.systemTemp.createTemp('ef_r');
    await store.init(path: dir.path);
    // Elke test een ander thuis: wat onzeker was wordt per thuis onthouden.
    await store.setPref('home', 'Thuisstraat ${++number}, Teststad');
    await store.setPref('autoTravel', auto);
    await saveRates(null, {'base': 30000, 'travel': 4000, 'km': 25});
    asked = [];
    routes = 0;
    findPlaces = (q) async {
      asked.add(q);
      if (q == 'Weg') throw Exception('geen internet');
      if (q == 'Onzeker') return [const Place('Iets anders', 9, 9)];
      return [Place(q, q.startsWith('Thuis') ? 1 : 2, q.length / 10, sure: true)];
    };
    findRoute = (a, b) async {
      routes++;
      return (km: 42.3, seconds: 4500.0);
    };
  }

  Future<void> close() async {
    await store.close();
    await dir.delete(recursive: true);
  }

  test('reistijd lezen', () {
    expect(['75', '75 min', '1:15', '1 u 15', '1u', '0'].map(parseTravel),
        [75, 75, 75, 75, 60, 0]);
    expect(['', '1,5', '1:75', 'x', '2000', '-5'].map(parseTravel),
        everyElement(isNull));
  });

  group('invullen', () {
    setUp(open);
    tearDown(close);

    test('leeg wordt ingevuld, één verzoek per locatie', () async {
      final a = await add('1', 'Zaal Een'), b = await add('2', 'Zaal Een', 9);
      expect(await fillTravel([a, b]), (km: 2, travel: 1));
      expect([store.kmFor(a), store.kmFor(b)], [85, 85]);
      expect(store.travelFor(b)!.minutes, 75);
      expect(routes, 1);
      expect(await fillTravel([a, b]), (km: 0, travel: 0));
      expect(routes, 1);
      // Het gratis eerste uur per rit blijft: 2 × (75 − 60) minuten.
      final l = invoiceFor('X', [a]).lines;
      expect(l.firstWhere((l) => l.kind == LineKind.travel).qty, 50);
      expect(l.firstWhere((l) => l.kind == LineKind.km).qty, 8500);
    });

    test('uit, of geen thuisadres: niets naar de kaartdienst', () async {
      final a = await add('1', 'Zaal Een');
      await store.setPref('autoTravel', false);
      await fillTravel([a]);
      await store.setPref('autoTravel', true);
      await store.setPref('home', '');
      await fillTravel([a]);
      expect([asked, routes], [[], 0]);
    });

    test('wat er al staat blijft', () async {
      final own = await add('1', 'Zaal Een'), hours = await add('2', 'Zaal Twee');
      final invoiced = await add('3', 'Zaal Drie');
      await store.saveMeta(JobMeta(id: own.key, km: 12.5));
      await store.setOwnTravel(own, 0);
      await store.saveEntry(TimeEntry(
          id: 'u', start: start, end: start, km: 30, jobKey: hours.key));
      await store.setInvoiced([invoiced], true);
      await fillTravel([own, hours, invoiced]);
      expect([store.kmFor(own), store.travelFor(own)!.minutes], [12.5, 0]);
      expect([store.kmFor(hours), store.meta(hours.key).km], [30, 0]);
      expect(store.travelFor(hours)!.minutes, 75);
      expect([store.kmFor(invoiced), store.travelFor(invoiced)], [0, null]);
      expect(asked, isNot(contains('Zaal Drie')));
      expect(asked, isNot(contains('Zaal Een')));
    });

    test('tijdens het zoeken zelf ingevuld gaat voor', () async {
      final a = await add('1', 'Zaal Een');
      final gate = Completer<void>();
      findRoute = (_, __) async {
        await gate.future;
        return (km: 42.3, seconds: 4500.0);
      };
      final f = fillTravel([a]);
      await store.saveMeta(JobMeta(id: a.key, km: 7));
      await store.setOwnTravel(a, 20);
      gate.complete();
      await f;
      expect([store.kmFor(a), store.travelFor(a)!.minutes], [7, 20]);
    });

    test('onzekere plek: leeg laten, en niet steeds opnieuw vragen', () async {
      final a = await add('1', 'Onzeker'), b = await add('2', 'Zaal Een', 1);
      expect(await fillTravel([a, b]), (km: 1, travel: 1));
      expect([store.kmFor(a), store.travelFor(a)], [0, null]);
      expect(store.placeFor('Onzeker'), isNull);
      expect(placeUnsure(a), isTrue);
      await fillTravel([a, b]);
      expect(asked.where((q) => q == 'Onzeker'), hasLength(1));
      // Zelf gekozen: dan lukt het wel.
      await store.setPlace('Onzeker', const Place('Goed', 3, 3));
      expect(await fillTravel([a]), (km: 1, travel: 1));
      expect(placeUnsure(a), isFalse);
    });

    test('geen internet: stoppen, later opnieuw', () async {
      final a = await add('1', 'Weg'), b = await add('2', 'Zaal Een', 1);
      await fillTravel([a, b]);
      expect(asked, isNot(contains('Zaal Een')));
      expect(placeUnsure(a), isFalse);
    });

    test('zelf ingevuld: per locatie, ook voor de vertrektijd', () async {
      final a = await add('1', 'Zaal Een'), b = await add('2', ' zaal een', 9);
      await store.setPref('autoTravel', false);
      await store.setOwnTravel(a, 40);
      expect([store.travelFor(b)!.minutes, store.travelFor(b)!.own], [40, true]);
      expect(departureFor(b),
          b.start.subtract(Duration(minutes: 40 + store.travelMargin)));
      // Opzoeken verandert de eigen waarde niet.
      await lookupTravel(a);
      expect([store.travelFor(a)!.minutes, store.foundTravelFor(a)!.minutes],
          [40, 75]);
      await store.setOwnTravel(a, null);
      expect(store.travelFor(a)!.minutes, 75);
      await store.clearTravel(a);
      expect(store.travelFor(b), isNull);
      // Ander thuisadres: andere reistijd.
      await store.setOwnTravel(a, 40);
      await store.setPref('home', 'Thuislaan 2, Elders');
      expect(store.travelFor(a), isNull);
    });
  });

  group('in het account', () {
    setUp(open);
    tearDown(close);

    test('één instelling per locatie, zonder leesbaar adres', () async {
      final a = await add('1', 'Zaal Een'), b = await add('2', 'Zaal  Twee');
      await store.setOwnTravel(a, 40);
      await store.setOwnTravel(b, 0);
      final keys = store.prefKeys('reistijd_');
      expect(keys, hasLength(2));
      expect(keys, everyElement(matches(RegExp(r'^reistijd_[0-9a-f]{24}$'))));
      expect(keys.map((k) => store.localRecord('setting', k)),
          unorderedEquals([{'v': 40}, {'v': 0}]));
      expect(store.dirty.keys, containsAll(keys.map((k) => 'setting|$k')));
      // Opgezocht blijft op het apparaat.
      final before = store.dirty.length;
      await lookupTravel(a);
      expect(store.dirty.length, before);
      // Niets veranderd: niets versturen.
      await store.settlePushed('setting|${keys.first}',
          store.dirty['setting|${keys.first}']!, store.localRecord('setting', keys.first));
      final waiting = store.dirty.length;
      await store.setOwnTravel(a, 40);
      await store.setOwnTravel(b, 0);
      expect(store.dirty.length, waiting);
    });

    test('mee in de reservekopie', () async {
      final a = await add('1', 'Zaal Een');
      await store.setOwnTravel(a, 40);
      await store.setZeroKm(a.key, true);
      final b = Backup.read(await createBackup());
      await store.wipe();
      await b.restore(overwrite: false);
      expect([store.travelFor(a)!.minutes, store.zeroKm(a.key)], [40, true]);
    });

    test('bewust 0: niets invullen, niets melden, gaat voor de uren', () async {
      final a = await add('1', 'Zaal Een'), b = await add('2', 'Zaal Twee', 1);
      await store.saveEntry(TimeEntry(
          id: 'u', start: start, end: start, km: 30, jobKey: a.key));
      expect(store.kmFor(a), 30);
      await store.setZeroKm(a.key, true);
      await store.setZeroKm(b.key, true);
      expect(await fillTravel([a, b]), (km: 0, travel: 2));
      expect([store.kmFor(a), store.kmFor(b)], [0, 0]);
      for (final s in invoiceFor('X', [a, b]).all) {
        expect(s.kmMissing, isFalse);
        expect(s.lines.where((l) => l.kind == LineKind.km), isEmpty);
      }
      expect(store.localRecord('setting', 'km0_${a.key}'), {'v': true});
      // Een oudere app of een ander apparaat vult een getal in: dat telt.
      await store.saveMeta(JobMeta(id: a.key, km: 12));
      expect([store.zeroKm(a.key), store.kmFor(a)], [false, 12]);
      await store.deleteJob(b.key);
      expect(store.prefKeys('km0_${b.key}'), isEmpty);
      final before = store.dirty.length;
      await store.setZeroKm('manual|onbekend', false);
      expect(store.dirty.length, before);
    });
  });

  group('schermen', () {
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(WidgetTester t, Widget w) async {
      t.view.physicalSize = const Size(420, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          theme: appTheme(),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: w));
      await settle(t);
    }

    Future<void> stop(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      var done = false;
      store.close().whenComplete(() => done = true);
      for (var i = 0; i < 200 && !done; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
        await t.pump();
      }
      dir.deleteSync(recursive: true);
    }

    Finder field(String label) => find.widgetWithText(TextField, label);
    String text(WidgetTester t, String label) =>
        t.widget<TextField>(field(label)).controller!.text;
    const kmLabel = 'Kilometers (heen en terug)', time = 'Reistijd enkele reis';

    Future<void> dialog(WidgetTester t, Job j) async {
      await show(
          t,
          Scaffold(
              body: Builder(
                  builder: (c) => TextButton(
                      onPressed: () => editExpenses(c, j),
                      child: const Text('open')))));
      await t.tap(find.text('open'));
      await settle(t);
    }

    Future<void> save(WidgetTester t) async {
      await t.tap(find.text('Opslaan'));
      await settle(t);
    }

    testWidgets('venster: berekenen vult allebei, zelf aanpassen telt',
        (t) async {
      late Job j;
      await t.runAsync(() async {
        await open(auto: false);
        j = await add('1', 'Zaal Een');
      });
      await dialog(t, j);
      await t.tap(find.text('Berekenen vanaf thuis'));
      await settle(t);
      expect([text(t, kmLabel), text(t, time)], ['85', '75']);
      expect(store.travelFor(j), isNull, reason: 'pas bij Opslaan');
      await save(t);
      expect([store.kmFor(j), store.travelFor(j)!.own], [85, false]);

      // Alleen opslaan maakt er geen eigen waarde van.
      await t.tap(find.text('open'));
      await settle(t);
      await save(t);
      expect(store.travelFor(j)!.own, isFalse);

      await t.tap(find.text('open'));
      await settle(t);
      await t.enterText(field(time), 'lang');
      await save(t);
      expect(find.textContaining('Vul de reistijd in minuten in'), findsOneWidget);
      await t.enterText(field(time), '1:30');
      await save(t);
      expect([store.travelFor(j)!.minutes, store.travelFor(j)!.own], [90, true]);

      await t.tap(find.text('open'));
      await settle(t);
      expect(text(t, time), '90');
      await t.enterText(field(time), '');
      await save(t);
      expect(store.travelFor(j), isNull);
      await stop(t);
    });

    testWidgets('venster: 0 is bewust 0, leeg is onbekend', (t) async {
      late Job j;
      await t.runAsync(() async {
        await open(auto: false);
        j = await add('1', 'Zaal Een');
        await store.saveEntry(TimeEntry(
            id: 'u', start: start, end: start, km: 30, jobKey: j.key));
      });
      await dialog(t, j);
      expect(find.text('Geen kilometers? Vul dan 0 in.'), findsOneWidget);
      await t.enterText(field(kmLabel), '0');
      await t.pump();
      expect(find.textContaining('Bewust 0'), findsOneWidget);
      expect(find.textContaining('30 km bij je uren tellen ook niet'),
          findsOneWidget);
      await save(t);
      expect([store.zeroKm(j.key), store.kmFor(j)], [true, 0]);
      await t.tap(find.text('open'));
      await settle(t);
      expect(text(t, kmLabel), '0');
      expect(find.textContaining('Bewust 0'), findsOneWidget);
      await t.enterText(field(kmLabel), '');
      await save(t);
      expect([store.zeroKm(j.key), store.kmFor(j)], [false, 30]);
      expect(store.prefKeys('km0_'), isEmpty);
      await t.tap(find.text('open'));
      await settle(t);
      await t.enterText(field(kmLabel), '0');
      await save(t);
      await t.tap(find.text('open'));
      await settle(t);
      await t.enterText(field(kmLabel), '55');
      await save(t);
      expect([store.prefKeys('km0_'), store.kmFor(j)], [[], 55]);
      await stop(t);
    });

    testWidgets('venster zonder locatie of thuisadres', (t) async {
      late Job a, b;
      await t.runAsync(() async {
        await open(auto: false);
        a = await add('1', '');
        b = await add('2', 'Zaal Een');
      });
      await dialog(t, a);
      expect(field(time), findsNothing);
      expect(find.textContaining('geen locatie'), findsOneWidget);
      await t.enterText(field(kmLabel), '20');
      await save(t);
      expect(store.kmFor(a), 20);
      await t.runAsync(() => store.setPref('home', ''));
      await t.pumpWidget(const SizedBox());
      await dialog(t, b);
      expect(find.text('Vul je thuisadres in voor reistijd'), findsOneWidget);
      await t.tap(find.text('Annuleren'));
      await settle(t);
      await stop(t);
    });

    testWidgets('voorbeeldfactuur vult aan en zegt wat ontbreekt', (t) async {
      late List<Job> jobs;
      await t.runAsync(() async {
        await open();
        jobs = [
          await add('1', 'Zaal Een'),
          await add('2', 'Onzeker', 1),
          await add('3', '', 2),
        ];
      });
      await show(t, InvoiceScreen(client: 'Voorbeeld BV', jobs: jobs));
      expect(
          find.text('Vanzelf ingevuld: kilometers bij 1 klus en reistijd bij '
              '1 klus. Kijk het even na.'),
          findsOneWidget);
      expect(find.text('85 km × € 0,25 · btw 21%'), findsOneWidget);
      expect(find.textContaining('niet zeker welke plek "Onzeker"'),
          findsOneWidget);
      expect(find.textContaining('geen locatie'), findsOneWidget);
      expect(find.text('Kilometers invullen'), findsOneWidget);
      await t.tap(find.text('Kilometers en reistijd invullen'));
      await settle(t);
      await t.enterText(field(kmLabel), '50');
      await t.enterText(field(time), '90');
      await save(t);
      expect(find.text('50 km × € 0,25 · btw 21%'), findsOneWidget);
      expect(find.text('Kilometers en reistijd invullen'), findsNothing);
      await stop(t);
    });

    testWidgets('vanzelf opzoeken uit: wel de korte weg, geen verzoek',
        (t) async {
      late Job j;
      await t.runAsync(() async {
        await open(auto: false);
        j = await add('1', 'Zaal Een');
      });
      await show(t, InvoiceScreen(client: 'Voorbeeld BV', jobs: [j]));
      expect([asked, routes], [[], 0]);
      expect(find.text('Er zijn geen kilometers ingevuld.'), findsOneWidget);
      expect(find.text('Kilometers en reistijd invullen'), findsOneWidget);
      await stop(t);
    });

    testWidgets('tijdens het opzoeken niet delen; eigen werk blijft', (t) async {
      late Job j;
      final gate = Completer<void>();
      await t.runAsync(() async {
        await open();
        j = await add('1', 'Zaal Een');
        findRoute = (_, __) async {
          await gate.future;
          return (km: 42.3, seconds: 4500.0);
        };
      });
      await show(t, InvoiceScreen(client: 'Voorbeeld BV', jobs: [j]));
      expect(find.text('Kilometers en reistijd opzoeken…'), findsOneWidget);
      await t.tap(find.text('Regels kopiëren'));
      await t.pump();
      expect(find.textContaining('Even geduld'), findsOneWidget);
      // Intussen de dagregel weghalen.
      await t.tap(find.text('Werkzaamheden'));
      await settle(t);
      await t.tap(find.byTooltip('Regel weghalen'));
      await settle(t);
      gate.complete();
      await settle(t);
      expect(find.textContaining('Tik rechtsboven'), findsOneWidget);
      expect(find.text('Werkzaamheden'), findsNothing);
      expect(store.kmFor(j), 85);
      await stop(t);
    });
  });
}
