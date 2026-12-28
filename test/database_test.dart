import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/config.dart';
import 'package:eventfriend/database.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('adres: wat mensen plakken', () {
    const ref = 'abcdefghijklmnopqrst';
    const good = 'https://$ref.supabase.co';
    for (final s in [
      good, '$good/', ' $good ', '$ref.supabase.co', ref, '$good/rest/v1/',
      'https://supabase.com/dashboard/project/$ref/settings/api',
    ]) {
      expect(databaseUrl(s), good, reason: s);
    }
    expect(databaseUrl('http://localhost:54321'), 'http://localhost:54321');
    for (final s in [
      '', 'hallo', 'twee woorden', 'http://$ref.supabase.co',
      'https://supabase.com/dashboard', 'https://naam:pw@$ref.supabase.co',
      'javascript:alert(1)',
    ]) {
      expect(databaseUrl(s), isNull, reason: s);
    }
  });

  test('geheime sleutel herkennen', () {
    String jwt(String role) =>
        'x.${base64Url.encode(utf8.encode(jsonEncode({'role': role}))).replaceAll('=', '')}.y';
    expect(isSecretKey(' sb_secret_abc'), isTrue);
    expect(isSecretKey(jwt('service_role')), isTrue);
    expect(isSecretKey(jwt('anon')), isFalse);
    expect(isSecretKey('sb_publishable_abc'), isFalse);
  });

  test('controle legt uit wat er mis is', () async {
    Future<String?> check(int status, Object body) => checkDatabase(
        const DatabaseLink('https://x.supabase.co', 'k'),
        client: MockClient((r) async {
          expect(r.method, 'GET');
          expect(r.headers['apikey'], 'k');
          return http.Response(jsonEncode(body), status);
        }));
    expect(await check(200, []), isNull);
    expect(await check(401, {'code': '42501'}), isNull);
    expect(await check(404, {'code': 'PGRST205'}), contains('ontbreekt'));
    expect(await check(401, {'message': 'Invalid API key'}), contains('sleutel'));
    expect(await check(540, {}), contains('pauze'));
    expect(await check(404, {}), contains('adres'));
  });

  test('installatiebestand loopt gelijk met de database', () {
    final all = Directory('supabase/migrations').listSync().whereType<File>()
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final old = all.map((f) => f.readAsStringSync()).join('\n');
    final install = File('supabase/installatie.sql').readAsStringSync();
    List<Set<String>> kinds(String s) => [
          for (final m in RegExp(r"kind in \(([^)]*)\)").allMatches(s))
            {for (final k in RegExp(r"'(\w+)'").allMatches(m[1]!)) k[1]!}
        ];
    final now = kinds(old).last;
    // Nieuwe tabel én bijwerken van een bestaande.
    expect(kinds(install), [now, now]);
    expect(now, containsAll([...Store.kinds, 'show', 'showprive']));
    for (final m in RegExp(r'create policy "([^"]+)"').allMatches(old)) {
      expect(install, contains('create policy "${m[1]}"'));
    }
    expect(install, contains('to authenticated;'));
    // Er gaat niets weg, behalve de lijst met soorten die er meteen na komt.
    const swap = 'alter table public.records '
        'drop constraint if exists records_kind_check;\n'
        'alter table public.records add constraint records_kind_check\n';
    expect(install, contains(swap));
    expect(install.replaceFirst(swap, '').toLowerCase(),
        isNot(contains(RegExp(r'\b(drop|truncate|delete from)\b'))));
  });

  group('overstappen', () {
    late FakeSupabase a, b;
    late Directory dir;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      a = FakeSupabase();
      b = FakeSupabase();
      await a.start();
      await b.start();
      dir = await Directory.systemTemp.createTemp('ef_db');
      await store.init(path: dir.path);
    });
    tearDown(() async {
      sync.cancelAuto();
      await Supabase.instance.dispose();
      await store.close();
      await a.stop();
      await b.stop();
      await dir.delete(recursive: true);
    });

    Note note(String id, String text) => Note(
        id: id, text: text, created: DateTime(2026), updated: DateTime(2026));

    test('offline begonnen gegevens gaan mee, en de keuze blijft bewaard',
        () async {
      expect(store.database, isNull);
      expect(supabaseUrl, startsWith('https://'));
      await sync.init(url: a.url); // staat voor de standaardverbinding
      await store.saveNote(note('n', 'offline gemaakt'));
      await sync.connect(DatabaseLink(b.url, 'openbaar'));
      expect(await sync.signIn('test@example.com', 'geheim'), isNull);
      expect(b.data('note', 'n')!['text'], 'offline gemaakt');
      expect(a.log, isEmpty, reason: 'niets naar de standaarddatabase');
      await store.close();
      await store.init(path: dir.path);
      expect(store.database!.url, b.url);
      expect(store.database!.key, 'openbaar');
      await sync.signOut();
      expect(sync.loggedIn, isFalse);
    });

    test('van de ene naar de andere: oude database blijft zoals hij was',
        () async {
      await sync.init(url: a.url);
      await sync.signIn('test@example.com', 'geheim');
      await store.saveNote(note('n', 'eerste'));
      await sync.run();
      expect(() => sync.connect(DatabaseLink(b.url, 'k')), throwsStateError,
          reason: 'eerst uitloggen');
      await sync.signOut();
      final before = jsonEncode(a.records);
      b.assistant('note', 'z', {
        'id': 'z', 'text': 'stond al in b',
        'created': '2026-01-01', 'updated': '2026-01-01'
      });
      await sync.connect(DatabaseLink(b.url, 'k'));
      await sync.signIn('test@example.com', 'geheim');
      expect(store.note('z')!.text, 'stond al in b');
      expect(b.data('note', 'n')!['text'], 'eerste');
      await store.saveNote(note('n', 'tweede'));
      await sync.run();
      expect(b.data('note', 'n')!['text'], 'tweede');
      expect(jsonEncode(a.records), before);
      await sync.signOut();
    });
  });
}
