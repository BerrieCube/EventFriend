/// Kijken of er een nieuwere Android-versie op GitHub staat. Er gaat niets
/// over jou mee; installeren doe je altijd zelf.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_mode.dart';
import 'store.dart';

class AppUpdate {
  final String version;
  final Uri page;
  const AppUpdate(this.version, this.page);
}

/// Laatste getal van "0.1.25"; null bij een testversie.
int? buildOf(String version) =>
    RegExp(r'^v?0\.1\.(\d+)$').firstMatch(version.trim()) == null
        ? null
        : int.parse(version.trim().split('.').last);

/// Uitleg van het antwoord van GitHub. null = niets nieuws.
AppUpdate? parseRelease(Map m, String current) {
  final tag = '${m['tag_name']}', now = buildOf(current), next = buildOf(tag);
  if (now == null || next == null || next <= now) return null;
  if (m['draft'] == true || m['prerelease'] == true) return null;
  // Alleen melden als de app zelf er al bij staat.
  final file = '$appName.apk';
  if (!((m['assets'] as List?) ?? const [])
      .any((a) => a is Map && a['name'] == file)) {
    return null;
  }
  return AppUpdate(tag.replaceFirst('v', ''),
      Uri.parse('https://github.com/BerrieCube/EventFriend/releases/tag/$tag'));
}

/// Hooguit eens per twaalf uur.
Future<void> checkForUpdate({bool force = false}) async {
  if (buildOf(appVersion) == null) return;
  final last = store.updateChecked;
  if (!force &&
      last != null &&
      DateTime.now().difference(last).abs() < const Duration(hours: 12)) {
    return;
  }
  try {
    final r = await http
        .get(Uri.parse(
            'https://api.github.com/repos/BerrieCube/EventFriend/releases/latest'))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return;
    final u = parseRelease(jsonDecode(utf8.decode(r.bodyBytes)) as Map, appVersion);
    await store.setUpdate(u?.version);
  } catch (_) {
    // Geen internet: volgende keer.
  }
}

/// Bekende nieuwere versie, of null. Klopt ook nog na het bijwerken.
AppUpdate? get availableUpdate {
  final v = store.updateVersion, now = buildOf(appVersion);
  if (v == null || now == null || (buildOf(v) ?? 0) <= now) return null;
  return AppUpdate(
      v,
      Uri.parse(
          'https://github.com/BerrieCube/EventFriend/releases/tag/v$v'));
}
