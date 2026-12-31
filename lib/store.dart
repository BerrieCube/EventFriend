/// Lokale opslag (werkt offline, op Android en in de browser).
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;

import 'app_mode.dart';
import 'contacts.dart';
import 'database.dart';
import 'ical.dart';
import 'invoice.dart' show isWholeDays;
import 'job_changes.dart';
import 'merge.dart';
import 'note_text.dart';
import 'receipts.dart';
import 'route.dart' show Place;
import 'travel.dart' show Travel;

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch}${Random().nextInt(9999)}';

Map<String, dynamic> _m(dynamic v) => Map<String, dynamic>.from(v as Map);

// Gegevens kunnen ook door de assistent of een andere app-versie zijn
// geschreven. Lees ze daarom ruim: een ontbrekend of vreemd veld mag nooit de
// hele lijst onleesbaar maken.
DateTime? _date(dynamic v) =>
    v is String ? DateTime.tryParse(v.trim())?.toLocal() : null;

String? _str(dynamic v) => v == null ? null : '$v';

double _num(dynamic v) => v is num
    ? v.toDouble()
    : double.tryParse('${v ?? ''}'.trim().replaceAll(',', '.')) ?? 0;

List<String> _strings(dynamic v) => switch (v) {
      List l => [for (final e in l) '$e'],
      String s => [
          for (final e in s.split(','))
            if (e.trim().isNotEmpty) e.trim()
        ],
      _ => [],
    };

String _space(dynamic v) {
  final s = '${v ?? ''}'.toLowerCase();
  return s.startsWith('priv') ? 'private' : 'work';
}

/// Voor een gegeven waarvan geen enkele datum te lezen is.
final _unknown = DateTime(2000);

/// Wat er van een persoonlijke agenda op Vandaag komt, in de widget en de
/// meldingen, en meetelt bij dubbele boeking. Klussen (Komend en de kalender)
/// en zoeken tonen altijd alles.
enum AgendaShow {
  all('alles'),
  timed('tijd'),
  none('niets');

  final String id;
  const AgendaShow(this.id);
  static AgendaShow? of(Object? id) =>
      values.where((v) => v.id == id).firstOrNull;
}

class CalendarSource {
  final String id;
  String name;
  String url;
  DateTime? lastSync;
  String? error;
  bool enabled; // uit = klussen verborgen in de planning (wel factureren)
  bool personal; // persoonlijke agenda (bijv. Google): niet factureren

  CalendarSource(
      {required this.id,
      required this.name,
      required this.url,
      this.lastSync,
      this.error,
      this.enabled = true,
      this.personal = false});

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'url': url,
        'lastSync': lastSync?.toIso8601String(),
        'error': error,
        'enabled': enabled,
        'personal': personal,
      };

  factory CalendarSource.fromMap(Map<String, dynamic> m) => CalendarSource(
        id: '${m['id']}',
        name: m['name'],
        url: m['url'],
        lastSync: _date(m['lastSync']),
        error: m['error'],
        enabled: m['enabled'] != false,
        personal: m['personal'] == true,
      );
}

class Job {
  final String key; // calId|uid
  final String calId;
  String title;
  String location;
  String description;
  DateTime start;
  DateTime end;

  Job(
      {required this.key,
      required this.calId,
      required this.title,
      required this.location,
      required this.description,
      required this.start,
      required this.end});

  bool get isManual => calId == 'manual';

  Map<String, dynamic> toMap() => {
        'key': key,
        'calId': calId,
        'title': title,
        'location': location,
        'description': description,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
      };

  factory Job.fromMap(Map<String, dynamic> m) => Job(
        key: m['key'],
        calId: m['calId'],
        title: _str(m['title']) ?? 'Klus',
        location: _str(m['location']) ?? '',
        description: _str(m['description']) ?? '',
        start: _date(m['start'])!,
        end: _date(m['end']) ?? _date(m['start'])!,
      );

  /// Telefoonnummers uit de omschrijving, met naam als die erbij staat.
  List<Contact> get contacts => findContacts(description);

  JobSnapshot get snapshot => JobSnapshot(start, end, location);
}

class Note {
  final String id;
  String title; // mag leeg zijn
  String text; // platte tekst (afgeleid van content), voor zoeken en melding
  String? content; // opgemaakte inhoud (Quill Delta JSON)
  String? jobKey;
  String? jobTitle;
  DateTime created;
  DateTime updated;
  bool lockscreen; // tonen als vaste melding op het vergrendelscherm
  bool widget; // tonen in de notitie-widget op het startscherm
  bool pinned; // bovenaan vastgezet
  List<String> tags;
  double order; // handmatige volgorde (lager = hoger in de lijst)
  String space; // 'work', 'private' of 'jobs' (klusnotities altijd 'jobs')
  bool archived; // in het archief (niet in het hoofdoverzicht)
  DateTime? trashed; // in de prullenbak sinds (na 7 dagen definitief weg)

  /// Kleur (zie note_color.dart). null = nooit gekozen; dan ontbreekt het veld.
  /// [noColor] = bewust weggehaald. Dat verschil is nodig omdat oudere
  /// app-versies en assistenten een onbekend veld kunnen weglaten: dat telt
  /// niet als weghalen.
  String? color;
  static const noColor = 'none';

  void setColor(String? c) => color = c ?? (color == null ? null : noColor);

  Note(
      {required this.id,
      required this.text,
      this.title = '',
      this.content,
      this.jobKey,
      this.jobTitle,
      required this.created,
      required this.updated,
      this.lockscreen = false,
      this.widget = false,
      this.pinned = false,
      List<String>? tags,
      double? order,
      this.archived = false,
      this.trashed,
      this.color,
      this.space = 'work'})
      : tags = tags ?? [],
        order = order ?? -created.millisecondsSinceEpoch.toDouble();

  /// Kop voor lijsten en meldingen: titel, anders eerste regel.
  String get heading {
    if (title.trim().isNotEmpty) return title.trim();
    final first = text.trim().split('\n').first;
    return first.isEmpty ? 'Notitie' : first;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'text': text,
        'jobKey': jobKey,
        'jobTitle': jobTitle,
        'created': created.toIso8601String(),
        'updated': updated.toIso8601String(),
        'lockscreen': lockscreen,
        'widget': widget,
        'title': title,
        'content': content,
        'pinned': pinned,
        'tags': tags,
        'order': order,
        'archived': archived,
        'trashed': trashed?.toIso8601String(),
        'space': space,
        if (color != null) 'color': color,
      };

  factory Note.fromMap(Map<String, dynamic> m) => Note(
        id: '${m['id']}',
        text: _str(m['text']) ?? '',
        jobKey: _str(m['jobKey']),
        jobTitle: _str(m['jobTitle']),
        created: _date(m['created']) ?? _date(m['updated']) ?? _unknown,
        updated: _date(m['updated']) ?? _date(m['created']) ?? _unknown,
        lockscreen: m['lockscreen'] == true,
        widget: m['widget'] == true,
        title: _str(m['title']) ?? '',
        content: m['content'] is List
            ? jsonEncode(m['content'])
            : _str(m['content']),
        pinned: m['pinned'] == true,
        tags: _strings(m['tags']),
        order: m['order'] == null ? null : _num(m['order']),
        archived: m['archived'] == true,
        trashed: _date(m['trashed']),
        color: m['color'] is String ? m['color'] as String : null,
        space: m['jobKey'] != null
            ? 'jobs'
            : _space(m['space']),
      );
}

class Photo {
  final String id;
  final String jobKey;
  String caption;
  final DateTime created;

  Photo(
      {required this.id,
      required this.jobKey,
      required this.caption,
      required this.created});

  Map<String, dynamic> toMap() => {
        'id': id,
        'jobKey': jobKey,
        'caption': caption,
        'created': created.toIso8601String(),
      };

  factory Photo.fromMap(Map<String, dynamic> m) => Photo(
        id: '${m['id']}',
        jobKey: '${m['jobKey']}',
        caption: _str(m['caption']) ?? '',
        created: _date(m['created']) ?? _unknown,
      );
}

class TimeEntry {
  final String id;
  DateTime start;
  DateTime? end;
  int pauseMin;
  double km;
  String? jobKey;
  String jobTitle;
  String note;

  TimeEntry(
      {required this.id,
      required this.start,
      this.end,
      this.pauseMin = 0,
      this.km = 0,
      this.jobKey,
      this.jobTitle = '',
      this.note = ''});

  bool get running => end == null;

  Duration get worked {
    final e = end ?? DateTime.now();
    final d = e.difference(start) - Duration(minutes: pauseMin);
    return d.isNegative ? Duration.zero : d;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'start': start.toIso8601String(),
        'end': end?.toIso8601String(),
        'pauseMin': pauseMin,
        'km': km,
        'jobKey': jobKey,
        'jobTitle': jobTitle,
        'note': note,
      };

  factory TimeEntry.fromMap(Map<String, dynamic> m) => TimeEntry(
        id: '${m['id']}',
        start: _date(m['start'])!,
        end: m['end'] == null ? null : _date(m['end'])!,
        pauseMin: _num(m['pauseMin']).round(),
        km: _num(m['km']),
        jobKey: _str(m['jobKey']),
        jobTitle: _str(m['jobTitle']) ?? '',
        note: _str(m['note']) ?? '',
      );
}

class Doc {
  final String id;
  String type; // 'file' of 'link'
  String name;
  String? url; // bij links
  String mime;
  int size;
  String? jobKey; // null = bibliotheek (Tools)
  DateTime created;
  DateTime? deleteAfter; // callsheets: 30 dagen na de klus

  Doc(
      {required this.id,
      required this.type,
      required this.name,
      this.url,
      this.mime = '',
      this.size = 0,
      this.jobKey,
      required this.created,
      this.deleteAfter});

  bool get isLink => type == 'link';
  bool get isPdf =>
      mime == 'application/pdf' || name.toLowerCase().endsWith('.pdf');

  Map<String, dynamic> toMap() => {
        'id': id,
        'type': type,
        'name': name,
        'url': url,
        'mime': mime,
        'size': size,
        'jobKey': jobKey,
        'created': created.toIso8601String(),
        'deleteAfter': deleteAfter?.toIso8601String(),
      };

  factory Doc.fromMap(Map<String, dynamic> m) => Doc(
        id: '${m['id']}',
        type: m['type'] ?? 'file',
        name: _str(m['name']) ?? '',
        url: m['url'],
        mime: _str(m['mime']) ?? '',
        size: _num(m['size']).round(),
        jobKey: _str(m['jobKey']),
        created: _date(m['created']) ?? _unknown,
        deleteAfter:
            _date(m['deleteAfter']),
      );
}

/// Bewaartermijn van callsheets na afloop van de klus.
const docRetention = Duration(days: 30);

String mimeFor(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.docx')) {
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }
  if (n.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (n.endsWith('.txt')) return 'text/plain';
  return 'application/octet-stream';
}

class AppTile {
  final String id;
  String type; // 'app' (Android-app) of 'link'
  String name;
  String? package; // bij apps
  String? url; // bij links (bijv. Spotify-playlist)
  String section; // 'Algemeen' of een Tools-onderdeel
  double order;

  AppTile(
      {required this.id,
      required this.type,
      required this.name,
      this.package,
      this.url,
      this.section = 'Algemeen',
      this.order = 0});

  bool get isApp => type == 'app';

  Map<String, dynamic> toMap() => {
        'id': id,
        'type': type,
        'name': name,
        'package': package,
        'url': url,
        'section': section,
        'order': order,
      };

  factory AppTile.fromMap(Map<String, dynamic> m) => AppTile(
        id: '${m['id']}',
        type: m['type'] ?? 'link',
        name: _str(m['name']) ?? '',
        package: m['package'],
        url: m['url'],
        section: m['section'] ?? 'Algemeen',
        order: _num(m['order']),
      );
}

