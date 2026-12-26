import 'dart:io';

import 'package:eventfriend/screens/login_gate.dart';
import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// De editor in het echt: typen, app verlaten, terugkomen.
void main() {
  late Directory dir;
  final nav = GlobalKey<NavigatorState>();

  Future<void> start(WidgetTester t, {Widget? home}) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_e');
      await store.init(path: dir.path);
    });
    privateUnlocked = false;
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      home: home ?? const Scaffold(body: Text('thuis')),
    ));
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    // Schrijfacties zijn in de testklok gestart: om en om laten lopen.
    var done = false;
    store.close().whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(done, isTrue, reason: 'opslag sluit');
    dir.deleteSync(recursive: true);
  }

  /// Opslagactie uitvoeren terwijl de testklok doorloopt.
  Future<void> act(WidgetTester t, Future<void> Function() f) async {
    var done = false;
    f().whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(done, isTrue);
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  void life(WidgetTester t, List<AppLifecycleState> l) =>
      l.forEach(t.binding.handleAppLifecycleStateChanged);
  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden];
  const back = [AppLifecycleState.inactive, AppLifecycleState.resumed];

  Finder title() => find.byType(TextField).first;

  testWidgets('typen wordt vanzelf bewaard, één notitie', (t) async {
    await start(t);
    editNote(nav.currentContext!);
    await settle(t);
    await t.enterText(title(), 'Lens');
    expect(store.notes, isEmpty);
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(store.notes.single.title, 'Lens');
    await t.enterText(title(), 'Lens bestellen');
    // Meteen weg uit de app: niet wachten op de twee seconden.
    life(t, away);
    await settle(t);
    expect(store.notes.single.title, 'Lens bestellen');
    life(t, back);
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect(find.text('thuis'), findsOneWidget);
    expect(store.notes.single.title, 'Lens bestellen');
    await stop(t);
  });

  testWidgets('bekijken wijzigt niets, leeg blijft niet staan', (t) async {
    await start(t);
    await act(t, () => store.saveNote(Note(
        id: 'a',
        title: 'A',
        text: 'tekst',
        created: DateTime(2026),
        updated: DateTime(2026))));
    final before = store.note('a')!.updated;
    editNote(nav.currentContext!, note: store.note('a'));
    await settle(t);
    await t.pump(const Duration(seconds: 3));
    life(t, away);
    life(t, back);
    await settle(t);
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect(store.note('a')!.updated, before);

    editNote(nav.currentContext!);
    await settle(t);
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect(store.notes, hasLength(1));
    await stop(t);
  });

  testWidgets('aanvulling van de assistent tijdens het typen blijft',
      (t) async {
    await start(t);
    await act(t, () => store.saveNote(Note(
        id: 'a',
        title: 'A',
        text: 'tekst',
        created: DateTime(2026),
        updated: DateTime(2026))));
    editNote(nav.currentContext!, note: store.note('a'));
    await settle(t);
    await t.enterText(title(), 'B');
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    await act(t, () => store.applyRemote('note', 'a',
        {...store.note('a')!.toMap(), 'text': 'tekst plus', 'content': null}));
    await t.enterText(title(), 'C');
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect(store.notes, hasLength(1));
    expect(store.note('a')!.title, 'C');
    expect(store.note('a')!.text, 'tekst plus');
    await stop(t);
  });

  testWidgets('gesloten door een melding: tekst blijft', (t) async {
    await start(t);
    editNote(nav.currentContext!);
    await settle(t);
    await t.enterText(title(), 'Half');
    nav.currentState!.popUntil((r) => r.isFirst);
    await settle(t);
    expect(store.notes.single.title, 'Half');
    await stop(t);
  });

  testWidgets('verwijderen tijdens bewaren zet hem niet terug', (t) async {
    await start(t);
    editNote(nav.currentContext!);
    await settle(t);
    await t.enterText(title(), 'Weg');
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    await t.tap(find.byIcon(Icons.more_vert));
    await settle(t);
    await t.ensureVisible(find.text('Verwijderen'));
    await t.tap(find.text('Verwijderen'));
    await settle(t);
    await t.pump(const Duration(seconds: 3));
    await settle(t);
    expect(store.notes, isEmpty);
    expect(store.trashedNotes, hasLength(1));
    await stop(t);
  });

  testWidgets('privénotitie gaat op slot en vraagt de pincode', (t) async {
    await start(t);
    await act(t, () async {
      await store.setPrivatePin('1234');
      await store.saveNote(Note(
          id: 'p',
          title: 'Geheim',
          text: 'x',
          space: 'private',
          created: DateTime(2026),
          updated: DateTime(2026)));
    });
    privateUnlocked = true;
    editNote(nav.currentContext!, note: store.note('p'));
    await settle(t);
    await t.enterText(title(), 'Geheim plan');
    life(t, away);
    await settle(t);
    life(t, back);
    await settle(t);
    expect(find.text('Geheim plan'), findsNothing);
    expect(store.note('p')!.title, 'Geheim plan');
    await t.tap(find.text('Openen'));
    await settle(t);
    await t.enterText(find.byType(TextField), '1234');
    await t.tap(find.text('Openen').last);
    await settle(t);
    expect(find.text('Geheim plan'), findsOneWidget);
    await stop(t);
  });

  testWidgets('web: niet ingelogd toont het inlogscherm', (t) async {
    await start(t, home: const LoginGate(web: true, child: Text('dashboard')));
    expect(find.text('Inloggen'), findsOneWidget);
    expect(find.text('dashboard'), findsNothing);
    await t.tap(find.text('Doorgaan zonder account'));
    await settle(t);
    expect(find.text('dashboard'), findsOneWidget);
    await stop(t);
  });
}
