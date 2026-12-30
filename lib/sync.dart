/// Synchronisatie met Supabase: telefoon en webversie delen dezelfde
/// agenda's, eigen klussen, notities, foto's en uren.
///
/// Werkwijze: elke lokale wijziging wordt als "dirty" bewaard en bij de
/// volgende sync geüpload. Is hetzelfde gegeven intussen op de server
/// gewijzigd, dan worden beide wijzigingen samengevoegd (zie merge.dart).
/// Daarna worden alle wijzigingen van de server sinds de vorige keer
/// opgehaald.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_mode.dart';
import 'config.dart';
import 'database.dart';
import 'merge.dart';
import 'store.dart';

/// Gegevens zijn afgesloten: stoppen, de volgende keer verder.
class _Stopped implements Exception {}

class SyncService extends ChangeNotifier {
  bool _ready = false;
  bool busy = false;
  String? lastError;
  Timer? _debounce;

  /// In de achtergrondtaak een eigen, kale verbinding.
  SupabaseClient? _bgClient;
  SharedPreferencesLocalStorage? _bgStorage;
  SupabaseClient get _db => _bgClient ?? Supabase.instance.client;
  User? get user => _ready ? _db.auth.currentUser : null;
  bool get loggedIn => user != null;

  /// Voor de achtergrondtaak: leest de opgeslagen inlog en zorgt dat die nog
  /// ruim geldig is. Geeft false als er niet is ingelogd.
  ///
  /// Bewust zonder Supabase.initialize(): die logt bij een verlopen sessie
  /// soms uit, ook op de server. Hier wordt een inlog alleen gelezen of
  /// vernieuwd, nooit gewist. Uitloggen beslist alleen de app zelf.
  Future<bool> initBackground({String? url}) async {
    url ??= store.database?.url ?? supabaseUrl;
    final storage = _bgStorage =
        SharedPreferencesLocalStorage(persistSessionKey: _sessionKey(url));
    await storage.initialize();
    final saved = await storage.accessToken();
    if (saved == null) return false;
    _bgClient = SupabaseClient(url, store.database?.key ?? supabaseKey,
        authOptions: const AuthClientOptions(
            autoRefreshToken: false, authFlowType: AuthFlowType.implicit));
    await _db.auth.setInitialSession(saved);
    _savedToken = _db.auth.currentSession?.refreshToken;
    _db.auth.onAuthStateChange.listen((_) => _saveSession(), onError: (_) {});
    _ready = true;
    await (_sessionWork = _refreshIfNeeded());
    return loggedIn;
  }

  /// Zelfde naam als supabase_flutter standaard gebruikt.
  static String _sessionKey(String url) =>
      'sb-${Uri.parse(url).host.split('.').first}-auth-token';

  Future<void>? _sessionWork;

  Future<void> _refreshIfNeeded() async {
    final expires = _db.auth.currentSession?.expiresAt;
    if (expires == null) return;
    final left = DateTime.fromMillisecondsSinceEpoch(expires * 1000)
        .difference(DateTime.now());
    if (left > const Duration(minutes: 10)) return;
    await _db.auth.refreshSession();
    await _saveSession();
  }

  String? _savedToken;

  /// Bewaart de inlog als hij is vernieuwd (ook als dat tussendoor gebeurde,
  /// bijvoorbeeld doordat de klok van de telefoon niet klopt).
  Future<void> _saveSession() async {
    final s = _bgClient?.auth.currentSession;
    if (s == null || s.refreshToken == _savedToken) return;
    _savedToken = s.refreshToken;
    await _bgStorage!.persistSession(jsonEncode(s.toJson()));
  }

  /// Wacht een lopende sessievernieuwing af voordat de app het overneemt.
  Future<void> settleSession() async {
    try {
      await _sessionWork?.timeout(const Duration(seconds: 10));
    } catch (_) {}
    await _saveSession();
  }

  /// [url] is alleen voor tests.
  Future<void> init({String? url}) async {
    url ??= store.database?.url ?? supabaseUrl;
    try {
      await Supabase.initialize(
        url: url,
        anonKey: store.database?.key ?? supabaseKey,
        // Webversies van EventFriend en NoteFriend draaien op hetzelfde
        // webadres. Ze delen daarom bewust één inlog: de inlogbibliotheek
        // stuurt verversingen via een gedeeld kanaal naar alle tabbladen van
        // dit adres. Met aparte inlogs botsten die verversingen en werd je
        // steeds uitgelogd.
        authOptions: const FlutterAuthClientOptions(),
      );
      _ready = true;
    } catch (e) {
      lastError = 'Supabase niet bereikbaar: $e';
      return;
    }
    store.onLocalChange = _schedule;
    _db.auth.onAuthStateChange.listen((_) {
      _wireIcal();
      notifyListeners();
    });
    _wireIcal();
  }

