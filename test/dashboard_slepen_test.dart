import 'dart:io';
import 'dart:math';

import 'package:eventfriend/calc/defs.dart';
import 'package:eventfriend/screens/dashboard.dart';
import 'package:eventfriend/screens/dashboard_drop.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Zet blokken neer zoals het dashboard dat doet: elk blok 100 breed per kolom.
List<Rect> place(List<int> spans, int cols, List<double> heights) {
  final rows = dashRows(spans, cols), out = <Rect>[];
  var x = 0.0, y = 0.0, high = 0.0;
  for (var i = 0; i < spans.length; i++) {
    if (i > 0 && rows[i] != rows[i - 1]) {
      x = 0;
      y += high + 8;
      high = 0;
    }
    final w = spans[i] * 100.0 + (spans[i] - 1) * 8;
    out.add(Rect.fromLTWH(x, y, w, heights[i]));
    x += w + 8;
    high = max(high, heights[i]);
  }
  return out;
}

/// Klopt de lijn van vóór het loslaten met de plek van het blok erna?
String? wrongLanding(
    int from, int index, Rect line, List<Rect> old, List<Rect> now) {
  final others = [...old]..removeAt(from);
  final moved = now[index];
  final nowOthers = [...now]..removeAt(index);
  bool near(double a, double b) => (a - b).abs() < 1;
  if (line.width < line.height) {
    // Staand: het blok staat direct naast een blok waar de lijn tegenaan zat.
    for (var i = 0; i < others.length; i++) {
      final o = others[i], m = nowOthers[i];
      if (o.bottom <= line.top || o.top >= line.bottom) continue;
      if (near(o.right + 4, line.center.dx) &&
          near(m.right + 8, moved.left) &&
          near(m.top, moved.top)) {
        return null;
      }
      if (near(o.left - 4, line.center.dx) &&
          near(moved.right + 8, m.left) &&
          near(m.top, moved.top)) {
        return null;
      }
    }
    return 'staande lijn, maar het blok staat er niet naast';
  }
  if (!near(moved.left, line.left) || !near(moved.width, line.width)) {
    return 'liggende lijn is niet waar het blok komt';
  }
  for (var i = 0; i < others.length; i++) {
    if (others[i].center.dy < line.center.dy
        ? nowOthers[i].bottom > moved.top
        : nowOthers[i].top < moved.bottom) {
      return 'blok $i staat aan de verkeerde kant van de lijn';
    }
  }
  return null;
}

