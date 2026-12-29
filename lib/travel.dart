/// Reistijd van thuis naar een klus en daarmee de vertrektijd.
library;

import 'route.dart';
import 'store.dart';

class Travel {
  final int minutes; // enkele reis, zonder files
  final double km;
  final bool own; // zelf ingevuld
  const Travel(this.minutes, this.km, {this.own = false});

  /// "1 u 05"
  String get text => minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} u ${(minutes % 60).toString().padLeft(2, '0')}';
}

/// "75", "1:15" of "1 u 15" in minuten. null = niet te lezen.
int? parseTravel(String text) {
  final t = text.trim().toLowerCase();
  final m = RegExp(r'^(\d{1,4})\s*(?:m|min|minuten)?$').firstMatch(t);
  if (m != null) return _day(int.parse(m[1]!));
  final h = RegExp(r'^(\d{1,2})\s*(?::|u|uur)\s*(?:(\d{1,2})\s*(?:m|min)?)?$')
      .firstMatch(t);
  final rest = int.parse(h?[2] ?? '0');
  return h == null || rest > 59 ? null : _day(int.parse(h[1]!) * 60 + rest);
}

int? _day(int minutes) => minutes <= 24 * 60 ? minutes : null;

/// De kaartdiensten; tests zetten hier hun eigen antwoorden neer.
Future<List<Place>> Function(String) findPlaces = searchPlaces;
Future<({double km, double seconds})> Function(Place, Place) findRoute =
    roadRoute;

/// Hoe laat je weg moet, met je eigen speling. null = reistijd onbekend.
DateTime? departureFor(Job j) {
  final t = store.travelFor(j);
  return t == null
      ? null
      : j.start.subtract(Duration(minutes: t.minutes + store.travelMargin));
}

final _busy = <String>{};

/// Zoekt de reistijd op en bewaart die. Alleen als je dit zelf hebt aangezet:
/// je adres en de locatie gaan dan naar de kaartdiensten. Kiest nooit zelf
/// een onzekere plek.
Future<void> refreshTravel() async {
  if (!store.autoTravel || store.homeAddress.isEmpty) return;
  final now = DateTime.now();
  final soon = store.planningJobs.where((j) =>
      j.location.isNotEmpty &&
      j.start.isAfter(now.subtract(const Duration(hours: 12))) &&
      j.start.isBefore(now.add(const Duration(days: 3))));
  for (final j in soon.toList()) {
    if (store.travelFor(j) != null || !_busy.add(j.location)) continue;
    try {
      await lookupTravel(j);
    } catch (_) {
      // Geen internet: de volgende keer opnieuw.
      _busy.remove(j.location);
    }
  }
}

/// Locaties waarvan de plek deze keer niet zeker te vinden was: niet bij elk
/// voorbeeld opnieuw vragen.
final _unsure = <String>{};

/// Wist de app niet zeker welke plek dit is?
bool placeUnsure(Job j) =>
    _unsure.contains(_pair(j)) && store.foundTravelFor(j) == null;
String _pair(Job j) => '${store.homeAddress}>${j.location}';

/// Vult voor klussen die nog niet gefactureerd zijn lege kilometers en
/// onbekende reistijd in. Alleen als vanzelf opzoeken aan staat. Wat er al
/// staat blijft, en een onzekere plek wordt nooit gekozen.
Future<({int km, int travel})> fillTravel(List<Job> jobs) async {
  var km = 0, travel = 0;
  for (final j in jobs) {
    bool open() =>
        store.autoTravel &&
        store.homeAddress.isNotEmpty &&
        j.location.trim().isNotEmpty &&
        !store.isInvoiced(j) &&
        !store.isPersonal(j);
    bool noKm() => store.kmFor(j) == 0 && !store.zeroKm(j.key);
    if (!open() || !(noKm() || store.travelFor(j) == null)) continue;
    var t = store.foundTravelFor(j);
    if (t == null) {
      final known = store.placeFor(store.homeAddress) != null &&
          store.placeFor(j.location) != null;
      if (!known && _unsure.contains(_pair(j))) continue;
      final pair = _pair(j), unknown = store.travelFor(j) == null;
      try {
        t = await lookupTravel(j);
      } catch (_) {
        break; // geen internet: de volgende keer opnieuw
      }
      if (t == null) {
        _unsure.add(pair);
        continue;
      }
      if (unknown) travel++;
    }
    // Tijdens het zoeken kan er van alles zijn ingevuld.
    final both = (t.km * 2).roundToDouble();
    if (open() && noKm() && both > 0) {
      await store.saveMeta(store.meta(j.key)..km = both);
      km++;
    }
  }
  return (km: km, travel: travel);
}

/// null = plek van thuis of de klus is niet zeker genoeg.
Future<Travel?> lookupTravel(Job j) async {
  final home = await knownPlace(store.homeAddress);
  final to = home == null ? null : await knownPlace(j.location);
  if (home == null || to == null) return null;
  final r = await findRoute(home, to);
  final t = Travel((r.seconds / 60).round(), r.km);
  await store.setTravel(j, t);
  return t;
}

/// De plek bij een locatietekst: eerder gekozen, anders opgezocht en
/// onthouden. null = niet (zeker genoeg) gevonden: laat dan kiezen.
Future<Place?> knownPlace(String location) async {
  final known = store.placeFor(location);
  if (known != null) return known;
  final found = (await findPlaces(location)).firstOrNull;
  if (found == null || !found.sure) return null;
  await store.setPlace(location, found);
  return found;
}
