import 'dart:math';

import 'package:eventfriend/checklist.dart';
import 'package:eventfriend/note_text.dart';
import 'package:flutter_quill/flutter_quill.dart' show ChangeSource, Document;
import 'package:flutter_test/flutter_test.dart';

/// Waar komt een punt terecht? 'a' = hoofdpunt, '-b' = sub-item, '--c' dieper,
/// '#x' = gewone tekst.
void main() {
  NoteLine line(String s) {
    if (s.startsWith('#')) {
      return NoteLine([
        {'insert': s.substring(1)}
      ], null);
    }
    final t = s.replaceAll('-', ''), depth = s.length - t.length;
    return NoteLine([
      {'insert': t}
    ], {
      'list': 'unchecked',
      if (depth > 0) 'indent': depth
    });
  }

  List<NoteLine> lines(String s) => [for (final x in s.split(' ')) line(x)];
  String show(List<NoteLine> l) => [
        for (final x in l)
          (x.isCheckItem ? '-' * x.indent : '#') + x.plain
      ].join(' ');

  String? drop(String list, int from, int over, {required bool below}) {
    final l = lines(list), at = dropIndex(l, from, over, below: below);
    return at == null
        ? null
        : show([for (final i in movedOrder(l, from, at)) l[i]]);
  }

  test('bovenste helft erboven, onderste helft eronder', () {
    expect(drop('a b c d', 0, 2, below: false), 'b a c d');
    expect(drop('a b c d', 0, 2, below: true), 'b c a d');
    expect(drop('a b c d', 3, 1, below: false), 'a d b c');
    expect(drop('a b c d', 3, 1, below: true), 'a b d c');
    expect(drop('a b c d', 0, 3, below: true), 'b c d a');
    expect(drop('a b c d', 3, 0, below: false), 'd a b c');
  });

  test('geen verandering: geen plek', () {
    expect(drop('a b c', 1, 1, below: false), isNull);
    expect(drop('a b c', 1, 1, below: true), isNull);
    expect(drop('a b c', 1, 0, below: true), isNull);
    expect(drop('a b c', 1, 2, below: false), isNull);
    expect(drop('a -b c', 0, 1, below: true), isNull);
    expect(drop('a -b c', 0, 2, below: false), isNull);
  });

  test('hoofdpunt neemt sub-items mee en valt niet in een andere groep', () {
    expect(drop('a -b c -d -e f', 0, 5, below: true), 'c -d -e f a -b');
    expect(drop('a -b c -d -e f', 5, 3, below: false), 'a -b f c -d -e');
    expect(drop('a -b c -d -e f', 0, 3, below: false), isNull,
        reason: 'dichtst bij de bovenkant van c, daar staat hij al');
    expect(drop('a -b c -d -e f', 0, 3, below: true), 'c -d -e a -b f');
    expect(drop('a -b c -d -e f', 0, 4, below: true), 'c -d -e a -b f');
    expect(drop('a -b c -d -e f', 5, 4, below: false), isNull);
  });

  test('sub-item los verplaatsen', () {
    expect(drop('a -b -c d', 1, 2, below: true), 'a -c -b d');
    expect(drop('a -b -c d', 2, 3, below: true), 'a -b d -c');
    expect(drop('a -b --x -c', 1, 3, below: true), 'a -c -b --x');
    expect(drop('a -b -c --x', 1, 3, below: false), isNull);
    expect(drop('a -b d', 1, 0, below: false), isNull, reason: 'nooit bovenaan');
    expect(drop('a -b #t c', 1, 3, below: false), isNull,
        reason: 'niet los onder gewone tekst');
    expect(drop('a -b #t c', 1, 3, below: true), 'a #t c -b');
  });

  test('willekeurige lijsten: niets kwijt en niets los', () {
    final rnd = Random(7);
    bool sound(List<NoteLine> l) {
      for (var i = 0; i < l.length; i++) {
        if (l[i].indent == 0) continue;
        if (i == 0 || l[i - 1].indent < l[i].indent - 1) return false;
      }
      return true;
    }

    var moves = 0;
    for (var n = 0; n < 3000; n++) {
      final l = <NoteLine>[];
      for (var i = 0; i < 1 + rnd.nextInt(8); i++) {
        final deep = i == 0 ? 0 : rnd.nextInt(min(l.last.indent + 1, 2) + 1);
        l.add(line('${'-' * deep}${String.fromCharCode(97 + i)}'));
      }
      final from = rnd.nextInt(l.length), over = rnd.nextInt(l.length);
      final at = dropIndex(l, from, over, below: rnd.nextBool());
      if (at == null) continue;
      moves++;
      final order = movedOrder(l, from, at);
      final out = [for (final i in order) l[i]];
      expect(show(out), isNot(show(l)));
      expect([...order]..sort(), [for (var i = 0; i < l.length; i++) i]);
      expect(sound(out), isTrue, reason: '${show(l)} -> ${show(out)}');
      // Elk ander punt houdt zijn sub-items.
      for (var i = 0; i < l.length; i++) {
        final end = groupEnd(l, i);
        if (l[from].indent > l[i].indent) continue;
        final p = order.indexOf(i);
        expect(order.sublist(p, p + end - i), [for (var k = i; k < end; k++) k],
            reason: '${show(l)} -> ${show(out)}');
      }
    }
    expect(moves, greaterThan(500));
  });

  test('cursor blijft in dezelfde tekst', () {
    final l = lines('aa bbb c'); // aa\nbbb\nc\n
    final order = movedOrder(l, 0, 3); // bbb c aa
    expect(movedOffset(l, order, 1), 7);
    expect(movedOffset(l, order, 4), 1);
    expect(movedOffset(l, order, 7), 4);
  });

  test('verplaatsing in het document, en ongedaan maken', () {
    final rnd = Random(11);
    var moves = 0;
    for (var n = 0; n < 1500; n++) {
      final l = <NoteLine>[];
      for (var i = 0; i < 2 + rnd.nextInt(6); i++) {
        final before = l.isEmpty || !l.last.isCheckItem ? 0 : l.last.indent + 1;
        final x = rnd.nextInt(6) == 0
            ? line('#t$i')
            : line('${'-' * rnd.nextInt(min(before, 2) + 1)}p$i');
        if (rnd.nextInt(5) == 0) x.ops.clear(); // leeg punt
        if (rnd.nextInt(6) == 0) {
          x.ops.add({
            'insert': 'vet',
            'attributes': {'bold': true}
          });
        }
        if (rnd.nextInt(8) == 0) {
          x.ops.add({
            'insert': {'image': 'foto'}
          });
        }
        l.add(x);
      }
      final from = rnd.nextInt(l.length);
      if (!l[from].isCheckItem) continue;
      final at =
          dropIndex(l, from, rnd.nextInt(l.length), below: rnd.nextBool());
      if (at == null) continue;
      moves++;
      final doc = Document.fromJson(joinLines(l));
      final before = doc.toDelta().toJson();
      final want = Document.fromJson(joinLines(
              [for (final i in movedOrder(l, from, at)) l[i]]))
          .toDelta()
          .toJson();
      doc.compose(moveChange(l, from, at), ChangeSource.local);
      expect(doc.toDelta().toJson(), want, reason: show(l));
      doc.undo();
      expect(doc.toDelta().toJson(), before, reason: 'terug: ${show(l)}');
      doc.redo();
      expect(doc.toDelta().toJson(), want, reason: 'opnieuw: ${show(l)}');
    }
    expect(moves, greaterThan(300));
  });
}
