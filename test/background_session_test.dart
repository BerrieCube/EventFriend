import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';

/// De achtergrondtaak mag je nooit uitloggen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  const key = 'sb-127-auth-token';
  late FakeSupabase server;
  late Directory dir;

  setUp(() async {
    server = FakeSupabase();
    await server.start();
    dir = await Directory.systemTemp.createTemp('ef_bg');
    await store.init(path: dir.path, media: false);
  });
  tearDown(() async {
    await store.close();
    await server.stop();
    await dir.delete(recursive: true);
  });

  Future<String?> token() async {
    final s = (await SharedPreferences.getInstance()).getString(key);
    return s == null ? null : jsonDecode(s)['refresh_token'] as String;
  }

  void login({int seconds = 3600}) {
    server.tokenSeconds = seconds;
    SharedPreferences.setMockInitialValues({key: jsonEncode(server.session())});
    server.tokenSeconds = 3600;
  }

  test('geldige sessie wordt niet vernieuwd', () async {
    login();
    server.assistant('note', 'x', {
      'id': 'x',
      'title': 'x',
      'text': 'y',
      'created': '2026-01-01',
      'updated': '2026-01-01'
    });
    expect(await sync.initBackground(url: server.url), isTrue);
    await sync.run(quiet: true);
    expect(store.note('x')!.text, 'y');
    expect(await token(), 'r1');
  });

  test('verlopen sessie: één keer vernieuwen, nieuwe sleutel bewaard',
      () async {
    login(seconds: -100);
    expect(await sync.initBackground(url: server.url), isTrue);
    await sync.run(quiet: true);
    expect(server.refreshes, 1);
    expect(server.reuseDetected, 0);
    expect(await token(), 'r2');
    expect(server.log.where((l) => l.contains('logout')), isEmpty);
  });

  test('ook een vernieuwing tussendoor wordt bewaard', () async {
    login(seconds: -100);
    server.tokenSeconds = -50; // elke nieuwe sleutel lijkt meteen verlopen
    await sync.initBackground(url: server.url);
    await sync.run(quiet: true);
    await sync.settleSession();
    expect(server.refreshes, greaterThan(1));
    expect(await token(), 'r${server.refreshes + 1}');
    expect(server.reuseDetected, 0);
  });

  test('ingetrokken sessie: overslaan, inlog niet wissen', () async {
    server.tokenSeconds = -100;
    SharedPreferences.setMockInitialValues({
      key: jsonEncode({...server.session(), 'refresh_token': 'weg'})
    });
    await expectLater(sync.initBackground(url: server.url), throwsA(anything));
    expect(await token(), 'weg');
    expect(server.log.where((l) => l.contains('logout')), isEmpty);
  });

  test('geen internet: overslaan, inlog niet wissen', () async {
    login(seconds: -100);
    server.offline = true;
    await sync
        .initBackground(url: server.url)
        .timeout(const Duration(seconds: 5))
        .then((_) {}, onError: (_) {});
    expect(await token(), 'r1');
  });

  test('uitgelogd: niets doen', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await sync.initBackground(url: server.url), isFalse);
    expect(server.log, isEmpty);
  });
}
