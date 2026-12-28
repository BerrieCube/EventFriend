import 'dart:io';

import 'package:eventfriend/main.dart' show HomeShell;
import 'package:eventfriend/main_notes.dart' show NoteFriendHome;
import 'package:eventfriend/screens/common.dart' show tabBack;
import 'package:eventfriend/note_color.dart';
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

  Future<void> start(WidgetTester t, Size size,
      {bool trashed = false,
      bool archived = false,
      bool jobs = false,
      Widget home = const NotesScreen()}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_s');
      await store.init(path: dir.path);
      await store.setNotesSpace(jobs ? 'jobs' : 'all');
      final now = DateTime.now();
      for (var i = 0; i < 80; i++) {
        final n = Note(
            id: 'n$i',
            title: 'Notitie $i',
            text: 'Regel een\nRegel twee',
            space: jobs ? 'jobs' : 'work',
            jobKey: jobs ? 'cal|klus' : null,
            jobTitle: jobs ? 'Klus' : null,
            archived: archived,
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
      home: home,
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

  Future<void> menu(WidgetTester t, String item) async {
    await t.tap(find.byTooltip('Menu'));
    await settle(t);
    await t.tap(find.text(item).last);
    await settle(t);
  }

  for (final view in ['archief', 'prullenbak', 'klussen']) {
    testWidgets('$view: balk bedekt de onderste notitie niet', (t) async {
      const size = Size(360, 740);
      // Android-navigatiebalk meerekenen.
      t.view.padding = const FakeViewPadding(top: 24, bottom: 48);
      t.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      await start(t, size,
          trashed: view == 'prullenbak',
          archived: view == 'archief',
          jobs: view == 'klussen');
      if (view == 'archief') await menu(t, 'Archief');
      if (view == 'prullenbak') await menu(t, 'Prullenbak');

      // De lengte is eerst een schatting: doorgaan tot het echte einde.
      while (list(t).pixels < list(t).maxScrollExtent) {
        list(t).jumpTo(list(t).maxScrollExtent);
        await settle(t);
      }
      final end = list(t).maxScrollExtent;
      // De onderste kaart.
      Finder? last;
      for (var i = 0; i < 80; i++) {
        final f = find.text('Notitie $i');
        if (f.evaluate().isEmpty) continue;
        if (last == null || t.getCenter(f).dy > t.getCenter(last).dy) last = f;
      }
      final cardOf =
          find.ancestor(of: last!, matching: find.byType(NoteCard)).first;
      final rect = t.getRect(cardOf);

      await t.longPress(last);
      await settle(t);
      final bar = t.getRect(find.byTooltip('Klaar'));
      expect(t.getRect(cardOf), rect, reason: 'verspringt niet');
      expect(rect.bottom, lessThanOrEqualTo(bar.top));
      expect(list(t).maxScrollExtent, end);

      await t.tap(action('Klaar'));
      await settle(t);
      expect(t.getRect(cardOf), rect, reason: 'verspringt niet bij sluiten');
      await stop(t);
    });
  }

  testWidgets('draaien tijdens het selecteren: selectie en plek blijven',
      (t) async {
    await start(t, const Size(360, 740));
    await t.longPress(await scrollDown(t, const Size(360, 740)));
    await settle(t);
    // Telefoon liggend, en een tablet die breed genoeg is voor de balk boven.
    for (final size in const [Size(740, 360), Size(1100, 700), Size(360, 740)]) {
      t.view.physicalSize = size;
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.text('1').hitTestable(), findsOneWidget, reason: '$size');
      expect(action('Verwijderen'), findsOneWidget, reason: '$size');
      expect(list(t).pixels, greaterThan(500), reason: '$size');
      final y = t.getCenter(action('Verwijderen')).dy;
      expect(y > size.height / 2, size.width < 1000, reason: '$size');
    }
    await stop(t);
  });

  for (final MapEntry(key: name, value: size)
      in {'smalle telefoon': const Size(320, 640), ...sizes}.entries) {
    testWidgets('grote letters op $name: alle acties passen', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await start(t, size);
      await t.longPress(find.text('Notitie 0'));
      await settle(t);
      expect(t.takeException(), isNull);
      for (final tip in [
        'Klaar',
        'Vastzetten / losmaken',
        'Kleur',
        'Verwijderen'
      ]) {
        expect(action(tip), findsOneWidget, reason: tip);
        final r = t.getRect(find.byTooltip(tip));
        expect(r.left >= 0 && r.right <= size.width, isTrue, reason: tip);
      }
      await stop(t);
    });
  }

  for (final MapEntry(key: name, value: home) in <String, Widget>{
    'NoteFriend': const NoteFriendHome(),
    'EventFriend': const HomeShell(),
  }.entries) {
    testWidgets('$name: terugknop van Android sluit eerst de selectie',
        (t) async {
      await start(t, const Size(360, 740), home: home);
      if (name == 'EventFriend') {
        await t.tap(find.text('Notities').last);
        await settle(t);
      }
      await t.longPress(find.text('Notitie 0'));
      await settle(t);
      expect(action('Verwijderen'), findsOneWidget);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.byTooltip('Klaar'), findsNothing);
      expect(find.text('Notitie 0').hitTestable(), findsOneWidget);
      await stop(t);
    });
  }

  Color? cardColor(WidgetTester t, String title) => t
      .widget<Material>(find
          .descendant(
              of: find
                  .ancestor(of: find.text(title), matching: find.byType(NoteCard))
                  .first,
              matching: find.byType(Material))
          .first)
      .color;

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('$name: twee notities tegelijk een kleur, en weer weg',
        (t) async {
      await start(t, size);
      final plain = cardColor(t, 'Notitie 0');
      await t.longPress(find.text('Notitie 0'));
      await settle(t);
      await t.tap(find.text('Notitie 1'));
      await settle(t);
      await t.tap(action('Kleur'));
      await settle(t);
      expect(find.text('Kleur voor 2 notities'), findsOneWidget);
      await t.tap(find.byTooltip('Blauw'));
      await settle(t);
      expect(store.note('n0')!.color, 'blue');
      expect(store.note('n1')!.color, 'blue');
      expect(store.note('n2')!.toMap().containsKey('color'), isFalse);
      expect(cardColor(t, 'Notitie 0'), noteColorOf('blue')!.background);
      expect(cardColor(t, 'Notitie 2'), plain);
      expect(find.byTooltip('Klaar'), findsNothing);

      // Ook in de lijstweergave.
      await t.tap(find.byTooltip('Lijstweergave'));
      await settle(t);
      expect(cardColor(t, 'Notitie 1'), noteColorOf('blue')!.background);

      await t.longPress(find.text('Notitie 0'));
      await settle(t);
      await t.tap(action('Kleur'));
      await settle(t);
      await t.tap(find.byTooltip('Geen kleur'));
      await settle(t);
      expect(cardColor(t, 'Notitie 0'), plain);
      expect(cardColor(t, 'Notitie 1'), noteColorOf('blue')!.background);
      await stop(t);
    });
  }

  testWidgets('kleur kiezen in de notitie', (t) async {
    await start(t, const Size(400, 800));
    await t.tap(find.text('Notitie 0'));
    await settle(t);
    await t.tap(find.byTooltip('Meer'));
    await settle(t);
    await t.tap(find.byTooltip('Groen'));
    await settle(t);
    Navigator.of(t.element(find.byTooltip('Groen'))).pop();
    await settle(t);
    final green = noteColorOf('green')!.background;
    expect(t.widgetList<Scaffold>(find.byType(Scaffold)).last.backgroundColor,
        green);
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect(store.note('n0')!.color, 'green');
    expect(cardColor(t, 'Notitie 0'), green);
    await stop(t);
  });
}