  /// Overstappen op een andere database; null = de standaardverbinding.
  /// Alleen als je bent uitgelogd: zo kan een inlog nooit bij de verkeerde
  /// database terechtkomen. Gegevens op dit apparaat blijven staan.
  Future<void> connect(DatabaseLink? link) async {
    if (loggedIn) throw StateError('Eerst uitloggen');
    _debounce?.cancel();
    cancelAuto();
    await _running;
    if (_ready) {
      _ready = false;
      await Supabase.instance.dispose();
    }
    lastError = null;
    await store.setDatabase(link);
    await init();
    notifyListeners();
  }

  void _wireIcal() {
    store.remoteIcalFetch = loggedIn ? _fetchIcal : null;
  }

  /// De tabel in je account, voor wat niet op dit apparaat staat (shows).
  SupabaseQueryBuilder get records => _db.from('records');

  /// Roept een eigen functie op de server aan. Bij een foutantwoord volgt een
  /// FunctionException.
  Future<Object?> callFunction(String name, Map<String, Object?> body) async =>
      (await _db.functions.invoke(name, body: body)).data;

  Future<String> _fetchIcal(String url) async {
    final res = await _db.functions.invoke('ical', body: {'url': url});
    final data = res.data;
    if (data is String) return data;
    throw Exception('Onverwacht antwoord van de agenda-functie');
  }

