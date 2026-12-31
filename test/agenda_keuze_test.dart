import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/backup.dart';
import 'package:eventfriend/invoice.dart';
import 'package:eventfriend/rest.dart';
import 'package:eventfriend/route.dart';
import 'package:eventfriend/screens/calendars.dart';
import 'package:eventfriend/screens/clashes.dart';
import 'package:eventfriend/screens/dashboard.dart';
import 'package:eventfriend/screens/jobs.dart';
import 'package:eventfriend/screens/search.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:eventfriend/theme.dart';
import 'package:eventfriend/travel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// Per persoonlijke agenda kiezen wat op Vandaag komt. Verzonnen gegevens.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  DateTime day(int d, [int h = 0]) =>
      DateTime(now.year, now.month, now.day + d, h);

  late Directory dir;
  late HttpServer server;
  final feeds = <String, String>{};
  String link(String name) => 'http://127.0.0.1:${server.port}/$name';

  String date(DateTime d) =>
      '${d.year}${'${d.month}'.padLeft(2, '0')}${'${d.day}'.padLeft(2, '0')}';
  String event(String title, String from, String to) =>
      'BEGIN:VEVENT\r\nUID:$title\r\nDTSTART$from\r\nDTEND$to\r\n'
      'SUMMARY:$title\r\nLOCATION:Zaal $title\r\nEND:VEVENT\r\n';
  String whole(String title, int d, [int days = 1]) => event(title,
      ';VALUE=DATE:${date(day(d))}', ';VALUE=DATE:${date(day(d + days))}');
  String timed(String title, int d, int from, int to) {
    String at(int h) => ':${date(day(d))}T${'$h'.padLeft(2, '0')}0000';
    return event(title, at(from), at(to));
  }

  /// Rentman: een klus vandaag en morgen. Google: dezelfde als aanvraag voor
  /// de hele dag, en afspraken met een tijd.
  Future<void> open() async {
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('ef_keuze');
    await store.init(path: dir.path);
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) {
      final body = feeds[r.uri.path];
      r.response.statusCode = body == null ? 404 : 200;
      r.response
        ..add(utf8.encode(body ?? ''))
        ..close();
    });
    feeds['/werk'] = 'BEGIN:VCALENDAR\r\n${[
      timed('Gala', 0, 0, 23),
      timed('Beurs', 1, 9, 18),
      timed('Congres', 6, 9, 18),
    ].join()}END:VCALENDAR\r\n';
    feeds['/prive'] = 'BEGIN:VCALENDAR\r\n${[
      whole('Aanvraag gala', 0),
      whole('Aanvraag reeks', 1, 4),
      timed('Tandarts', 1, 10, 11),
      timed('Eten', 3, 19, 21),
    ].join()}END:VCALENDAR\r\n';
    await store.addCalendar('Klant', link('werk'));
  }

  Future<void> shut() async {
    await store.close();
    await server.close(force: true);
    await dir.delete(recursive: true);
  }

  Future<CalendarSource> private([AgendaShow? show]) =>
      store.addCalendar('Google', link('prive'), personal: true, show: show);

  Set<String> titles(Iterable<Job> l) => {for (final j in l) j.title};
  const work = {'Gala', 'Beurs', 'Congres'};
  const mine = {'Aanvraag gala', 'Aanvraag reeks', 'Tandarts', 'Eten'};

  test('hele dagen herkennen', () {
    final d = DateTime(2027, 3, 2);
    DateTime at(int days, [int h = 0]) =>
        DateTime(2027, 3, 2 + days, h);
    expect(isWholeDays(d, at(1)), isTrue);
    expect(isWholeDays(d, at(5)), isTrue);
    expect(isWholeDays(DateTime(2027, 3, 28), DateTime(2027, 3, 29)), isTrue,
        reason: 'dag van 23 uur');
    expect(isWholeDays(d, at(0, 8)), isFalse);
    expect(isWholeDays(at(0, 14), at(0, 14)), isFalse,
        reason: 'herinnering om 14:00');
    expect(isWholeDays(at(0, 8), at(2, 8)), isFalse);
  });

  group('opslag', () {
    setUp(open);
    tearDown(shut);

    test('drie standen: wat er op Vandaag komt', () async {
      final c = await private();
      expect(store.agendaShow(c.id), AgendaShow.timed, reason: 'nieuw');
      expect(titles(store.dayJobs), {...work, 'Tandarts', 'Eten'});
      expect(titles(store.dayJobsOn(day(1))), {'Beurs', 'Tandarts'});
      await store.setAgendaShow(c.id, AgendaShow.none);
      expect(titles(store.dayJobs), work);
      expect(titles(store.todayJobs), isNot(contains('Aanvraag gala')));
      await store.setAgendaShow(c.id, AgendaShow.all);
      expect(titles(store.dayJobs), {...work, ...mine});
      for (final v in AgendaShow.values) {
        await store.setAgendaShow(c.id, v);
        expect(titles(store.planningJobs), {...work, ...mine});
        expect(titles(store.jobsOn(day(1))),
            {'Beurs', 'Aanvraag reeks', 'Tandarts'});
      }
    });

    test('bestaande agenda zonder keuze: alles, en niets geschreven',
        () async {
      await store.applyRemote('calendar', 'oud', {
        'id': 'oud', 'name': 'Oud', 'url': link('prive'), //
        'enabled': true, 'personal': true
      });
      await store.syncAll();
      expect(store.agendaShow('oud'), AgendaShow.all);
      expect(titles(store.dayJobs), {...work, ...mine});
      expect(store.prefKeys('toon_'), isEmpty);
    });

    test('opdrachtgever en eigen klus: keuze telt niet', () async {
      final c = store.calendars.single;
      await store.setAgendaShow(c.id, AgendaShow.none);
      await store.saveManualJob(Job(
          key: 'manual|x', calId: 'manual', title: 'Eigen', location: '',
          description: '', start: day(2), end: day(3)));
      expect(titles(store.dayJobs), {...work, 'Eigen'});
    });

    test('dubbele boeking volgt de keuze', () async {
      final c = await private(AgendaShow.all);
      Set<ClashKind> kinds() => {
            for (final x in openClashes())
              if (x.first.personal || x.second.personal) x.kind
          };
      expect(kinds(), {ClashKind.sameDay, ClashKind.overlap});
      expect(wholeDayCalendars(openClashes()).single.id, c.id);
      await store.setAgendaShow(c.id, AgendaShow.timed);
      expect(kinds(), {ClashKind.overlap});
      expect(wholeDayCalendars(openClashes()), isEmpty);
      await store.setAgendaShow(c.id, AgendaShow.none);
      expect(kinds(), isEmpty);
    });

    test('vertrektijd wordt niet opgezocht voor wat je overslaat', () async {
      final asked = <String>[];
      final places = findPlaces, route = findRoute;
      addTearDown(() {
        findPlaces = places;
        findRoute = route;
      });
      findPlaces = (q) async {
        asked.add(q);
        return [Place(q, 1, q.length / 10, sure: true)];
      };
      findRoute = (a, b) async => (km: 10.0, seconds: 600.0);
      await private();
      await store.setPref('home', 'Thuisstraat 1, Teststad');
      await store.setPref('autoTravel', true);
      await refreshTravel();
      expect(asked, containsAll(['Zaal Beurs', 'Zaal Tandarts']));
      expect(asked.where((q) => q.contains('Aanvraag')), isEmpty);
    });

    test('verwijderen en dezelfde link terug: de keuze klopt nog', () async {
      for (final v in AgendaShow.values) {
        final c = await private(v);
        await store.removeCalendar(c.id);
        expect(store.rememberedShow(link('prive')), v);
        final again = await private();
        expect((again.id, store.agendaShow(again.id)), (c.id, v));
        await store.removeCalendar(c.id);
      }
      expect(store.rememberedShow(link('ander')), isNull);
    });

    test('bestaande agenda zonder keuze, op een ander apparaat verwijderd',
        () async {
      await store.applyRemote('calendar', 'oud', {
        'id': 'oud', 'name': 'Oud', 'url': link('prive'), //
        'enabled': true, 'personal': true
      });
      await store.applyRemote('calendar', 'oud', null);
      final c = await private();
      expect((c.id, store.agendaShow(c.id)), ('oud', AgendaShow.all));
    });

    test('link vervangen houdt de keuze', () async {
      final c = await private(AgendaShow.none);
      await store.updateCalendar(c..url = link('nieuw'));
      expect(store.agendaShow(c.id), AgendaShow.none);
    });

    test('gaat mee in de reservekopie', () async {
      final c = await private(AgendaShow.none);
      final zip = await createBackup();
      await store.close();
      await store.init(path: '${dir.path}/nieuw');
      await Backup.read(zip).restore(overwrite: false);
      expect(store.agendaShow(c.id), AgendaShow.none);
    });
  });

  test('via het account naar een ander apparaat, agenda zelf ongewijzigd',
      () async {
    await open();
    SharedPreferences.setMockInitialValues({});
    final account = FakeSupabase();
    await account.start();
    await sync.init(url: account.url);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    final c = await private(AgendaShow.none);
    await sync.run();
    expect(account.data('calendar', c.id)!.keys.toSet(),
        {'id', 'name', 'url', 'enabled', 'personal'});
    expect(account.data('setting', 'toon_${c.id}'), {'v': 'niets'});
    await store.close();
    await store.init(path: '${dir.path}/b');
    await sync.run();
    await store.syncAll();
    expect(store.agendaShow(c.id), AgendaShow.none);
    expect(titles(store.dayJobs), work);
    sync.cancelAuto();
    await sync.run();
    await sync.signOut();
    store.onLocalChange = null;
    await Supabase.instance.dispose();
    await account.stop();
    await shut();
  });

  // ---------------------------------------------------------------- Scherm
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t, Widget home) async {
    await t.pumpWidget(MaterialApp(
        key: UniqueKey(),
        theme: appTheme(),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: home));
    await settle(t);
  }

  Future<void> start(WidgetTester t, [double height = 740]) async {
    t.view.physicalSize = Size(360, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(open);
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
    var done = false;
    store.close().whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(done, isTrue, reason: 'opslag sluit');
    await t.runAsync(() => server.close(force: true));
    dir.deleteSync(recursive: true);
  }

  testWidgets('startscherm slaat over; Komend, kalender en zoeken niet',
      (t) async {
    await start(t, 3000);
    await t.runAsync(() async {
      await private(AgendaShow.none);
      await store.setDashboard([
        for (final b in ['today', 'next', 'tomorrow', 'upcoming'])
          {'type': b, 'wide': true}
      ]);
    });
    await show(t, const DashboardScreen());
    expect(find.text('Gala'), findsWidgets);
    for (final m in mine) {
      expect(find.text(m), findsNothing, reason: m);
    }
    await t.runAsync(
        () => store.setAgendaShow(store.calendars.first.id, AgendaShow.all));
    await settle(t);
    expect(find.text('Aanvraag gala'), findsWidgets);
    await t.runAsync(
        () => store.setAgendaShow(store.calendars.first.id, AgendaShow.none));

    await show(t, const JobsScreen());
    for (final m in mine) {
      expect(find.text(m), findsOneWidget, reason: 'Komend: $m');
    }
    await show(t, const Scaffold(body: MonthView()));
    expect(find.text('Aanvraag gala'), findsOneWidget);
    await show(t, const SearchScreen());
    await t.enterText(find.byType(TextField).first, 'aanvraag');
    await settle(t);
    expect(find.text('Aanvraag gala'), findsOneWidget);
    await stop(t);
  });

  testWidgets('kaartje: hele dagen meteen overslaan en terugdraaien',
      (t) async {
    await start(t);
    late CalendarSource c;
    await t.runAsync(() async => c = await private(AgendaShow.all));
    await show(
        t,
        const Scaffold(
            body: SingleChildScrollView(child: ClashCard())));
    expect(find.textContaining('Zelfde dag als'), findsWidgets);
    await t.tap(find.text('Hele dagen uit "Google" overslaan'));
    await settle(t);
    expect(store.agendaShow(c.id), AgendaShow.timed);
    expect(find.textContaining('Zelfde dag als'), findsNothing);
    expect(find.textContaining('Hele dagen uit "Google" overslaan'),
        findsNothing);
    await t.tap(find.text('Terugdraaien'));
    await settle(t);
    expect(store.agendaShow(c.id), AgendaShow.all);
    await t.tap(find.text('Hele dagen uit "Google" overslaan'));
    await settle(t);
    expect(find.text('Terugdraaien'), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    expect(find.text('Terugdraaien'), findsNothing,
        reason: 'gaat vanzelf weg');
    await stop(t);
  });

  testWidgets('venster: toevoegen, eerdere link en wijzigen', (t) async {
    await start(t);
    await show(t, const CalendarsScreen());
    AgendaShow? chosen() => t
        .widget<RadioGroup<AgendaShow>>(find.byType(RadioGroup<AgendaShow>))
        .groupValue;
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await settle(t);
      await t.tap(f);
      await settle(t);
    }

    Future<void> fill() async {
      await tap(find.text('Agenda toevoegen'));
      expect(find.text('Wat komt er op Vandaag?'), findsNothing,
          reason: 'niet bij een opdrachtgever');
      await tap(find.text('Persoonlijk'));
      expect(find.textContaining('Telt niet mee voor facturen'),
          findsOneWidget);
      expect(chosen(), AgendaShow.timed);
      await t.enterText(find.byType(TextField).at(0), 'Google');
      await t.enterText(find.byType(TextField).at(1), link('prive'));
      await settle(t);
    }

    await fill();
    await tap(find.text('Niets'));
    await tap(find.text('Opslaan'));
    final c = store.calendars.firstWhere((c) => c.personal);
    expect(store.agendaShow(c.id), AgendaShow.none);
    expect(find.textContaining('Op Vandaag: niets'), findsOneWidget);

    // Zonder runAsync: de opslag wacht al op iets uit de nepklok.
    store.removeCalendar(c.id).ignore();
    await settle(t);
    expect(store.calendars.where((c) => c.personal), isEmpty);
    await fill();
    expect(chosen(), AgendaShow.none, reason: 'zelfde link als eerder');
    await tap(find.text('Opslaan'));
    expect(store.agendaShow(c.id), AgendaShow.none);

    await tap(find.byType(PopupMenuButton<String>).first);
    await tap(find.text('Wijzigen'));
    expect(chosen(), AgendaShow.none);
    await tap(find.text('Alles'));
    await tap(find.text('Opslaan'));
    expect(store.agendaShow(c.id), AgendaShow.all);
    expect(find.textContaining('Op Vandaag: alles'), findsOneWidget);
    expect(t.takeException(), isNull);
    await stop(t);
  });
}
