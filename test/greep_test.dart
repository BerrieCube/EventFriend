import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/note_text.dart';
import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show ChangeSource, QuillController, QuillEditor;
import 'package:flutter_test/flutter_test.dart';

/// Punten in een afvinklijst verslepen in de echte editor.
void main() {
  late Directory dir;
  final buzz = <Object?>[];

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// '-b' = sub-item, '#x' = gewone tekst.
  String delta(List<String> items) => jsonEncode([
        for (final s in items) ...[
          {'insert': s.replaceFirst(RegExp('^[-#]'), '')},
          {
            'insert': '\n',
            if (!s.startsWith('#'))
              'attributes': {
                'list': 'unchecked',
                if (s.startsWith('-')) 'indent': 1
              }
          }
        ]
      ]);

  Future<void> start(WidgetTester t, List<String> items,
      {Size size = const Size(400, 800)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    buzz.clear();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (c) async {
      if (c.method == 'HapticFeedback.vibrate') buzz.add(c.arguments);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_gr');
      await store.init(path: dir.path);
      final now = DateTime.now(), c = delta(items);
      await store.saveNote(Note(
          id: 'n',
          title: 'Lijst',
          text: deltaToPlain(c),
          content: c,
          created: now,
          updated: now));
    });
    privateUnlocked = false;
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      theme: appTheme(),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      home: const Scaffold(body: Text('thuis')),
    ));
    editNote(nav.currentContext!, note: store.note('n'));
    await settle(t);
  }

  Future<void> stop(WidgetTester t) async {
    // Automatisch bewaren (na twee seconden) eerst laten uitlopen.
    for (var i = 0; i < 6; i++) {
      await settle(t);
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    var closed = false;
    store.close().whenComplete(() => closed = true);
    for (var i = 0; i < 200 && !closed; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(closed, isTrue, reason: 'opslag sluit');
    dir.deleteSync(recursive: true);
  }

  QuillController quill(WidgetTester t) =>
      t.widget<QuillEditor>(find.byType(QuillEditor)).controller;
  List<String> items(WidgetTester t) => [
        for (final l in splitLines(quill(t).document.toDelta().toJson()))
          (l.isCheckItem ? '-' * l.indent : '#') + l.plain
      ];

  /// Greep van punt [i], en de hele regel eromheen.
  Finder grip(int i) => find.byIcon(Icons.drag_indicator).at(i);
  Rect row(WidgetTester t, int i) {
    RenderObject? o = t.renderObject(grip(i));
    while (o.runtimeType.toString() != 'RenderEditableTextLine') {
      o = o!.parent;
    }
    final b = o as RenderBox;
    return b.localToGlobal(Offset.zero) & b.size;
  }

  /// Hoogte van de lijn op het scherm, null = geen lijn.
  double? lineY(WidgetTester t) {
    final f = find.byWidgetPredicate((w) =>
        w is CustomPaint &&
        w.foregroundPainter.runtimeType.toString() == '_DropPainter');
    final p = t.widget<CustomPaint>(f).foregroundPainter as dynamic;
    final y = p.look.value?.$2 as double?;
    return y == null ? null : t.getTopLeft(f).dy + y;
  }

  Future<TestGesture> drag(WidgetTester t, int from, Offset to,
      {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
    final g = await t.startGesture(t.getCenter(grip(from)), kind: kind);
    await t.pump(const Duration(milliseconds: 20));
    await g.moveBy(Offset(0, to.dy > t.getCenter(grip(from)).dy ? 20 : -20));
    await t.pump(const Duration(milliseconds: 20));
    await g.moveTo(to);
    await t.pump(const Duration(milliseconds: 20));
    return g;
  }

  const abcd = ['aaa', 'bbb', 'ccc', 'ddd'];
  for (final (name, from, over, below, want, edge) in [
    ('omlaag, bovenste helft', 0, 2, false, ['bbb', 'aaa', 'ccc', 'ddd'], 2),
    ('omlaag, onderste helft', 0, 2, true, ['bbb', 'ccc', 'aaa', 'ddd'], 3),
    ('omhoog, bovenste helft', 3, 1, false, ['aaa', 'ddd', 'bbb', 'ccc'], 1),
    ('omhoog, onderste helft', 3, 1, true, ['aaa', 'bbb', 'ddd', 'ccc'], 2),
    ('naar de eerste plek', 2, 0, false, ['ccc', 'aaa', 'bbb', 'ddd'], 0),
    ('naar de laatste plek', 1, 3, true, ['aaa', 'ccc', 'ddd', 'bbb'], 4),
  ]) {
    testWidgets('$name: lijn staat waar het punt komt', (t) async {
      await start(t, abcd);
      final r = row(t, over);
      // Ver rechts in de regel: de hele breedte telt.
      final g = await drag(
          t, from, Offset(300, below ? r.bottom - 3 : r.top + 3));
      final y = edge == 4 ? row(t, 3).bottom : row(t, edge).top;
      expect(lineY(t), closeTo(y, 1));
      await g.up();
      await settle(t);
      expect(items(t), want);
      expect(t.takeException(), isNull);
      // Ongedaan maken in één stap.
      quill(t).undo();
      await settle(t);
      expect(items(t), abcd);
      quill(t).redo();
      await settle(t);
      expect(items(t), want);
      // En het is bewaard.
      await t.tap(find.byTooltip('Opslaan en sluiten'));
      await settle(t);
      expect([for (final l in linesOf(store.note('n')!.content)) l.plain], want);
      await stop(t);
    });
  }

  testWidgets('geen lijn als er niets verandert', (t) async {
    await start(t, abcd);
    final g = await drag(t, 1, row(t, 1).center);
    expect(lineY(t), isNull);
    await g.moveTo(Offset(300, row(t, 0).bottom - 2));
    await t.pump();
    expect(lineY(t), isNull);
    await g.moveTo(Offset(300, row(t, 2).top + 2));
    await t.pump();
    expect(lineY(t), isNull);
    await g.moveTo(Offset(300, row(t, 2).bottom - 2));
    await t.pump();
    expect(lineY(t), isNotNull);
    await g.cancel();
    await settle(t);
    expect(lineY(t), isNull);
    expect(items(t), abcd);
    await stop(t);
  });

  testWidgets('sub-items, gewone tekst en hoge regels', (t) async {
    final long = 'lang ' * 30;
    final list = ['aaa', '-sub1', '-sub2', long, '#tekst', 'ddd'];
    await start(t, list);
    expect(row(t, 3).height, greaterThan(60));
    // Omhoog op een sub-item: niet midden in de groep.
    var g = await drag(t, 3, Offset(300, row(t, 1).top + 3));
    expect(lineY(t), closeTo(row(t, 0).top, 1));
    await g.moveTo(Offset(300, row(t, 2).bottom - 3));
    await t.pump();
    expect(lineY(t), isNull, reason: 'daar staat hij al');
    await g.up();
    await settle(t);
    expect(items(t), list);
    // Groep onder de hoge regel; op de derde tekstregel is nog bovenste helft.
    g = await drag(t, 0, Offset(300, row(t, 3).center.dy - 4));
    expect(lineY(t), isNull);
    await g.moveTo(Offset(300, row(t, 3).center.dy + 4));
    await t.pump();
    expect(lineY(t), closeTo(row(t, 3).bottom, 1));
    await g.up();
    await settle(t);
    expect(items(t), [long, 'aaa', '-sub1', '-sub2', '#tekst', 'ddd']);
    // Sub-item los, voorbij de gewone tekst.
    g = await drag(t, 2, Offset(300, row(t, 4).bottom - 3));
    await g.up();
    await settle(t);
    expect(items(t), [long, 'aaa', '-sub2', '#tekst', 'ddd', '-sub1']);
    // Nooit los bovenaan.
    g = await drag(t, 2, Offset(300, row(t, 0).top + 2));
    expect(lineY(t), isNull);
    await g.up();
    await settle(t);
    expect(items(t).first, long);
    await stop(t);
  });

  testWidgets('greep kort en lang aanraken: geen cursor of toetsenbord',
      (t) async {
    await start(t, abcd);
    expect(t.testTextInput.isVisible, isFalse);
    final before = quill(t).selection;
    final r = row(t, 2);
    // Ook naast het icoon, en boven- en onderin de regel.
    for (final at in [
      t.getCenter(grip(2)),
      Offset(r.left + 2, r.top + 2),
      Offset(r.left + 38, r.bottom - 2),
    ]) {
      await t.tapAt(at);
      await settle(t);
      await t.longPressAt(at);
      await settle(t);
      await t.tapAt(at);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(at);
      await settle(t);
      expect(quill(t).selection, before, reason: '$at');
      expect(t.testTextInput.isVisible, isFalse, reason: '$at');
    }
    expect(buzz, isNotEmpty);
    expect(items(t), abcd);
    // De tekst zelf werkt nog gewoon.
    await t.tapAt(Offset(r.left + 90, r.center.dy));
    await settle(t);
    expect(t.testTextInput.isVisible, isTrue);
    await stop(t);
  });

  testWidgets('het vinkje blijft los te raken', (t) async {
    await start(t, abcd);
    final r = row(t, 1);
    await t.tapAt(Offset(r.left + 40 + 28 - 16, r.center.dy));
    await settle(t);
    expect(items(t), ['aaa', 'ccc', 'ddd']);
    expect(find.text('1 afgevinkt item'), findsOneWidget);
    // Verplaatsen laat het afgevinkte punt met rust.
    final g = await drag(t, 0, Offset(300, row(t, 1).bottom - 3));
    await g.up();
    await settle(t);
    expect(items(t), ['ccc', 'aaa', 'ddd']);
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect([for (final l in linesOf(store.note('n')!.content)) l.plain],
        ['ccc', 'aaa', 'ddd', 'bbb']);
    await stop(t);
  });

  testWidgets('open toetsenbord blijft open, cursor blijft in zijn tekst',
      (t) async {
    await start(t, abcd);
    await t.tapAt(Offset(row(t, 2).left + 90, row(t, 2).center.dy));
    await settle(t);
    expect(t.testTextInput.isVisible, isTrue);
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await settle(t);
    quill(t).updateSelection(
        const TextSelection.collapsed(offset: 9), ChangeSource.local); // c|cc
    await settle(t);
    final top = row(t, 0).top;
    final g = await drag(t, 2, Offset(300, row(t, 0).top + 3));
    expect(t.testTextInput.isVisible, isTrue);
    expect(row(t, 0).top, top);
    await g.up();
    await settle(t);
    expect(items(t), ['ccc', 'aaa', 'bbb', 'ddd']);
    expect(quill(t).selection, const TextSelection.collapsed(offset: 1));
    expect(t.testTextInput.isVisible, isTrue);
    await stop(t);
  });

  for (final (name, inset) in [('dicht', 0.0), ('open', 300.0)]) {
    testWidgets('lange lijst scrolt mee, toetsenbord $name', (t) async {
      final list = [for (var i = 0; i < 60; i++) 'punt $i'];
      await start(t, list);
      if (inset > 0) {
        await t.tapAt(Offset(row(t, 1).left + 90, row(t, 1).center.dy));
        t.view.viewInsets = FakeViewPadding(bottom: inset);
        await settle(t);
      }
      final area = t.getRect(find
          .ancestor(of: find.byType(QuillEditor), matching: find.byType(ListView))
          .first);
      ScrollPosition pos() => t
          .state<ScrollableState>(find
              .descendant(
                  of: find
                      .ancestor(
                          of: find.byType(QuillEditor),
                          matching: find.byType(ListView))
                      .first,
                  matching: find.byType(Scrollable))
              .first)
          .position;
      final g = await drag(t, 0, Offset(300, area.bottom - 4));
      for (var i = 0; i < 1200 && pos().extentAfter > 0; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(pos().extentAfter, 0);
      await g.moveTo(Offset(300, row(t, 59).bottom - 2));
      await t.pump();
      expect(lineY(t), closeTo(row(t, 59).bottom, 1));
      await g.up();
      await settle(t);
      expect(items(t).last, 'punt 0');
      expect(items(t).first, 'punt 1');
      await stop(t);
    });
  }

  testWidgets('met de muis', (t) async {
    await start(t, abcd, size: const Size(1200, 800));
    final g = await drag(t, 0, row(t, 3).bottomCenter - const Offset(0, 3),
        kind: PointerDeviceKind.mouse);
    await g.up();
    await settle(t);
    expect(items(t), ['bbb', 'ccc', 'ddd', 'aaa']);
    await stop(t);
  });
}
