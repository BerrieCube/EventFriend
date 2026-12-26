/// Reistijd van thuis naar een klus en daarmee de vertrektijd.
library;

import 'route.dart';
import 'store.dart';

class Travel {
  final int minutes; // enkele reis, zonder files
  final double km;
  const Travel(this.minutes, this.km);

  /// "1 u 05"
  String get text => minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} u ${(minutes % 60).toString().padLeft(2, '0')}';
}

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

/// null = plek van thuis of de klus is niet zeker genoeg.
Future<Travel?> lookupTravel(Job j) async {
  final home = await knownPlace(store.homeAddress);
  final to = home == null ? null : await knownPlace(j.location);
  if (home == null || to == null) return null;
  final r = await roadRoute(home, to);
  final t = Travel((r.seconds / 60).round(), r.km);
  await store.setTravel(j, t);
  return t;
}

/// De plek bij een locatietekst: eerder gekozen, anders opgezocht en
/// onthouden. null = niet (zeker genoeg) gevonden: laat dan kiezen.
Future<Place?> knownPlace(String location) async {
  final known = store.placeFor(location);
  if (known != null) return known;
  final found = (await searchPlaces(location)).firstOrNull;
  if (found == null || !found.sure) return null;
  await store.setPlace(location, found);
  return found;
}
