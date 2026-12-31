/// Dubbele boekingen en te weinig rust tussen klussen.
library;

import 'invoice.dart' show isWholeDays, plannedDays;
import 'store.dart';

/// Wat de berekening van een klus moet weten.
class RestJob {
  final String key, title;
  final DateTime start, end;

  /// Afspraak uit een persoonlijke agenda: telt alleen bij overlap.
  final bool personal;

  /// Enkele reis in minuten, als die bekend is.
  final int? travel;
  const RestJob(this.key, this.title, this.start, this.end,
      {this.personal = false, this.travel});
}

enum ClashKind { overlap, sameDay, rest }

/// [first] komt eerder dan [second].
class Clash {
  final RestJob first, second;
  final ClashKind kind;

  /// Rust tussen de twee, reistijd eraf.
  final int minutes;
  final bool travel;
  const Clash(this.first, this.second, this.kind,
      {this.minutes = 0, this.travel = false});

  RestJob other(String key) => key == first.key ? second : first;

  /// Verandert zodra een van de twee verandert.
  String get mark => [
        kind.name,
        for (final j in [first, second])
          '${j.key}@${j.start.millisecondsSinceEpoch}-${j.end.millisecondsSinceEpoch}',
      ].join('|');
}

/// Eén werkdag. Zonder tijden: [end] is null.
typedef _Block = (RestJob, DateTime, DateTime?);

List<_Block> _blocks(RestJob j) {
  final p = plannedDays(j.start, j.end), s = j.start;
  return [
    for (var i = 0; i < p.days; i++)
      if (p.minutes case final m?)
        (
          j,
          DateTime(s.year, s.month, s.day + i, s.hour, s.minute),
          DateTime(s.year, s.month, s.day + i, s.hour, s.minute + m)
        )
      else
        (j, DateTime(s.year, s.month, s.day + i), null)
  ];
}

bool _sameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Klokverschil, los van zomer- en wintertijd.
int _between(DateTime a, DateTime b) => DateTime.utc(
        b.year, b.month, b.day, b.hour, b.minute)
    .difference(DateTime.utc(a.year, a.month, a.day, a.hour, a.minute))
    .inMinutes;

/// Per tweetal klussen hooguit één melding, de ergste. Een klus van meer dagen
/// telt per dag, dus de nachten ertussen zijn geen werk. Rust telt alleen
/// tussen twee werkdagen: opbouw en show op dezelfde dag is geen nachtrust.
List<Clash> findClashes(List<RestJob> jobs, {required int minRest}) {
  final blocks = [for (final j in jobs) ..._blocks(j)]
    ..sort((a, b) => a.$2.compareTo(b.$2));
  final found = <String, Clash>{};
  void add(Clash c) {
    final pair = ([c.first.key, c.second.key]..sort()).join('|');
    final old = found[pair];
    if (old == null ||
        c.kind.index < old.kind.index ||
        c.kind == old.kind && c.minutes < old.minutes) {
      found[pair] = c;
    }
  }

  for (var i = 0; i < blocks.length; i++) {
    final (a, aStart, aEnd) = blocks[i];
    for (var k = i + 1; k < blocks.length; k++) {
      final (b, bStart, bEnd) = blocks[k];
      // Verder weg dan een etmaal werk en een etmaal rust kan niet meer.
      if (_between(aStart, bStart) > 3 * 24 * 60) break;
      if (a.key == b.key || a.personal && b.personal) continue;
      if (aEnd == null || bEnd == null) {
        if (_sameDate(aStart, bStart)) add(Clash(a, b, ClashKind.sameDay));
        continue;
      }
      if (bStart.isBefore(aEnd)) {
        if (bEnd.isAfter(aStart)) add(Clash(a, b, ClashKind.overlap));
        continue;
      }
      if (a.personal || b.personal || _sameDate(aStart, bStart)) continue;
      final travel = (a.travel ?? 0) + (b.travel ?? 0);
      final rest = _between(aEnd, bStart) - travel;
      if (rest < minRest) {
        add(Clash(a, b, ClashKind.rest,
            minutes: rest < 0 ? 0 : rest, travel: travel > 0));
      }
    }
  }
  return found.values.toList()
    ..sort((a, b) => a.second.start.compareTo(b.second.start));
}

/// Minste rust in uren; 0 = niet waarschuwen voor rust.
const restChoices = [0, 8, 9, 10, 11, 12];
int get minRestHours => switch (store.pref('minRest')) {
      final num n when n >= 0 => n.round(),
      _ => 11,
    };

String _who(RestJob o) {
  final j = store.job(o.key);
  return j == null || j.isManual
      ? o.title
      : '${o.title} (${store.clientName(j)})';
}

/// Zoals het bij klus [key] staat.
String clashText(Clash c, String key) {
  final o = _who(c.other(key));
  if (c.kind == ClashKind.overlap) return 'Overlapt met $o';
  if (c.kind == ClashKind.sameDay) return 'Zelfde dag als $o';
  final h = c.minutes ~/ 60, m = c.minutes % 60;
  final rest = [if (h > 0 || m == 0) '$h uur', if (m > 0) '$m min'].join(' ');
  return 'Maar $rest rust ${key == c.first.key ? 'voor' : 'na'} $o'
      '${c.travel ? ', reistijd eraf' : ''}';
}

List<Clash>? _cache;
DateTime _cachedAt = DateTime(2000);
bool _listening = false;

/// Wat er nu speelt bij klussen die nog moeten komen of bezig zijn, zonder wat
/// met "Is goed" is weggetikt. Wordt pas opnieuw berekend als er iets wijzigt.
List<Clash> openClashes() {
  if (!_listening) {
    _listening = true;
    store.addListener(() => _cache = null);
  }
  final now = DateTime.now();
  if (_cache != null && now.difference(_cachedAt).abs().inMinutes < 1) {
    return _cache!;
  }
  final from = now.subtract(const Duration(days: 3));
  final seen = <String>{};
  final all = findClashes([
    for (final j in store.dayJobs)
      if (j.end.isAfter(from) &&
          // Twee functies op dezelfde klus staan soms als twee regels.
          seen.add('${j.calId}|${j.title}|${j.start}|${j.end}'))
        RestJob(j.key, j.title, j.start, j.end,
            personal: store.isPersonal(j),
            travel: store.isPersonal(j) ? null : store.travelFor(j)?.minutes)
  ], minRest: minRestHours * 60);
  final ok = store.acceptedClashes;
  _cachedAt = now;
  return _cache = [
    for (final c in all)
      if (c.second.end.isAfter(now) && !ok.contains(c.mark)) c
  ];
}

List<Clash> clashesFor(String jobKey) => [
      for (final c in openClashes())
        if (c.first.key == jobKey || c.second.key == jobKey) c
    ];

/// Persoonlijke agenda's waarvan een afspraak zonder tijd voor een van deze
/// waarschuwingen zorgt. Daar kun je hele dagen meteen overslaan.
List<CalendarSource> wholeDayCalendars(Iterable<Clash> list) {
  final ids = {
    for (final c in list)
      if (c.kind == ClashKind.sameDay)
        for (final r in [c.first, c.second])
          if (r.personal && isWholeDays(r.start, r.end))
            store.job(r.key)?.calId
  };
  return [
    for (final c in store.calendars)
      if (ids.contains(c.id)) c
  ];
}

/// Voor het kaartje op Vandaag: wat er de komende vier weken speelt.
List<Clash> soonClashes() {
  final until = DateTime.now().add(const Duration(days: 28));
  return [
    for (final c in openClashes())
      if (c.second.start.isBefore(until)) c
  ];
}
