/// Reservekopie: alle gegevens en bestanden in één zip, en weer terugzetten.
library;

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'app_mode.dart';
import 'format.dart';
import 'store.dart';

const _format = 1;

/// "EventFriend 2026-12-26 1430.zip"
String backupName(DateTime t) =>
    '$appName ${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}${two(t.minute)}.zip';

/// [shows]: de draaiboeken uit het account (zie shows.dart), of null als die
/// niet op te halen waren.
Future<Uint8List> createBackup({Map<String, dynamic>? shows}) async {
  await store.ensureMedia();
  final zip = Archive();
  final data = utf8.encode(const JsonEncoder.withIndent(' ').convert({
    'app': appName,
    'format': _format,
    'version': appVersion,
    'created': DateTime.now().toUtc().toIso8601String(),
    'records': store.backupRecords(),
    // Apart, zodat een oudere app ze gewoon overslaat.
    if (shows != null) 'shows': shows,
  }));
  zip.add(ArchiveFile.bytes('gegevens.json', data));
  for (final key in store.mediaKeys.toList()) {
    final sep = key.indexOf('|');
    final kind = key.substring(0, sep), id = key.substring(sep + 1);
    final b = await store.mediaBytes(kind, id);
    // Foto's en pdf's zijn al ingepakt; nog eens inpakken kost alleen tijd.
    if (b != null) {
      zip.add(ArchiveFile.noCompress(
          'bestanden/$kind/${Uri.encodeComponent(id)}', b.length, b));
    }
  }
  return ZipEncoder().encodeBytes(zip);
}

class Backup {
  final DateTime? created;
  final String app;
  final Map<String, Map<String, dynamic>> records;

  /// Draaiboeken van ShowFriend; null = zitten niet in deze kopie.
  final Map<String, Map<String, dynamic>>? shows;
  final Archive _files;
  Backup._(this.created, this.app, this.records, this.shows, this._files);

  int get total => records.values.fold(0, (s, m) => s + m.length);

  /// Leest en controleert het bestand; er wordt nog niets teruggezet.
  factory Backup.read(Uint8List bytes) {
    final Map m;
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
      m = jsonDecode(utf8.decode(zip.findFile('gegevens.json')!.content)) as Map;
    } catch (_) {
      throw const FormatException(
          'Dit is geen reservekopie van EventFriend of NoteFriend.');
    }
    if ((m['format'] as num? ?? 0) > _format) {
      throw const FormatException(
          'Deze reservekopie komt uit een nieuwere versie. Werk eerst de app bij.');
    }
    final records = <String, Map<String, dynamic>>{
      for (final e in (m['records'] as Map).entries)
        '${e.key}': Map<String, dynamic>.from(e.value as Map)
    };
    final s = m['shows'];
    final shows = s is! Map
        ? null
        : {
            for (final e in s.entries)
              if (e.value is Map)
                '${e.key}': Map<String, dynamic>.from(e.value as Map)
          };
    return Backup._(DateTime.tryParse('${m['created']}')?.toLocal(),
        '${m['app']}', records, shows, zip);
  }

  Uint8List? _file(String kind, String id) {
    final f = _files.findFile('bestanden/$kind/${Uri.encodeComponent(id)}');
    return f == null ? null : Uint8List.fromList(f.content);
  }

  /// Terugzetten. Zonder [overwrite] alleen wat op dit apparaat ontbreekt.
  /// Geeft het aantal teruggezette gegevens.
  Future<int> restore({required bool overwrite}) async {
    await store.ensureMedia();
    var n = 0;
    for (final kind in Store.kinds) {
      // NoteFriend houdt alleen zijn eigen soorten bij.
      if (isNoteFriend && !noteFriendKinds.contains(kind)) continue;
      for (final e in (records[kind] ?? const {}).entries) {
        if (e.value is! Map) continue;
        final media = kind == 'photo' || kind == 'doc';
        if (await store.restoreRecord(
            kind, e.key, Map<String, dynamic>.from(e.value as Map),
            overwrite: overwrite, bytes: media ? _file(kind, e.key) : null)) {
          n++;
        }
      }
    }
    return n;
  }
}