/// Contact in de lijst van een opdrachtgever. [job]: de klus waar hij in stond.
class ClientContact {
  final SavedContact contact;
  final Job? job;
  final bool saved;
  const ClientContact(this.contact, this.job, this.saved);
}

/// Eigen gegevens bij een klus (ook bij Rentman-klussen, die zelf
/// alleen-lezen zijn): gefactureerd, kilometers en onkosten.
class JobMeta {
  final String id; // = sleutel van de klus
  DateTime? invoiced;
  double km;
  double parking;
  double costs;
  String costNote;

  JobMeta(
      {required this.id,
      this.invoiced,
      this.km = 0,
      this.parking = 0,
      this.costs = 0,
      this.costNote = ''});

  double get expenses => parking + costs;

  Map<String, dynamic> toMap() => {
        'id': id,
        'invoiced': invoiced?.toIso8601String(),
        'km': km,
        'parking': parking,
        'costs': costs,
        'costNote': costNote,
      };

  factory JobMeta.fromMap(Map<String, dynamic> m) => JobMeta(
        id: '${m['id']}',
        invoiced:
            _date(m['invoiced']),
        km: _num(m['km']),
        parking: _num(m['parking']),
        costs: _num(m['costs']),
        costNote: _str(m['costNote']) ?? '',
      );
}

/// Hoe een notitie was tot [at]. [remote]: daarna gewijzigd vanaf een ander
/// apparaat of door de assistent.
class NoteVersion {
  final DateTime at;
  final bool remote;
  final String title, text;
  final String? content;
  const NoteVersion(this.at, this.remote, this.title, this.text, this.content);
}

class Store extends ChangeNotifier {
  late Box _cals, _jobs, _notes, _photos, _hours, _calc, _sync, _docs, _apps,
      _meta, _prefs;

  /// Wordt aangeroepen na elke lokale wijziging (voor automatisch synchroniseren).
  VoidCallback? onLocalChange;

  /// Haalt een agenda op via de server (webversie). Gezet door de sync-service.
  Future<String> Function(String url)? remoteIcalFetch;
  bool syncing = false;

  /// Gegevens zijn afgesloten (achtergrondtaak die plaatsmaakt voor de app).
  /// Lopend werk controleert dit na elke wachttijd en schrijft dan niet meer.
  bool closed = false;
  Future<void>? _opening;

  /// [media] = false: foto's en documenten pas inlezen als ze nodig zijn
  /// (achtergrondtaak). [path] is alleen voor tests.
  Future<void> init({bool media = true, String? path}) {
    closed = false;
    return _opening = _init(media, path);
  }

  /// Sluit alle gegevens af; wacht tot alles op schijf staat.
  Future<void> close() async {
    closed = true;
    try {
      await _opening;
      await _mediaOpening;
    } catch (_) {}
    await Hive.close();
    _photoIndex = null;
    _mediaOpening = null;
    _versions = null;
    _recent.clear();
    _recentSize = 0;
  }

  Future<void>? _mediaOpening;

  /// Foto's en bestanden zelf, los van hun gegevens. Deze blijven op schijf en
  /// worden pas gelezen als ze in beeld komen.
  late LazyBox _blobs;

  /// Opent foto's en documenten als dat nog niet gebeurd is.
  Future<void> ensureMedia() => _mediaOpening ??= () async {
        _blobs = await Hive.openLazyBox(
            isNoteFriend && kIsWeb ? 'nf_blobs' : 'blobs');
        _photos = await _openBox('photos');
        _docs = await _openBox('docs');
        await _splitMedia('photo', _photos);
        await _splitMedia('doc', _docs);
        _photos.watch().listen((_) => _invalidatePhotos());
      }();

  /// Oudere versies bewaarden de foto in hetzelfde gegeven. Eerst kopiëren en
  /// nakijken, dan pas de oude plek leegmaken. Wordt dit onderbroken, dan gaat
  /// het de volgende keer verder.
  Future<void> _splitMedia(String kind, Box box) async {
    var moved = false;
    for (final k in box.keys.toList()) {
      final v = box.get(k);
      if (v is! Map || !v.containsKey('bytes')) continue;
      final bytes = v['bytes'];
      if (bytes is Uint8List) {
        await _blobs.put('$kind|$k', bytes);
        final check = await _blobs.get('$kind|$k');
        if (check is! Uint8List || check.length != bytes.length) continue;
      }
      await box.put(k, _m(v)..remove('bytes'));
      moved = true;
    }
    if (moved) await box.compact();
  }

  // ---------- Eerdere versies van notities (alleen op dit apparaat) ----------
  LazyBox? _versions;
  static const _maxVersions = 20;

  Future<LazyBox> _versionBox() async => _versions ??= await Hive.openLazyBox(
      isNoteFriend && kIsWeb ? 'nf_versions' : 'versions');

  static bool _sameText(Map a, Map b) =>
      '${a['title'] ?? ''}' == '${b['title'] ?? ''}' &&
      '${a['text'] ?? ''}' == '${b['text'] ?? ''}' &&
      '${a['content'] ?? ''}' == '${b['content'] ?? ''}';

  /// Bewaart hoe de notitie was voordat hij wijzigt. Tijdens het typen
  /// hooguit eens per tien minuten; een wijziging van buiten altijd.
  Future<void> _keepVersion(String id, Map? next, {required bool remote}) async {
    final old = _notes.get(id);
    if (old is! Map || next == null || _sameText(old, next)) return;
    if ('${old['title'] ?? ''}${old['text'] ?? ''}'.trim().isEmpty) return;
    final box = await _versionBox();
    final list = [...((await box.get(id)) as List? ?? const [])];
    final last = list.isEmpty ? null : list.first as Map;
    if (last != null) {
      if (_sameText(last, old)) return;
      final at = _date(last['at']);
      if (!remote &&
          last['remote'] != true &&
          at != null &&
          DateTime.now().difference(at) < const Duration(minutes: 10)) {
        return;
      }
    }
    list.insert(0, {
      'at': DateTime.now().toIso8601String(),
      'remote': remote,
      'title': old['title'],
      'text': old['text'],
      'content': old['content'],
    });
    await box.put(id, list.take(_maxVersions).toList());
  }

  /// Huidige inhoud nu als versie bewaren (vóór terugzetten).
  Future<void> keepVersionNow(String id) =>
      _keepVersion(id, const {}, remote: true);

  /// Nieuwste eerst.
  Future<List<NoteVersion>> versionsOf(String id) async {
    final l = (await (await _versionBox()).get(id)) as List? ?? const [];
    return [
      for (final m in l)
        if (m is Map)
          NoteVersion(
              _date(m['at']) ?? _unknown,
              m['remote'] == true,
              '${m['title'] ?? ''}',
              '${m['text'] ?? ''}',
              m['content'] as String?)
    ];
  }

  bool hasMedia(String kind, String id) => _blobs.containsKey('$kind|$id');

  /// Laatst bekeken foto's, zodat bladeren en scrollen vlot blijft.
  final _recent = LinkedHashMap<String, Uint8List>();
  int _recentSize = 0;
  static const _recentMax = 40 * 1024 * 1024;

  Uint8List? cachedMedia(String kind, String id) {
    final key = '$kind|$id', b = _recent.remove(key);
    if (b != null) _recent[key] = b; // weer vooraan
    return b;
  }

  void _forgetMedia(String key) =>
      _recentSize -= _recent.remove(key)?.length ?? 0;

  Future<Uint8List?> mediaBytes(String kind, String id) async {
    final hit = cachedMedia(kind, id);
    if (hit != null) return hit;
    await ensureMedia();
    final key = '$kind|$id', b = await _blobs.get(key);
    if (b is! Uint8List) return null;
    _forgetMedia(key);
    _recent[key] = b;
    _recentSize += b.length;
    while (_recentSize > _recentMax && _recent.length > 1) {
      _forgetMedia(_recent.keys.first);
    }
    return b;
  }

  Future<void> _putMedia(
      String kind, String id, Map<String, dynamic> m, Uint8List bytes) async {
    _forgetMedia('$kind|$id');
    // Eerst het bestand: een gegeven zonder bestand is erger dan andersom.
    await _blobs.put('$kind|$id', bytes);
    await _put(kind, id, m);
  }

  Future<Box> _openBox(String name) {
    // Op het web delen EventFriend en NoteFriend hetzelfde domein (en dus
    // dezelfde browseropslag). NoteFriend krijgt daar eigen databases.
    return Hive.openBox(isNoteFriend && kIsWeb ? 'nf_$name' : name);
  }

  Future<void> _init(bool media, String? path) async {
    path == null ? await Hive.initFlutter() : Hive.init(path);
    _cals = await _openBox('calendars');
    _jobs = await _openBox('jobs');
    _notes = await _openBox('notes');
    _hours = await _openBox('hours');
    _calc = await _openBox('calc');
    _sync = await _openBox('sync');
    _apps = await _openBox('apps');
    _meta = await _openBox('jobmeta');
    _receiptIndex = null;
    _prefs = await _openBox('prefs');
    if (media) await ensureMedia();
    await _repairHours();
    // Oudere versies bewaarden de pincode leesbaar.
    final old = _sync.get('privatePin');
    if (old is String && !hasPin) await setPin(old);
    // Bewaarde klussen die een oudere versie wel ophaalde, maar niet kende.
    for (final k in prefKeys(keptPrefix)) {
      await _showKept(pref(k));
    }
  }

  /// Een oudere app-versie zette onbekende soorten (zoals 'jobmeta') bij de
  /// uren. Die worden opgeruimd en daarna wordt alles opnieuw opgehaald.
  Future<void> _repairHours() async {
    final bad = _hours.keys.where((k) {
      final v = _hours.get(k);
      return v is! Map || v['start'] == null;
    }).toList();
    if (bad.isEmpty) return;
    await _hours.deleteAll(bad);
    await _sync.delete('lastPull');
  }

  /// Gegevens die niet te lezen zijn (overgeslagen, niet verwijderd).
  final unreadable = <String>{};

  T? _read<T>(
      Box box, dynamic key, dynamic v, T Function(Map<String, dynamic>) f) {
    final name = '${box.name}|$key';
    try {
      final m = _m(v);
      m['id'] = key;
      if (identical(box, _jobs)) {
        m['key'] = key;
        m['calId'] ??= '$key'.split('|').first;
      }
      final r = f(m);
      unreadable.remove(name);
      return r;
    } catch (e) {
      if (unreadable.add(name)) debugPrint('Onleesbaar gegeven $name: $e');
      return null;
    }
  }

  List<T> _all<T>(Box box, T Function(Map<String, dynamic>) f) => [
        for (final k in box.keys)
          if (_read(box, k, box.get(k), f) case final T r) r
      ];

  // ---------- Instellingen (gesynchroniseerd) ----------
  dynamic pref(String key, [dynamic def]) {
    final v = _prefs.get(key);
    return v is Map ? v['v'] ?? def : def;
  }

  Future<void> setPref(String key, dynamic value) =>
      _put('setting', key, {'v': value});

  Future<void> removePref(String key) => _del('setting', key);

  /// Namen van instellingen die zo beginnen.
  List<String> prefKeys(String prefix) =>
      [for (final k in _prefs.keys) if ('$k'.startsWith(prefix)) '$k'];

  String get homeAddress => '${pref('home', '')}';

  /// Minuten vóór de start van een klus voor de calltime-herinnering (0 = uit).
  int get reminderMinutes => _num(pref('reminder', 0)).toInt();

  // ---------- Laatst gebruikte invoer van calculators ----------
  Map<String, String> calcInputs(String id) {
    final v = _calc.get(id);
    return v == null ? {} : Map<String, String>.from(v as Map);
  }

  Future<void> saveCalcInputs(String id, Map<String, String> v) =>
      _calc.put(id, v);

  // ---------- Kalenders ----------
  List<CalendarSource> get calendars =>
      _all(_cals, CalendarSource.fromMap)
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  CalendarSource? calendar(String id) {
    final v = _cals.get(id);
    return v == null ? null : _read(_cals, id, v, CalendarSource.fromMap);
  }

