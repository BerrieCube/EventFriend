/// Rekent uit waar een versleept blok op het dashboard terechtkomt en waar de
/// lijn hoort die dat laat zien. Lijn en plek komen uit dezelfde berekening,
/// zodat het blok altijd precies bij de lijn landt.
library;

import 'dart:math';
import 'dart:ui';

class DashDrop {
  /// Plek in de lijst waar het blok heen gaat, nadat het eruit is gehaald.
  final int index;

  /// De lijn, in dezelfde maten als de blokken. Staand tussen of naast blokken
  /// op één rij, liggend tussen twee rijen.
  final Rect line;

  const DashDrop(this.index, this.line);
}

const dashLineWidth = 4.0;

/// Rijnummer per blok: van links naar rechts, en verder op de volgende rij als
/// een blok niet meer past.
List<int> dashRows(List<int> spans, int cols) {
  var row = 0, used = 0;
  return [
    for (final s in spans)
      () {
        if (used > 0 && used + s > cols) {
          row++;
          used = 0;
        }
        used += s;
        return row;
      }()
  ];
}

/// [at]: waar de vinger of muis is. [spans]: breedte van elk blok in kolommen.
/// Null als loslaten niets verandert.
DashDrop? dashDrop({
  required int from,
  required Offset at,
  required List<Rect> blocks,
  required List<int> spans,
  required int cols,
  required double gap,
}) {
  final n = blocks.length, span = spans[from];
  final rows = dashRows(spans, cols);
  Rect rowRect(int r) => [
        for (var i = 0; i < n; i++)
          if (rows[i] == r) blocks[i]
      ].reduce((a, b) => a.expandToInclude(b));

  // De rij onder de vinger; tussen twee rijen de dichtstbijzijnde.
  var row = 0;
  while (row < rows.last &&
      at.dy > (rowRect(row).bottom + rowRect(row + 1).top) / 2) {
    row++;
  }
  final first = rows.indexOf(row), last = rows.lastIndexOf(row);

  // Past het blok nergens naast, dan telt boven of onder de rij; anders links
  // of rechts van de blokken op die rij.
  final int slot;
  if (at.dy > rowRect(rows.last).bottom) {
    slot = n; // onder alles: helemaal achteraan
  } else if (at.dy < rowRect(0).top) {
    slot = 0;
  } else if (span == cols || first == last && spans[first] + span > cols) {
    slot = at.dy < rowRect(row).center.dy ? first : last + 1;
  } else {
    var s = first;
    while (s <= last && at.dx > blocks[s].center.dx) {
      s++;
    }
    slot = s;
  }
  if (slot == from || slot == from + 1) return null;
  final index = slot > from ? slot - 1 : slot;

  // De indeling na het loslaten: naast welke buur staat het blok dan?
  final after = dashRows(
      [...spans]
        ..removeAt(from)
        ..insert(index, span),
      cols);
  final before = slot > 0 ? blocks[slot - 1] : null;
  final next = slot < n ? blocks[slot] : null;
  final besideBefore = index > 0 && after[index - 1] == after[index];
  final besideNext = index < n - 1 && after[index + 1] == after[index];

  Rect upright(double x, Rect r) => Rect.fromLTRB(
      x - dashLineWidth / 2, r.top, x + dashLineWidth / 2, r.bottom);
  final Rect line;
  if (before != null && next != null && rows[slot - 1] == rows[slot]) {
    line = upright(before.right + gap / 2, before.expandToInclude(next));
  } else if (besideBefore && !(besideNext && slot == first)) {
    line = upright(before!.right + gap / 2, before);
  } else if (besideNext) {
    line = upright(next!.left - gap / 2, next);
  } else {
    final y =
        next != null ? next.top - gap / 2 : rowRect(rows.last).bottom + gap / 2;
    final left = blocks.map((b) => b.left).reduce(min);
    line = Rect.fromLTWH(
        left, y - dashLineWidth / 2, blocks[from].width, dashLineWidth);
  }
  return DashDrop(index, line);
}
