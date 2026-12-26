/// Plekken zoeken (op adres of op naam, zoals "Kromhouthal") en de afstand
/// over de weg, via OpenStreetMap: Nominatim en Photon voor het zoeken, OSRM
/// voor de route. Gratis, geen sleutel nodig.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

// In de browser stuurt die zelf de herkomst mee; een eigen User-Agent kan daar niet.
const Map<String, String> _headers =
    kIsWeb ? {} : {'User-Agent': 'EventFriend/0.1 (persoonlijke app)'};

class Place {
  final String name;
  final double lat, lon;

  /// De naam klopt met wat er gezocht is: zonder vragen te gebruiken.
  final bool sure;
  const Place(this.name, this.lat, this.lon, {this.sure = false});

  Map<String, dynamic> toMap() => {'name': name, 'lat': lat, 'lon': lon};

  static Place? fromMap(dynamic v) {
    if (v is! Map || v['lat'] is! num || v['lon'] is! num) return null;
    return Place('${v['name'] ?? ''}', (v['lat'] as num).toDouble(),
        (v['lon'] as num).toDouble());
  }
}

/// Coördinaten uit geplakte tekst: "52.09, 5.11" of een lange Google
/// Maps-link. null = geen coördinaten gevonden.
Place? placeFromText(String text) {
  final t = text.trim();
  const n = r'(-?\d{1,3}\.\d+)';
  final m = RegExp('!3d$n!4d$n').firstMatch(t) ??
      RegExp('^$n\\s*,\\s*$n\$').firstMatch(t) ??
      (t.startsWith('http')
          ? RegExp('@$n,$n').firstMatch(t) ??
              RegExp('[?&](?:q|query|ll|destination)=$n(?:,|%2C)$n')
                  .firstMatch(t)
          : null);
  if (m == null) return null;
  final lat = double.parse(m.group(1)!), lon = double.parse(m.group(2)!);
  if (lat.abs() > 90 || lon.abs() > 180) return null;
  return Place('Punt op de kaart ($lat, $lon)', lat, lon, sure: true);
}

/// Zaal-, dock- en ingangaanduidingen: die kent een kaart niet.
final _room = RegExp(
    r'\b(grote zaal|kleine zaal|(hal|hall|zaal|zalen|ruimte|room|foyer|dock|laaddock|stage|podium|ingang|entree|gate|poort|verdieping|etage)(\s+(\d+\w?|[a-z]))?)\b',
    caseSensitive: false);

String _clean(String s) => s
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^[\s,;:|()\-–]+|[\s,;:|()\-–]+$'), '');

/// Naam, straat, plaats: zonder zaal of dock en zonder tekst tussen haakjes.
List<String> _parts(String location) => location
    .replaceAll(RegExp(r'\([^)]*\)'), ' ')
    .split(RegExp(r'\s*[,;|\r\n]\s*|\s+[-–]\s+'))
    .map((p) => _clean(p.replaceAll(_room, ' ')))
    .where((p) => p.isNotEmpty)
    .toList();

