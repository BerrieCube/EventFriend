import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:eventfriend/backup.dart';
import 'package:eventfriend/database.dart';
import 'package:eventfriend/screens/backup.dart';
import 'package:eventfriend/shows.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// Shows in de reservekopie: EventFriend en de echte ShowFriend (in Node) op
/// dezelfde nagemaakte database. Alle shows zijn verzonnen.
class ShowFriend {
  late Process _node;
  late StreamIterator<String> _lines;

  Future<void> start(String url) async {
    _node = await Process.start('node', ['test/shows/apparaat.mjs', url]);
    _node.stderr.transform(utf8.decoder).listen(stderr.write);
    _lines = StreamIterator(_node.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter()));
  }

  void stop() => _node.kill();

  Future<dynamic> call(String what, [Map<String, Object?> args = const {}]) async {
    _node.stdin.writeln(jsonEncode({'do': what, 'on': 'a', ...args}));
    await _lines.moveNext();
    final r = jsonDecode(_lines.current) as Map;
    if (r['error'] != null) throw StateError('${r['error']}');
    return r['ok'];
  }

  Future<Map> shows([String on = 'a']) async {
    expect(await call('sync', {'on': on}), 'ok');
    return await call('shows', {'on': on}) as Map;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final app = ShowFriend();
  late FakeSupabase server;
  late Directory dir;

  setUpAll(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    server = FakeSupabase();
    await server.start();
    dir = await Directory.systemTemp.createTemp('ef_shows');
    await store.init(path: dir.path);
    await sync.init(url: server.url);
    await sync.signIn('test@example.com', 'proef');
    await app.start(server.url);
  });

  tearDownAll(() async {
    app.stop();
    sync.cancelAuto();
    await Supabase.instance.dispose();
    await store.close();
    await server.stop();
    await dir.delete(recursive: true);
  });

  late String id;
  setUp(() async {
    server.offline = false;
    server.before = null;
    server.records.clear();
    server.selects.clear();
    await app('login');
    await app('login', {'on': 'b'});
    id = await app('make', {'name': 'Voorbeeldcongres', 'titles': ['Opening', 'Pauze']});
    await app('sync', {'on': 'b'});
  });

  Future<Backup> backup() async =>
      Backup.read(await createBackup(shows: await fetchShows()));
  Iterable<String> names() => [
        for (final r in server.records.values)
          if (r['kind'] == 'show' && r['data'] != null) r['data']['name'] as String
      ]..sort();

  test('geen sleutels, noodkopie of links in het bestand', () async {
    await app('start', {'id': id, 'save': true});
    final secret = server.data('showprive', id)!;
    expect(secret['live'], isNotNull);
    server.selects.clear();
    final bytes = await createBackup(shows: await fetchShows());
    final text = utf8.decode(
        ZipDecoder().decodeBytes(bytes).findFile('gegevens.json')!.content);
    expect(text, contains('Voorbeeldcongres'));
    for (final s in [
      secret['keys']['d'], secret['keys']['pub'], 'showprive', '"keys"', '"live"'
    ]) {
      expect(text, isNot(contains(s)));
    }
    expect(server.selects.where((s) => s.contains('showprive')), isEmpty);
    // Bij het vergelijken wordt alleen gelezen of hij is gestart.
    await app('add', {'id': id, 'title': 'Extra'});
    await app('sync');
    server.selects.clear();
    await compareShows(Backup.read(bytes).shows!);
    expect(server.selects.where((s) => s.contains('showprive')).toSet(),
        {'eq.showprive id,begun:data->live->state->begun'});
  });

  test('meer dan honderd shows', () async {
    for (var i = 0; i < 230; i++) {
      server.assistant('show', 's$i', {'v': 1, 'name': 'Show $i'});
    }
    expect(await fetchShows(), hasLength(231));
  });

  test('gelijk, of alleen andere vinkjes: er gebeurt niets', () async {
    final b = await backup();
    await app('tick', {'id': id});
    await app('sync');
    expect(server.data('show', id)!['rows'].last['done'], isTrue);
    final before = jsonEncode(server.records);
    final r = await restoreShows(b.shows!);
    expect([r.same, r.back, r.beside, r.replaced], [1, [], [], []]);
    expect(jsonEncode(server.records), before);
  });

  test('weg: komt één keer terug met werkende nieuwe sleutels', () async {
    final b = await backup();
    final old = (await app.shows())[id]['d'];
    await app('remove', {'id': id});
    await app.shows();
    await app.shows('b');
    expect((await restoreShows(b.shows!)).back, ['Voorbeeldcongres']);
    for (final on in ['a', 'b', 'a']) {
      final shows = await app.shows(on);
      final MapEntry(key: k, value: s) = shows.entries.single;
      expect(k, isNot(id));
      expect(s['d'], isNot(old));
      expect([s['link'], s['db'], s['name'], s['titles']],
          [true, 'standaard', 'Voorbeeldcongres', ['Opening', 'Pauze', 'Punt']]);
    }
    final again = await restoreShows(b.shows!);
    expect([again.same, again.back], [1, []]);
    expect(names(), ['Voorbeeldcongres']);
    // Ook te wijzigen, en dat komt op het andere apparaat aan.
    final k = (await app.shows()).keys.single;
    await app('add', {'id': k, 'title': 'Nieuw'});
    await app.shows();
    expect((await app.shows('b'))[k]['titles'], contains('Nieuw'));
  });

  test('anders: standaard een kopie ernaast, ook bij twee keer', () async {
    final b = await backup();
    await app('add', {'id': id, 'title': 'Extra'});
    await app('sync');
    final secret = jsonEncode(server.records['showprive|$id']);
    final row = jsonEncode(server.records['show|$id']);
    final r = await restoreShows(b.shows!);
    expect(r.beside, ['Voorbeeldcongres (uit reservekopie)']);
    expect(jsonEncode(server.records['show|$id']), row);
    expect(jsonEncode(server.records['showprive|$id']), secret);
    final shows = await app.shows('b');
    expect(shows, hasLength(2));
    expect(shows[id]['titles'], contains('Extra'));
    expect(shows.values.every((s) => s['link'] == true), isTrue);
    // Nu heeft ShowFriend hem gezien; nog twee keer terugzetten.
    await app.shows();
    for (var i = 0; i < 2; i++) {
      final again = await restoreShows(b.shows!);
      expect([again.same, again.beside], [1, []]);
    }
    expect(names(), hasLength(2));
    final item = (await compareShows(b.shows!)).single;
    expect([item.hasCopy, item.canOverwrite], [true, true]);
  });

  test('lange naam past met de toevoeging', () async {
    server.assistant('show', 'x', {'v': 1, 'name': '😀' * 40, 'rows': []});
    final b = await backup();
    server.assistant('show', 'x', {'v': 1, 'name': 'Kort', 'rows': []});
    final name = (await restoreShows(b.shows!)).beside.single;
    expect(name, endsWith('😀 (uit reservekopie)'));
    expect(name.length, lessThanOrEqualTo(80));
  });

  test('overschrijven: inhoud terug, sleutels en links blijven', () async {
    final b = await backup();
    for (var i = 0; i < 5; i++) {
      await app('add', {'id': id, 'title': 'Extra $i'});
    }
    await app.shows();
    final secret = jsonEncode(server.records['showprive|$id']);
    final item = (await compareShows(b.shows!)).single;
    final rev = server.data('show', id)!['app']['rev'] as int;
    final r = await restoreShows(b.shows!, overwrite: {id: item});
    expect([r.replaced, r.beside], [['Voorbeeldcongres'], []]);
    // Hoger, maar geen "overname" (honderdduizendtallen) voor ShowFriend.
    expect(server.data('show', id)!['app']['rev'], rev + 1000);
    expect(jsonEncode(server.records['showprive|$id']), secret);
    for (final on in ['a', 'b', 'a']) {
      final shows = await app.shows(on);
      expect(shows.keys, [id]);
      expect(shows[id]['titles'], ['Opening', 'Pauze', 'Punt']);
      expect([shows[id]['pend'], shows[id]['dirty']], [false, false]);
    }
  });

  test('gestart: nooit overschreven, wel een kopie ernaast', () async {
    final b = await backup();
    await app('add', {'id': id, 'title': 'Extra'});
    await app.shows();
    final seen = (await compareShows(b.shows!)).single;
    expect(seen.canOverwrite, isTrue);
    // Start nadat de gebruiker al had gekozen.
    await app('start', {'id': id, 'save': true});
    expect((await compareShows(b.shows!)).single.canOverwrite, isFalse);
    final row = jsonEncode(server.records['show|$id']);
    final r = await restoreShows(b.shows!, overwrite: {id: seen});
    expect([r.replaced, r.refused], [[], ['Voorbeeldcongres']]);
    expect(r.beside, hasLength(1));
    expect(jsonEncode(server.records['show|$id']), row);
    final s = (await app.shows())[id];
    expect([s['begun'], s['titles'].contains('Extra')], [true, true]);
    // Terug naar het begin: dan mag het weer.
    await app('restart', {'id': id});
    await app.shows();
    expect((await compareShows(b.shows!)).single.canOverwrite, isTrue);
  });

  test('gestart zonder internet: ShowFriend houdt de eigen versie', () async {
    final b = await backup();
    await app('add', {'id': id, 'title': 'Extra'});
    await app.shows();
    await app('start', {'id': id, 'save': false}); // nog niet in het account
    final item = (await compareShows(b.shows!)).single;
    expect((await restoreShows(b.shows!, overwrite: {id: item})).replaced,
        hasLength(1));
    final s = (await app.shows())[id];
    expect([s['begun'], s['pend'], s['titles'].contains('Extra')],
        [true, true, true]);
  });

  test('intussen gewijzigd: niet overschreven', () async {
    final b = await backup();
    await app('add', {'id': id, 'title': 'Extra'});
    await app.shows();
    final seen = (await compareShows(b.shows!)).single;
    await app('add', {'id': id, 'title': 'Nog een'});
    await app.shows();
    var r = await restoreShows(b.shows!, overwrite: {id: seen});
    expect([r.replaced, r.refused.length, r.beside.length], [[], 1, 1]);
    // Precies tijdens het opslaan.
    final now = (await compareShows(b.shows!)).single;
    server.before = (q) async {
      if (q.method == 'PATCH') {
        server.before = null;
        server.assistant('show', id, {...server.data('show', id)!, 'name': 'Net anders'});
      }
    };
    r = await restoreShows(b.shows!, overwrite: {id: now});
    expect([r.replaced, r.refused.length], [[], 1]);
    expect(server.data('show', id)!['name'], 'Net anders');
  });

  test('chatbotkeuze van nu blijft bij overschrijven', () async {
    server.assistant('show', id, {...server.data('show', id)!, 'assistant': true});
    final b = await backup();
    server.assistant('show', id,
        {...server.data('show', id)!, 'assistant': false, 'name': 'Anders'});
    final item = (await compareShows(b.shows!)).single;
    await restoreShows(b.shows!, overwrite: {id: item});
    final d = server.data('show', id)!;
    expect([d['name'], d['assistant']], ['Voorbeeldcongres', false]);
  });

  // De sleutels zijn opgeslagen, het draaiboek komt [times] keer niet aan.
  void failShow(int times) {
    server.records.clear();
    server.before = (q) async {
      if (q.method == 'POST' && server.records.isNotEmpty && times-- > 0) {
        throw const SocketException('weg');
      }
    };
  }

  test('één keer mis: opnieuw met dezelfde sleutels', () async {
    final b = await backup();
    failShow(1);
    expect((await restoreShows(b.shows!)).back, ['Voorbeeldcongres']);
    expect(server.records.values.map((r) => r['id']).toSet(), hasLength(1));
    expect((await app.shows('b')).values.where((s) => s['link'] == true),
        isNotEmpty);
  });

  test('halverwege geen verbinding: nog eens geeft niets dubbel', () async {
    final b = await backup();
    failShow(2);
    final r = await restoreShows(b.shows!);
    expect([r.failed, r.back], [['Voorbeeldcongres'], []]);
    expect((await restoreShows(b.shows!)).back, ['Voorbeeldcongres']);
    expect((await restoreShows(b.shows!)).same, 1);
    expect(names(), ['Voorbeeldcongres']);
  });

  test('zonder internet een duidelijke fout; oude kopie blijft werken', () async {
    server.offline = true;
    await expectLater(fetchShows(), throwsA(isA<ShowsError>()));
    server.offline = false;
    final old = Backup.read(await createBackup());
    expect(old.shows, isNull);
    expect(await old.restore(overwrite: false), 0);
    final b = await backup();
    expect(b.records.keys, isNot(contains('show')), reason: 'oudere app slaat over');
  });

  test('onbekende opbouw wordt niet aangeraakt', () async {
    server.assistant('show', 'n', {'v': 2, 'name': 'Later'});
    final b = await backup();
    expect(b.shows, hasLength(2));
    server.assistant('show', 'n', null);
    expect(await compareShows(b.shows!), hasLength(1));
    // Hier nu nieuwer dan de kopie: alleen ernaast.
    server.assistant('show', id, {'v': 2, 'name': 'Voorbeeldcongres'});
    expect((await compareShows(b.shows!)).single.canOverwrite, isFalse);
  });

  test('sleutels hebben altijd de goede lengte', () {
    for (var i = 0; i < 20; i++) {
      final k = newShowKeys();
      expect([k.id.length, k.pub.length, k.d.length], [22, 87, 43]);
    }
  });

  testWidgets('keuzescherm: ernaast is standaard, overschrijven vraagt door',
      (t) async {
    late List<ShowItem> items;
    await t.runAsync(() async {
      final b = await backup();
      await app('add', {'id': id, 'title': 'Extra'});
      await app.shows();
      items = await compareShows(b.shows!);
    });
    Map<String, ShowItem>? out;
    await t.pumpWidget(MaterialApp(
        theme: appTheme(),
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () async => out = await showDialog(
                    context: c, builder: (_) => ShowChoiceDialog(items)),
                child: const Text('open')))));
    Future<void> tap(String s) async {
      await t.tap(find.text(s).last);
      await t.pumpAndSettle();
    }

    await tap('open');
    await tap('Terugzetten');
    expect(out, isEmpty);
    await tap('open');
    await tap('Overschrijven');
    await tap('Terugzetten');
    expect(find.text('Deze show overschrijven?'), findsOneWidget);
    await tap('Annuleren');
    expect(find.text('Shows die anders zijn'), findsOneWidget);
    await tap('Terugzetten');
    await t.tap(find.widgetWithText(FilledButton, 'Overschrijven'));
    await t.pumpAndSettle();
    expect(out!.keys, [id]);
  });

  // Als laatste: logt uit.
  test('eigen database, en zonder inlog', () async {
    final b = await backup();
    await store.setDatabase(DatabaseLink(server.url, 'openbare-sleutel-123'));
    server.records.clear();
    await restoreShows(b.shows!);
    final p = server.records.values.firstWhere((r) => r['kind'] == 'showprive');
    expect(p['data']['db'],
        {'host': Uri.parse(server.url).authority, 'key': 'openbare-sleutel-123'});
    await sync.signOut();
    await expectLater(
        fetchShows(),
        throwsA(isA<ShowsError>()
            .having((e) => e.message, 'tekst', contains('niet ingelogd'))));
  });
}
