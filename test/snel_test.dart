import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/app_mode.dart';
import 'package:eventfriend/main.dart' show HomeShell;
import 'package:eventfriend/main_notes.dart' show NoteFriendHome;
import 'package:eventfriend/screens/quick.dart' show QuickNoteCard;
import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Snel vastleggen: knop in de snelle instellingen en snelkoppelingen. De
/// Android-kant is nagebootst.
void main() {
  late Directory dir;
  const channel = MethodChannel('eventfriend/quick');
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

  /// Keuze die Android nog heeft klaarstaan.
  String? pending;
  var info = <String, Object?>{'here': true, 'addTile': true};
  final picked = <Object?>[];
  XFile? photo;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester t,
      {bool pin = false, bool noteFriend = true, Widget? home}) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    appMode = noteFriend ? AppMode.noteFriend : AppMode.eventFriend;
    addTearDown(() => appMode = AppMode.eventFriend);
    privateUnlocked = false;
    picked.clear();
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (c) async {
      switch (c.method) {
        case 'take':
          final a = pending;
          pending = null;
          return a;
        case 'info':
          return info;
        case 'addTile':
          return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    ImagePickerPlatform.instance = _Camera(picked, () => photo);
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
      home: home ??
          (noteFriend ? const NoteFriendHome() : const HomeShell()),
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

  /// Op de knop tikken terwijl de app al draait.
  Future<void> tapQuick(WidgetTester t, String action) async {
    pending = action;
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(const MethodCall('quick')), (_) {});
    await settle(t);
  }

  void life(WidgetTester t, List<AppLifecycleState> l) =>
      l.forEach(t.binding.handleAppLifecycleStateChanged);
  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden];
  const back = [AppLifecycleState.inactive, AppLifecycleState.resumed];

  final editor = find.byTooltip('Opslaan en sluiten');
  List<Note> fresh() =>
      store.notes.where((n) => n.id != 'oud' && n.id != 'geheim').toList();
  Future<void> close(WidgetTester t) async {
    await t.tap(editor.last);
    await settle(t);
  }

  setUp(() {
    pending = null;
    photo = null;
    info = {'here': true, 'addTile': true};
  });

  for (final nf in [true, false]) {
    final app = nf ? 'NoteFriend' : 'EventFriend';
    testWidgets('$app was dicht: opent meteen een lege notitie', (t) async {
      pending = 'note';
      await start(t, noteFriend: nf);
      expect(editor, findsOneWidget);
      expect(pending, isNull, reason: 'hooguit één keer');
      // Er kan meteen getypt worden.
      expect(t.testTextInput.isVisible, isTrue);
      await t.enterText(find.byType(TextField).first, 'Snel idee');
      await close(t);
      expect((fresh().single.title, fresh().single.space),
          ('Snel idee', 'work'));
      await stop(t);
    }, variant: android);

    testWidgets('$app: lege notitie en lege checklist blijven niet staan',
        (t) async {
      await start(t, noteFriend: nf);
      for (final a in ['note', 'checklist']) {
        await tapQuick(t, a);
        expect(editor, findsOneWidget, reason: a);
        await t.pump(const Duration(seconds: 3));
        await close(t);
        expect(editor, findsNothing, reason: a);
      }
      expect(fresh(), isEmpty);
      expect(store.trashedNotes, isEmpty);
      await stop(t);
    }, variant: android);
  }

  testWidgets('foto: direct de camera, daarna in de notitie', (t) async {
    await start(t);
    photo = XFile.fromData(png, name: 'a.jpg');
    await tapQuick(t, 'photo');
    expect(picked, [ImageSource.camera]);
    expect(find.text('Afbeelding kiezen'), findsNothing);
    await close(t);
    expect(store.noteImages(fresh().single.id), hasLength(1));
    await stop(t);
  }, variant: android);

  testWidgets('foto geannuleerd: niets blijft staan', (t) async {
    await start(t);
    await tapQuick(t, 'photo');
    expect(picked, [ImageSource.camera]);
    await close(t);
    expect(fresh(), isEmpty);
    await stop(t);
  }, variant: android);

  testWidgets('open notitie met niet-bewaarde tekst blijft intact', (t) async {
    await start(t);
    await t.tap(find.text('Bestaand'));
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'Bezig met typen');
    await tapQuick(t, 'note');
    await t.enterText(find.byType(TextField).last, 'Tussendoor');
    await close(t);
    expect(find.text('Bezig met typen'), findsOneWidget);
    await close(t);
    expect(store.note('oud')!.title, 'Bezig met typen');
    expect(fresh().single.title, 'Tussendoor');
    await stop(t);
  }, variant: android);

  testWidgets('twee keer geraakt geeft één notitie', (t) async {
    await start(t);
    await tapQuick(t, 'note');
    await tapQuick(t, 'note');
    await close(t);
    expect(editor, findsNothing);
    await stop(t);
  }, variant: android);

  testWidgets('wacht tot de app echt voor staat', (t) async {
    await start(t);
    life(t, away);
    await tapQuick(t, 'note');
    expect(editor, findsNothing);
    life(t, back);
    await settle(t);
    expect(editor, findsOneWidget);
    expect(t.testTextInput.isVisible, isTrue);
    await stop(t);
  }, variant: android);

  testWidgets('lijst op Privé: komt in Werk, Privé blijft op slot', (t) async {
    await start(t, pin: true);
    await t.runAsync(() => store.setNotesSpace('private'));
    await tapQuick(t, 'note');
    expect(find.text('Geheime notitie'), findsNothing);
    await t.enterText(find.byType(TextField).last, 'Snel idee');
    await close(t);
    expect(fresh().single.space, 'work');
    expect(privateUnlocked, isFalse);
    expect(find.text('Geheime notitie'), findsNothing);
    await stop(t);
  }, variant: android);

  testWidgets('instellingen: knop toevoegen, of verwijzing naar NoteFriend',
      (t) async {
    const card = Scaffold(body: QuickNoteCard());
    await start(t, home: card);
    await t.tap(find.text('Knop in de snelle instellingen'));
    await settle(t);
    expect(find.textContaining('staat in je snelle instellingen'),
        findsOneWidget);
    await stop(t);
    info = {'here': false, 'addTile': true};
    await start(t, home: card);
    expect(find.text('Zit in NoteFriend'), findsOneWidget);
    await stop(t);
  }, variant: android);
}

/// Camera die meteen een foto teruggeeft, of null bij annuleren.
class _Camera extends ImagePickerPlatform {
  final List<Object?> picked;
  final XFile? Function() photo;
  _Camera(this.picked, this.photo);

  @override
  Future<XFile?> getImageFromSource(
      {required ImageSource source,
      ImagePickerOptions options = const ImagePickerOptions()}) async {
    picked.add(source);
    return photo();
  }
}
