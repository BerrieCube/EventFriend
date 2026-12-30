import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/screens/calendars.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// Agenda verwijderen, de link vervangen en dezelfde link terugzetten.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  final past = DateTime.utc(now.year, now.month, now.day - 20, 8);
  final past2 = DateTime.utc(now.year, now.month, now.day - 10, 8);
  final next = DateTime.utc(now.year, now.month, now.day + 20, 8);
  final next2 = DateTime.utc(now.year, now.month, now.day + 30, 8);

  late Directory dir;
  late HttpServer server;
  final feeds = <String, String>{};
  String link(String name) => 'http://127.0.0.1:${server.port}/$name';

  String stamp(DateTime d) =>
      '${d.toIso8601String().replaceAll(RegExp('[-:]'), '').split('.').first}Z';
  String event(String uid, String title, DateTime start) =>
      'BEGIN:VEVENT\r\nUID:$uid\r\nDTSTART:${stamp(start)}\r\n'
      'DTEND:${stamp(start.add(const Duration(hours: 9)))}\r\n'
      'SUMMARY:$title\r\nEND:VEVENT\r\n';
  void feed(String name, List<String> events) => feeds['/$name'] =
      'BEGIN:VCALENDAR\r\n${events.join()}END:VCALENDAR\r\n';

  Future<void> open() async {
    HttpOverrides.global = null;
    feeds.clear();
    dir = await Directory.systemTemp.createTemp('ef_agenda');
    await store.init(path: dir.path);
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) {
      final body = feeds[r.uri.path];
      r.response.statusCode = body == null ? 404 : 200;
      r.response
        ..add(utf8.encode(body ?? ''))
        ..close();
    });
  }

  Future<void> shut() async {
    await store.close();
    await server.close(force: true);
    await dir.delete(recursive: true);
  }

  Job named(String title) => store.jobs.singleWhere((j) => j.title == title);

  /// Uren, notitie en gefactureerd bij een klus.
  Future<void> use(Job j) async {
    await store.saveNote(Note(
        id: 'n-${j.title}',
        title: 'Notitie',
        text: '',
        jobKey: j.key,
        created: now,
        updated: now));
    await store.saveMeta(JobMeta(id: j.key)
      ..km = 42
      ..invoiced = now);
  }

  void expectUsed(String title) {
    final j = named(title);
    expect(store.notesFor(j.key), hasLength(1), reason: title);
    expect(store.kmFor(j), 42, reason: title);
    expect(store.isInvoiced(j), isTrue, reason: title);
  }

  Future<void> replace(CalendarSource c, String url) async {
    await store.updateCalendar(c..url = url);
    await store.syncCalendar(c);
  }

  group('link vervangen', () {
    setUp(open);
    tearDown(shut);

    test('zelfde nummers, minder klussen: afgelopen blijft, met alles erbij',
        () async {
      feed('a', [event('1', 'Oud', past), event('2', 'Straks', next)]);
      final c = await store.addCalendar('Klant', link('a'));
      await use(named('Oud'));
      await use(named('Straks'));
      feed('b', [event('2', 'Straks', next)]);
      await replace(c, link('b'));
      expect(store.jobs, hasLength(2));
      expectUsed('Oud');
      expectUsed('Straks');
      expect(store.clientName(named('Oud')), 'Klant');
    });

    test('andere nummers: zelfde klus blijft gekoppeld en komt niet dubbel',
        () async {
      feed('a', [
        event('1', 'Oud', past),
        event('2', 'Oud zonder iets', past2),
        event('3', 'Straks', next),
        event('4', 'Later', next2),
      ]);
      final c = await store.addCalendar('Klant', link('a'));
      await use(named('Oud'));
      await use(named('Straks'));
      feed('b', [
        event('x1', 'Oud', past),
        event('x2', 'Oud zonder iets', past2),
        event('x3', 'Straks', next),
        event('x4', 'Later', next2),
        event('x5', 'Nieuw', next2),
      ]);
      await replace(c, link('b'));
      for (var i = 0; i < 3; i++) {
        expect(store.jobs, hasLength(5), reason: 'ronde $i');
        expectUsed('Oud');
        expectUsed('Straks');
        expect(named('Later').key, '${c.id}|x4');
        await store.syncCalendar(c);
      }
      expect(store.jobChanges, isEmpty, reason: 'geen valse "vervallen"');
    });

    test('al dubbel door een eerdere versie: wordt weer één', () async {
      feed('a', [event('1', 'Straks', next)]);
      final c = await store.addCalendar('Klant', link('a'));
      await store.syncCalendar(c);
      await use(named('Straks'));
      feed('a', [event('1', 'Straks', next), event('x1', 'Straks', next)]);
      await store.syncCalendar(c);
      expect(store.jobs, hasLength(2), reason: 'twee nummers in de agenda');
      feed('a', [event('x1', 'Straks', next)]);
      await store.syncCalendar(c);
      expectUsed('Straks');
      expect(store.jobChanges, isEmpty);
    });

    test('bij allebei hoort iets: allebei blijven staan', () async {
      feed('a', [event('1', 'Oud', past), event('x1', 'Oud', past)]);
      final c = await store.addCalendar('Klant', link('a'));
      for (final j in store.jobs) {
        await store.saveMeta(JobMeta(id: j.key)..km = 5);
      }
      feed('a', [event('x1', 'Oud', past)]);
      await store.syncCalendar(c);
      expect(store.jobs, hasLength(2));
    });

    test('link werkt niet: alles blijft staan, met een foutmelding', () async {
      feed('a', [event('1', 'Oud', past), event('2', 'Straks', next)]);
      final c = await store.addCalendar('Klant', link('a'));
      await use(named('Oud'));
      await replace(c, link('bestaatniet'));
      expect(store.jobs, hasLength(2));
      expectUsed('Oud');
      expect(store.calendar(c.id)!.error, contains('Ophalen mislukt'));
    });
  });

  group('verwijderen en terugzetten', () {
    setUp(open);
    tearDown(shut);

    test('dezelfde link hoort weer bij dezelfde klussen', () async {
      feed('a', [event('1', 'Oud', past), event('2', 'Straks', next)]);
      final c = await store.addCalendar('Klant', link('a'));
      await use(named('Oud'));
      await use(named('Straks'));
      await store.removeCalendar(c.id);
      expect(store.jobs.map((j) => j.title), ['Oud']);
      expectUsed('Oud');
      expect(store.clientName(named('Oud')), 'Klant');
      final again = await store.addCalendar('Klant BV', ' ${link('a')} ');
      expect(again.id, c.id);
      expectUsed('Oud');
      expectUsed('Straks');
      expect(store.clientName(named('Oud')), 'Klant BV');
    });

    test('een andere link is een andere agenda', () async {
      feed('a', [event('1', 'Oud', past)]);
      feed('b', [event('1', 'Van een ander', past)]);
      final c = await store.addCalendar('Klant', link('a'));
      await use(named('Oud'));
      await store.removeCalendar(c.id);
      final other = await store.addCalendar('Ander', link('b'));
      expect(other.id, isNot(c.id));
      expect(store.isInvoiced(named('Van een ander')), isFalse);
    });

    test('agenda bestaat nog: tweede keer toevoegen neemt niets over',
        () async {
      feed('a', [event('1', 'Oud', past)]);
      final c = await store.addCalendar('Klant', link('a'));
      await store.removeCalendar(c.id);
      final b = await store.addCalendar('Klant', link('a'));
      final d = await store.addCalendar('Klant', link('a'));
      expect(b.id, c.id);
      expect(d.id, isNot(c.id));
    });

    test('de link staat niet leesbaar in wat er onthouden wordt', () async {
      feed('geheim', []);
      final c = await store.addCalendar('Klant', link('geheim'));
      await store.removeCalendar(c.id);
      final all = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('sync'))
          .map((f) => latin1.decode(f.readAsBytesSync()))
          .join();
      expect(all, contains('oldCalendars'));
      expect(all, isNot(contains('/geheim')));
    });
  });

  test('via het account: verwijderen en terugzetten komt goed aan', () async {
    await open();
    SharedPreferences.setMockInitialValues({});
    final account = FakeSupabase();
    await account.start();
    await sync.init(url: account.url);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    feed('a', [event('1', 'Oud', past)]);
    final c = await store.addCalendar('Klant', link('a'));
    await use(named('Oud'));
    await sync.run();
    await store.removeCalendar(c.id);
    await sync.run();
    expect(account.data('calendar', c.id), isNull);
    await store.addCalendar('Klant', link('a'));
    await sync.run();
    final sent = account.data('calendar', c.id)!;
    expect(sent.keys.toSet(), {'id', 'name', 'url', 'enabled', 'personal'},
        reason: 'opbouw van de gegevens is niet veranderd');
    expect(account.records.keys.where((k) => k.startsWith('job|')), isEmpty);
    expectUsed('Oud');

    // Op een ander apparaat verwijderd, hier teruggezet.
    account.assistant('calendar', c.id, null);
    await sync.run();
    expect(store.calendars, isEmpty);
    expectUsed('Oud');
    expect((await store.addCalendar('Klant', link('a'))).id, c.id);
    expectUsed('Oud');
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

  Future<CalendarSource> start(WidgetTester t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late CalendarSource c;
    await t.runAsync(() async {
      await open();
      feed('a', [event('1', 'Oud', past)]);
      feed('b', [event('x1', 'Oud', past), event('2', 'Straks', next)]);
      c = await store.addCalendar('Klant', link('a'));
      await use(named('Oud'));
    });
    await t.pumpWidget(MaterialApp(
        theme: appTheme(),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: const CalendarsScreen()));
    await settle(t);
    await t.tap(find.byType(PopupMenuButton<String>));
    await settle(t);
    await t.tap(find.text('Verwijderen'));
    await settle(t);
    return c;
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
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

  testWidgets('verwijderen vraagt eerst of je de link wilt vervangen',
      (t) async {
    final c = await start(t);
    for (final w in [
      'uren', 'notities', 'foto\'s', 'bonnetjes', 'kilometers', 'gefactureerd' //
    ]) {
      expect(find.textContaining(w), findsWidgets, reason: w);
    }
    await t.tap(find.text('Link vervangen'));
    await settle(t);
    expect(find.text('Naam'), findsNothing);
    await t.enterText(find.byType(TextField), link('b'));
    await t.tap(find.text('Opslaan'));
    await settle(t);
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.calendars.single.id, c.id);
    expect(store.calendars.single.name, 'Klant');
    expect(store.calendars.single.url, link('b'));
    expect(store.jobs, hasLength(2));
    expectUsed('Oud');
    await stop(t);
  });

  testWidgets('annuleren doet niets, toch verwijderen verwijdert', (t) async {
    await start(t);
    await t.tap(find.text('Annuleren'));
    await settle(t);
    expect(store.calendars, hasLength(1));
    await t.tap(find.byType(PopupMenuButton<String>));
    await settle(t);
    await t.tap(find.text('Verwijderen'));
    await settle(t);
    await t.tap(find.text('Toch verwijderen'));
    await settle(t);
    expect(store.calendars, isEmpty);
    expectUsed('Oud');
    await stop(t);
  });
}
