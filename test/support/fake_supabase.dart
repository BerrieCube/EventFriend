/// Nep-Supabase voor tests: inloggen met roterende sleutels, de tabel
/// `records` en dezelfde regel tegen verouderde uploads als de echte
/// database. Ook los te starten voor de Android-emulator:
///   dart run test/support/fake_supabase.dart 54999
library;

import 'dart:convert';
import 'dart:io';

class FakeSupabase {
  late HttpServer _server;
  String get url => 'http://127.0.0.1:${_server.port}';

  /// "kind|id" -> rij
  final records = <String, Map<String, dynamic>>{};
  final log = <String>[];

  /// Foto's en documenten: "bak/pad" -> inhoud.
  final files = <String, List<int>>{};

  /// Welke kolommen er zijn opgevraagd, per soort.
  final selects = <String>[];
  int refreshes = 0;
  int tokenSeconds = 3600;

  /// Tegen al gebruikte sleutels: de hele sessie ongeldig (zoals Supabase).
  int reuseDetected = 0;
  bool offline = false;

  /// Adres van de echte serverfunctie voor Moneybird (test/moneybird/hulp.mjs);
  /// null = niet op de server gezet.
  String? moneybird;

  /// Records die de server weigert.
  final reject = <String>{};
  Duration delay = Duration.zero;

  /// Wordt vóór het verwerken van elk verzoek aangeroepen.
  Future<void> Function(HttpRequest r)? before;

  final _tokens = <String, bool>{}; // sleutel -> gebruikt
  bool _revoked = false;
  int _n = 0;
  int _clock = 0;

  Future<void> start([int port = 0, bool any = false]) async {
    _server = await HttpServer.bind(
        any ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4, port);
    _server.listen((r) async {
      try {
        await _handle(r);
      } catch (e, s) {
        stderr.writeln('$e\n$s');
        r.response.statusCode = 500;
        await r.response.close();
      }
    });
  }

  Future<void> stop() => _server.close(force: true);

  String _now() {
    // Microseconden, altijd oplopend (zoals clock_timestamp()).
    final t = DateTime.now().toUtc().microsecondsSinceEpoch;
    _clock = t > _clock ? t : _clock + 1;
    return DateTime.fromMicrosecondsSinceEpoch(_clock, isUtc: true)
        .toIso8601String()
        .replaceFirst('Z', '+00:00');
  }

  /// Wat de assistent doet: rechtstreeks in de tabel schrijven.
  void assistant(String kind, String id, Map<String, dynamic>? data,
          {DateTime? at}) =>
      _write(kind, id, {
        'data': data,
        'deleted': data == null,
        'updated_at': (at ?? DateTime.now()).toUtc().toIso8601String(),
      });

  Map<String, dynamic>? data(String kind, String id) =>
      records['$kind|$id']?['data'] as Map<String, dynamic>?;

  Map<String, dynamic> _write(String kind, String id, Map values) {
    final old = records['$kind|$id'];
    final row = {
      'user_id': 'u1',
      'kind': kind,
      'id': id,
      ...?old,
      ...values,
    }.cast<String, dynamic>();
    if (old != null &&
        DateTime.parse(row['updated_at'])
            .isBefore(DateTime.parse(old['updated_at']))) {
      row
        ..['data'] = old['data']
        ..['deleted'] = old['deleted']
        ..['updated_at'] = old['updated_at'];
    }
    row['server_updated_at'] = _now();
    // Kopie via JSON, zoals over het netwerk.
    return records['$kind|$id'] =
        jsonDecode(jsonEncode(row)) as Map<String, dynamic>;
  }

  /// Alleen de gevraagde kolommen, ook 'naam:data->a->b'.
  Map<String, dynamic> _columns(Map<String, dynamic> row, String select) {
    if (select == '*') return row;
    final out = <String, dynamic>{};
    for (final c in select.split(',')) {
      final path = c.split(':').last.split('->');
      dynamic v = row;
      for (final p in path) {
        v = v is Map ? v[p] : null;
      }
      out[c.contains(':') ? c.split(':').first : path.last] = v;
    }
    return out;
  }