  Future<CalendarSource> addCalendar(String name, String url,
      {bool personal = false, AgendaShow? show}) async {
    show ??= rememberedShow(url) ?? AgendaShow.timed;
    // Dezelfde link als een agenda die eerder is verwijderd: weer diezelfde
    // agenda. Uren, notities en kosten horen dan vanzelf weer bij de klussen.
    final known = (_sync.get('oldCalendars') as Map?)?[_linkMark(url)];
    final c = CalendarSource(
        id: known is String && !_cals.containsKey(known) ? known : newId(),
        name: name,
        url: normalizeCalendarUrl(url),
        personal: personal);
    if (personal) await setAgendaShow(c.id, show);
    await _put('calendar', c.id, c.toMap());
    if (_prefs.containsKey('$_clientPrefix${c.id}')) await _keepClient(c);
    await syncCalendar(c);
    return c;
  }

  // Een instelling en geen veld van de agenda: de assistent leest de agenda's.
  static const _showPrefix = 'toon_';

  /// Zonder keuze komt alles op Vandaag, zoals vóór deze instelling.
  AgendaShow agendaShow(String calId) =>
      AgendaShow.of(pref('$_showPrefix$calId')) ?? AgendaShow.all;

  Future<void> setAgendaShow(String calId, AgendaShow v) async {
    if (pref('$_showPrefix$calId') != v.id) {
      await setPref('$_showPrefix$calId', v.id);
    }
  }

  /// De keuze van een eerder verwijderde persoonlijke agenda met deze link.
  AgendaShow? rememberedShow(String url) {
    final id = (_sync.get('oldCalendars') as Map?)?[_linkMark(url)];
    if (id is! String || _cals.containsKey(id)) return null;
    return AgendaShow.of((_sync.get('oldShow') as Map?)?[id]);
  }

  Future<void> updateCalendar(CalendarSource c) async {
    c.url = normalizeCalendarUrl(c.url);
    // Andere agenda achter deze naam: verschillen zijn dan geen wijzigingen.
    if (calendar(c.id)?.url != c.url) await _sync.delete('watch_${c.id}');
    await _put('calendar', c.id, c.toMap());
    if (_prefs.containsKey('$_clientPrefix${c.id}')) await _keepClient(c);
  }

  /// De link zelf geeft toegang tot de agenda en wordt daarom niet bewaard.
  static String _linkMark(String url) =>
      '${sha256.convert(utf8.encode(normalizeCalendarUrl(url)))}';

  /// Alleen op dit apparaat: welke link bij een verwijderde agenda hoorde.
  Future<void> _rememberCalendar(String id) async {
    final c = calendar(id);
    if (c == null) return;
    await _sync.put('oldCalendars',
        {...?(_sync.get('oldCalendars') as Map?), _linkMark(c.url): id});
    await _sync.put('oldShow', {
      ...?(_sync.get('oldShow') as Map?),
      id: c.personal ? agendaShow(id).id : null,
    });
  }

  Future<void> removeCalendar(String id) async {
    await _rememberCalendar(id);
    final c = calendar(id);
    if (c != null) {
      await _keepPast(c, all: true);
      if (c.personal) {
        await _dropKept(_keysOf(id).where((k) => _kept(k) != null));
      } else if (_keysOf(id).any((k) => _kept(k) != null)) {
        await _keepClient(c);
      }
    }
    await _del('calendar', id);
    await _sync.delete('watch_$id');
    await _saveChanges(jobChanges.where((c) => c.calId != id));
    await _forgetJobs(id);
    notifyListeners();
  }

  List<String> _keysOf(String calId) => [
        for (final k in _jobs.keys)
          if (_m(_jobs.get(k))['calId'] == calId) '$k'
      ];

  /// De agenda is weg: alleen afgelopen klussen die bewaard zijn blijven.
  Future<void> _forgetJobs(String calId) => _jobs.deleteAll([
        for (final k in _keysOf(calId))
          if (_kept(k) == null || !_isPast(_jobs.get(k))) k
      ]);

  // ---------- Afgelopen klussen bewaren in het account ----------
  // Klussen uit een agenda staan alleen op het apparaat. Is een klus voorbij,
  // dan gaat er een kopie mee als instelling, zodat de database en de gewone
  // klussen (die de assistent leest) hetzelfde blijven:
  //   klus_<kenmerk van de sleutel>: de klus zoals hij in de lijst staat
  //   klant_<agenda>: de naam, voor als de agenda later wordt verwijderd
  static const keptPrefix = 'klus_', _clientPrefix = 'klant_';

  static bool isKept(String settingId) =>
      settingId.startsWith(keptPrefix) || settingId.startsWith(_clientPrefix);

  static String keptId(String jobKey) => '$keptPrefix'
      '${sha256.convert(utf8.encode(jobKey)).toString().substring(0, 24)}';

  Map? _kept(String jobKey) => switch (pref(keptId(jobKey))) {
        final Map m => m,
        _ => null,
      };

  static bool _isPast(Object? job) =>
      job is Map &&
      !(_date(job['end'] ?? job['start'])?.isAfter(DateTime.now()) ?? true);

  Future<void> _keepClient(CalendarSource c) async {
    final id = '$_clientPrefix${c.id}';
    if (pref(id) != c.name) await setPref(id, c.name);
  }

  /// Zet een bewaarde klus in de lijst als hij daar nog niet in staat.
  Future<void> _showKept(Object? v) async {
    if (isNoteFriend || v is! Map || !_isPast(v)) return;
    final key = v['key'], cal = v['calId'];
    if (key is! String || cal is! String || _jobs.containsKey(key)) return;
    if (_date(v['start']) == null || calendar(cal)?.personal == true) return;
    await _jobs.put(key, Map<String, dynamic>.from(v));
  }

  /// Afgelopen klussen van opdrachtgevers die niet in het account staan:
  /// [unsent] wacht nog op verzenden, [unkept] is (nog) niet bewaard, zoals
  /// een klus die misschien is vervallen.
  ({int unsent, int unkept}) get pastOnlyHere {
    var unsent = 0, unkept = 0;
    if (isNoteFriend) return (unsent: 0, unkept: 0);
    final waiting = dirty, now = DateTime.now();
    for (final j in billableJobs) {
      if (j.isManual || j.end.isAfter(now)) continue;
      if (_kept(j.key) == null) {
        unkept++;
      } else if (waiting.containsKey('setting|${keptId(j.key)}')) {
        unsent++;
      }
    }
    return (unsent: unsent, unkept: unkept);
  }

  Set<String> _syncSet(String key) =>
      {...?(_sync.get(key) as List?)?.cast<String>()};

  /// Bewaart afgelopen klussen van [c]. [feed]: wat er nu in de agenda staat,
  /// vóórdat het in de lijst komt; null als de agenda niet is opgehaald.
  ///
  /// Schrijft alleen als een klus nog niet bewaard is, of als de agenda zelf
  /// iets anders stuurt dan dit apparaat al had. Zo kunnen twee apparaten
  /// elkaar nooit blijven overschrijven. [all]: ook twijfelgevallen.
  Future<void> _keepPast(CalendarSource c,
      {Map<String, dynamic>? feed, bool all = false}) async {
    if (isNoteFriend || c.personal) return;
    final fresh = <String, dynamic>{}; // nog niet bewaard
    final changed = <String, dynamic>{};
    final dropped = _syncSet('droppedJobs');
    for (final MapEntry(:key, :value) in (feed ?? const {}).entries) {
      final old = _kept(key);
      if (old == null) {
        if (_isPast(value)) {
          // Eerder vervallen en nu toch doorgegaan: dat is wel een wijziging.
          (dropped.contains(keptId(key)) ? changed : fresh)[key] = value;
        }
      } else if (!sameJson(old, value) && !sameJson(_jobs.get(key), value)) {
        changed[key] = value;
      }
    }
    // Wat niet meer in de agenda staat. Een klus die vervalt terwijl dit
    // apparaat lang niet heeft opgehaald, lijkt daarna op een afgelopen klus.
    // Die telt alleen als hij vlak voor of na het begin nog in de agenda stond,
    // of als er iets bij hoort.
    final seen = c.lastSync, unsure = _syncSet('unsureJobs');
    final had = unsure.length;
    Set<String>? used;
    final back = <String, dynamic>{};
    for (final k in _keysOf(c.id)) {
      if (feed?.containsKey(k) ?? false) continue;
      final m = _jobs.get(k);
      if (!_isPast(m)) continue;
      final old = _kept(k);
      if (old != null) {
        if (_isPast(old) && !sameJson(old, m)) back[k] = old;
        continue;
      }
      final start = _date(_m(m)['start']), end = _date(_m(m)['end']) ?? start;
      if (start == null) continue;
      if (seen != null &&
          end!.isAfter(seen) &&
          start.subtract(const Duration(days: 1)).isAfter(seen)) {
        if (feed != null) unsure.add(k);
        if (!all && !(used ??= _usedJobKeys()).contains(k)) continue;
      } else if (!all &&
          unsure.contains(k) &&
          !(used ??= _usedJobKeys()).contains(k)) {
        continue;
      }
      fresh[k] = m;
    }
    if (unsure.length != had) await _sync.put('unsureJobs', unsure.toList());
    if (back.isNotEmpty) await _jobs.putAll(back);
    if (changed.isNotEmpty) {
      await _putPrefs({
        for (final e in changed.entries) keptId(e.key): {'v': e.value}
      }, DateTime.now().toUtc().toIso8601String());
      dropped.removeAll(changed.keys.map(keptId));
      await _sync.put('droppedJobs', dropped.toList());
    }
    if (fresh.isNotEmpty) {
      // Staat hij al in het account, dan gaat die versie voor.
      await _putPrefs({
        for (final e in fresh.entries) keptId(e.key): {'v': e.value},
        if (!_prefs.containsKey('$_clientPrefix${c.id}'))
          '$_clientPrefix${c.id}': {'v': c.name},
      }, oldStamp);
    }
  }

  /// Veel instellingen in één keer, zodat honderden klussen vlot gaan.
  Future<void> _putPrefs(Map<String, Map<String, dynamic>?> all, String stamp) async {
    final d = dirty, b = _bases;
    for (final id in all.keys) {
      final key = 'setting|$id';
      if (stamp != oldStamp && (d[key] == null || d[key] == oldStamp)) {
        b[key] = {'d': localRecord('setting', id)};
      }
      d[key] = stamp;
    }
    await Future.wait([
      _sync.putAll({'dirty': d, 'base': b}),
      _prefs.putAll({
        for (final e in all.entries)
          if (e.value != null) e.key: e.value
      }),
      _prefs.deleteAll([
        for (final e in all.entries)
          if (e.value == null) e.key
      ]),
    ]);
    notifyListeners();
    onLocalChange?.call();
  }

  /// Vervallen of vervangen: de kopie kan weg, op alle apparaten.
  Future<void> _dropKept(Iterable<String> jobKeys) async {
    final ids = [
      for (final k in jobKeys)
        if (_kept(k) != null) keptId(k)
    ];
    if (ids.isEmpty) return;
    await _sync.put(
        'droppedJobs', {..._syncSet('droppedJobs'), ...ids}.toList());
    await _putPrefs({for (final id in ids) id: null},
        DateTime.now().toUtc().toIso8601String());
  }

