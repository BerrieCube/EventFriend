import 'dart:io';

import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// Synchronisatie van begin tot eind tegen een nep-Supabase.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSupabase server;
  late Directory dir;

  Note note(String id, String text, {String title = 'T'}) => Note(
      id: id,
      title: title,
      text: text,
      created: DateTime(2026),
      updated: DateTime(2026));

  setUpAll(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    server = FakeSupabase();
    await server.start();
    dir = await Directory.systemTemp.createTemp('ef_test');
    await store.init(path: dir.path);
    await sync.init(url: server.url);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    // Hier leest de achtergrondtaak de inlog (zie sync.initBackground).
    expect((await SharedPreferences.getInstance()).getKeys(),
        contains('sb-127-auth-token'));
  });

  tearDownAll(() async {
    sync.cancelAuto();
    await Supabase.instance.dispose();
    await store.close();
    await server.stop();
    await dir.delete(recursive: true);
  });

  setUp(() => server
    ..offline = false
    ..before = null);

  test('nieuwe notitie gaat naar de server', () async {
    await store.saveNote(note('a', 'hallo'));
    await sync.run();
    expect(server.data('note', 'a')!['text'], 'hallo');
    expect(store.dirty, isEmpty);
  });

  test('assistent zet lockscreen aan en vult aan', () async {
    server.assistant('note', 'a',
        {...server.data('note', 'a')!, 'lockscreen': true, 'text': 'hallo 2'});
    await sync.run();
    expect(store.note('a')!.lockscreen, isTrue);
    expect(store.note('a')!.text, 'hallo 2');
  });

  test('offline: wijziging blijft staan en gaat later alsnog mee', () async {
    server.offline = true;
    await store.saveNote(store.note('a')!..text = 'offline gemaakt');
    await sync.run(quiet: true);
    expect(sync.lastError, isNull, reason: 'automatisch: geen melding');
    expect(store.dirty.keys, contains('note|a'));
    server.offline = false;
    await sync.run();
    expect(server.data('note', 'a')!['text'], 'offline gemaakt');
    expect(store.dirty, isEmpty);
  });

  test('offline tekst + assistent wijzigt ander veld later: beide blijven',
      () async {
    server.offline = true;
    await store.saveNote(store.note('a')!..text = 'van mij');
    server.assistant(
        'note', 'a', {...server.data('note', 'a')!, 'widget': true},
        at: DateTime.now().add(const Duration(seconds: 5)));
    server.offline = false;
    await sync.run();
    for (final m in [server.data('note', 'a')!, store.note('a')!.toMap()]) {
      expect(m['text'], 'van mij');
      expect(m['widget'], true);
    }
    expect(store.dirty, isEmpty);
  });

  test('beide tekst gewijzigd: nieuwste blijft, andere als kopie', () async {
    server.offline = true;
    await store.saveNote(store.note('a')!..text = 'mijn versie');
    server.assistant(
        'note', 'a', {...server.data('note', 'a')!, 'text': 'assistent-versie'},
        at: DateTime.now().add(const Duration(seconds: 20)));
    server.offline = false;
    await sync.run();
    expect(store.note('a')!.text, 'assistent-versie');
    final copy =
        store.notes.singleWhere((n) => n.title.contains('andere versie'));
    expect(copy.text, 'mijn versie');
    expect(copy.lockscreen || copy.widget, isFalse);
    expect(server.data('note', copy.id)!['text'], 'mijn versie');
    expect(store.dirty, isEmpty);
    // Nog een keer: geen tweede kopie.
    await sync.run();
    expect(store.notes.where((n) => n.title.contains('andere')), hasLength(1));
  });

  test('assistent schrijft precies tijdens het uploaden', () async {
    await store.saveNote(note('b', 'een'));
    await sync.run();
    await store.saveNote(store.note('b')!..text = 'twee');
    var once = true;
    server.before = (r) async {
      if (r.method == 'PATCH' && once) {
        once = false;
        server.assistant(
            'note', 'b', {...server.data('note', 'b')!, 'pinned': true});
      }
    };
    await sync.run();
    expect(server.data('note', 'b')!['text'], 'twee');
    expect(server.data('note', 'b')!['pinned'], true);
    expect(store.note('b')!.pinned, isTrue);
  });

  test('zelf wijzigen tijdens het ophalen wordt niet overschreven', () async {
    server.assistant('note', 'b', {
      ...server.data('note', 'b')!,
      'tags': ['nieuw']
    });
    var once = true;
    server.before = (r) async {
      if (r.method == 'GET' && once) {
        once = false;
        await store.saveNote(store.note('b')!..text = 'tussendoor');
      }
    };
    await sync.run();
    expect(store.note('b')!.text, 'tussendoor');
    expect(store.note('b')!.tags, ['nieuw']);
    expect(server.data('note', 'b')!['text'], 'tussendoor');
  });

  test('verwijderd op de server maar hier gewijzigd: blijft bestaan', () async {
    server.offline = true;
    await store.saveNote(store.note('b')!..text = 'niet kwijt');
    server.assistant('note', 'b', null,
        at: DateTime.now().add(const Duration(seconds: 20)));
    server.offline = false;
    await sync.run();
    expect(server.data('note', 'b')!['text'], 'niet kwijt');
    expect(store.note('b')!.text, 'niet kwijt');
  });

  test('editor open terwijl de assistent aanvult', () async {
    final opened = store.note('b')!.toMap();
    final n = Note.fromMap(opened)..title = 'Nieuwe titel';
    server.assistant(
        'note', 'b', {...server.data('note', 'b')!, 'text': 'aangevuld'},
        at: DateTime.now().add(const Duration(seconds: 40)));
    await sync.run();
    await store.saveEdited(n, opened);
    expect(store.note('b')!.title, 'Nieuwe titel');
    expect(store.note('b')!.text, 'aangevuld');
    await sync.run();
    expect(server.data('note', 'b')!['title'], 'Nieuwe titel');
    expect(server.data('note', 'b')!['text'], 'aangevuld');
  });

  test('opnieuw inloggen overschrijft niets nieuwers', () async {
    server.assistant('note', 'b',
        {...server.data('note', 'b')!, 'text': 'nieuwer op server'},
        at: DateTime.now().add(const Duration(minutes: 1)));
    final before = server.records.length;
    await sync.signIn('test@example.com', 'geheim');
    expect(store.note('b')!.text, 'nieuwer op server');
    expect(server.records.length, before);
    expect(store.dirty, isEmpty);
  });

  test('één geweigerd gegeven houdt de rest niet tegen', () async {
    server.reject.add('fout');
    await store.saveNote(note('fout', 'x'));
    await store.saveNote(note('goed', 'y'));
    server.assistant(
        'note', 'nieuw', {...server.data('note', 'a')!, 'id': 'nieuw'});
    await sync.run();
    expect(sync.lastError, isNotNull);
    expect(server.data('note', 'goed')!['text'], 'y');
    expect(store.note('nieuw'), isNotNull);
    expect(store.isEdited('note', 'fout'), isTrue);
    server.reject.clear();
    await sync.run();
    expect(sync.lastError, isNull);
    expect(server.data('note', 'fout')!['text'], 'x');
  });

  test('meer dan één pagina wijzigingen', () async {
    for (var i = 0; i < 1203; i++) {
      server.assistant('app', 'app$i', {'id': 'app$i', 'name': '$i'});
    }
    await sync.run();
    expect(store.hasLocal('app', 'app0'), isTrue);
    expect(store.hasLocal('app', 'app1202'), isTrue);
  });

  test('terugkeren: hooguit eens per 30 seconden', () async {
    server.log.clear();
    await sync.auto();
    final n = server.log.length;
    expect(n, greaterThan(0));
    await sync.auto();
    await sync.auto();
    expect(server.log.length, n);
    sync.cancelAuto();
  });

  test('afgesloten tijdens het synchroniseren: geen fout, niets kwijt',
      () async {
    await store.saveNote(store.note('b')!..text = 'net gewijzigd');
    server.before = (r) async {
      if (r.method == 'PATCH') await store.close();
    };
    await sync.run(quiet: true);
    expect(sync.lastError, isNull);
    server.before = null;
    await store.init(path: dir.path);
    expect(store.note('b')!.text, 'net gewijzigd');
    expect(store.isEdited('note', 'b'), isTrue);
    await sync.run();
    expect(server.data('note', 'b')!['text'], 'net gewijzigd');
    expect(store.notes.where((n) => n.title.contains('andere')), hasLength(1));
    expect(store.dirty, isEmpty);
  });
}
