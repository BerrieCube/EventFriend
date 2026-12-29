/// Shows van ShowFriend in de reservekopie.
///
/// EventFriend bewaart zelf geen shows: ze worden uit het account gehaald en
/// daar ook weer teruggezet. Een show is twee rijen in de tabel records: 'show'
/// (het draaiboek) en 'showprive' (de sleutels om te bedienen en de noodkopie
/// van de klok). Uit 'showprive' wordt hier alleen gelezen of een show is
/// begonnen; de sleutels komen nooit in de reservekopie. Zie web_show/cloud.js.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/ecc/curves/secp256r1.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'config.dart';
import 'store.dart';
import 'sync.dart';

/// Shows ophalen of terugzetten kan nu niet; [message] is voor de gebruiker.
class ShowsError implements Exception {
  final String message;
  const ShowsError(this.message);
  @override
  String toString() => message;
}

const _version = 1; // opbouw van een draaiboek die we kennen
const _wait = Duration(seconds: 20);
const _suffix = ' (uit reservekopie)';

Future<T> _guard<T>(Future<T> Function() f) async {
  if (!sync.loggedIn) throw const ShowsError('je bent niet ingelogd.');
  try {
    return await f();
  } on ShowsError {
    rethrow;
  } on PostgrestException catch (e) {
    debugPrint('Shows: $e');
    throw const ShowsError('je account gaf een foutmelding.');
  } catch (e) {
    debugPrint('Shows: $e');
    throw const ShowsError('je account is niet bereikbaar. Heb je internet?');
  }
}

/// Alle draaiboeken in het account.
Future<List<Map<String, dynamic>>> _rows() async {
  const page = 100;
  final all = <Map<String, dynamic>>[];
  while (true) {
    final rows = await sync.records
        .select('id,data,updated_at,server_updated_at')
        .eq('kind', 'show')
        .eq('deleted', false)
        .order('id')
        .range(all.length, all.length + page - 1)
        .timeout(_wait);
    all.addAll(rows);
    if (rows.length < page) return [for (final r in all) if (r['data'] is Map) r];
  }
}

/// Draaiboeken voor in de reservekopie, zonder sleutels.
Future<Map<String, dynamic>> fetchShows() => _guard(
    () async => {for (final r in await _rows()) r['id'] as String: r['data']});

// ---------- Vergelijken ----------
/// Zonder lege velden en in vaste volgorde: ShowFriend en een chatbot schrijven
/// hetzelfde draaiboek niet altijd op dezelfde manier op.
Object? _lean(Object? v) {
  if (v is Map) {
    final out = <String, Object?>{};
    for (final k in v.keys.map((k) => '$k').toList()..sort()) {
      final x = _lean(v[k]);
      if (x != null && x != '' && x != false) out[k] = x;
    }
    return out;
  }
  if (v is List) return [for (final x in v) _lean(x)];
  return v is double && v == v.roundToDouble() ? v.round() : v;
}

/// Gelijk = hetzelfde draaiboek. Vinkjes en uitgerekende tijden tellen niet mee.
/// [loose]: ook een andere naam of klus telt niet; zo is een kopie te herkennen.
String showPrint(Map<String, dynamic> data, {bool loose = false}) {
  final d = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
  d.remove('assistant');
  if (loose) d..remove('name')..remove('jobKey');
  if (d['app'] is Map) (d['app'] as Map).remove('rev');
  for (final r in d['rows'] is List ? d['rows'] as List : const []) {
    if (r is! Map) continue;
    r.remove('done');
    if (r['type'] != 'punt') r..remove('start')..remove('end');
    final app = r['app'];
    if (app is Map && app['ms'] is num) r.remove('minutes');
  }
  return jsonEncode(_lean(d));
}

enum ShowState { gone, same, different }

/// Eén show uit de kopie, vergeleken met je account.
class ShowItem {
  final String id;
  final Map<String, dynamic> data;
  final ShowState state;

  /// De show is begonnen: nooit overschrijven.
  final bool running;

