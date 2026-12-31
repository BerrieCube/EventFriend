import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:eventfriend/app_mode.dart';
import 'package:eventfriend/backup.dart';
import 'package:eventfriend/receipts.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:eventfriend/year.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// Afgelopen klussen uit een agenda gaan als instelling mee in je account.
/// Alles tegen een nep-Supabase en een nep-agenda, met verzonnen klussen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  DateTime day(int d) => DateTime.utc(now.year, now.month, now.day + d, 8);

  late Directory root;
  late HttpServer agenda;
  late FakeSupabase account;
  final feeds = <String, String>{};
  String link(String name) => 'http://127.0.0.1:${agenda.port}/$name';

  String stamp(DateTime d) =>
      '${d.toIso8601String().replaceAll(RegExp('[-:]'), '').split('.').first}Z';
  String event(String uid, String title, DateTime start, {String loc = ''}) =>
      'BEGIN:VEVENT\r\nUID:$uid\r\nDTSTART:${stamp(start)}\r\n'
      'DTEND:${stamp(start.add(const Duration(hours: 9)))}\r\n'
      'SUMMARY:$title\r\nLOCATION:$loc\r\nEND:VEVENT\r\n';
  void feed(String name, List<String> events) => feeds['/$name'] =
      'BEGIN:VCALENDAR\r\n${events.join()}END:VCALENDAR\r\n';

  /// Overstappen op een ander apparaat met hetzelfde account.
  Future<void> device(String name) async {
    await store.close();
    await store.init(path: '${root.path}/$name');
  }

  /// Zoals de app het doet: eerst het account, dan de agenda's, dan weer.
  Future<void> round() async {
    await sync.run();
    await store.syncAll();
    await sync.run();
    expect(sync.lastError, isNull);
    expect(store.dirty, isEmpty);
  }

  Job named(String title) => store.jobs.singleWhere((j) => j.title == title);
  Set<String> kept() => {
        for (final e in account.records.entries)
          if (e.key.startsWith('setting|klus_') && e.value['deleted'] != true)
            e.value['data']['v']['title'] as String
      };

  /// Aantal keer dat er iets naar de server is geschreven.
  int writes() => account.log
      .where((l) => l.contains('/rest/v1/records') && !l.contains(' GET '))
      .length;

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    feeds.clear();
    root = await Directory.systemTemp.createTemp('ef_oud');
    account = FakeSupabase();
    await account.start();
    agenda = await HttpServer.bind('127.0.0.1', 0);
    agenda.listen((r) {
      final body = feeds[r.uri.path];
      r.response.statusCode = body == null ? 404 : 200;
      r.response
        ..add(utf8.encode(body ?? ''))
        ..close();
    });
    await store.init(path: '${root.path}/a');
    await sync.init(url: account.url);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
  });

  tearDown(() async {
    appMode = AppMode.eventFriend;
    sync.cancelAuto();
    await sync.signOut();
    store.onLocalChange = null;
    await Supabase.instance.dispose();
    await store.close();
    await account.stop();
    await agenda.close(force: true);
    await root.delete(recursive: true);
  });

  test('nieuw apparaat: oude klus is er weer, met alles wat erbij hoort',
      () async {
    feed('a', [event('1', 'Oud', day(-60)), event('2', 'Straks', day(9))]);
    await store.addCalendar('Klant', link('a'));
    final j = named('Oud');
    await store.saveNote(Note(
        id: 'n', title: 'N', text: '', jobKey: j.key, created: now, updated: now));
    await store.saveMeta(JobMeta(id: j.key)
      ..km = 42
      ..invoiced = now);
    await store.saveEntry(TimeEntry(
        id: 'u', start: j.start, end: j.end, jobKey: j.key, jobTitle: 'Oud'));
    await store.addPhoto(j.key, Uint8List.fromList([1, 2, 3]));
    await store.saveReceipt(Receipt(
        id: 'bon:1', jobKey: j.key, amount: 12.5, kind: ReceiptKind.values.first, created: now));
    // Rentman stuurt de oude klus niet meer mee.
    feed('a', [event('2', 'Straks', day(9))]);
    await round();
    expect(kept(), {'Oud'}, reason: 'alleen wat voorbij is');
    expect(account.records.keys.where((k) => k.startsWith('job|')), isEmpty,
        reason: 'de assistent ziet niets extra');

    await device('b');
    await round();
    final b = named('Oud');
    expect(b.toMap(), j.toMap());
    expect(store.clientName(b), 'Klant');
    expect(store.notesFor(b.key), hasLength(1));
    expect(store.photosFor(b.key), hasLength(1));
    expect(store.receiptsFor(b.key).single.amount, 12.5);
    expect(store.kmFor(b), 42);
    expect(store.isInvoiced(b), isTrue);
    final y = yearOverview(b.start.year);
    expect(y.jobs.singleWhere((x) => x.job.key == b.key).clocked, isTrue);
    expect(y.loose, Duration.zero);
  });

  test('geen lus: na de eerste keer wordt er niets meer verstuurd', () async {
    feed('a', [
      for (var i = 0; i < 5; i++) event('$i', 'Klus $i', day(-10 - i)),
      event('x', 'Straks', day(5)),
    ]);
    await store.addCalendar('Klant', link('a'));
    await round();
    await device('b');
    await round();
    final n = writes();
    for (var i = 0; i < 3; i++) {
      await device('a');
      await round();
      await device('b');
      await round();
    }
    expect(writes(), n);
    expect(kept(), hasLength(5));
  });

  test('twee apparaten met een andere versie: één keer bijwerken, dan stil',
      () async {
    feed('a', [event('1', 'Oud', day(-9), loc: 'Zaal 1')]);
    await store.addCalendar('Klant', link('a'));
    await round();
    await device('b');
    await round();
    // Achteraf gewijzigd in Rentman; alleen b haalt dat op.
    feed('a', [event('1', 'Oud', day(-9), loc: 'Zaal 2')]);
    await round();
    // Daarna stuurt Rentman hem niet meer mee.
    feed('a', [event('2', 'Straks', day(9))]);
    await device('a');
    await round();
    await store.syncAll();
    expect(named('Oud').location, 'Zaal 2', reason: 'nieuwste versie wint');
    await sync.run();
    final n = writes();
    for (final d in ['b', 'a', 'b', 'a']) {
      await device(d);
      await round();
      expect(named('Oud').location, 'Zaal 2');
    }
    expect(writes(), n);
  });

  test('eerste keer na het bijwerken: de versie in het account gaat voor',
      () async {
    feed('a', [event('1', 'Oud', day(-9), loc: 'Zaal 2')]);
    final c = await store.addCalendar('Klant', link('a'));
    await round();
    final key = named('Oud').key;
    final row = jsonEncode(account.data('setting', Store.keptId(key)));
    // Een apparaat dat de klus nog in een oude versie heeft en niets weet.
    await device('b');
    await store.applyRemote('calendar', c.id, account.data('calendar', c.id));
    await store.applyRemote('job', key, {
      ...jsonDecode(row)['v'] as Map<String, dynamic>,
      'location': 'Zaal 1',
    });
    feed('a', [event('2', 'Straks', day(9))]);
    await store.syncAll();
    await round();
    await store.syncAll();
    expect(jsonEncode(account.data('setting', Store.keptId(key))), row);
    expect(named('Oud').location, 'Zaal 2');
  });

  test('vervallen klus wordt niet bewaard', () async {
    feed('a', [event('1', 'Oud', day(-9)), event('2', 'Vervalt', day(9))]);
    await store.addCalendar('Klant', link('a'));
    feed('a', [event('1', 'Oud', day(-9))]);
    await round();
    expect(kept(), {'Oud'});
  });

  test('vervallen terwijl dit apparaat uit stond: ook niet bewaard', () async {
    // Twintig dagen niet opgehaald. Toen stonden deze twee nog in de agenda.
    await store.applyRemote('calendar', 'c', {
      'id': 'c',
      'name': 'Klant',
      'url': link('a'),
      'lastSync': day(-20).toIso8601String(),
    });
    for (final (title, d) in [('Oud', -90), ('Vervallen', -9)]) {
      await store.applyRemote('job', 'c|$title', {
        'key': 'c|$title',
        'calId': 'c',
        'title': title,
        'start': day(d).toLocal().toIso8601String(),
        'end': day(d).add(const Duration(hours: 9)).toLocal().toIso8601String(),
      });
    }
    feed('a', [event('3', 'Straks', day(9))]);
    await round();
    await round();
    expect(kept(), {'Oud'});
    expect(store.jobs.map((j) => j.title), contains('Vervallen'),
        reason: 'op het apparaat zelf blijft hij, zoals altijd');
    expect(store.pastOnlyHere, (unsent: 0, unkept: 1),
        reason: 'waarschuwing bij uitloggen');
    // Hoort er iets bij, dan is de klus dus wel doorgegaan.
    await store.saveMeta(JobMeta(id: named('Vervallen').key)..km = 10);
    await round();
    expect(kept(), {'Oud', 'Vervallen'});
    expect(store.pastOnlyHere, (unsent: 0, unkept: 0));
  });

  test('achteraf naar de toekomst verplaatst en dan vervallen: overal weg',
      () async {
    feed('a', [event('1', 'Verzet', day(-9)), event('2', 'Oud', day(-20))]);
    await store.addCalendar('Klant', link('a'));
    await round();
    feed('a', [event('1', 'Verzet', day(9)), event('2', 'Oud', day(-20))]);
    await round();
    expect(named('Verzet').start.isAfter(now), isTrue);
    feed('a', [event('2', 'Oud', day(-20))]);
    await round();
    expect(kept(), {'Oud'});
    await device('b');
    await round();
    expect(store.jobs.map((j) => j.title), ['Oud']);
  });

  test('persoonlijke agenda gaat niet mee, ook niet na verwijderen', () async {
    feed('a', [event('1', 'Tandarts', day(-9))]);
    final c = await store.addCalendar('Privé', link('a'), personal: true);
    await round();
    expect(kept(), isEmpty);
    await store.removeCalendar(c.id);
    await round();
    expect(kept(), isEmpty);
    expect(store.jobs, isEmpty);
  });

  test('uitgezette agenda en een link die niet werkt: toch bewaard', () async {
    for (final (id, on) in [('Uit', false), ('Kapot', true)]) {
      await store.applyRemote('calendar', id, {
        'id': id,
        'name': id,
        'url': link(id),
        'enabled': on,
        'lastSync': day(-1).toIso8601String(),
      });
      await store.applyRemote('job', '$id|1', {
        'key': '$id|1',
        'calId': id,
        'title': id,
        'start': day(-9).toLocal().toIso8601String(),
        'end': day(-9).add(const Duration(hours: 9)).toLocal().toIso8601String(),
      });
    }
    await round();
    expect(kept(), {'Uit', 'Kapot'});
  });

  test('agenda verwijderd: klussen blijven met de naam, op elk apparaat',
      () async {
    feed('a', [event('1', 'Oud', day(-9)), event('2', 'Straks', day(9))]);
    final c = await store.addCalendar('Klant', link('a'));
    await round();
    await device('b');
    await round();
    await device('a');
    await store.updateCalendar(store.calendar(c.id)!..name = 'Klant BV');
    await store.removeCalendar(c.id);
    await round();
    for (final d in ['a', 'b', 'nieuw']) {
      await device(d);
      await round();
      expect(store.jobs.map((j) => j.title), ['Oud'], reason: d);
      expect(store.clientName(named('Oud')), 'Klant BV', reason: d);
      expect(store.toProcess, hasLength(1), reason: d);
    }
  });

  test('verwijderd en met een andere link opnieuw toegevoegd: niets dubbel',
      () async {
    feed('a', [event('1', 'Met uren', day(-9)), event('2', 'Leeg', day(-8))]);
    final c = await store.addCalendar('Klant', link('a'));
    await store.saveMeta(JobMeta(id: named('Met uren').key)..km = 42);
    await round();
    await device('b');
    await round();
    await store.removeCalendar(c.id);
    feed('b', [event('x1', 'Met uren', day(-9)), event('x2', 'Leeg', day(-8))]);
    final d = await store.addCalendar('Klant nieuw', link('b'));
    expect(d.id, isNot(c.id));
    await round();
    for (final name in ['b', 'a', 'nieuw']) {
      await device(name);
      await round();
      await round();
      expect(store.jobs, hasLength(2), reason: name);
      expect(store.kmFor(named('Met uren')), 42, reason: name);
      for (final j in store.jobs) {
        expect(store.clientName(j), 'Klant nieuw', reason: name);
      }
    }
    final n = writes();
    await device('a');
    await round();
    expect(writes(), n);
  });

  test('link vervangen met andere nummers: ook op een nieuw apparaat goed',
      () async {
    feed('a', [event('1', 'Met uren', day(-9)), event('2', 'Leeg', day(-8))]);
    final c = await store.addCalendar('Klant', link('a'));
    await store.saveMeta(JobMeta(id: named('Met uren').key)..km = 42);
    await round();
    feed('b', [event('x1', 'Met uren', day(-9)), event('x2', 'Leeg', day(-8))]);
    await store.updateCalendar(store.calendar(c.id)!..url = link('b'));
    await round();
    await round();
    for (final name in ['a', 'nieuw']) {
      await device(name);
      await round();
      expect(store.jobs, hasLength(2), reason: name);
      expect(store.kmFor(named('Met uren')), 42, reason: name);
    }
    expect(kept(), hasLength(2));
    expect(
        account.records.values.where((r) =>
            '${r['id']}'.startsWith('klus_') && r['deleted'] != true),
        hasLength(2));
  });

  test('reservekopie: terugzetten op een leeg apparaat, niets dubbel',
      () async {
    feed('a', [event('1', 'Oud', day(-9)), event('2', 'Straks', day(9))]);
    await store.addCalendar('Klant', link('a'));
    feed('a', [event('2', 'Straks', day(9))]);
    await store.saveMeta(JobMeta(id: named('Oud').key)..km = 42);
    final zip = await createBackup();
    await sync.signOut();
    account.records.clear();
    await device('leeg');
    final n = await Backup.read(zip).restore(overwrite: false);
    expect(n, greaterThan(0));
    expect(store.kmFor(named('Oud')), 42);
    expect(await Backup.read(zip).restore(overwrite: false), 0);
    expect(await Backup.read(zip).restore(overwrite: true), 0);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    await round();
    expect(store.jobs, hasLength(2));
    expect(kept(), {'Oud'});
  });

  test('kopie van vóór deze versie: oude klussen gaan alsnog mee', () async {
    feed('a', [event('1', 'Oud', day(-9)), event('2', 'Straks', day(9))]);
    await store.addCalendar('Klant', link('a'));
    final b = Backup.read(await createBackup());
    b.records['setting']!.removeWhere((k, _) => Store.isKept(k));
    feed('a', [event('2', 'Straks', day(9))]);
    await sync.signOut();
    account.records.clear();
    await device('leeg');
    await b.restore(overwrite: false);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    await round();
    expect(kept(), {'Oud'});
  });

  test('NoteFriend haalt ze niet op en raakt ze niet aan', () async {
    feed('a', [event('1', 'Oud', day(-9))]);
    await store.addCalendar('Klant', link('a'));
    await round();
    final before = jsonEncode(account.records);
    appMode = AppMode.noteFriend;
    await device('notities');
    await store.setLastPull(null);
    await store.markAllDirty();
    await sync.run();
    expect(store.jobs, isEmpty);
    expect(store.prefKeys('klus_'), isEmpty);
    expect(jsonEncode(account.records), before);
    appMode = AppMode.eventFriend;
  });

  test('500 klussen: eerste keer vlot, daarna niets', () async {
    feed('a', [
      for (var i = 0; i < 500; i++)
        event('$i', 'Klus $i', day(-1 - i), loc: 'Verzonnen zaal $i, Utrecht')
    ]);
    final t = Stopwatch()..start();
    await store.addCalendar('Klant', link('a'));
    final local = t.elapsedMilliseconds;
    await round();
    final up = t.elapsedMilliseconds - local;
    expect(kept(), hasLength(500));
    final n = writes();
    t.reset();
    await round();
    final again = t.elapsedMilliseconds;
    expect(writes(), n);
    final size = jsonEncode([
      for (final e in account.records.entries)
        if (e.key.contains('klus_')) e.value['data']
    ]).length;
    t.reset();
    await device('b');
    await round();
    expect(store.jobs, hasLength(500));
    debugPrint('bewaren $local ms, versturen $up ms, daarna $again ms, '
        'nieuw apparaat ${t.elapsedMilliseconds} ms, ${size ~/ 1024} kB');
    expect(again, lessThan(3000));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