  /// Alle agenda's ophalen. Met [olderThan] alleen agenda's die langer dan
  /// die tijd niet zijn opgehaald (automatisch bijwerken).
  Future<void> syncAll({Duration? olderThan}) async {
    if (syncing) return;
    final limit =
        olderThan == null ? null : DateTime.now().subtract(olderThan);
    final todo = calendars
        .where((c) =>
            c.enabled && (limit == null || !(c.lastSync?.isAfter(limit) ?? false)))
        .toList();
    for (final c in calendars.where((c) => !c.enabled)) {
      await _keepPast(c);
    }
    if (todo.isEmpty) return;
    syncing = true;
    notifyListeners();
    try {
      for (final c in todo) {
        if (closed) return;
        await syncCalendar(c, notify: false);
      }
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<void> syncCalendar(CalendarSource c, {bool notify = true}) async {
    try {
      String body;
      if (kIsWeb) {
        final f = remoteIcalFetch;
        if (f == null) {
          throw Exception('Koppel je database of log in (tandwiel, dan Account en gegevens) om agenda\'s in de browser op te halen.');
        }
        body = await f(c.url).timeout(const Duration(seconds: 30));
      } else {
        final res = await http
            .get(Uri.parse(c.url))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) {
          throw Exception('Server gaf status ${res.statusCode}');
        }
        // Zonder opgegeven tekenset leest http als Latin-1; agenda's zijn UTF-8.
        try {
          body = utf8.decode(res.bodyBytes);
        } on FormatException {
          body = res.body;
        }
      }
      if (!body.contains('BEGIN:VCALENDAR')) {
        throw Exception('Dit lijkt geen iCal-agenda te zijn');
      }
      if (!body.contains('END:VCALENDAR')) {
        throw Exception('De agenda kwam maar half binnen');
      }
      if (closed) return;
      final events = parseIcal(body);
      // Afgelopen klussen die uit de feed verdwijnen (Rentman toont vaak
      // maar een beperkte periode) blijven bewaard voor je administratie.
      final now = DateTime.now();
      final entries = <String, dynamic>{};
      final (renamed, replaced) = _sameJobs(c, events);
      for (final e in events) {
        final key = renamed[e.uid] ?? '${c.id}|${e.uid}';
        entries[key] = Job(
          key: key,
          calId: c.id,
          title: e.title,
          location: e.location,
          description: e.description,
          start: e.start,
          end: e.end,
        ).toMap();
      }
      final gone = _jobs.keys.where((k) {
        if (entries.containsKey(k)) return false;
        final m = _m(_jobs.get(k));
        return m['calId'] == c.id && !(_date(m['end'])?.isBefore(now) ?? true);
      }).toList();
      // Agenda intussen verwijderd: niets terugzetten.
      if (!_cals.containsKey(c.id)) return;
      if (events.isNotEmpty) await _keepPast(c, feed: entries);
      if (closed || !_cals.containsKey(c.id)) return;
      // Eerst toevoegen, dan pas opruimen: nooit een moment zonder klussen.
      final before = {
        for (final k in [...entries.keys, ...gone])
          if (!replaced.contains(k))
            if (job(k) case final Job j) k as String: j
      };
      await _jobs.putAll(entries);
      if (closed) return;
      c.lastSync = DateTime.now();
      if (await _suddenlyEmpty(c.id, events.isEmpty && gone.isNotEmpty)) {
        c.error = 'Deze agenda is ineens leeg. Je komende klussen blijven een '
            'dag staan, voor het geval het een storing is.';
      } else {
        if (closed) return;
        await _dropKept({...gone.cast<String>(), ...replaced});
        await _jobs.deleteAll({...gone, ...replaced});
        c.error = null;
        if (closed) return;
        await _noteChanges(c, before, gone.cast<String>().toSet());
      }
    } catch (e) {
      c.error = 'Ophalen mislukt: ${e.toString().replaceFirst('Exception: ', '')}';
      if (!closed && _cals.containsKey(c.id)) await _keepPast(c);
    }
    // Alleen de ophaalstatus bijwerken: de agenda kan intussen zijn gewijzigd.
    final cur = closed ? null : calendar(c.id);
    if (cur == null) return;
    cur
      ..lastSync = c.lastSync
      ..error = c.error;
    await _cals.put(c.id, cur.toMap());
    if (notify) notifyListeners();
  }

  /// Een andere link kan dezelfde klussen onder een ander nummer sturen. Een
  /// klus met dezelfde titel en tijden, waarvan het oude nummer niet meer in
  /// de agenda staat, is dezelfde klus. Hoort er iets bij (uren, notities,
  /// kosten), dan houdt hij zijn oude sleutel: `$1`, van nummer naar sleutel.
  /// Anders vervangt de nieuwe de oude: `$2`, sleutels die weg kunnen.
  ///
  /// Geldt ook voor bewaarde klussen van een verwijderde agenda: wie die
  /// opnieuw toevoegt, krijgt ze niet dubbel.
  (Map<String, String>, Set<String>) _sameJobs(
      CalendarSource c, List<IcalEvent> events) {
    final calId = c.id;
    String mark(String title, DateTime start, DateTime end) =>
        '${start.millisecondsSinceEpoch}|${end.millisecondsSinceEpoch}|$title';
    final feed = {for (final e in events) '$calId|${e.uid}'};
    final missing = <String, List<String>>{};
    for (final j in jobs) {
      final left =
          !c.personal && !j.isManual && !_cals.containsKey(j.calId);
      if (j.calId != calId && !left || feed.contains(j.key)) continue;
      missing.putIfAbsent(mark(j.title, j.start, j.end), () => []).add(j.key);
    }
    final renamed = <String, String>{}, replaced = <String>{};
    if (missing.isEmpty) return (renamed, replaced);
    final used = _usedJobKeys();
    for (final e in events) {
      final old = missing[mark(e.title, e.start, e.end)];
      if (old == null || old.isEmpty) continue;
      final key = old.firstWhere(used.contains, orElse: () => old.first);
      if (!used.contains(key)) {
        replaced.add(key);
      } else if (!used.contains('$calId|${e.uid}')) {
        renamed[e.uid] = key;
        // Stond hij er al onder zijn nieuwe nummer, dan was hij dubbel.
        if (_jobs.containsKey('$calId|${e.uid}')) {
          replaced.add('$calId|${e.uid}');
        }
      } else {
        continue; // bij allebei hoort iets: allebei houden
      }
      old.remove(key);
    }
    return (renamed, replaced);
  }

  /// Klussen waar iets bij hoort.
  Set<String> _usedJobKeys() => {
        for (final k in _meta.keys) '$k',
        for (final b in [_meta, _hours, _notes, _photos, _docs])
          for (final v in b.values)
            if (v is Map && v['jobKey'] != null) '${v['jobKey']}',
        for (final k in prefKeys('km0_')) k.substring(4),
      };

  /// Een volledig lege agenda terwijl er nog klussen gepland stonden is
  /// meestal een storing. Pas als hij een dag leeg blijft, geloven we het.
  Future<bool> _suddenlyEmpty(String calId, bool empty) async {
    final key = 'emptySince_$calId';
    if (!empty) {
      if (_sync.containsKey(key)) await _sync.delete(key);
      return false;
    }
    final since = _date(_sync.get(key));
    if (since == null) {
      await _sync.put(key, DateTime.now().toIso8601String());
      return true;
    }
    return DateTime.now().difference(since) < const Duration(days: 1);
  }

  // ---------- Gevonden plekken (per apparaat, niet gesynchroniseerd) ----------
  static String _placeKey(String location) =>
      'place_${location.trim().toLowerCase()}';

  /// De plek op de kaart die bij deze locatietekst hoort, als die al eens is
  /// gevonden of gekozen.
  Place? placeFor(String location) =>
      Place.fromMap((_sync.get('places') as Map?)?[_placeKey(location)]);

  Future<void> setPlace(String location, Place p) => _sync.put('places',
      {...?(_sync.get('places') as Map?), _placeKey(location): p.toMap()});

  // ---------- Vertrektijd ----------
  /// Zelf aangezet: reistijd vanzelf opzoeken voor klussen die eraan komen.
  bool get autoTravel => pref('autoTravel', false) == true;

  /// Speling in minuten bovenop de reistijd.
  int get travelMargin => _num(pref('travelMargin', 15)).round();

  String _travelKey(Job j) {
    final a = placeFor(homeAddress), b = placeFor(j.location);
    return a == null || b == null
        ? ''
        : '${a.lat},${a.lon}>${b.lat},${b.lon}';
  }

  /// Zelf ingevulde reistijd is een instelling per locatie, en staat dus in je
  /// account. Thuisadres en locatie staan niet leesbaar in de naam. Wat is
  /// opgezocht blijft op dit apparaat, zodat het nooit iets kan overschrijven.
  String _ownTravelKey(Job j) {
    String plain(String s) => s.trim().toLowerCase().replaceAll(_spaces, ' ');
    final h = sha256
        .convert(utf8.encode('${plain(homeAddress)}>${plain(j.location)}'));
    return 'reistijd_${'$h'.substring(0, 24)}';
  }

  static final _spaces = RegExp(r'\s+');

  /// Reistijd naar een klus: zelf ingevuld gaat voor.
  Travel? travelFor(Job j) {
    if (j.location.trim().isEmpty) return null;
    final own = pref(_ownTravelKey(j));
    return own is num && own >= 0
        ? Travel(own.round(), foundTravelFor(j)?.km ?? 0, own: true)
        : foundTravelFor(j);
  }

  /// Alleen wat is opgezocht.
  Travel? foundTravelFor(Job j) {
    if (j.location.trim().isEmpty) return null;
    final v = (_sync.get('travel') as Map?)?[_travelKey(j)];
    return v is Map ? Travel(_num(v['min']).round(), _num(v['km'])) : null;
  }

  /// Zelf ingevulde reistijd (enkele reis) voor alle klussen op deze locatie.
  /// null = weer de opgezochte.
  Future<void> setOwnTravel(Job j, int? minutes) async {
    if (j.location.trim().isEmpty || homeAddress.trim().isEmpty) return;
    await _setOrRemove(_ownTravelKey(j), minutes);
  }

  /// Alleen als er iets verandert: dan hoeft er ook niets naar je account.
  Future<void> _setOrRemove(String key, Object? value) async {
    if (value != null) {
      if (pref(key) != value) await setPref(key, value);
    } else if (_prefs.containsKey(key)) {
      await removePref(key);
    }
  }

  /// Reistijd leeggemaakt: ook de opgezochte vergeten.
  Future<void> clearTravel(Job j) async {
    await setOwnTravel(j, null);
    await _sync.put('travel',
        {...?(_sync.get('travel') as Map?)}..remove(_travelKey(j)));
    notifyListeners();
  }

  Future<void> setTravel(Job j, Travel t) async {
    final key = _travelKey(j);
    if (key.isEmpty) return;
    await _sync.put('travel', {
      ...?(_sync.get('travel') as Map?),
      key: {'min': t.minutes, 'km': t.km}
    });
    notifyListeners();
  }

  // ---------- Kleur per opdrachtgever ----------
  static const clientColors = [
    0xFFEF9F27, 0xFF5B9BE6, 0xFF4CAF7A, 0xFFE57399, 0xFFB07CE8, 0xFF3DBFB8,
    0xFFE5654B, 0xFFD6C34A, //
  ];

  /// Zelf gekozen kleur, anders op volgorde van toevoegen.
  int calendarColor(String calId) {
    final own = pref('color_$calId');
    if (own is num) return own.toInt();
    final ids = _cals.keys.map((k) => '$k').toList()..sort();
    final i = ids.indexOf(calId);
    return clientColors[(i < 0 ? 0 : i) % clientColors.length];
  }

  Future<void> setCalendarColor(String calId, int color) =>
      setPref('color_$calId', color);

  int clientColor(Job j) => j.isManual
      ? 0xFFB8B6AF
      : isPersonal(j)
          ? 0xFF8A8984
          : calendarColor(j.calId);

  /// Webversie: zelf gekozen om zonder account verder te gaan.
  bool get skipLogin => _sync.get('skipLogin') == true;
  Future<void> setSkipLogin(bool v) async {
    await _sync.put('skipLogin', v);
    notifyListeners();
  }

  /// Eigen database van de gebruiker (per apparaat). null = standaard.
  DatabaseLink? get database => DatabaseLink.fromMap(_sync.get('database'));

  /// Andere database: wat de vorige server kende telt niet meer. Wijzigingen
  /// die nog klaarstonden blijven klaarstaan.
  Future<void> setDatabase(DatabaseLink? link) async {
    await _sync.putAll({
      'database': link?.toMap(),
      'lastPull': null,
      'lastSyncTime': null,
      'base': <String, dynamic>{},
    });
    notifyListeners();
  }

  /// Nog nooit gebruikt op dit apparaat: geen agenda's, klussen, notities of
  /// uren.
  bool get isUnused =>
      _cals.isEmpty && _jobs.isEmpty && _notes.isEmpty && _hours.isEmpty;

  // ---------- Wijzigingen in Rentman (per apparaat) ----------
  /// Nog niet als gezien gemarkeerd, de eerstkomende klus eerst.
  List<JobChange> get jobChanges {
    final out = <JobChange>[];
    for (final m in (_sync.get('jobChanges') as List?) ?? const []) {
      try {
        final c = JobChange.fromMap(m as Map);
        if (c.until.isAfter(DateTime.now())) out.add(c);
      } catch (_) {}
    }
    return out..sort((a, b) => (a.to ?? a.from).start.compareTo((b.to ?? b.from).start));
  }

  Future<void> _saveChanges(Iterable<JobChange> l) =>
      _sync.put('jobChanges', [for (final c in l) c.toMap()]);

  Future<void> dismissChanges([JobChange? one]) async {
    await _saveChanges(
        one == null ? const [] : jobChanges.where((c) => c.jobKey != one.jobKey));
    notifyListeners();
  }

  /// De melding op de telefoon is getoond.
  Future<void> markNotified(Iterable<JobChange> shown) {
    final keys = {for (final c in shown) c.jobKey};
    return _saveChanges([
      for (final c in jobChanges) keys.contains(c.jobKey) ? c.seen() : c
    ]);
  }

  bool get notifyChanges => (_sync.get('notifyChanges') as bool?) ?? true;
  Future<void> setNotifyChanges(bool v) async {
    await _sync.put('notifyChanges', v);
    notifyListeners();
  }

  // ---------- Dubbele boeking en rust (per apparaat, zie rest.dart) ----------
  Set<String> get acceptedClashes => _syncSet('clashOk');

  Future<void> acceptClashes(List<String> marks) async {
    // Alleen de laatste onthouden: oude klussen komen niet meer terug.
    final all = [...acceptedClashes.difference(marks.toSet()), ...marks];
    await _sync.put(
        'clashOk', all.sublist(all.length > 200 ? all.length - 200 : 0));
    notifyListeners();
  }

  /// Eén keer om toestemming voor meldingen gevraagd?
  bool get askedPermission => _sync.get('askedPermission') == true;
  Future<void> setAskedPermission() => _sync.put('askedPermission', true);

  /// Vergelijkt de klussen van vóór en na het ophalen. Alleen klussen die nog
  /// moeten komen, en niet bij de eerste keer ophalen.
  Future<void> _noteChanges(
      CalendarSource c, Map<String, Job> before, Set<String> gone) async {
    final watch = 'watch_${c.id}';
    if (_sync.get(watch) != true) {
      await _sync.put(watch, true);
      return;
    }
    final now = DateTime.now();
    var open = jobChanges;
    final had = open.length;
    var found = false;
    final fresh = [
      for (final k in _jobs.keys)
        if (!before.containsKey(k) && '$k'.startsWith('${c.id}|'))
          if (job(k as String) case final Job j) j
    ];
    for (final old in before.values) {
      if (old.end.isBefore(now)) continue;
      Job? cur;
      if (gone.contains(old.key)) {
        // Soms krijgt dezelfde klus een nieuw nummer.
        cur = fresh
            .where((j) =>
                j.title == old.title &&
                j.start.difference(old.start).abs() < const Duration(days: 1))
            .firstOrNull;
      } else {
        cur = job(old.key);
        if (cur == null) continue;
      }
      if (cur != null && cur.snapshot.same(old.snapshot)) continue;
      if (cur != null && cur.start != old.start) {
        await _moveReminders(old.key, cur.start);
      }
      if (c.personal) continue;
      found = true;
      open = addChange(
          open,
          JobChange(
              jobKey: cur?.key ?? old.key,
              calId: c.id,
              title: cur?.title ?? old.title,
              from: old.snapshot,
              to: cur?.snapshot,
              at: now));
    }
    if (found || open.length != had) await _saveChanges(open);
  }

  // ---------- Herinneringen bij notities (gesynchroniseerd) ----------
  // Bewaard als gewone instelling, zodat de opbouw van een notitie (die ook
  // de assistent gebruikt) niet verandert. Waarde: tijdstip in UTC, met "|60"
  // erachter als het om 60 minuten vóór de klus gaat.
  static String _remKey(String noteId) => 'remind_$noteId';

  DateTime? reminderFor(String noteId) =>
      _date('${pref(_remKey(noteId), '')}'.split('|').first);

  /// Minuten vóór de klus, als de herinnering daaraan vastzit.
  int? reminderLead(String noteId) {
    final p = '${pref(_remKey(noteId), '')}'.split('|');
    return p.length > 1 ? int.tryParse(p[1]) : null;
  }

  Future<void> setReminder(String noteId, DateTime? at, {int? lead}) =>
      at == null
          ? _del('setting', _remKey(noteId))
          : setPref(_remKey(noteId),
              '${at.toUtc().toIso8601String()}${lead == null ? '' : '|$lead'}');

  /// Klus verschoven: herinneringen "een uur voor de klus" schuiven mee.
  Future<void> _moveReminders(String jobKey, DateTime start) async {
    for (final n in notes.where((n) => n.jobKey == jobKey)) {
      final lead = reminderLead(n.id);
      if (lead != null) {
        await setReminder(n.id, start.subtract(Duration(minutes: lead)),
            lead: lead);
      }
    }
  }

  // ---------- Nieuwe versie van de app ----------
  DateTime? get updateChecked => _date(_sync.get('updateChecked'));
  String? get updateVersion => _sync.get('updateVersion') as String?;
  String? get updateDismissed => _sync.get('updateDismissed') as String?;
  String? get updateNotified => _sync.get('updateNotified') as String?;

  Future<void> setUpdate(String? version) async {
    final changed = updateVersion != version;
    await _sync.putAll({
      'updateChecked': DateTime.now().toIso8601String(),
      'updateVersion': version,
    });
    if (changed) notifyListeners();
  }

  Future<void> dismissUpdate(String version) async {
    await _sync.put('updateDismissed', version);
    notifyListeners();
  }

  Future<void> setUpdateNotified(String version) =>
      _sync.put('updateNotified', version);

  int get lockVersion => (_sync.get('lockVersion') as int?) ?? 1;
  Future<void> setLockVersion(int v) => _sync.put('lockVersion', v);

  /// Herinneringen die dit apparaat heeft ingepland (voorkomt dubbele).
  Set<String> get plannedReminders =>
      {...((_sync.get('plannedReminders') as List?) ?? const []).cast<String>()};
  Future<void> setPlannedReminders(Set<String> v) =>
      _sync.put('plannedReminders', v.toList());

  // ---------- Klussen ----------
  /// Naam van de opdrachtgever (= naam van de agenda) of "Eigen klus".
  String clientName(Job j) =>
      j.isManual ? 'Eigen klus' : _calendarName(j.calId);

  /// Ook van een verwijderde agenda, zolang er klussen van bewaard zijn.
  String _calendarName(String id) =>
      calendar(id)?.name ?? '${pref('$_clientPrefix$id', 'Onbekend')}';

  List<Job> get jobs =>
      _all(_jobs, Job.fromMap)
        ..sort((a, b) => a.start.compareTo(b.start));

  /// Afspraak uit een persoonlijke agenda (niet factureren).
  bool isPersonal(Job j) =>
      !j.isManual && calendar(j.calId)?.personal == true;

  /// Klussen van opdrachtgevers (voor Factureren en het overzicht).
  List<Job> get billableJobs => jobs.where((j) => !isPersonal(j)).toList();

  /// Klus hoort bij een agenda die uit staat.
  bool isHidden(Job j) =>
      !j.isManual && calendar(j.calId)?.enabled == false;

  /// Klussen voor Komend en de kalender: zonder uitgezette agenda's.
  List<Job> get planningJobs => jobs.where((j) => !isHidden(j)).toList();

  /// Voor Vandaag, het startscherm, de widget, meldingen, vertrektijd en
  /// dubbele boeking: ook zonder wat je bij een persoonlijke agenda overslaat.
  List<Job> get dayJobs {
    final show = {
      for (final c in calendars)
        if (c.personal) c.id: agendaShow(c.id)
    };
    return planningJobs
        .where((j) => switch (j.isManual ? null : show[j.calId]) {
              null || AgendaShow.all => true,
              AgendaShow.timed => !isWholeDays(j.start, j.end),
              AgendaShow.none => false,
            })
        .toList();
  }

  Future<void> setCalendarEnabled(CalendarSource c, bool v) async {
    c.enabled = v;
    await _put('calendar', c.id, c.toMap());
    if (v) await syncCalendar(c);
  }

  Job? job(String? key) {
    if (key == null) return null;
    final v = _jobs.get(key);
    return v == null ? null : _read(_jobs, key, v, Job.fromMap);
  }

  List<Job> jobsOn(DateTime day) => _on(day, planningJobs);
  List<Job> dayJobsOn(DateTime day) => _on(day, dayJobs);

  static List<Job> _on(DateTime day, List<Job> jobs) {
    final s = DateTime(day.year, day.month, day.day);
    final e = DateTime(s.year, s.month, s.day + 1);
    return jobs
        .where((j) => j.start.isBefore(e) && j.end.isAfter(s))
        .toList();
  }

  // ---------- Facturatie, kilometers en onkosten ----------
  JobMeta meta(String jobKey) {
    final v = _meta.get(jobKey);
    return v == null
        ? JobMeta(id: jobKey)
        : _read(_meta, jobKey, v, JobMeta.fromMap) ?? JobMeta(id: jobKey);
  }

  Future<void> saveMeta(JobMeta m) => _put('jobmeta', m.id, m.toMap());

  // ---------- Bonnetjes (zie receipts.dart) ----------
  Map<String, List<Receipt>>? _receiptIndex;

  /// Bonnetjes bij een klus, oudste eerst.
  List<Receipt> receiptsFor(String jobKey) {
    final index = _receiptIndex ??= () {
      final m = <String, List<Receipt>>{};
      for (final k in _meta.keys) {
        if (!'$k'.startsWith(receiptPrefix)) continue;
        final r = _read(_meta, k, _meta.get(k), Receipt.fromMap);
        if (r != null) m.putIfAbsent(r.jobKey, () => []).add(r);
      }
      for (final l in m.values) {
        l.sort((a, b) => a.created.compareTo(b.created));
      }
      return m;
    }();
    return List.of(index[jobKey] ?? const <Receipt>[]);
  }

  JobCosts costsFor(String jobKey) =>
      JobCosts(meta(jobKey), receiptsFor(jobKey));

  /// Bewaart een bonnetje, met [photo] als er een nieuwe foto is.
  Future<void> saveReceipt(Receipt r, {Uint8List? photo}) async {
    if (photo != null) {
      final old = photosFor(r.id);
      await addPhoto(r.id, photo);
      for (final p in old) {
        await deletePhoto(p.id);
      }
    }
    await _put('jobmeta', r.id, r.toMap());
  }

  Future<void> deleteReceipt(Receipt r) async {
    await _del('jobmeta', r.id);
    for (final p in photosFor(r.id)) {
      await deletePhoto(p.id);
    }
  }

  bool isInvoiced(Job j) => meta(j.key).invoiced != null;

  Future<void> setInvoiced(Iterable<Job> jobs, bool invoiced) async {
    final t = DateTime.now();
    for (final j in jobs) {
      final m = meta(j.key);
      if ((m.invoiced != null) == invoiced) continue;
      m.invoiced = invoiced ? t : null;
      await saveMeta(m);
    }
  }

  /// Kilometers voor een klus. Wat bij de klus zelf staat telt; alleen als
  /// daar niets is ingevuld, tellen de kilometers bij de uren. Nooit allebei:
  /// dan stond dezelfde rit dubbel in het overzicht. Bewust 0 bij de klus gaat
  /// ook voor.
  double kmFor(Job j) {
    final own = meta(j.key).km;
    return own > 0 || zeroKm(j.key) ? own : hoursKmFor(j);
  }

  /// Bewust 0 kilometer ingevuld (bijvoorbeeld meegereden), in plaats van nog
  /// niets. Een instelling per klus; een getal bij de klus gaat altijd voor,
  /// ook als een oudere app dat invulde.
  bool zeroKm(String jobKey) =>
      pref('km0_$jobKey') == true && meta(jobKey).km == 0;

  Future<void> setZeroKm(String jobKey, bool zero) =>
      _setOrRemove('km0_$jobKey', zero ? true : null);

  double hoursKmFor(Job j) =>
      hours.where((h) => h.jobKey == j.key).fold(0.0, (s, h) => s + h.km);

  /// Afgelopen klussen die nog niet gefactureerd zijn.
  List<Job> get toProcess {
    final now = DateTime.now();
    return billableJobs
        .where((j) => !j.end.isAfter(now) && !isInvoiced(j))
        .toList();
  }

  /// Klussen van vandaag die nog bezig zijn of hooguit een uur geleden
  /// zijn afgelopen (daarna verdwijnen ze uit "Klus vandaag").
  List<Job> get todayJobs {
    final now = DateTime.now();
    return dayJobsOn(now)
        .where((j) => j.end.add(const Duration(hours: 1)).isAfter(now))
        .toList();
  }

  Future<void> saveManualJob(Job j) => _put('job', j.key, j.toMap());

  /// Bonnetjes zijn zonder hun klus nergens meer te zien; die gaan mee.
  Future<void> deleteJob(String key) async {
    for (final r in receiptsFor(key)) {
      await deleteReceipt(r);
    }
    await setZeroKm(key, false);
    await _del('job', key);
  }

  // ---------- Contacten per opdrachtgever ----------
  // Zelf bewaarde contacten staan als gewone instelling, per agenda.
  static String _contactKey(String calId) => 'contacts_$calId';

  List<SavedContact> savedContacts(String calId) {
    final v = pref(_contactKey(calId));
    return v is! List
        ? []
        : [
            for (final m in v)
              if (m is Map) SavedContact.fromMap(m)
          ];
  }

  Future<void> saveContacts(String calId, List<SavedContact> l) =>
      setPref(_contactKey(calId), [for (final c in l) c.toMap()]);

  /// Zelf bewaard, aangevuld met wat er in de klussen van deze opdrachtgever
  /// staat (nieuwste klus eerst).
  List<ClientContact> contactsOf(String calId) {
    final saved = savedContacts(calId);
    final out = [for (final c in saved) ClientContact(c, null, true)];
    final known = {for (final c in saved) phoneKey(c.phone)};
    for (final j in jobs.reversed.where((j) => j.calId == calId)) {
      for (final c in j.contacts) {
        if (!known.add(phoneKey(c.number))) continue;
        out.add(ClientContact(
            SavedContact(name: c.name, role: c.role, phone: c.number),
            j,
            false));
      }
    }
    return out;
  }

  // ---------- Notities ----------
  /// Alle notities behalve de prullenbak (archief telt wel mee).
  /// Vastgezet eerst, daarna handmatige volgorde.
  List<Note> get notes => _sortedNotes.where((n) => n.trashed == null).toList();

  List<Note> get trashedNotes =>
      _sortedNotes.where((n) => n.trashed != null).toList()
        ..sort((a, b) => b.trashed!.compareTo(a.trashed!));

  List<Note> get _sortedNotes =>
      _all(_notes, Note.fromMap)
        ..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return a.order.compareTo(b.order);
        });

  Note? note(String id) {
    final v = _notes.get(id);
    return v == null ? null : _read(_notes, id, v, Note.fromMap);
  }

  /// Bovenste plek in de handmatige volgorde.
  double get topOrder {
    final all = _sortedNotes;
    return all.isEmpty
        ? 0
        : all.map((x) => x.order).reduce((a, b) => a < b ? a : b) - 1;
  }

  /// Naar de prullenbak (7 dagen herstelbaar).
  Future<void> trashNote(Note n) async {
    n
      ..trashed = DateTime.now()
      ..pinned = false
      ..lockscreen = false
      ..widget = false;
    await saveNote(n, touch: false);
  }

  Future<void> restoreNote(Note note_) async {
    final n = note(note_.id) ?? note_;
    n.trashed = null;
    await saveNote(n, touch: false);
  }

  /// Definitief verwijderen, inclusief foto's in de notitie.
  Future<void> purgeNote(String id) async {
    for (final p in noteImages(id)) {
      await _del('photo', p.id);
    }
    if (reminderFor(id) != null) await setReminder(id, null);
    await (await _versionBox()).delete(id);
    await _del('note', id);
  }

  static const trashRetention = Duration(days: 7);

  Future<int> cleanupTrash() async {
    final limit = DateTime.now().subtract(trashRetention);
    final old = trashedNotes.where((n) => n.trashed!.isBefore(limit)).toList();
    for (final n in old) {
      await purgeNote(n.id);
    }
    return old.length;
  }

  Future<void> renameTag(String from, String to, {String space = 'all'}) async {
    final ss = space == 'all' ? spaces : [space];
    for (final s in ss) {
      final l = _extraTags(s);
      if (l.remove(from) && !l.contains(to)) l.add(to);
      await _sync.put(_tagKey(s), l);
    }
    for (final n in _sortedNotes
        .where((n) => ss.contains(n.space) && n.tags.contains(from))) {
      n.tags = {...n.tags.where((t) => t != from), to}.toList();
      await saveNote(n, touch: false);
    }
    notifyListeners();
  }

  /// Bewaart geïmporteerde notities (bestaande met dezelfde id worden bijgewerkt).
  Future<void> importNote(Note n, List<Uint8List> images) async {
    final had = noteImages(n.id).length;
    n.color ??= note(n.id)?.color;
    await _put('note', n.id, n.toMap());
    for (var i = had; i < images.length; i++) {
      final p = Photo(
          id: '${n.id}_img$i',
          jobKey: 'note:${n.id}',
          caption: '',
          created: n.created);
      await _putMedia('photo', p.id, p.toMap(), images[i]);
    }
  }

  /// Foto's in een losse notitie (opgeslagen als foto met sleutel note:<id>).
  List<Photo> noteImages(String noteId) => photosFor('note:$noteId');

  // ---------- Notitie-omgevingen (Werk / Privé) ----------
  /// 'jobs' bevat automatisch alle notities die aan een klus hangen.
  static const spaces = ['work', 'private', 'jobs'];

  /// Omgevingen waarin je zelf losse notities zet.
  static const looseSpaces = ['work', 'private'];

  String spaceName(String s) => pref('space_${s}_name',
      switch (s) { 'work' => 'Werk', 'private' => 'Privé', _ => 'Klussen' })
      as String;

  int spaceColor(String s) => (pref('space_${s}_color', switch (s) {
        'work' => 0xFFEF9F27,
        'private' => 0xFF5B9BE6,
        _ => 0xFF3DBFB8,
      }) as num)
          .toInt();

  /// Pincode voor Privé: alleen op dit apparaat, en alleen als afdruk. De
  /// cijfers zelf zijn nergens terug te lezen.
  bool get hasPin => _sync.get('pinHash') is String;

  static const _pinRounds = 20000;
  static String _hashPin(String pin, String salt) {
    var h = sha256.convert(utf8.encode('$salt|$pin')).bytes;
    final key = utf8.encode(salt);
    for (var i = 0; i < _pinRounds; i++) {
      h = sha256.convert([...h, ...key]).bytes;
    }
    return base64Encode(h);
  }

  Future<void> setPin(String? pin) async {
    // Andere of geen pincode: vinger of gezicht moet opnieuw worden aangezet.
    await _sync.deleteAll(['privatePin', 'pinFails', 'pinUntil', 'pinBio']);
    if (pin == null) {
      await _sync.deleteAll(['pinHash', 'pinSalt']);
    } else {
      final rnd = Random.secure();
      final salt =
          base64Encode([for (var i = 0; i < 16; i++) rnd.nextInt(256)]);
      await _sync.putAll({'pinSalt': salt, 'pinHash': _hashPin(pin, salt)});
    }
    // Hive bewaart oude waarden tot het bestand wordt opgeschoond. Meteen doen,
    // anders blijft een oudere, leesbare pincode als restje staan.
    await _sync.compact();
    notifyListeners();
  }

  /// Privé ook openen met vinger of gezicht. Alleen op dit apparaat.
  bool get bioUnlock => hasPin && _sync.get('pinBio') is String;

  /// Wordt bijgehouden of er een vinger of gezicht bij komt?
  bool get bioGuarded => _sync.get('pinBio') == 'guarded';

  Future<void> setBioUnlock(bool on, {bool guarded = false}) async {
    if (on && hasPin) {
      await _sync.put('pinBio', guarded ? 'guarded' : 'on');
    } else {
      await _sync.delete('pinBio');
    }
    notifyListeners();
  }

  /// Zo lang moet je nog wachten na te veel foute pogingen.
  Duration get pinWait {
    final until = _date(_sync.get('pinUntil'));
    final left = until?.difference(DateTime.now()) ?? Duration.zero;
    // Klok teruggezet: nooit langer dan een uur vast.
    return left.isNegative
        ? Duration.zero
        : left > const Duration(hours: 1)
            ? const Duration(hours: 1)
            : left;
  }

  /// Na vijf fouten een halve minuut wachten, daarna telkens dubbel zo lang.
  Future<bool> checkPin(String pin) async {
    if (pinWait > Duration.zero) return false;
    if (_hashPin(pin, '${_sync.get('pinSalt')}') == _sync.get('pinHash')) {
      await _sync.deleteAll(['pinFails', 'pinUntil']);
      return true;
    }
    final fails = ((_sync.get('pinFails') as int?) ?? 0) + 1;
    await _sync.put('pinFails', fails);
    if (fails >= 5) {
      final sec = min(3600, 30 * (1 << min(fails - 5, 7)));
      await _sync.put('pinUntil',
          DateTime.now().add(Duration(seconds: sec)).toIso8601String());
    }
    return false;
  }

  /// Laatst gekozen omgeving in Notities (lokaal): 'work', 'private' of 'all'.
  String get notesSpace => (_sync.get('notesSpace') as String?) ?? 'work';
  Future<void> setNotesSpace(String s) => _sync.put('notesSpace', s);

  /// Lokale weergavekeuze: raster (true) of lijst.
  bool get notesGrid => (_sync.get('notesGrid') as bool?) ?? true;
  Future<void> setNotesGrid(bool v) async {
    await _sync.put('notesGrid', v);
    notifyListeners();
  }

  String _tagKey(String space) =>
      space == 'work' ? 'extraTags' : 'extraTags_$space';

  List<String> _extraTags(String space) =>
      List<String>.from((_sync.get(_tagKey(space)) ?? const []) as List);

  /// Tags in een omgeving ('all' = beide), plus zelf aangemaakte lege tags.
  List<String> tagsIn(String space) {
    final ss = space == 'all' ? spaces : [space];
    return <String>{
      for (final n in notes.where((n) => ss.contains(n.space))) ...n.tags,
      for (final s in ss) ..._extraTags(s),
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<String> get allTags => tagsIn('all');

  Future<void> addTag(String tag, {String space = 'work'}) async {
    final l = _extraTags(space);
    if (!l.contains(tag)) {
      l.add(tag);
      await _sync.put(_tagKey(space), l);
      notifyListeners();
    }
  }

  Future<void> removeTag(String tag, {String space = 'all'}) async {
    final ss = space == 'all' ? spaces : [space];
    for (final s in ss) {
      await _sync.put(_tagKey(s), _extraTags(s)..remove(tag));
    }
    for (final n in _sortedNotes
        .where((n) => ss.contains(n.space) && n.tags.contains(tag))) {
      n.tags.remove(tag);
      await saveNote(n, touch: false);
    }
    notifyListeners();
  }

  /// Notitie hoort bij een klus die voorbij is.
  bool isPastJobNote(Note n) {
    final j = job(n.jobKey);
    return j != null && j.end.isBefore(DateTime.now());
  }

  List<Note> notesFor(String jobKey) =>
      notes.where((n) => n.jobKey == jobKey).toList()
        ..sort((a, b) => a.created.compareTo(b.created));

  Future<void> saveNote(Note n, {bool touch = true}) async {
    if (touch) n.updated = DateTime.now();
    await _put('note', n.id, n.toMap());
  }

  /// Vast nummer bij een tekst (FNV-1a): altijd hetzelfde, ook in de
  /// achtergrondtaak en in een volgende app-versie.
  static int stableId(String s) {
    // In twee helften, zodat het op het web niet afrondt.
    var hi = 0x811c, lo = 0x9dc5;
    for (final c in s.codeUnits) {
      lo ^= c;
      final l = lo * 0x0193;
      hi = (hi * 0x0193 + lo * 0x0100 + (l >> 16)) & 0xffff;
      lo = l & 0xffff;
    }
    return ((hi & 0x7fff) << 16) | lo;
  }

  /// Eerste open punten van een checklist, voor de knoppen onder een melding.
  static List<(int, String)> openItems(Note n, {int max = 3}) => [
        for (final l in linesOf(n.content)
            .where((l) => l.isUnchecked && l.plain.trim().isNotEmpty)
            .take(max))
          (stableId(l.plain.trim()), l.plain.trim())
      ];

  /// Vinkt het open punt met dit nummer af. Is de lijst intussen gewijzigd,
  /// dan wordt nooit een ander punt geraakt.
  Future<void> checkItem(String noteId, int item) async {
    final n = note(noteId), c = n?.content;
    if (n == null || c == null) return;
    final i = linesOf(c).indexWhere(
        (l) => l.isUnchecked && stableId(l.plain.trim()) == item);
    if (i < 0) return;
    n.content = setLineChecked(c, i, true);
    n.text = deltaToPlain(n.content);
    await saveNote(n);
  }

  /// Verplaatst naar de prullenbak.
  Future<void> deleteNote(String id) async {
    final n = note(id);
    if (n != null) await trashNote(n);
  }

  // ---------- Foto's ----------
  /// Foto's per klus/notitie, bewaard tot er een foto bijkomt of verdwijnt.
  /// Scheelt veel werk: kaartjes en de editor vragen dit bij elke
  /// schermverversing op (bijv. tijdens de toetsenbord-animatie).
  Map<String, List<Photo>>? _photoIndex;

  void _invalidatePhotos() => _photoIndex = null;

  List<Photo> photosFor(String jobKey) {
    final index = _photoIndex ??= () {
      final m = <String, List<Photo>>{};
      for (final p in _all(_photos, Photo.fromMap)) {
        m.putIfAbsent(p.jobKey, () => []).add(p);
      }
      for (final l in m.values) {
        l.sort((a, b) => a.created.compareTo(b.created));
      }
      return m;
    }();
    return List.of(index[jobKey] ?? const <Photo>[]);
  }

  Future<void> addPhoto(String jobKey, Uint8List bytes) async {
    final p = Photo(
        id: newId(),
        jobKey: jobKey,
        caption: '',
        created: DateTime.now());
    await _putMedia('photo', p.id, p.toMap(), bytes);
  }

  Future<void> savePhoto(Photo p) => _put('photo', p.id, p.toMap());

  Future<void> deletePhoto(String id) => _del('photo', id);

  // ---------- Documenten en links ----------
  List<Doc> get allDocs => _all(_docs, Doc.fromMap);

  List<Doc> docsFor(String jobKey) =>
      allDocs.where((d) => d.jobKey == jobKey).toList()
        ..sort((a, b) => a.created.compareTo(b.created));

  List<Doc> get libraryDocs => allDocs.where((d) => d.jobKey == null).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Future<void> addFile(String name, Uint8List bytes, {Job? job}) async {
    final d = Doc(
      id: newId(),
      type: 'file',
      name: name,
      mime: mimeFor(name),
      size: bytes.length,
      jobKey: job?.key,
      created: DateTime.now(),
      deleteAfter: job == null ? null : job.end.add(docRetention),
    );
    await _putMedia('doc', d.id, d.toMap(), bytes);
  }

  Future<void> addLink(String name, String url) async {
    var u = url.trim();
    if (!u.contains('://')) u = 'https://$u';
    final d = Doc(
        id: newId(), type: 'link', name: name, url: u, created: DateTime.now());
    await _put('doc', d.id, d.toMap());
  }

  Future<void> saveDoc(Doc d) => _put('doc', d.id, d.toMap());

  Future<void> deleteDoc(String id) => _del('doc', id);

  /// Callsheets 30 dagen na de klus automatisch verwijderen.
  Future<int> cleanupExpiredDocs() async {
    final now = DateTime.now();
    final expired = allDocs
        .where((d) => d.deleteAfter != null && d.deleteAfter!.isBefore(now))
        .toList();
    for (final d in expired) {
      await _del('doc', d.id);
    }
    return expired.length;
  }

  // ---------- Tabs en dashboard (per apparaat, niet gesynchroniseerd) ----------
  static const allTabs = ['today', 'jobs', 'hours', 'notes', 'tools'];

  List<String> get enabledTabs {
    final v = _sync.get('tabs');
    final l = v == null
        ? List.of(allTabs)
        // Dashboard en Vandaag zijn samengevoegd.
        : allTabs
            .where((t) =>
                v is List &&
                (v.contains(t) || (t == 'today' && v.contains('dashboard'))))
            .toList();
    return l.isEmpty ? ['today'] : l;
  }

  Future<void> setTabEnabled(String tab, bool on) async {
    final cur = enabledTabs.toSet();
    on ? cur.add(tab) : cur.remove(tab);
    if (cur.isEmpty) return; // minstens één tab
    await _sync.put('tabs', allTabs.where(cur.contains).toList());
    notifyListeners();
  }

  /// Blokken op het dashboard: [{type, wide, ref}]. null = standaardindeling.
  List<Map<String, dynamic>>? get dashboard {
    final v = _sync.get('dashboard');
    return v == null
        ? null
        : [for (final m in v as List) Map<String, dynamic>.from(m as Map)];
  }

  Future<void> setDashboard(List<Map<String, dynamic>> items) async {
    await _sync.put('dashboard', items);
    notifyListeners();
  }

  List<AppTile> get allApps =>
      _all(_apps, AppTile.fromMap)
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  // ---------- App- en link-tegels (Tools) ----------
  List<AppTile> appsIn(String section) => _all(_apps, AppTile.fromMap)
      .where((a) => a.section == section)
      .toList()
    ..sort((a, b) => a.order.compareTo(b.order));

  Future<void> saveApp(AppTile a) => _put('app', a.id, a.toMap());

  Future<void> deleteApp(String id) => _del('app', id);

  // ---------- Uren ----------
  List<TimeEntry> get hours =>
      _all(_hours, TimeEntry.fromMap)
        ..sort((a, b) => b.start.compareTo(a.start));

  TimeEntry? get running {
    for (final h in hours) {
      if (h.running) return h;
    }
    return null;
  }

  /// Andere uren die met [t] samenvallen.
  List<TimeEntry> overlapping(TimeEntry t) => hours
      .where((h) =>
          h.id != t.id &&
          h.start.isBefore(t.end ?? DateTime.now()) &&
          (h.end ?? DateTime.now()).isAfter(t.start))
      .toList();

  Future<void> clockIn({Job? job}) async {
    if (running != null) return;
    final t = TimeEntry(
        id: newId(),
        start: DateTime.now(),
        jobKey: job?.key,
        jobTitle: job?.title ?? '');
    await _put('hours', t.id, t.toMap());
  }

  Future<void> clockOut() async {
    final r = running;
    if (r == null) return;
    r.end = DateTime.now();
    await _put('hours', r.id, r.toMap());
  }

  Future<void> saveEntry(TimeEntry t) => _put('hours', t.id, t.toMap());

  Future<void> deleteEntry(String id) => _del('hours', id);

  // ---------- Synchronisatie (gebruikt door sync.dart) ----------
  static const kinds = [
    'calendar', 'job', 'note', 'photo', 'hours', 'doc', 'app', 'jobmeta',
    'setting'
  ];

  Box _box(String kind) => switch (kind) {
        'calendar' => _cals,
        'job' => _jobs,
        'note' => _notes,
        'photo' => _photos,
        'doc' => _docs,
        'app' => _apps,
        'jobmeta' => _meta,
        'setting' => _prefs,
        _ => _hours,
      };

  /// Openstaande lokale wijzigingen: "kind|id" -> tijdstip van wijzigen.
  Map<String, String> get dirty =>
      Map<String, String>.from((_sync.get('dirty') ?? {}) as Map);

  Future<void> _setDirty(Map<String, String> d) => _sync.put('dirty', d);

  /// Tijdstempel voor "stond al op dit apparaat bij het inloggen": geen echte
  /// wijziging, de server gaat voor.
  static const oldStamp = '1970-01-01T00:00:00.000Z';

  /// Staat er een echte, nog niet geüploade wijziging klaar?
  bool isEdited(String kind, String id) {
    final s = (_sync.get('dirty') as Map?)?['$kind|$id'];
    return s != null && s != oldStamp;
  }

  /// Zoals de server het gegeven kende vóór de eerste nog niet geüploade
  /// wijziging: {'d': gegeven of null}. Nodig om wijzigingen van twee kanten
  /// samen te voegen. null = onbekend.
  Map<String, dynamic>? baseOf(String key) {
    final v = _bases[key];
    return v == null ? null : _m(v);
  }

  Map get _bases => Map.of((_sync.get('base') ?? const {}) as Map);

  static bool _isMedia(String kind) => kind == 'photo' || kind == 'doc';

  /// Markeert een wijziging. Dit gebeurt altijd vóór of tegelijk met het
  /// opslaan zelf, zodat een wijziging nooit ongemerkt blijft liggen.
  Future<void> _markDirty(String kind, String id) {
    final key = '$kind|$id';
    final d = dirty;
    final updates = <String, dynamic>{};
    if (!_isMedia(kind) && (d[key] == null || d[key] == oldStamp)) {
      updates['base'] = _bases..[key] = {'d': localRecord(kind, id)};
    }
    updates['dirty'] = d..[key] = DateTime.now().toUtc().toIso8601String();
    return _sync.putAll(updates);
  }

  Future<void> _put(String kind, String id, Map<String, dynamic> m) async {
    // Zonder wachttijd ertussen: in het geheugen klopt alles meteen.
    final version =
        kind == 'note' ? _keepVersion(id, m, remote: false) : null;
    final marked = _markDirty(kind, id);
    final saved = _box(kind).put(id, m);
    if (kind == 'photo') _invalidatePhotos();
    if (kind == 'jobmeta') _receiptIndex = null;
    await Future.wait([marked, saved, if (version != null) version]);
    notifyListeners();
    onLocalChange?.call();
  }

  Future<void> _del(String kind, String id) async {
    final marked = _markDirty(kind, id);
    final saved = _box(kind).delete(id);
    if (kind == 'photo') _invalidatePhotos();
    if (kind == 'jobmeta') _receiptIndex = null;
    await Future.wait([marked, saved, _dropBlob(kind, id)]);
    notifyListeners();
    onLocalChange?.call();
  }

  Future<void> _dropBlob(String kind, String id) async {
    if (!_isMedia(kind)) return;
    _forgetMedia('$kind|$id');
    await _blobs.delete('$kind|$id');
  }

  /// Uploaden gelukt. Is er tijdens het uploaden opnieuw gewijzigd, dan blijft
  /// die nieuwere wijziging klaarstaan.
  Future<void> settlePushed(
      String key, String stamp, Map<String, dynamic>? pushed) {
    final d = dirty, b = _bases;
    if (d[key] == stamp) {
      d.remove(key);
      b.remove(key);
    } else if (b.containsKey(key)) {
      b[key] = {'d': pushed};
    }
    return _sync.putAll({'dirty': d, 'base': b});
  }

  /// Bewaart het samengevoegde resultaat, nog als "te uploaden". Geeft false
  /// als er intussen opnieuw gewijzigd is (dan volgt een nieuwe ronde).
  Future<bool> applyMerged(String kind, String id, String stamp, Merged merged,
      Map<String, dynamic>? remote) async {
    final key = '$kind|$id';
    if (dirty[key] != stamp) return false;
    final copy = merged.loser == null
        ? null
        : keepCopy(merged.data, merged.loser!, notify: false);
    if (kind == 'note') {
      await _keepVersion(id, merged.data, remote: true);
      if (dirty[key] != stamp) return false;
    }
    final base = _sync.put('base', _bases..[key] = {'d': remote});
    final saved = _box(kind).put(id, merged.data);
    if (kind == 'jobmeta') _receiptIndex = null;
    await Future.wait([base, saved, if (copy != null) copy]);
    notifyListeners();
    return true;
  }

  /// Zet de andere versie van een notitie als losse notitie ernaast.
  Future<void> keepCopy(Map<String, dynamic> note, Map<String, dynamic> other,
      {bool notify = true}) {
    final title = '${other['title'] ?? ''}'.trim();
    final id = newId();
    final now = DateTime.now().toIso8601String();
    final m = {
      ...note,
      'id': id,
      'title': title.isEmpty ? 'Andere versie' : '$title (andere versie)',
      'text': other['text'] ?? '',
      'content': other['content'],
      'created': now,
      'updated': now,
      'lockscreen': false,
      'widget': false,
      'pinned': false,
      'trashed': null,
    };
    return notify
        ? _put('note', id, m)
        : Future.wait([_markDirty('note', id), _notes.put(id, m)]);
  }

  /// Notitie opslaan vanuit de editor. [opened] is de notitie zoals hij was
  /// toen de editor openging. Is hij intussen elders gewijzigd (bijvoorbeeld
  /// aangevuld door de assistent), dan worden beide wijzigingen samengevoegd.
  Future<void> saveEdited(Note n, Map<String, dynamic>? opened,
      {bool touch = true}) async {
    final fresh = note(n.id)?.toMap();
    if (opened == null || fresh == null || sameJson(opened, fresh)) {
      return saveNote(n, touch: touch);
    }
    if (touch) n.updated = DateTime.now();
    final r = merge3('note', opened, n.toMap(), fresh, localNewer: true);
    if (r.loser != null) await keepCopy(r.data, r.loser!);
    await _put('note', n.id, r.data);
  }

  /// Lokale gegevens als record voor de server (null = verwijderd).
  Map<String, dynamic>? localRecord(String kind, String id) {
    final v = _box(kind).get(id);
    if (v == null) return null;
    final m = _m(v);
    if (kind == 'calendar') {
      m.remove('lastSync');
      m.remove('error');
    }
    return m;
  }

  bool hasLocal(String kind, String id) => _box(kind).containsKey(id);


  /// Wijziging van de server toepassen zonder hem opnieuw als "dirty" te markeren.
  Future<void> applyRemote(String kind, String id, Map<String, dynamic>? data,
      {Uint8List? bytes, String? at}) async {
    if (!kinds.contains(kind)) return; // nieuwere app-versie: overslaan
    if (kind == 'photo') _invalidatePhotos();
    if (kind == 'jobmeta') _receiptIndex = null;
    final box = _box(kind);
    if (data == null) {
      final c = kind == 'calendar' ? calendar(id) : null;
      if (c != null) {
        await _rememberCalendar(id);
        await _keepPast(c);
      }
      final kept = kind == 'setting' && id.startsWith(keptPrefix)
          ? pref(id)
          : null;
      await box.delete(id);
      await _dropBlob(kind, id);
      if (kind == 'calendar') await _forgetJobs(id);
      if (kept is Map && kept['key'] is String) {
        final key = kept['key'] as String;
        await _sync.put(
            'droppedJobs', {..._syncSet('droppedJobs'), id}.toList());
        if (_isPast(_jobs.get(key)) && !_usedJobKeys().contains(key)) {
          await _jobs.delete(key);
        }
      }
      return;
    }
    final m = Map<String, dynamic>.from(data);
    if (kind == 'calendar') {
      final old = box.get(id);
      if (old != null) {
        final o = _m(old);
        m['lastSync'] = o['lastSync'];
        m['error'] = o['error'];
        if (m['url'] != o['url']) await _sync.delete('watch_$id');
      }
    }
    if (kind == 'note' &&
        _date(m['created']) == null &&
        _date(m['updated']) == null &&
        _date(at) != null) {
      // Zonder datum aangeleverd: het tijdstip van de server gebruiken.
      m['created'] = m['updated'] = _date(at)!.toIso8601String();
    }
    if (kind == 'photo') {
      if (bytes != null) {
        _forgetMedia('photo|$id');
        await _blobs.put('photo|$id', bytes);
      }
      if (!hasMedia('photo', id)) return;
    }
    if (kind == 'doc' && m['type'] != 'link') {
      if (bytes != null) {
        _forgetMedia('doc|$id');
        await _blobs.put('doc|$id', bytes);
      }
      if (!hasMedia('doc', id)) return;
    }
    if (kind == 'note') {
      await _keepVersion(id, m, remote: true);
      final color = (box.get(id) as Map?)?['color'];
      if (m['color'] == null && color != null) {
        // De kleur is weggelaten door een oudere app-versie of een assistent:
        // houden, en ook weer op de server zetten.
        final put = box.put(id, m); // zo kent de server hem nu
        final marked = _markDirty('note', id);
        await Future.wait([put, marked, box.put(id, {...m, 'color': color})]);
        return;
      }
    }
    await box.put(id, m);
    if (kind == 'setting' && id.startsWith(keptPrefix)) await _showKept(m['v']);
  }

  /// Alle lokale gegevens markeren om te uploaden (bij eerste keer inloggen).
  ///
  /// Krijgt een heel oud tijdstempel: zo komen gegevens die alleen op dit
  /// apparaat staan alsnog naar je account, maar wint bij een conflict altijd
  /// de versie die al op de server staat (bijv. van je telefoon). Vroeger
  /// kreeg alles "nu" mee en overschreef een oude browserkopie nieuwer werk.
  Future<void> markAllDirty() async {
    final d = dirty;
    const now = oldStamp;
    for (final k in kinds) {
      for (final id in _box(k).keys) {
        if (k == 'job' && !(id as String).startsWith('manual|')) continue;
        d.putIfAbsent('$k|$id', () => now);
      }
    }
    await _setDirty(d);
  }

  /// "Automatisch bijwerken" (per apparaat, niet gesynchroniseerd).
  bool get autoSync => (_sync.get('autoSync') as bool?) ?? true;
  Future<void> setAutoSync(bool v) async {
    await _sync.put('autoSync', v);
    notifyListeners();
  }

  String? get lastPull => _sync.get('lastPull') as String?;

  /// De leeswijzer, maar alleen als hij voor precies deze [kinds] is gezet.
  /// Anders null: dan wordt alles één keer opnieuw doorgenomen. Dat gebeurt als
  /// een nieuwere versie een soort erbij kent, en ook als een versie die nog
  /// niets van [kinds] wist de leeswijzer intussen heeft verzet.
  String? lastPullFor(Iterable<String> kinds) {
    final v = lastPull;
    return v != null && _sync.get('lastPullFor') == _pullMark(v, kinds)
        ? v
        : null;
  }

  Future<void> setLastPull(String? v, [Iterable<String> kinds = const []]) =>
      _sync.putAll({'lastPull': v, 'lastPullFor': _pullMark(v, kinds)});

  static String _pullMark(String? at, Iterable<String> kinds) =>
      '$at|${(kinds.toList()..sort()).join(',')}';
  DateTime? get lastSyncTime {
    final v = _sync.get('lastSyncTime') as String?;
    return v == null ? null : DateTime.parse(v);
  }

  Future<void> setLastSyncTime(DateTime t) =>
      _sync.put('lastSyncTime', t.toIso8601String());

  void refresh() => notifyListeners();

  /// Alles van dit apparaat wissen (bij uitloggen op een geleende computer).
  /// Raakt het account en andere apparaten niet: er wordt niets als gewijzigd
  /// gemarkeerd.
  Future<void> wipe() async {
    await ensureMedia();
    _recent.clear();
    _recentSize = 0;
    for (final b in [
      _cals, _jobs, _notes, _photos, _hours, _calc, _docs, _apps, _meta, _prefs
    ]) {
      await b.clear();
    }
    await _blobs.clear();
    await (await _versionBox()).clear();
    await _sync.clear();
    _invalidatePhotos();
    _receiptIndex = null;
    unreadable.clear();
    notifyListeners();
  }

  // ---------- Reservekopie ----------
  /// Alles behalve pincode, inlog en instellingen van dit apparaat.
  Map<String, Map<String, dynamic>> backupRecords() => {
        for (final k in kinds)
          k: {
            for (final id in _box(k).keys)
              if (_box(k).get(id) is Map) '$id': localRecord(k, '$id')
          }
      };

  Iterable<String> get mediaKeys => _blobs.keys.cast<String>();

  DateTime? get lastBackup => _date(_sync.get('lastBackup'));
  Future<void> setLastBackup(DateTime t) async {
    await _sync.put('lastBackup', t.toIso8601String());
    notifyListeners();
  }

  /// Langer dan een maand geleden (of nog nooit) een kopie gemaakt, terwijl er
  /// wel iets te bewaren is.
  bool backupDue(DateTime now) {
    if (_jobs.isEmpty && _notes.isEmpty && _hours.isEmpty) return false;
    final later = _date(_sync.get('backupLater'));
    if (later != null && now.isBefore(later)) return false;
    final last = lastBackup;
    return last == null ||
        !DateTime(last.year, last.month + 1, last.day).isAfter(now);
  }

  Future<void> snoozeBackup(DateTime now) async {
    await _sync.put('backupLater',
        DateTime(now.year, now.month, now.day + 7).toIso8601String());
    notifyListeners();
  }

  /// Zet één gegeven terug. Geeft false als er niets te doen was.
  Future<bool> restoreRecord(String kind, String id, Map<String, dynamic> data,
      {required bool overwrite, Uint8List? bytes}) async {
    if (!kinds.contains(kind)) return false;
    final cur = localRecord(kind, id);
    if (cur != null && (!overwrite || sameJson(cur, data))) return false;
    if (_isMedia(kind)) {
      if (bytes != null) {
        await _putMedia(kind, id, data, bytes);
        return true;
      }
      if (data['type'] != 'link' && !hasMedia(kind, id)) return false;
    }
    if (kind == 'job' && !id.startsWith('manual|')) {
      // Klus uit een agenda: staat alleen op het apparaat, niet in je account.
      await _jobs.put(id, data);
      return true;
    }
    if (kind == 'note' && data['color'] == null && cur?['color'] != null) {
      // De kopie is van vóór de kleur: ook echt terug naar geen kleur.
      data = {...data, 'color': Note.noColor};
    }
    await _put(kind, id, data);
    if (kind == 'setting' && id.startsWith(keptPrefix)) {
      await _showKept(data['v']);
    }
    return true;
  }
}

final store = Store();