  /// De versie uit de kopie staat er al naast.
  final bool hasCopy;
  final Map<String, dynamic>? _row;
  const ShowItem._(this.id, this.data, this.state, this.running, this.hasCopy,
      this._row);

  static String _name(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : 'Show';
  String get name => _name(data['name']);

  /// Hoe de show nu heet in je account.
  String get nameNow => _row == null ? name : _name((_row['data'] as Map)['name']);
  DateTime? get changed => DateTime.tryParse('${_row?['updated_at']}')?.toLocal();

  /// Gemaakt met een nieuwere ShowFriend: dan alleen ernaast zetten.
  bool get _newer => (_row?['data'] as Map?)?['v'] != _version;
  bool get canOverwrite => state == ShowState.different && !running && !_newer;
}

/// Vergelijkt de shows uit een kopie met je account. Verandert niets.
Future<List<ShowItem>> compareShows(Map<String, Map<String, dynamic>> shows) =>
    _guard(() async {
      final rows = {for (final r in await _rows()) r['id'] as String: r};
      final prints = {
        for (final r in rows.values)
          showPrint(Map.from(r['data'] as Map), loose: true)
      };
      final out = <ShowItem>[];
      for (final MapEntry(key: id, value: data) in shows.entries) {
        if (data['v'] != _version) continue; // onbekende opbouw
        final row = rows[id];
        final there = prints.contains(showPrint(data, loose: true));
        final state = row == null
            ? (there ? ShowState.same : ShowState.gone)
            : showPrint(Map.from(row['data'] as Map)) == showPrint(data)
                ? ShowState.same
                : ShowState.different;
        // Alleen een andere naam of klus: dat is nog geen kopie ernaast.
        final copy = state == ShowState.different &&
            rows.values.any((r) =>
                r['id'] != id &&
                showPrint(Map.from(r['data'] as Map), loose: true) ==
                    showPrint(data, loose: true));
        out.add(ShowItem._(id, data, state,
            state == ShowState.different && await _running(id), copy, row));
      }
      return out;
    });

/// Is de show begonnen? Leest alleen dat ene veld, niet de sleutels.
Future<bool> _running(String id) async {
  final rows = await sync.records
      .select('id,begun:data->live->state->begun')
      .eq('kind', 'showprive')
      .eq('id', id)
      .timeout(_wait);
  return rows.any((r) => r['begun'] != null);
}

// ---------- Terugzetten ----------
class ShowsResult {
  final back = <String>[]; // was weg, met nieuwe links
  final beside = <String>[]; // kopie ernaast
  final replaced = <String>[];
  final refused = <String>[]; // niet overschreven: intussen begonnen of gewijzigd
  final failed = <String>[];
  String? reason;
  int same = 0;
}

/// Zet de shows terug. Alleen wat in [overwrite] staat wordt overschreven, en
/// ook dat niet als de show intussen is begonnen of gewijzigd.
Future<ShowsResult> restoreShows(Map<String, Map<String, dynamic>> shows,
    {Map<String, ShowItem> overwrite = const {}}) async {
  final result = ShowsResult();
  // Opnieuw vergelijken: er kan intussen iets zijn veranderd.
  final items = await compareShows(shows);
  for (final i in items) {
    try {
      await _guard(() => _restore(i, overwrite[i.id], result));
    } on ShowsError catch (e) {
      result.failed.add(i.name);
      result.reason = e.message;
    }
  }
  return result;
}

Future<void> _restore(ShowItem i, ShowItem? seen, ShowsResult result) async {
  if (i.state == ShowState.same) {
    result.same++;
    return;
  }
  if (i.state == ShowState.gone) {
    await _add(i.data);
    result.back.add(i.name);
    return;
  }
  if (seen != null) {
    // Precies de versie die de gebruiker zag toen die koos.
    if (i.canOverwrite &&
        i._row!['server_updated_at'] == seen._row?['server_updated_at'] &&
        await _replace(i)) {
      result.replaced.add(i.name);
      return;
    }
    result.refused.add(i.name);
  }
  if (i.hasCopy) {
    result.same++;
    return;
  }
  final base = i.name.replaceFirst(_suffix, '');
  var short = ''; // ShowFriend kapt een naam af op 80 tekens
  for (final r in base.runes) {
    final next = short + String.fromCharCode(r);
    if (next.length + _suffix.length > 80) break;
    short = next;
  }
  final name = '${short.trim()}$_suffix';
  // Los van de klus en niet leesbaar voor een chatbot, net als de losse kopie
  // die ShowFriend zelf maakt bij twee versies.
  await _add({...i.data, 'name': name, 'jobKey': null, 'assistant': false});
  result.beside.add(name);
}

Map<String, dynamic> _withRev(Map<String, dynamic> d, int rev) => {
      ...d,
      'app': {...?(d['app'] as Map?), 'rev': rev},
    };

/// Overschrijft alleen het draaiboek; sleutels en links blijven zoals ze zijn.
/// false: de show is begonnen of net door een ander gewijzigd.
Future<bool> _replace(ShowItem i) async {
  if (await _running(i.id)) return false;
  final row = i._row!, now = row['data'] as Map;
  final rev = (now['app'] as Map?)?['rev'];
  // De server weigert een ouder tijdstip dan wat er al staat.
  final old = DateTime.parse(row['updated_at'] as String).toUtc();
  final next = old.add(const Duration(milliseconds: 1));
  final clock = DateTime.now().toUtc();
  final done = await sync.records
      .update({
        // Ruime sprong: op een apparaat kan het nummer verder zijn dan in het
        // account. Wel onder de 100.000, want dat betekent voor ShowFriend dat
        // een ander apparaat de bediening overnam. Of een chatbot mag meelezen
        // blijft zoals het nu staat.
        'data': _withRev({...i.data, 'assistant': now['assistant'] == true},
            (rev is num ? rev.toInt() : 0) + 1000),
        'deleted': false,
        'updated_at': (clock.isAfter(next) ? clock : next).toIso8601String(),
      })
      .eq('kind', 'show')
      .eq('id', i.id)
      .eq('server_updated_at', row['server_updated_at'] as String)
      .select('id')
      .timeout(_wait);
  return done.isNotEmpty;
}

/// Nieuwe show met nieuwe sleutels. Eerst de sleutels: zonder is hij niet te
/// bedienen, en zou elk apparaat er een eigen show van maken.
Future<void> _add(Map<String, dynamic> data) async {
  final k = newShowKeys(), link = store.database;
  final host = link == null ? null : Uri.parse(link.url).authority;
  Future<void> put(String kind, Map<String, dynamic> d) => sync.records.insert({
        'kind': kind,
        'id': k.id,
        'data': d,
        'deleted': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).timeout(_wait);
  await put('showprive', {
    'v': 1,
    'keys': {'d': k.d, 'pub': k.pub},
    'db': host == null || host == Uri.parse(supabaseUrl).authority
        ? 'standaard'
        : {'host': host, 'key': link!.key},
  });
  final show = _withRev(data, 1);
  try {
    await put('show', show);
  } catch (_) {
    // Nog eens met dezelfde sleutels, anders blijven die los achter.
    try {
      await put('show', show);
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow; // stond er toch al
    }
  }
}

/// Sleutelpaar zoals ShowFriend dat maakt (newKeys in web_show/net.js).
({String id, String pub, String d}) newShowKeys() {
  final curve = ECCurve_secp256r1(), random = Random.secure();
  List<int> secret;
  BigInt n;
  do {
    secret = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    n = secret.fold(BigInt.zero, (a, b) => (a << 8) | BigInt.from(b));
  } while (n == BigInt.zero || n >= curve.n);
  String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  final pub = (curve.G * n)!.getEncoded(false);
  return (
    id: b64(sha256.convert(pub).bytes).substring(0, 22),
    pub: b64(pub),
    d: b64(secret)
  );
}
