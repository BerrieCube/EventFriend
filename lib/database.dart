/// Een eigen database (Supabase) koppelen. Zonder koppeling gebruikt de app
/// de standaardverbinding uit config.dart.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class DatabaseLink {
  final String url;
  final String key; // openbare sleutel (publishable of anon)
  const DatabaseLink(this.url, this.key);

  String get host => Uri.parse(url).host;

  Map<String, String> toMap() => {'url': url, 'key': key};

  static DatabaseLink? fromMap(Object? m) =>
      m is Map && m['url'] is String && m['key'] is String
          ? DatabaseLink(m['url'] as String, m['key'] as String)
          : null;
}

/// Maakt van wat iemand plakt het adres van het project. Ook het adres van
/// het dashboard mag. null = geen bruikbaar adres.
String? databaseUrl(String input) {
  var s = input.trim();
  if (s.isEmpty || s.contains(RegExp(r'\s'))) return null;
  if (RegExp(r'^[a-z]{20}$').hasMatch(s)) return 'https://$s.supabase.co';
  if (!s.contains('://')) s = 'https://$s';
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  if (u.host == 'supabase.com' || u.host.endsWith('.supabase.com')) {
    final i = u.pathSegments.indexOf('project');
    final ref = i < 0 || i + 1 >= u.pathSegments.length
        ? ''
        : u.pathSegments[i + 1];
    return RegExp(r'^[a-z]{20}$').hasMatch(ref)
        ? 'https://$ref.supabase.co'
        : null;
  }
  // Onversleuteld alleen op dit apparaat zelf (om te testen).
  final local = u.host == 'localhost' || u.host == '127.0.0.1';
  if (u.scheme != 'https' && !(local && u.scheme == 'http')) return null;
  if (!local && !u.host.contains('.')) return null;
  return u.origin;
}

/// Is dit de geheime sleutel? Die geeft toegang tot alles en hoort nooit in
/// een app.
bool isSecretKey(String key) {
  final k = key.trim();
  if (k.startsWith('sb_secret_')) return true;
  final parts = k.split('.');
  if (parts.length != 3) return false;
  try {
    final claims =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return claims is Map && claims['role'] == 'service_role';
  } catch (_) {
    return false;
  }
}

/// Controleert adres, sleutel en tabel, zonder iets te wijzigen of in te
/// loggen. Geeft een uitleg als het niet klopt, of null als het goed is.
Future<String?> checkDatabase(DatabaseLink link, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final res = await c.get(
        Uri.parse('${link.url}/rest/v1/records?select=id&limit=1'),
        headers: {'apikey': link.key}).timeout(const Duration(seconds: 15));
    if (res.statusCode == 200) return null;
    Object? code;
    try {
      code = (jsonDecode(res.body) as Map)['code'];
    } catch (_) {}
    if (code == 'PGRST205' || code == '42P01') {
      return 'De database is gevonden, maar nog niet klaargemaakt voor deze app. '
          'De tabel "records" ontbreekt.';
    }
    // Zonder inlog mag je hier niets lezen: de tabel bestaat dus.
    if (code == '42501') return null;
    if (res.statusCode == 401 || res.statusCode == 403) {
      return 'De sleutel hoort niet bij deze database. Kopieer de openbare sleutel opnieuw.';
    }
    if (res.statusCode >= 500) {
      return 'De database reageert nu niet. Staat je project op pauze? Start het dan bij Supabase.';
    }
    return 'Op dit adres is geen database gevonden. Controleer het adres.';
  } on TimeoutException {
    return 'De database reageert niet. Controleer het adres en je internet.';
  } catch (_) {
    return 'De database is niet bereikbaar. Controleer het adres en je internet.';
  } finally {
    if (client == null) c.close();
  }
}