  Map<String, dynamic> session() {
    final refresh = 'r${++_n}';
    _tokens[refresh] = false;
    final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + tokenSeconds;
    String b(Object o) =>
        base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    return {
      'access_token': '${b({'alg': 'HS256', 'typ': 'JWT'})}.${b({
            'sub': 'u1',
            'exp': exp,
            'n': _n
          })}.c2ln',
      'token_type': 'bearer',
      'expires_in': tokenSeconds,
      'expires_at': exp,
      'refresh_token': refresh,
      'user': {
        'id': 'u1',
        'aud': 'authenticated',
        'email': 'test@example.com',
        'app_metadata': {},
        'user_metadata': {},
        'created_at': '2026-01-01T00:00:00Z',
      },
    };
  }

  Future<void> _handle(HttpRequest r) async {
    if (offline) {
      final s = await r.response.detachSocket(writeHeaders: false);
      s.destroy();
      return;
    }
    // Voor de webversie: elke herkomst mag.
    r.response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Methods', '*')
      ..set('Access-Control-Allow-Headers',
          r.headers.value('access-control-request-headers') ?? '*');
    if (r.method == 'OPTIONS') {
      await r.response.close();
      return;
    }
    await before?.call(r);
    if (r.uri.path == '/functions/v1/moneybird' && moneybird != null) {
      final q = await HttpClient().postUrl(Uri.parse(moneybird!));
      for (final h in const ['authorization', 'apikey', 'content-type']) {
        final v = r.headers.value(h);
        if (v != null) q.headers.set(h, v);
      }
      await q.addStream(r);
      final a = await q.close();
      r.response
        ..statusCode = a.statusCode
        ..headers.contentType = a.headers.contentType;
      await r.response.addStream(a);
      await r.response.close();
      return;
    }
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (r.uri.path.startsWith('/storage/v1/object/')) {
      final name = r.uri.path.substring('/storage/v1/object/'.length);
      if (r.method == 'GET') {
        final bytes = files[name];
        r.response.statusCode = bytes == null ? 404 : 200;
        r.response.add(bytes ?? utf8.encode('{}'));
      } else {
        // Zoals het binnenkwam, dus met de verpakking eromheen.
        files[name] = [await for (final part in r) ...part];
        r.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'Key': name, 'Id': name}));
      }
      return r.response.close();
    }
    final text = await utf8.decodeStream(r);
    final body = text.isEmpty ? null : jsonDecode(text);
    final p = r.uri.path, q = r.uri.queryParameters;

    Future<void> send(Object? o, [int code = 200]) async {
      r.response
        ..statusCode = code
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(o));
      await r.response.close();
    }

    if (p == '/ctl/put') {
      assistant(body['kind'], body['id'],
          (body['data'] as Map?)?.cast<String, dynamic>());
      return send('ok');
    }
    if (p == '/ctl/set') {
      if (body['tokenSeconds'] != null) tokenSeconds = body['tokenSeconds'];
      if (body['delayMs'] != null) {
        delay = Duration(milliseconds: body['delayMs']);
      }
      return send('ok');
    }
    if (p == '/ctl/state') {
      return send({
        'records': records,
        'log': log,
        'refreshes': refreshes,
        'reuseDetected': reuseDetected,
      });
    }
    log.add('${DateTime.now().toIso8601String().substring(11, 23)} '
        '${r.method} $p ${q['grant_type'] ?? q['kind'] ?? ''}');

    if (p == '/auth/v1/token') {
      if (q['grant_type'] == 'password') {
        _revoked = false;
        return send(session());
      }
      final t = body['refresh_token'];
      if (_revoked || !_tokens.containsKey(t) || _tokens[t] == true) {
        reuseDetected++;
        _revoked = true;
        return send({
          'code': 400,
          'error_code': 'refresh_token_already_used',
          'msg': 'Invalid Refresh Token: Already Used',
        }, 400);
      }
      _tokens[t] = true;
      refreshes++;
      return send(session());
    }
    if (p == '/auth/v1/logout') return send({}, 200);
    if (p != '/rest/v1/records') return send({'message': 'onbekend'}, 404);

    final auth = r.headers.value('authorization') ?? '';
    // Zonder inlog: de tabel bestaat, maar je ziet geen gegevens.
    if (auth.isEmpty) return send([]);
    try {
      final claims = jsonDecode(utf8.decode(base64Url
          .decode(base64Url.normalize(auth.split(' ')[1].split('.')[1]))));
      if (claims['exp'] * 1000 < DateTime.now().millisecondsSinceEpoch) {
        throw 'verlopen';
      }
    } catch (_) {
      return send({'code': 'PGRST301', 'message': 'JWT expired'}, 401);
    }

    bool match(Map row) {
      for (final MapEntry(key: k, value: v) in q.entries) {
        if (const {'select', 'order', 'limit', 'columns', 'offset'}
            .contains(k)) {
          continue;
        }
        final dot = v.indexOf('.');
        final op = v.substring(0, dot), arg = v.substring(dot + 1);
        final cell = '${row[k]}';
        final ok = switch (op) {
          'is' => cell == arg,
          'eq' => k.endsWith('_at')
              ? DateTime.parse(cell).isAtSameMomentAs(DateTime.parse(arg))
              : cell == arg,
          'gt' => DateTime.parse(cell).isAfter(DateTime.parse(arg)),
          'in' => RegExp('"((?:[^"\\\\]|\\\\.)*)"|([^,()"]+)')
              .allMatches(arg)
              .map((m) => (m[1] ?? m[2])!.replaceAll(r'\"', '"'))
              .contains(cell),
          _ => throw 'filter $v',
        };
        if (!ok) return false;
      }
      return true;
    }

    switch (r.method) {
      case 'GET':
        final byId = (q['order'] ?? '').startsWith('id');
        final rows = records.values.where(match).toList()
          ..sort((a, b) => byId
              ? (a['id'] as String).compareTo(b['id'])
              : DateTime.parse(a['server_updated_at'])
                  .compareTo(DateTime.parse(b['server_updated_at'])));
        selects.add('${q['kind']} ${q['select']}');
        return send(rows
            .skip(int.parse(q['offset'] ?? '0'))
            .take(int.parse(q['limit'] ?? '1000'))
            .map((row) => _columns(row, q['select'] ?? '*'))
            .toList());
      case 'POST':
        if (reject.contains(body['id'])) {
          return send({'code': '23514', 'message': 'geweigerd'}, 400);
        }
        if (records.containsKey('${body['kind']}|${body['id']}')) {
          return send({'code': '23505', 'message': 'duplicate key'}, 409);
        }
        final row = _write(body['kind'], body['id'], body);
        final back = (r.headers.value('prefer') ?? '').contains('representation');
        return send(back ? [row] : null, 201);
      case 'PATCH':
        final rows = [
          for (final row in records.values.where(match).toList())
            _write(row['kind'], row['id'], body)
        ];
        return send(rows);
    }
  }
}

/// Tweede argument: adres van de serverfunctie voor Moneybird.
Future<void> main(List<String> args) async {
  final f = FakeSupabase();
  if (args.length > 1) f.moneybird = args[1];
  await f.start(int.parse(args.first), true);
  stdout.writeln('Nep-Supabase op poort ${args.first}');
}
