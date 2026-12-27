import 'dart:io';

import 'package:eventfriend/job_changes.dart';
import 'package:eventfriend/screens/changes.dart';
import 'package:eventfriend/screens/common.dart';
import 'package:eventfriend/screens/hours.dart';
import 'package:eventfriend/screens/login_gate.dart';
import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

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
      await store.setPin('1234');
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

  testWidgets('herinnering kiezen en weer weghalen', (t) async {
    await start(t);
    editNote(nav.currentContext!);
    await settle(t);
    await t.enterText(title(), 'Lens');
    await t.tap(find.byTooltip('Herinnering'));
    await settle(t);
    await t.tap(find.text('Morgenochtend'));
    await settle(t);
    await t.pump(const Duration(seconds: 2)); // vanzelf bewaren
    await settle(t);
    final id = store.notes.single.id, at = store.reminderFor(id)!;
    expect([at.hour, at.isAfter(DateTime.now())], [9, true]);
    expect(find.text('morgen 09:00'), findsOneWidget);
    await t.tap(find.byTooltip('Herinnering'));
    await settle(t);
    await t.tap(find.text('Herinnering verwijderen'));
    await settle(t);
    expect(store.reminderFor(id), isNull);
    await stop(t);
  });

  testWidgets('uren: klus kiezen, overlap en ongedaan', (t) async {
    await start(t);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    await act(
        t,
        () => store.saveManualJob(Job(
            key: 'manual|1',
            calId: 'manual',
            title: 'Gala',
            location: '',
            description: '',
            start: day.add(const Duration(hours: 8)),
            end: day.add(const Duration(hours: 17)))));
    editEntry(nav.currentContext!);
    await settle(t);
    await t.tap(find.text('Anders, zelf invullen'));
    await settle(t);
    await t.tap(find.textContaining('Gala').last);
    await settle(t);
    await t.tap(find.text('Opslaan'));
    await settle(t);
    expect(store.hours.single.jobKey, 'manual|1');
    expect(store.hours.single.jobTitle, 'Gala');

    // Zelfde tijden nog een keer: eerst een waarschuwing.
    editEntry(nav.currentContext!);
    await settle(t);
    await t.tap(find.text('Opslaan'));
    await settle(t);
    expect(find.textContaining('Je hebt al uren'), findsOneWidget);
    expect(store.hours, hasLength(1));
    await t.tap(find.text('Annuleren'));
    await settle(t);

    editEntry(nav.currentContext!, entry: store.hours.single);
    await settle(t);
    await t.tap(find.text('Verwijderen'));
    await settle(t);
    expect(store.hours, isEmpty);
    await t.tap(find.text('Ongedaan'));
    await settle(t);
    expect(store.hours.single.jobTitle, 'Gala');
    await stop(t);
  });

  testWidgets('inklokken bij twee klussen vraagt welke', (t) async {
    await start(t);
    final now = DateTime.now();
    for (final n in ['Een', 'Twee']) {
      await act(
          t,
          () => store.saveManualJob(Job(
              key: 'manual|$n',
              calId: 'manual',
              title: n,
              location: '',
              description: '',
              start: now.subtract(const Duration(hours: 1)),
              end: now.add(const Duration(hours: 1)))));
    }
    clockInFlow(nav.currentContext!);
    await settle(t);
    await t.tap(find.text('Twee'));
    await settle(t);
    expect(store.running!.jobTitle, 'Twee');
    await stop(t);
  });

  testWidgets('wijziging verschijnt zonder het scherm te verversen', (t) async {
    await start(t, home: const Scaffold(body: ChangesCard()));
    expect(find.text('Gezien'), findsNothing);
    final d = DateTime.now().add(const Duration(days: 2));
    await act(
        t,
        () => Hive.box('sync').put('jobChanges', [
              JobChange(
                      jobKey: 'x',
                      calId: 'c',
                      title: 'Gala',
                      from: JobSnapshot(d, d.add(const Duration(hours: 8)), ''),
                      to: null,
                      at: d)
                  .toMap()
            ]));
    store.refresh();
    await settle(t);
    expect(find.text('Gala'), findsOneWidget);
    await t.tap(find.text('Gezien'));
    await settle(t);
    expect(find.text('Gala'), findsNothing);
    await stop(t);
  });

  testWidgets('ctrl+enter bewaart en sluit, enter alleen niet', (t) async {
    await start(t);
    editNote(nav.currentContext!);
    await settle(t);
    await t.enterText(title(), 'Snel');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(find.text('thuis'), findsNothing);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t);
    expect(find.text('thuis'), findsOneWidget);
    expect(store.notes.single.title, 'Snel');
    await stop(t);
  });

  testWidgets('oudere versie terugzetten, en dat ook weer terug', (t) async {
    await start(t);
    await act(t, () async {
      Note n(String text) => Note(
          id: 'v',
          title: 'Lijst',
          text: text,
          created: DateTime(2026),
          updated: DateTime(2026));
      await store.saveNote(n('eerst'));
      await store.applyRemote('note', 'v', n('overschreven').toMap());
    });
    editNote(nav.currentContext!, note: store.note('v'));
    await settle(t);
    await t.tap(find.byIcon(Icons.more_vert));
    await settle(t);
    await t.ensureVisible(find.text('Eerdere versies'));
    await t.tap(find.text('Eerdere versies'));
    await settle(t);
    await t.tap(find.textContaining('eerst'));
    await settle(t);
    await t.tap(find.text('Terugzetten'));
    await settle(t);
    expect(store.note('v')!.text, 'eerst');
    late List<String> texts;
    await act(t, () async =>
        texts = (await store.versionsOf('v')).map((v) => v.text).toList());
    expect(texts, ['overschreven', 'eerst']);
    await stop(t);
  });

  testWidgets('web: niet ingelogd toont het inlogscherm', (t) async {
    await start(t, home: const LoginGate(web: true, child: Text('dashboard')));
    expect(find.text('Eigen database toevoegen'), findsOneWidget);
    expect(find.text('dashboard'), findsNothing);
    // Bestaand account: het vertrouwde inlogscherm.
    await t.tap(find.text('Ik heb al een account'));
    await settle(t);
    expect(find.text('Inloggen'), findsOneWidget);
    await t.tap(find.text('Terug'));
    await settle(t);
    await t.tap(find.text('Offline gebruiken'));
    await settle(t);
    expect(find.text('dashboard'), findsOneWidget);
    expect(store.skipLogin, isTrue, reason: 'keuze onthouden');
    await stop(t);
  });

  testWidgets('Android: alleen een lege app stelt de vraag', (t) async {
    await start(t, home: const LoginGate(web: false, child: Text('dashboard')));
    expect(find.text('Offline gebruiken'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await act(t, () => store.saveManualJob(Job(
        key: 'manual|1', calId: 'manual', title: 'Klus', location: '',
        description: '', start: DateTime(2026), end: DateTime(2026))));
    await t.pumpWidget(const MaterialApp(
        home: LoginGate(web: false, child: Text('dashboard'))));
    expect(find.text('dashboard'), findsOneWidget,
        reason: 'bestaande gebruikers merken niets');
    await stop(t);
  });

  testWidgets('geheime sleutel wordt geweigerd en gewist', (t) async {
    await start(t, home: const LoginGate(web: true, child: Text('dashboard')));
    await act(t, () => applyStartChoice('offline'));
    await settle(t);
    expect(find.text('dashboard'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await act(t, () => applyStartChoice('database'));
    await t.pumpWidget(const MaterialApp(
        home: LoginGate(web: true, child: Text('dashboard'))));
    await settle(t);
    final fields = find.byType(TextField);
    await t.enterText(fields.at(0), 'https://voorbeeld.supabase.co');
    await t.enterText(fields.at(1), 'sb_secret_abc');
    await t.ensureVisible(find.text('Koppelen en inloggen'));
    await t.tap(find.text('Koppelen en inloggen'));
    await settle(t);
    expect(find.textContaining('geheime sleutel'), findsOneWidget);
    expect(find.text('sb_secret_abc'), findsNothing);
    expect(store.database, isNull);
    await stop(t);
  });
}
