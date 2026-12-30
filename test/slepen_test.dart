import 'dart:io';

import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Notities verslepen: de lijst scrolt mee aan de rand.
void main() {
  late Directory dir;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester t, Size size,
      {bool grid = true, int count = 80, int pinned = 0}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_s');
      await store.init(path: dir.path);
      await store.setNotesSpace('all');
      await store.setNotesGrid(grid);
      final now = DateTime.now();
      for (var i = 0; i < count; i++) {
        final n = Note(
            id: 'n$i',
            title: 'Notitie $i',
            text: 'Regel een\nRegel twee',
            tags: i == 1 ? ['kabels'] : [],
            pinned: i < pinned,
            // Vastgezet met een hoger nummer: elk deel heeft zijn eigen volgorde.
            order: i < pinned ? 1000.0 + i : i.toDouble(),
            created: now,
            updated: now);
        await store.saveNote(n);
      }
    });
    await t.pumpWidget(MaterialApp(
      theme: appTheme(),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      home: const NotesScreen(),
    ));
    await settle(t);
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    var done = false;
    store.close().whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(done, isTrue, reason: 'opslag sluit');
    dir.deleteSync(recursive: true);
  }

  ScrollPosition list(WidgetTester t) => t
      .stateList<ScrollableState>(find.byType(Scrollable))
      .map((s) => s.position)
      .firstWhere((p) =>
          p.axis == Axis.vertical &&
          p.hasContentDimensions &&
          p.maxScrollExtent > 300);

  Finder title(int i) => find.text('Notitie $i');
  Finder cardOf(int i) =>
      find.ancestor(of: title(i), matching: find.byType(NoteCard)).first;

  /// Zichtbaar deel van de lijst, dus zonder vaste balken.
  Rect area(WidgetTester t) => t.getRect(find
      .byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.vertical)
      .last);

  Future<void> run(WidgetTester t, double seconds) async {
    for (var i = 0; i < seconds * 60; i++) {
      await t.pump(const Duration(microseconds: 16667));
    }
  }

  Future<TestGesture> grab(WidgetTester t, int i,
      {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
    final g = await t.startGesture(t.getCenter(title(i)), kind: kind);
    await t.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(0, 25));
    await run(t, .1);
    return g;
  }

  /// Stil aan de rand houden tot het einde van de lijst.
  Future<void> holdToEnd(WidgetTester t, {required bool down}) async {
    for (var i = 0; i < 40; i++) {
      await run(t, .5);
      final p = list(t);
      if ((down ? p.extentAfter : p.extentBefore) == 0) return;
    }
    fail('einde van de lijst niet bereikt: ${list(t)}');
  }

  List<String> order() => [for (final n in store.notes) n.id];

  const phone = Size(360, 740), laptop = Size(1280, 800);
  for (final (name, size, grid) in const [
    ('telefoon raster', phone, true),
    ('telefoon lijst', phone, false),
    ('laptop raster', laptop, true),
    ('laptop lijst', laptop, false),
  ]) {
    testWidgets('$name: van boven tot onder de laatste, en weer terug',
        (t) async {
      await start(t, size, grid: grid);
      final x = t.getCenter(title(0)).dx;
      var g = await grab(t, 0);
      await g.moveTo(Offset(x, area(t).bottom - 4));
      await holdToEnd(t, down: true);
      await g.moveTo(t.getRect(cardOf(79)).bottomCenter - const Offset(0, 4));
      await run(t, .3);
      await g.up();
      await settle(t);
      expect(order().last, 'n0');
      expect(order().first, 'n1');
      expect(order()[78], 'n79');

      g = await grab(t, 0);
      await g.moveTo(Offset(x, area(t).top + 4));
      await holdToEnd(t, down: false);
      await g.moveTo(t.getCenter(title(1)));
      await run(t, .3);
      await g.up();
      await settle(t);
      expect(order().first, 'n0');
      expect(order().last, 'n79');
      await stop(t);
    });

    testWidgets('$name: stil houden en loslaten komt op de zichtbare plek',
        (t) async {
      await start(t, size, grid: grid);
      final x = t.getCenter(title(0)).dx;
      final g = await grab(t, 0);
      final at = Offset(x, area(t).bottom - 25);
      await g.moveTo(at);
      await run(t, 2);
      expect(list(t).pixels, greaterThan(200));
      // Zonder nog te bewegen: wat ligt er nu onder de vinger?
      int? under;
      for (var i = 1; i < 80; i++) {
        if (title(i).evaluate().isNotEmpty &&
            t.getRect(cardOf(i)).inflate(1).contains(at)) {
          under = i;
        }
      }
      await g.up();
      await settle(t);
      final o = order();
      if (under == null) {
        expect(o.first, 'n0', reason: 'tussen twee kaartjes: niets veranderd');
      } else {
        expect(o[o.indexOf('n0') + 1], 'n$under');
      }
      final still = list(t).pixels;
      await run(t, 1);
      expect(list(t).pixels, still, reason: 'gestopt na loslaten');
      await stop(t);
    });
  }

  testWidgets('sneller dichter bij de rand, stopt uit de zone en bij annuleren',
      (t) async {
    await start(t, phone);
    final a = area(t);
    final g = await grab(t, 0);
    Future<double> moved(double y) async {
      await g.moveTo(Offset(100, y));
      await run(t, .1);
      final from = list(t).pixels;
      await run(t, .5);
      return list(t).pixels - from;
    }

    expect(await moved(a.center.dy), 0);
    final slow = await moved(area(t).bottom - 70);
    final fast = await moved(area(t).bottom - 5);
    expect(slow, greaterThan(5));
    expect(fast, greaterThan(slow * 5));
    expect(await moved(a.center.dy), 0);
    expect(await moved(area(t).bottom - 5), greaterThan(0));
    await g.cancel();
    final still = list(t).pixels;
    await run(t, 1);
    expect(list(t).pixels, still);
    expect(order().first, 'n0');
    await stop(t);
  });

  testWidgets('alleen inhouden bij de rand selecteert en scrolt niet',
      (t) async {
    await start(t, phone);
    final a = area(t);
    final i = [for (var i = 0; i < 80; i++) i].lastWhere((i) =>
        title(i).evaluate().isNotEmpty &&
        t.getCenter(title(i)).dy < a.bottom - 3);
    expect(t.getCenter(title(i)).dy, greaterThan(a.bottom - 80));
    final g = await t.startGesture(t.getCenter(title(i)));
    await run(t, 2);
    await g.up();
    await settle(t);
    expect(list(t).pixels, 0);
    expect(find.byTooltip('Verwijderen').hitTestable(), findsOneWidget);
    expect(order(), [for (var i = 0; i < 80; i++) 'n$i']);
    await stop(t);
  });

  testWidgets('loslaten op zijn eigen plek verandert niets', (t) async {
    await start(t, phone);
    await t.runAsync(() async {});
    list(t).jumpTo(list(t).maxScrollExtent);
    await settle(t);
    list(t).jumpTo(list(t).maxScrollExtent);
    await settle(t);
    for (final i in [78, 79]) {
      await t.longPress(title(i));
      await settle(t);
      expect(order(), [for (var i = 0; i < 80; i++) 'n$i']);
      expect(find.byTooltip('Klaar'), findsOneWidget);
      await t.tap(find.byTooltip('Klaar'));
      await settle(t);
    }
    await stop(t);
  });

  testWidgets('vastgezette notitie scrolt zelf uit beeld en komt toch goed',
      (t) async {
    await start(t, phone, pinned: 1);
    final g = await grab(t, 0);
    await g.moveTo(Offset(100, area(t).bottom - 4));
    await holdToEnd(t, down: true);
    // Alleen de meegesleepte kopie bestaat nog.
    expect(
        find.descendant(of: find.byType(ListView), matching: title(0)),
        findsNothing);
    await g.moveTo(t.getRect(cardOf(79)).bottomCenter - const Offset(0, 4));
    await run(t, .3);
    await g.up();
    await settle(t);
    expect(order().last, 'n0');
    expect(store.note('n0')!.pinned, isFalse);
    expect(t.takeException(), isNull);
    await stop(t);
  });

  testWidgets('vóór de eerste overige notitie, met vastgezette erboven',
      (t) async {
    await start(t, phone, pinned: 2);
    final g = await grab(t, 4);
    await g.moveTo(t.getCenter(title(2)));
    await run(t, .3);
    await g.up();
    await settle(t);
    expect(order().take(4), ['n0', 'n1', 'n4', 'n2']);
    expect(store.note('n4')!.pinned, isFalse);
    await stop(t);
  });

  testWidgets('korte lijst: in de lege ruimte eronder is achteraan', (t) async {
    await start(t, phone, count: 5);
    final g = await grab(t, 1);
    await g.moveTo(Offset(100, area(t).bottom - 30));
    await run(t, .3);
    await g.up();
    await settle(t);
    expect(order(), ['n0', 'n2', 'n3', 'n4', 'n1']);
    await stop(t);
  });

  testWidgets('muis: scrolt mee, en een label in het zijmenu werkt', (t) async {
    await start(t, laptop);
    final x = t.getCenter(title(0)).dx;
    final g = await grab(t, 0, kind: PointerDeviceKind.mouse);
    await g.moveTo(Offset(x, area(t).bottom - 4));
    await run(t, 1);
    final at = list(t).pixels;
    expect(at, greaterThan(300));
    // Boven het zijmenu staat de lijst stil, ook laag op het scherm.
    await g.moveTo(Offset(60, area(t).bottom - 4));
    await run(t, .2);
    final still = list(t).pixels;
    await run(t, .5);
    expect(list(t).pixels, still);
    await g.moveTo(t.getCenter(find.text('kabels').first));
    await run(t, .2);
    await g.up();
    await settle(t);
    expect(store.note('n0')!.tags, ['kabels']);
    expect(order().first, 'n0');
    await stop(t);
  });

  testWidgets('gewoon scrollen blijft werken', (t) async {
    await start(t, phone);
    await t.fling(title(4), const Offset(0, -300), 1500);
    await settle(t);
    expect(list(t).pixels, greaterThan(300));
    expect(find.byTooltip('Klaar'), findsNothing);
    await stop(t);
  });
}
