/// Punten in een afvinklijst verplaatsen. Los van het scherm, zodat de lijn
/// tijdens het slepen en de verplaatsing zelf dezelfde berekening gebruiken.
library;

import 'package:flutter_quill/quill_delta.dart' show Delta;

import 'note_text.dart';

/// Waar punt [from] (met zijn sub-items) terechtkomt als je het loslaat op de
/// bovenste of onderste ([below]) helft van regel [over]. Het antwoord is het
/// regelnummer waar het vóór komt te staan, of null als er niets verandert of
/// het daar niet kan.
///
/// - Een punt valt nooit tussen de sub-items van een ander punt; het komt dan
///   erboven of eronder, wat het dichtstbij is.
/// - Een sub-item heeft altijd een punt boven zich waar het bij hoort.
int? dropIndex(List<NoteLine> lines, int from, int over, {required bool below}) {
  if (from < 0 || from >= lines.length || over < 0 || over >= lines.length) {
    return null;
  }
  final end = groupEnd(lines, from), depth = lines[from].indent;
  bool still(int at) => at >= from && at <= end;
  // Zonder het gesleepte deel: welke regel staat er vlak vóór [at]?
  bool fits(int at) {
    if (depth == 0) return true;
    final i = at == end ? from - 1 : at - 1;
    return i >= 0 && lines[i].isCheckItem && lines[i].indent >= depth - 1;
  }

  final raw = below ? over + 1 : over;
  if (still(raw)) return null;
  if (raw < lines.length && lines[raw].indent > depth) {
    // Midden in de groep van een ander punt.
    var head = raw - 1;
    while (head > 0 && lines[head].indent > depth) {
      head--;
    }
    final last = groupEnd(lines, head);
    final near = raw - head <= last - raw ? [head, last] : [last, head];
    for (final at in near) {
      if (still(at)) return null;
      if (fits(at)) return at;
    }
    return null;
  }
  return fits(raw) ? raw : null;
}

/// Lengte van een regel in het document; een foto telt als één teken.
int lineLength(NoteLine l) =>
    l.ops.fold(
        0,
        (n, o) =>
            n + (o['insert'] is String ? (o['insert'] as String).length : 1)) +
    1;

/// Nieuwe volgorde (oude regelnummers) als punt [from] vóór regel [at] komt.
List<int> movedOrder(List<NoteLine> lines, int from, int at) {
  final end = groupEnd(lines, from);
  final all = [for (var i = 0; i < lines.length; i++) i];
  final group = all.sublist(from, end);
  all.removeRange(from, end);
  return all..insertAll(at > from ? at - group.length : at, group);
}

/// Waar positie [offset] in het document na het verplaatsen is.
int movedOffset(List<NoteLine> lines, List<int> order, int offset) {
  var line = 0, rest = offset;
  while (line < lines.length - 1 && rest >= lineLength(lines[line])) {
    rest -= lineLength(lines[line]);
    line++;
  }
  for (final i in order) {
    if (i == line) break;
    rest += lineLength(lines[i]);
  }
  return rest;
}

/// Dezelfde verplaatsing als wijziging van het document: het onderste van de
/// twee stukken gaat naar boven en verdwijnt op zijn oude plek.
Delta moveChange(List<NoteLine> lines, int from, int at) {
  final end = groupEnd(lines, from);
  final (top, middle, bottom) = at < from ? (at, from, end) : (from, end, at);
  int length(int a, int b) =>
      lines.sublist(a, b).fold(0, (n, l) => n + lineLength(l));
  final change = Delta();
  if (top > 0) change.retain(length(0, top));
  for (final op in joinLines(lines.sublist(middle, bottom))) {
    change.insert(
        op['insert'], (op['attributes'] as Map?)?.cast<String, dynamic>());
  }
  if (bottom < lines.length) {
    return change
      ..retain(length(top, middle))
      ..delete(length(middle, bottom));
  }
  // Het laatste regeleinde van het document moet blijven staan, anders kan
  // Quill dit niet ongedaan maken. Het krijgt de opmaak van de regel die nu
  // onderaan komt.
  final was = lines.last.attrs ?? const {}, now = lines[middle - 1].attrs ?? const {};
  final diff = {
    for (final k in {...was.keys, ...now.keys})
      if (was[k] != now[k]) k: now[k]
  };
  change
    ..retain(length(top, middle) - 1)
    ..delete(length(middle, bottom));
  if (diff.isNotEmpty) change.retain(1, diff);
  return change;
}
