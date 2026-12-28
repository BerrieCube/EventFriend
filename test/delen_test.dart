import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/app_mode.dart';
import 'package:eventfriend/main_notes.dart' show NoteFriendHome;
import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Vanuit een andere app naar NoteFriend delen. De Android-kant is nagebootst.
void main() {
  late Directory dir;
  const channel = MethodChannel('notefriend/share');
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

  /// Wat Android nog heeft klaarstaan.
  var inbox = <Map<String, Object?>>[];
  final done = <String>[];

  Map<String, Object?> item(String id,
          {String title = '', String text = '', int images = 0, int failed = 0}) =>
      {
        'id': id,
        'title': title,
        'text': text,
        'images': images,
        'failed': failed
      };

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester t, {bool pin = false}) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    appMode = AppMode.noteFriend;
    addTearDown(() => appMode = AppMode.eventFriend);
    privateUnlocked = false;
    done.clear();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (c) async {
      switch (c.method) {
        case 'pending':
          return inbox;
        case 'image':
          return png;
        case 'done':
          final id = (c.arguments as Map)['id'] as String;
          done.add(id);
          inbox = [...inbox.where((m) => m['id'] != id)];
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_d');
      await store.init(path: dir.path);
      await store.setNotesSpace('all');
      if (pin) await store.setPin('1234');
      final now = DateTime.now();
      await store.saveNote(Note(
          id: 'oud', title: 'Bestaand', text: 'al hier', created: now, updated: now));
      await store.saveNote(Note(
          id: 'geheim',
          title: 'Geheime notitie',
          text: 'x',
          space: 'private',
          created: now,
          updated: now));
    });
    await t.pumpWidget(MaterialApp(
      theme: appTheme(),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      home: const NoteFriendHome(),
    ));
    await settle(t);
  }

  Future<void> stop(WidgetTester t) async {
    // Bewaren (ook de eerdere versie) eerst helemaal laten uitlopen.
    for (var i = 0; i < 5; i++) {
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

  /// Delen terwijl de app al draait.
  Future<void> share(WidgetTester t, Map<String, Object?> m) async {
    inbox = [...inbox, m];
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('shared')),
        (_) {});
    await settle(t);
  }

  void life(WidgetTester t, List<AppLifecycleState> l) =>
      l.forEach(t.binding.handleAppLifecycleStateChanged);
  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden];
  const back = [AppLifecycleState.inactive, AppLifecycleState.resumed];

  final question = find.text('Waar wil je dit bewaren?');
  List<Note> fresh() =>
      store.notes.where((n) => n.id != 'oud' && n.id != 'geheim').toList();

  setUp(() => inbox = []);

  testWidgets('app was dicht: link komt in een nieuwe notitie', (t) async {
    inbox = [item('a', title: 'Handleiding', text: 'https://example.com/x')];
    await start(t);
    expect(question, findsOneWidget);
    expect(find.text('Handleiding'), findsOneWidget);
    // Nog niets bewaard, ook niet na de wachttijd van het tussentijds bewaren.
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(fresh(), isEmpty);
    expect(done, isEmpty);

    await t.tap(find.text('Bewaren'));
    await settle(t);
    final n = fresh().single;
    expect((n.title, n.text.trim(), n.space),
        ('Handleiding', 'https://example.com/x', 'work'));
    expect(done, ['a']);
    expect(find.text('Bewaard in Werk'), findsOneWidget);
    await stop(t);
  }, variant: android);

  testWidgets('Privé kiezen: nooit in Werk, en de pincode blijft gelden',
      (t) async {
    await start(t, pin: true);
    final spaces = <String>{};
    void watch() => spaces.addAll(fresh().map((n) => n.space));
    store.addListener(watch);
    addTearDown(() => store.removeListener(watch));
    await share(t, item('a', text: 'vertrouwelijk'));
    await t.enterText(find.byType(TextField).first, 'Eigen titel');
    await t.tap(find.text('Privé').last);
    await settle(t);
    await t.pump(const Duration(seconds: 5));
    expect(fresh(), isEmpty);
    await t.tap(find.text('Bewaren'));
    await settle(t);
    expect(spaces, {'private'});
    expect(fresh().single.title, 'Eigen titel');
    // Terug in de lijst is niets van Privé te zien.
    expect(privateUnlocked, isFalse);
    expect(find.text('Eigen titel'), findsNothing);
    expect(find.text('Geheime notitie'), findsNothing);
    store.removeListener(watch);
    await stop(t);
  }, variant: android);

  testWidgets('foto\'s: pas opgeslagen na bewaren', (t) async {
    await start(t);
    await share(t, item('a', images: 2, failed: 1));
    expect(find.byType(Image), findsNWidgets(2));
    expect(find.textContaining('Eén foto kon niet'), findsOneWidget);
    await settle(t);
    expect(store.dirty.keys.where((k) => k.startsWith('photo|')), isEmpty);
    await t.tap(find.text('Bewaren'));
    await settle(t);
    expect(store.noteImages(fresh().single.id), hasLength(2));
    expect(done, ['a']);
    await stop(t);
  }, variant: android);

  testWidgets('weggooien laat niets achter', (t) async {
    await start(t);
    await share(t, item('a', text: 'toch niet', images: 1));
    await t.tap(find.text('Weggooien'));
    await settle(t);
    expect(fresh(), isEmpty);
    expect(store.dirty.keys.where((k) => k.startsWith('photo|')), isEmpty);
    expect(done, ['a']);
    expect(question, findsNothing);
    await stop(t);
  }, variant: android);

  testWidgets('open notitie met niet-bewaarde tekst blijft intact', (t) async {
    await start(t);
    await t.tap(find.text('Bestaand'));
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'Bezig met typen');
    await share(t, item('a', text: 'ertussendoor'));
    expect(question, findsOneWidget);
    await t.tap(find.text('Bewaren'));
    await settle(t);
    // Terug in de notitie waar je mee bezig was.
    expect(find.text('Bezig met typen'), findsOneWidget);
    await t.tap(find.byTooltip('Opslaan en sluiten'));
    await settle(t);
    expect(store.note('oud')!.title, 'Bezig met typen');
    expect(store.note('oud')!.text.trim(), 'al hier');
    expect(fresh().single.text.trim(), 'ertussendoor');
    await stop(t);
  }, variant: android);

  testWidgets('zonder keuze blijft het klaarstaan', (t) async {
    await start(t);
    await share(t, item('a', text: 'later'));
    // Een aangetikte melding sluit alles boven de lijst.
    Navigator.of(t.element(question)).popUntil((r) => r.isFirst);
    await settle(t);
    expect(question, findsNothing);
    expect(fresh(), isEmpty);
    expect(done, isEmpty);
    life(t, away);
    await settle(t);
    life(t, back);
    await settle(t);
    expect(question, findsOneWidget);
    await stop(t);
  }, variant: android);

  testWidgets('even naar een andere app: staat er nog, één keer', (t) async {
    await start(t, pin: true);
    await share(t, item('a', text: 'eerste'));
    await t.tap(find.text('Privé').last);
    await settle(t);
    life(t, away);
    await settle(t);
    life(t, back);
    await settle(t);
    expect(question, findsOneWidget);
    expect(fresh(), isEmpty);
    // Nog iets gedeeld: komt erbovenop, het eerste blijft eronder.
    await share(t, item('b', text: 'tweede'));
    await t.tap(find.text('Bewaren'));
    await settle(t);
    expect(done, ['b']);
    expect(question, findsOneWidget);
    await t.tap(find.text('Bewaren'));
    await settle(t);
    expect(done, ['b', 'a']);
    expect({for (final n in fresh()) n.text.trim(): n.space},
        {'eerste': 'private', 'tweede': 'work'});
    await stop(t);
  }, variant: android);

  testWidgets('terugknop bewaart, zoals bij elke notitie', (t) async {
    await start(t);
    await share(t, item('a', text: 'terug'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(fresh().single.text.trim(), 'terug');
    expect(done, ['a']);
    await stop(t);
  }, variant: android);
}
