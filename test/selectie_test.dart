import 'dart:io';

import 'package:eventfriend/screens/common.dart' show tabBack;
import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Notities selecteren: de acties zijn altijd in beeld, zonder scrollen.
void main() {
  late Directory dir;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester t, Size size, {bool trashed = false}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_s');
      await store.init(path: dir.path);
      await store.setNotesSpace('all');
      final now = DateTime.now();
      for (var i = 0; i < 80; i++) {
        final n = Note(
            id: 'n$i',
            title: 'Notitie $i',
            text: 'Regel een\nRegel twee',
            space: 'work',
            order: i.toDouble(),
            created: now,
            updated: now);
        await store.saveNote(n);
        if (trashed) await store.trashNote(n);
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
          p.maxScrollExtent > 1000);

  /// Ver naar beneden; geeft een notitie midden in beeld.
  Future<Finder> scrollDown(WidgetTester t, Size size) async {
    list(t).jumpTo(1500);
    await settle(t);
    for (var i = 0; i < 80; i++) {
      final f = find.text('Notitie $i');
      if (f.evaluate().isEmpty) continue;
      final y = t.getCenter(f).dy;
      if (y > size.height * .4 && y < size.height * .7) return f;
    }
    fail('geen notitie in beeld');
  }

  Finder action(String tip) => find.byTooltip(tip).hitTestable();

  const sizes = {'telefoon': Size(360, 740), 'laptop': Size(1280, 800)};
  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('$name: ver naar beneden inhouden en verwijderen', (t) async {
      await start(t, size);
      final note = await scrollDown(t, size);
      final title = t.widget<Text>(note).data!;
      final id = 'n${title.split(' ').last}';
      final offset = list(t).pixels, y = t.getCenter(note).dy;

      await t.longPress(note);
      await settle(t);

      expect(find.text('1').hitTestable(), findsOneWidget);
      for (final tip in [
        'Klaar',
        'Vastzetten / losmaken',
        'Labels',
        'Archiveren',
        'Verwijderen'
      ]) {
        expect(action(tip), findsOneWidget, reason: tip);
      }
      expect(list(t).pixels, offset, reason: 'lijst verspringt niet');
      expect(t.getCenter(find.text(title)).dy, y);

      await t.tap(action('Verwijderen'));
      await settle(t);
      expect(store.trashedNotes.map((n) => n.id), [id]);
      expect(action('Verwijderen'), findsNothing);
      expect(list(t).pixels, offset);
      await stop(t);
    });

    testWidgets('$name: kruisje en terugknop sluiten de selectie', (t) async {
      await start(t, size);
      // Ook bovenaan de lijst mag er niets verspringen.
      final first = find.text('Notitie 0');
      final y = t.getCenter(first).dy;
      await t.longPress(first);
      await settle(t);
      expect(t.getCenter(first).dy, y);
      await t.tap(action('Klaar'));
      await settle(t);
      expect(find.byTooltip('Klaar'), findsNothing);
      expect(t.getCenter(first).dy, y);

      await t.longPress(first);
      await settle(t);
      await t.tap(find.text('Notitie 1'));
      await settle(t);
      expect(find.text('2').hitTestable(), findsOneWidget);
      expect(tabBack['notes']!(), isTrue);
      await settle(t);
      expect(find.byTooltip('Klaar'), findsNothing);
      expect(store.trashedNotes, isEmpty);
      await stop(t);
    });

    testWidgets('$name: slepen verplaatst nog steeds', (t) async {
      await start(t, size);
      final g = await t.startGesture(t.getCenter(find.text('Notitie 3')));
      await t.pump(const Duration(milliseconds: 700));
      final to = t.getCenter(find.text('Notitie 0'));
      await g.moveTo(to + const Offset(4, 4));
      await t.pump(const Duration(milliseconds: 200));
      await g.moveTo(to);
      await t.pump(const Duration(milliseconds: 200));
      await g.up();
      await settle(t);
      expect(store.note('n3')!.order, lessThan(store.note('n0')!.order));
      expect(find.byTooltip('Klaar'), findsNothing);
      await stop(t);
    });

    testWidgets('$name: prullenbak, herstellen en definitief weg', (t) async {
      await start(t, size, trashed: true);
      if (name == 'telefoon') {
        await t.tap(find.byTooltip('Menu'));
        await settle(t);
      }
      await t.tap(find.text('Prullenbak').last);
      await settle(t);
      var note = await scrollDown(t, size);
      await t.longPress(note);
      await settle(t);
      expect(action('Definitief verwijderen'), findsOneWidget);
      await t.tap(action('Herstellen'));
      await settle(t);
      expect(store.trashedNotes.length, 79);

      note = await scrollDown(t, size);
      await t.longPress(note);
      await settle(t);
      await t.tap(action('Definitief verwijderen'));
      await settle(t);
      expect(find.textContaining('niet ongedaan'), findsOneWidget);
      await stop(t);
    });
  }

  testWidgets('zoeken: selecteren sluit het toetsenbord', (t) async {
    await start(t, sizes['telefoon']!);
    await t.enterText(find.byType(TextField), 'Notitie');
    await settle(t);
    expect(t.testTextInput.isVisible, isTrue);
    await t.longPress(find.text('Notitie 2'));
    await settle(t);
    expect(t.testTextInput.isVisible, isFalse);
    expect(action('Verwijderen'), findsOneWidget);
    // Verder zoeken sluit de selectie: niets verwijderen wat je niet ziet.
    await t.enterText(find.byType(TextField), 'Notitie 7');
    await settle(t);
    expect(find.byTooltip('Verwijderen'), findsNothing);
    await stop(t);
  });
}