void main() {
  test('elke indeling, elk blok, elke plek: landt precies op de lijn', () {
    final rnd = Random(7);
    var checked = 0, ownRow = 0;
    for (var round = 0; round < 600; round++) {
      final cols = 2 + rnd.nextInt(5), n = 2 + rnd.nextInt(8);
      final spans = [for (var i = 0; i < n; i++) 1 + rnd.nextInt(2)];
      final heights = [for (var i = 0; i < n; i++) 50.0 + rnd.nextInt(120)];
      final from = rnd.nextInt(n), old = place(spans, cols, heights);
      final slots = <int>{};
      final bottom = old.map((b) => b.bottom).reduce(max);
      for (var y = -10.0; y < bottom + 40; y += 9) {
        for (var x = 1.0; x < cols * 108; x += 13) {
          final d = dashDrop(
              from: from,
              at: Offset(x, y),
              blocks: old,
              spans: spans,
              cols: cols,
              gap: 8);
          if (d == null) continue;
          expect(d.index, isNot(from), reason: 'lijn terwijl niets verandert');
          slots.add(d.index);
          List<T> move<T>(List<T> l) {
            final c = [...l];
            return c..insert(d.index, c.removeAt(from));
          }

          final now = place(move(spans), cols, move(heights));
          checked++;
          // Eén uitzondering, alleen bij drie of meer kolommen: door het
          // doorschuiven past het blok naast geen van beide buren en krijgt
          // het een eigen rij. De lijn staat dan tussen de twee blokken waar
          // het ook echt tussen komt.
          final alone =
              now.where((b) => (b.top - now[d.index].top).abs() < 1).length ==
                  1;
          if (alone && d.line.height > d.line.width) {
            final before = d.index > from ? d.index : d.index - 1;
            expect(cols, greaterThan(2));
            expect(old[before].right + 4, closeTo(d.line.center.dx, .1));
            expect(old[before + 1].left - 4, closeTo(d.line.center.dx, .1));
            expect(old[before].top, old[before + 1].top);
            ownRow++;
            continue;
          }
          expect(wrongLanding(from, d.index, d.line, old, now), isNull,
              reason: 'kolommen $cols, breedtes $spans, blok $from, '
                  'vinger $x,$y, lijn ${d.line}, plek ${d.index}');
        }
      }
      if (from != 0) expect(slots, contains(0), reason: 'vooraan');
      if (from != n - 1) expect(slots, contains(n - 1), reason: 'achteraan');
    }
    expect(checked, greaterThan(50000));
    expect(ownRow / checked, lessThan(.05));
  });

  // ---------------------------------------------------------------- Scherm
  late Directory dir;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// [wide]: per blok breed of smal. Elk blok is een andere calculator.
  Future<void> start(WidgetTester t, Size size, List<bool> wide) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_d');
      await store.init(path: dir.path);
      await store.setDashboard([
        for (final (i, w) in wide.indexed)
          DashItem('calc', wide: w, ref: calculators[i].id).toMap()
      ]);
    });
    await t.pumpWidget(MaterialApp(
      theme: appTheme(),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      home: const DashboardScreen(),
    ));
    await settle(t);
    await t.tap(find.byTooltip('Startscherm indelen'));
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

  Future<void> run(WidgetTester t, double seconds) async {
    for (var i = 0; i < seconds * 60; i++) {
      await t.pump(const Duration(microseconds: 16667));
    }
  }

  final line = find.byKey(const ValueKey('dash_line'));
  Finder blocks() => find.ancestor(
      of: find.byTooltip('Verwijderen'),
      matching: find.byWidgetPredicate((w) =>
          w is SizedBox && w.key is GlobalKey && w.width != double.infinity));
  Rect rect(WidgetTester t, int i) => t.getRect(blocks().at(i));
  List<Rect> rects(WidgetTester t) =>
      [for (var i = 0; i < blocks().evaluate().length; i++) rect(t, i)];
  List<int> order() => [
        for (final m in store.dashboard!)
          calculators.indexWhere((c) => c.id == m['ref'])
      ];
  ScrollPosition list(WidgetTester t) =>
      t.state<ScrollableState>(find.byType(Scrollable).first).position;

  Future<TestGesture> grab(WidgetTester t, int i) async {
    final g = await t.startGesture(rect(t, i).center);
    await t.pump(const Duration(milliseconds: 600));
    return g;
  }

  /// Sleept blok [from] naar [to], controleert de lijn en laat los.
  Future<void> drag(WidgetTester t, int from, Offset to,
      {required bool upright, required List<int> result}) async {
    final old = rects(t);
    final g = await grab(t, from);
    await g.moveTo(to);
    await run(t, .1);
    expect(line, findsOneWidget);
    final l = t.getRect(line);
    expect(l.height > l.width, upright, reason: 'richting van de lijn: $l');
    await g.up();
    await settle(t);
    expect(line, findsNothing);
    expect(order(), result);
    expect(wrongLanding(from, result.indexOf(from), l, old, rects(t)), isNull);
  }

  const phone = Size(390, 1400), laptop = Size(1280, 1000);

  testWidgets('telefoon, breed onder elkaar: ervoor, erna, voor- en achteraan',
      (t) async {
    await start(t, phone, [true, true, true, true]);
    Offset top(int i) => rect(t, i).topCenter + const Offset(0, 8);
    Offset bottom(int i) => rect(t, i).bottomCenter - const Offset(0, 8);
    await drag(t, 0, bottom(1), upright: false, result: [1, 0, 2, 3]);
    await t.runAsync(() => store.setDashboard([
          for (var i = 0; i < 4; i++)
            DashItem('calc', wide: true, ref: calculators[i].id).toMap()
        ]));
    await settle(t);
    await drag(t, 0, top(2), upright: false, result: [1, 0, 2, 3]);
    await stop(t);
  });

  for (final (name, size, wide, from, to, dx, dy, upright, result) in const [
    (
      'breed omhoog, voor',
      phone,
      [true, true, true, true],
      3,
      1,
      .5,
      .1,
      false,
      [0, 3, 1, 2]
    ),
    (
      'breed omhoog, na',
      phone,
      [true, true, true, true],
      3,
      1,
      .5,
      .9,
      false,
      [0, 1, 3, 2]
    ),
    (
      'breed naar vooraan',
      phone,
      [true, true, true, true],
      2,
      0,
      .5,
      .1,
      false,
      [2, 0, 1, 3]
    ),
    (
      'breed naar achteraan',
      phone,
      [true, true, true, true],
      1,
      3,
      .5,
      .9,
      false,
      [0, 2, 3, 1]
    ),
    (
      'smal naast elkaar, omlaag na',
      phone,
      [false, false, false, false],
      0,
      3,
      .9,
      .5,
      true,
      [1, 2, 3, 0]
    ),
    (
      'smal naast elkaar, omlaag voor',
      phone,
      [false, false, false, false],
      0,
      3,
      .1,
      .5,
      true,
      [1, 2, 0, 3]
    ),
    (
      'smal naast elkaar, omhoog voor',
      phone,
      [false, false, false, false],
      3,
      0,
      .1,
      .5,
      true,
      [3, 0, 1, 2]
    ),
    (
      'smal naast elkaar, omhoog na',
      phone,
      [false, false, false, false],
      3,
      0,
      .9,
      .5,
      true,
      [0, 3, 1, 2]
    ),
    (
      'smal naar buurman ernaast',
      phone,
      [false, false, false, false],
      0,
      1,
      .9,
      .5,
      true,
      [1, 0, 2, 3]
    ),
    (
      'breed boven een rij smalle',
      phone,
      [false, false, true, true],
      3,
      1,
      .5,
      .1,
      false,
      [3, 0, 1, 2]
    ),
    (
      'breed onder een rij smalle',
      phone,
      [true, false, false, true],
      0,
      1,
      .5,
      .9,
      false,
      [1, 2, 0, 3]
    ),
    (
      'laptop, breed naast elkaar na',
      laptop,
      [true, true, true, true],
      0,
      1,
      .9,
      .5,
      true,
      [1, 0, 2, 3]
    ),
    (
      'laptop, breed naar vooraan',
      laptop,
      [true, true, true, true],
      3,
      0,
      .1,
      .5,
      true,
      [3, 0, 1, 2]
    ),
    (
      'laptop, smal tussen brede',
      laptop,
      [true, false, true, false],
      3,
      0,
      .9,
      .5,
      true,
      [0, 3, 1, 2]
    ),
  ]) {
    testWidgets('landt op de lijn: $name', (t) async {
      await start(t, size, wide);
      final r = rect(t, to);
      await drag(t, from, r.topLeft + Offset(r.width * dx, r.height * dy),
          upright: upright, result: result);
      await stop(t);
    });
  }

  testWidgets('onder alle blokken loslaten: helemaal achteraan', (t) async {
    await start(t, phone, [true, true, true]);
    await drag(t, 0, const Offset(60, 1300), upright: false, result: [1, 2, 0]);
    await stop(t);
  });

  testWidgets('geen lijn als loslaten niets verandert', (t) async {
    await start(t, phone, [true, true, true]);
    final g = await grab(t, 1);
    for (final to in [
      rect(t, 1).center + const Offset(0, 20),
      rect(t, 0).bottomCenter - const Offset(0, 8),
      rect(t, 2).topCenter + const Offset(0, 8),
      const Offset(200, 20), // boven de lijst
    ]) {
      await g.moveTo(to);
      await run(t, .1);
      expect(line, findsNothing, reason: '$to');
    }
    await g.up();
    await settle(t);
    expect(order(), [0, 1, 2]);
    await stop(t);
  });

  testWidgets('afgebroken slepen: lijn weg, niets veranderd', (t) async {
    await start(t, phone, [true, true, true]);
    final g = await grab(t, 0);
    await g.moveTo(rect(t, 2).bottomCenter - const Offset(0, 8));
    await run(t, .1);
    expect(line, findsOneWidget);
    await g.cancel();
    await settle(t);
    expect(line, findsNothing);
    expect(order(), [0, 1, 2]);
    await stop(t);
  });

  testWidgets('indeling verandert tijdens het slepen: niets overschreven',
      (t) async {
    await start(t, phone, [true, true, true]);
    final g = await grab(t, 2);
    await g.moveTo(rect(t, 0).topCenter + const Offset(0, 8));
    await run(t, .1);
    expect(line, findsOneWidget);
    await t.runAsync(() => store.setDashboard(
        [DashItem('calc', wide: true, ref: calculators[0].id).toMap()]));
    await settle(t);
    expect(line, findsNothing);
    await g.up();
    await settle(t);
    expect(order(), [0]);
    await stop(t);
  });

  for (final (name, size) in const [
    ('telefoon', Size(390, 700)),
    ('laptop', Size(1280, 500)),
  ]) {
    testWidgets(
        '$name: stilstaande vinger aan de rand scrolt door, heen en '
        'terug, en het blok landt op de lijn', (t) async {
      final n = min(calculators.length, 16);
      await start(t, size, List.filled(n, true));
      expect(list(t).maxScrollExtent, greaterThan(200));
      final area = t.getRect(find.byType(ListView));

      var g = await grab(t, 0);
      final down = Offset(area.width / 4, area.bottom - 4);
      await g.moveTo(down);
      // Vanaf hier beweegt de vinger niet meer.
      await run(t, .3);
      final early = list(t).pixels;
      expect(early, greaterThan(0));
      await run(t, 12);
      expect(list(t).extentAfter, 0);
      expect(line, findsOneWidget);
      var l = t.getRect(line);
      await g.up();
      await settle(t);
      expect(order().last, 0);
      expect(l.top, greaterThan(area.top));
      final end = list(t).pixels;
      await run(t, 1);
      expect(list(t).pixels, end, reason: 'na loslaten staat de lijst stil');

      g = await grab(t, n - 1);
      await g.moveTo(Offset(area.width / 8, area.top + 6));
      await run(t, 12);
      expect(list(t).pixels, 0);
      expect(line, findsOneWidget);
      l = t.getRect(line);
      expect(area.contains(l.center), isTrue, reason: 'lijn in beeld: $l');
      await g.up();
      await settle(t);
      expect(order().first, 0);
      await stop(t);
    });
  }

  testWidgets('halverwege scrollen met stilstaande vinger: de lijn loopt mee',
      (t) async {
    await start(t, const Size(390, 700), List.filled(15, true));
    final g = await grab(t, 0);
    await g.moveTo(const Offset(195, 640));
    await run(t, .1);
    final seen = <double>{};
    for (var i = 0; i < 12; i++) {
      await run(t, .1);
      if (line.evaluate().isEmpty || list(t).extentAfter < 200) continue;
      final l = t.getRect(line);
      seen.add(l.top + list(t).pixels);
      expect((l.center.dy - 640).abs(), lessThan(80), reason: 'bij de vinger');
    }
    expect(seen.length, greaterThan(1));
    // Uit de randzone: stil, en dan loslaten.
    await g.moveTo(const Offset(195, 400));
    await run(t, .2);
    final old = rects(t);
    final l = t.getRect(line), p = list(t).pixels;
    await g.up();
    await settle(t);
    expect(list(t).pixels, p);
    expect(wrongLanding(0, order().indexOf(0), l, old, rects(t)), isNull);
    await stop(t);
  });
}