  void _schedule() {
    if (!loggedIn) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), run);
  }

  Future<String?> signIn(String email, String password) async {
    try {
      await _db.auth.signInWithPassword(email: email, password: password);
      await _afterLogin();
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  Future<void> _afterLogin() async {
    await store.setLastPull(null);
    await store.markAllDirty();
    notifyListeners();
    await run();
    if (!isNoteFriend) await store.syncAll();
  }

  /// [wipe]: ook alle gegevens van dit apparaat halen.
  Future<void> signOut({bool wipe = false}) async {
    _debounce?.cancel();
    await _running;
    await _db.auth.signOut();
    if (wipe) await store.wipe();
    notifyListeners();
  }

  Future<void>? _running;
  bool _again = false;

  /// Volledige sync: eerst uploaden, dan ophalen. Loopt er al een, dan wordt
  /// daarop gewacht en volgt er zo nodig nog een ronde.
  /// [quiet]: automatisch gestart, dus geen foutmelding tonen.
  Future<void> run({bool quiet = false}) {
    if (!loggedIn) return Future.value();
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _run(quiet).whenComplete(() => _running = null);
  }

  Future<void> _run(bool quiet) async {
    busy = true;
    lastError = null;
    notifyListeners();
    try {
      final newCalendars = <String>{};
      for (var round = 0; round < 4; round++) {
        _again = false;
        await _push();
        newCalendars.addAll(await _pull());
        // Nog iets gewijzigd of samengevoegd? Meteen meenemen.
        if (!_again && store.dirty.isEmpty) break;
        if (!_again && _itemError != null) break;
      }
      _check();
      await store.setLastSyncTime(DateTime.now());
      store.refresh();
      for (final id in newCalendars) {
        final c = store.calendar(id);
        if (c != null) await store.syncCalendar(c);
      }
      if (_itemError != null) throw _itemError!;
    } on _Stopped {
      // De app neemt het over; wat nog klaarstond blijft klaarstaan.
    } catch (e) {
      debugPrint('Synchroniseren mislukt: $e');
      if (!quiet) lastError = 'Synchroniseren mislukt: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  // ---------- Automatisch bijwerken ----------
  static const _autoEvery = Duration(seconds: 30);
  DateTime? _lastAuto;
  Timer? _autoTimer;

  /// Bij het starten van en terugkeren naar de app. Hooguit eens per 30
  /// seconden; kom je eerder terug, dan volgt de sync zodra dat weer mag.
  Future<void> auto({bool starting = false}) async {
    if (!loggedIn || (!starting && !store.autoSync)) return;
    final since =
        _lastAuto == null ? _autoEvery : DateTime.now().difference(_lastAuto!);
    if (since < _autoEvery && !since.isNegative) {
      _autoTimer ??= Timer(_autoEvery - since, () {
        _autoTimer = null;
        auto();
      });
      return;
    }
    _autoTimer?.cancel();
    _autoTimer = null;
    _lastAuto = DateTime.now();
    await run(quiet: true);
    if (!starting && !isNoteFriend) {
      await store.syncAll(olderThan: const Duration(minutes: 15));
    }
  }

  /// App naar de achtergrond: een uitgestelde sync hoeft niet meer.
  void cancelAuto() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  /// Na elke wachttijd aanroepen, vóór er iets wordt opgeslagen.
  void _check() {
    if (store.closed || !loggedIn) throw _Stopped();
  }

  /// Eén gegeven dat de server weigert mag de rest niet tegenhouden. Het
  /// blijft klaarstaan en wordt de volgende keer opnieuw geprobeerd.
  Object? _itemError;

  Future<void> _push() async {
    _itemError = null;
    final uid = user!.id;
    final byKind = <String, List<String>>{};
    for (final key in store.dirty.keys) {
      final sep = key.indexOf('|');
      byKind
          .putIfAbsent(key.substring(0, sep), () => [])
          .add(key.substring(sep + 1));
    }
    for (final MapEntry(key: kind, value: ids) in byKind.entries) {
      if (kind == 'photo' || kind == 'doc') await store.ensureMedia();
      for (var i = 0; i < ids.length; i += 25) {
        final part = ids.skip(i).take(25).toList();
        // Wat staat er nu op de server?
        final rows = await _db
            .from('records')
            .select('id,data,deleted,updated_at,server_updated_at')
            .eq('kind', kind)
            .inFilter('id', part);
        final remote = {for (final r in rows) r['id'] as String: r};
        for (final id in part) {
          _check();
          try {
            await _pushOne(uid, kind, id, remote[id]);
          } on StorageException catch (e) {
            _itemError = e;
          } on PostgrestException catch (e) {
            _itemError = e;
          }
        }
      }
    }
  }

  Future<void> _pushOne(
      String uid, String kind, String id, Map<String, dynamic>? row) async {
    final key = '$kind|$id';
    final stamp = store.dirty[key];
    if (stamp == null) return;
    var data = store.localRecord(kind, id);
    var at = stamp;
    if (row != null) {
      // Stond al op dit apparaat bij het inloggen: de server gaat voor en
      // wordt hierna opgehaald.
      if (stamp == Store.oldStamp) return store.settlePushed(key, stamp, data);
      final rowAt = DateTime.parse(row['updated_at']);
      final localNewer = !DateTime.parse(stamp).isBefore(rowAt);
      final remote = row['deleted'] == true || row['data'] == null
          ? null
          : Map<String, dynamic>.from(row['data'] as Map);
      final base = store.baseOf(key);
      final before = (base?['d'] as Map?)?.cast<String, dynamic>();
      final media = kind == 'photo' || kind == 'doc';
      if (!media && remote != null && !sameJson(remote, before)) {
        // Ook op de server gewijzigd sinds wij hem voor het laatst zagen.
        if (data == null) {
          if (!localNewer) {
            // Verwijderd, maar daarna elders nog gewijzigd: bewaren.
            await store.applyRemote(kind, id, remote);
            return store.settlePushed(key, stamp, remote);
          }
        } else {
          final merged = merge3(kind, before ?? const {}, data, remote,
              localNewer: localNewer);
          if (!await store.applyMerged(kind, id, stamp, merged, remote)) {
            _again = true;
            return;
          }
          _check();
          data = store.localRecord(kind, id);
        }
      }
      // De server weigert een ouder tijdstempel dan wat er al staat.
      if (!localNewer) {
        at = rowAt
            .toUtc()
            .add(const Duration(milliseconds: 1))
            .toIso8601String();
      }
    }
    if (kind == 'photo') {
      final path = '$uid/$id.jpg';
      if (data != null) {
        final bytes = await store.mediaBytes('photo', id);
        if (bytes != null) {
          await _db.storage.from('photos').uploadBinary(path, bytes,
              fileOptions:
                  const FileOptions(upsert: true, contentType: 'image/jpeg'));
        }
      } else {
        try {
          await _db.storage.from('photos').remove([path]);
        } catch (_) {}
      }
    }
    if (kind == 'doc') {
      final path = '$uid/$id';
      final isLink = data != null && data['type'] == 'link';
      if (data != null && !isLink) {
        final bytes = await store.mediaBytes('doc', id);
        if (bytes != null) {
          await _db.storage.from('files').uploadBinary(path, bytes,
              fileOptions: FileOptions(
                  upsert: true,
                  contentType: (data['mime'] as String?)?.isNotEmpty == true
                      ? data['mime'] as String
                      : 'application/octet-stream'));
        }
      } else if (data == null) {
        try {
          await _db.storage.from('files').remove([path]);
        } catch (_) {}
      }
    }
    _check();
    final values = {'data': data, 'deleted': data == null, 'updated_at': at};
    if (row == null) {
      try {
        await _db.from('records').insert({'kind': kind, 'id': id, ...values});
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow;
        _again = true; // net door een ander toegevoegd: nieuwe ronde
        return;
      }
    } else {
      // Alleen opslaan als er intussen niets is veranderd, anders eerst
      // opnieuw samenvoegen.
      final done = await _db
          .from('records')
          .update(values)
          .eq('kind', kind)
          .eq('id', id)
          .eq('server_updated_at', row['server_updated_at'])
          .select('id');
      if (done.isEmpty) {
        _again = true;
        return;
      }
    }
    _check();
    await store.settlePushed(key, stamp, data);
  }

  /// Geeft de id's terug van agenda's die nieuw binnenkwamen.
  Future<List<String>> _pull() async {
    final uid = user!.id;
    final newCalendars = <String>[];
    var hold = false; // iets kon nu niet worden opgehaald
    // De server geeft alleen wat deze app kent; de rest (zoals shows van
    // ShowFriend) blijft daar staan en komt hier nooit binnen.
    final kinds = isNoteFriend ? noteFriendKinds : Store.kinds.toSet();
    var since = store.lastPullFor(kinds);
    String? seen; // tot hier is alles binnen
    if (since != null) {
      // Twee wijzigingen die bijna tegelijk zijn opgeslagen kunnen in een
      // andere volgorde zichtbaar worden: een klein stukje terugkijken.
      since = DateTime.parse(since)
          .toUtc()
          .subtract(const Duration(seconds: 10))
          .toIso8601String();
    }

    while (true) {
      var q = _db.from('records').select().inFilter('kind', kinds.toList());
      if (since != null) q = q.gt('server_updated_at', since);
      final rows = await q.order('server_updated_at').limit(_pageSize);
      _check();

      for (final r in rows) {
        final kind = r['kind'] as String;
        final id = r['id'] as String;
        final done = await _pullOne(uid, kind, id, r, newCalendars);
        if (!done) hold = true;
        // Bij een gemiste download blijft de leeswijzer staan, zodat hij de
        // volgende keer opnieuw wordt geprobeerd.
        since = r['server_updated_at'] as String;
        if (!hold) seen = since;
      }
      final last = store.lastPullFor(kinds);
      if (seen != null &&
          (last == null || DateTime.parse(seen).isAfter(DateTime.parse(last)))) {
        await store.setLastPull(seen, kinds);
      }
      _check();
      if (rows.length < _pageSize) return newCalendars;
    }
  }

  static const _pageSize = 500;

  Future<bool> _pullOne(String uid, String kind, String id,
      Map<String, dynamic> r, List<String> newCalendars) async {
    if (isNoteFriend && !_noteFriendWants(kind, id, r['data'])) return true;
    final data = r['deleted'] == true || r['data'] == null
        ? null
        : Map<String, dynamic>.from(r['data'] as Map);
    if (kind == 'photo' || kind == 'doc') await store.ensureMedia();
    final file = (kind == 'photo' || kind == 'doc') &&
        data != null &&
        data['type'] != 'link';
    if (store.hasLocal(kind, id)
        ? data != null &&
            sameJson(store.localRecord(kind, id), data) &&
            (!file || store.hasMedia(kind, id))
        : data == null) {
      return true; // staat hier al precies zo
    }
    Uint8List? bytes;
    try {
      if (kind == 'photo' && data != null && !store.hasMedia('photo', id)) {
        bytes = await _db.storage.from('photos').download('$uid/$id.jpg');
      }
      if (kind == 'doc' &&
          data != null &&
          data['type'] != 'link' &&
          !store.hasMedia('doc', id)) {
        bytes = await _db.storage.from('files').download('$uid/$id');
      }
    } on StorageException catch (e) {
      // Bestand bestaat niet (meer): niet eindeloos blijven proberen.
      return e.statusCode == '404';
    } catch (_) {
      return false;
    }
    _check();
    // Hier wacht nog een eigen wijziging op uploaden. Niet overschrijven:
    // bij het uploaden worden beide versies samengevoegd.
    if (store.isEdited(kind, id)) return true;
    if (kind == 'calendar' && data != null && !store.hasLocal(kind, id)) {
      newCalendars.add(id);
    }
    await store.applyRemote(kind, id, data,
        bytes: bytes, at: r['updated_at'] as String?);
    return true;
  }
}

/// NoteFriend haalt alleen notities, hun afbeeldingen, instellingen en
/// eigen klussen op (geen agenda's, uren, documenten of klusfoto's).
bool _noteFriendWants(String kind, String id, dynamic data) {
  if (!noteFriendKinds.contains(kind)) return false;
  // Bewaarde klussen uit agenda's zijn alleen voor EventFriend.
  if (kind == 'setting' && Store.isKept(id)) return false;
  if (kind == 'photo' && data is Map) {
    final key = data['jobKey'];
    return key is String && key.startsWith('note:');
  }
  return true;
}

final sync = SyncService();