/// Zoektermen om achtereenvolgens te proberen, van precies naar ruim.
List<String> placeQueries(String location) {
  final full = location
      .replaceAll(RegExp(r'[\r\n]+'), ', ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final out = <String>[full];
  void add(String s) {
    final c = _clean(s);
    if (c.length >= 4 && !out.contains(c)) out.add(c);
  }

  final parts = _parts(full);
  add(parts.join(', '));
  if (parts.length > 2) {
    add('${parts.first}, ${parts.last}'); // naam + plaats
  }
  if (parts.length > 1) add(parts.skip(1).join(', ')); // alleen het adres
  if (parts.length > 1) add(parts.first);
  return out.take(5).toList();
}

List<String> _words(String q) => q
    .toLowerCase()
    .split(RegExp(r'[^\p{L}\d]+', unicode: true))
    .where((w) =>
        w.length >= 4 &&
        !const ['nederland', 'netherlands', 'belgië', 'belgium'].contains(w))
    .toList();

/// Komt elk echt woord uit de zoekterm terug in de gevonden naam?
bool placeMatches(String query, String name) {
  final n = name.toLowerCase(), w = _words(query);
  return w.isNotEmpty && w.every(n.contains);
}

Future<dynamic> _get(Uri uri) async {
  final res = await http
      .get(uri, headers: _headers)
      .timeout(const Duration(seconds: 10));
  if (res.statusCode != 200) {
    throw Exception('Zoeken mislukt (status ${res.statusCode})');
  }
  return jsonDecode(utf8.decode(res.bodyBytes));
}

Future<List<Place>> _nominatim(String q, String wanted) async {
  final l = await _get(Uri.https('nominatim.openstreetmap.org', '/search', {
    'format': 'json',
    'limit': '5',
    'q': q,
    'accept-language': 'nl',
    // Voorkeur voor de Benelux, de rest blijft vindbaar.
    'viewbox': '2.5,53.7,7.3,49.4',
  })) as List;
  return [
    for (final m in l)
      Place('${m['display_name']}', double.parse('${m['lat']}'),
          double.parse('${m['lon']}'),
          sure: placeMatches(wanted, '${m['display_name']}'))
  ];
}

Future<List<Place>> _photon(String q, String _) async {
  final r = await _get(Uri.https('photon.komoot.io', '/api/',
      {'q': q, 'limit': '5', 'bbox': '2.5,49.4,9.5,54.0'})) as Map;
  // Photon zoekt heel ruim (vandaar de grens rond de Benelux). Alleen treffers
  // waarin een echt woord uit de zoekterm voorkomt zijn bruikbaar, en je kiest
  // altijd zelf.
  final words = _words(q);
  final out = <Place>[];
  for (final f in r['features'] as List) {
    final p = f['properties'] as Map;
    final c = f['geometry']['coordinates'] as List;
    final street = [p['street'], p['housenumber']].whereType<String>().join(' ');
    final name = [p['name'], street, p['postcode'], p['city'], p['country']]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(', ');
    final own = '${p['name'] ?? street}'.toLowerCase();
    if (words.isNotEmpty && !words.any(own.contains)) continue;
    out.add(Place(name, (c[1] as num).toDouble(), (c[0] as num).toDouble()));
  }
  return out;
}

/// Zoekt plekken bij een adres of naam. Lege lijst = niets gevonden.
Future<List<Place>> searchPlaces(String location) async {
  final pasted = placeFromText(location);
  if (pasted != null) return [pasted];
  Object? error;
  var answered = false;
  final queries = placeQueries(location);
  // Zeker is het pas als alles klopt, ook de plaats. Anders wordt een
  // "Evenemententerrein, Biddinghuizen" zomaar het terrein in Vleuten.
  final wanted = _parts(location).join(', ');
  for (final (i, find) in [_nominatim, _photon].indexed) {
    for (final q in queries) {
      try {
        final r = await find(q, wanted);
        answered = true;
        if (r.isNotEmpty) {
          final seen = <String>{};
          return r.where((p) => seen.add(p.name)).toList();
        }
      } catch (e) {
        error = e;
      }
      // Nominatim staat één verzoek per seconde toe.
      if (i == 0) await Future.delayed(const Duration(milliseconds: 1000));
    }
  }
  if (!answered && error != null) {
    throw Exception('Zoeken lukt nu niet. Controleer je internetverbinding.');
  }
  return const [];
}

/// Enkele reis over de weg: afstand en rijtijd zonder files.
Future<({double km, double seconds})> roadRoute(Place a, Place b) async {
  final uri = Uri.parse('https://router.project-osrm.org/route/v1/driving/'
      '${a.lon},${a.lat};${b.lon},${b.lat}?overview=false');
  final res = await http
      .get(uri, headers: _headers)
      .timeout(const Duration(seconds: 15));
  if (res.statusCode != 200) {
    throw Exception('Route berekenen mislukt (status ${res.statusCode})');
  }
  final routes = (jsonDecode(res.body) as Map)['routes'] as List?;
  if (routes == null || routes.isEmpty) throw Exception('Geen route gevonden');
  final r = routes.first as Map;
  return (
    km: (r['distance'] as num) / 1000,
    seconds: (r['duration'] as num).toDouble()
  );
}

/// Enkele reis in kilometers over de weg.
Future<double> roadDistanceKm(Place a, Place b) async =>
    (await roadRoute(a, b)).km;
