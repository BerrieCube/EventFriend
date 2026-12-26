/// Wat er in Rentman is veranderd aan een klus die je al had staan.
library;

import 'format.dart';

class JobSnapshot {
  final DateTime start, end;
  final String location;
  const JobSnapshot(this.start, this.end, this.location);

  bool same(JobSnapshot o) =>
      start == o.start && end == o.end && location.trim() == o.location.trim();

  Map<String, dynamic> toMap() => {
        's': start.toIso8601String(),
        'e': end.toIso8601String(),
        'l': location,
      };

  static JobSnapshot? fromMap(dynamic m) => m is Map
      ? JobSnapshot(
          DateTime.parse(m['s']), DateTime.parse(m['e']), '${m['l'] ?? ''}')
      : null;
}

class JobChange {
  final String jobKey, calId, title;
  final JobSnapshot from;
  final JobSnapshot? to; // null = vervallen
  final DateTime at;
  final bool notified;
  const JobChange(
      {required this.jobKey,
      required this.calId,
      required this.title,
      required this.from,
      required this.to,
      required this.at,
      this.notified = false});

  bool get cancelled => to == null;

  /// Tot wanneer de melding nog zin heeft.
  DateTime get until =>
      to != null && to!.end.isAfter(from.end) ? to!.end : from.end;

  String get heading => cancelled ? 'Vervallen: $title' : 'Gewijzigd: $title';

  String get text {
    final t = to;
    if (t == null) return 'Stond op ${span(from.start, from.end)}';
    final time = t.start != from.start || t.end != from.end;
    return [
      if (time)
        sameDay(from.start, t.start) && sameDay(t.start, t.end)
            ? '${span(from.start, from.end)} wordt ${hm(t.start)}–${hm(t.end)}'
            : '${span(from.start, from.end)} wordt ${span(t.start, t.end)}',
      if (t.location.trim() != from.location.trim())
        'Locatie: ${from.location.trim().isEmpty ? 'geen' : from.location.trim()} wordt '
            '${t.location.trim().isEmpty ? 'geen' : t.location.trim()}',
    ].join('\n');
  }

  JobChange seen() => JobChange(
      jobKey: jobKey,
      calId: calId,
      title: title,
      from: from,
      to: to,
      at: at,
      notified: true);

  Map<String, dynamic> toMap() => {
        'key': jobKey,
        'cal': calId,
        'title': title,
        'from': from.toMap(),
        'to': to?.toMap(),
        'at': at.toIso8601String(),
        'notified': notified,
      };

  factory JobChange.fromMap(Map m) => JobChange(
        jobKey: m['key'],
        calId: m['cal'],
        title: m['title'],
        from: JobSnapshot.fromMap(m['from'])!,
        to: JobSnapshot.fromMap(m['to']),
        at: DateTime.parse(m['at']),
        notified: m['notified'] == true,
      );
}

/// Voegt een nieuwe wijziging toe aan wat nog niet gezien is. Twee keer
/// gewijzigd wordt één melding (van de oude naar de nieuwste stand); weer
/// teruggezet betekent geen melding meer.
List<JobChange> addChange(List<JobChange> open, JobChange c) {
  final old = open.where((o) => o.jobKey == c.jobKey).firstOrNull;
  final rest = open.where((o) => o.jobKey != c.jobKey).toList();
  if (old == null) return [...rest, c];
  if (c.to != null && c.to!.same(old.from)) return rest;
  return [
    ...rest,
    JobChange(
        jobKey: c.jobKey,
        calId: c.calId,
        title: c.title,
        from: old.from,
        to: c.to,
        at: c.at)
  ];
}
