import 'dart:async';
import 'dart:io';

import 'package:eventfriend/screens/notes.dart';
import 'package:eventfriend/screens/notes_settings.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';

/// Privé openen met vinger of gezicht. De telefoon is nagebootst.
void main() {
  late Directory dir;
  late _Phone phone;
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester t,
      {bool pin = true, bool on = true, bool settings = false}) async {
    t.view.physicalSize = const Size(400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    privateUnlocked = false;
    phone = _Phone();
    LocalAuthPlatform.instance = phone;
    const channel = MethodChannel('eventfriend/biometric');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (c) async {
      if (c.method == 'remember') phone.changed = false;
      return c.method == 'remember' ? phone.canGuard : phone.changed;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_v');
      await store.init(path: dir.path);
      final now = DateTime.now();
      await store.saveNote(Note(
          id: 'g',
          title: 'Geheim',
          text: 'x',
          space: 'private',
          created: now,
          updated: now));
      if (pin) await store.setPin('1234');
      if (on) await store.setBioUnlock(true, guarded: true);
    });
    await t.pumpWidget(MaterialApp(
      theme: appTheme(),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      home: settings
          ? Scaffold(
              body: ListenableBuilder(
                  listenable: store,
                  builder: (c, _) =>
                      ListView(children: notesSettingsItems(c))))
          : const NotesScreen(),
    ));
    await settle(t);
  }

  Future<void> stop(WidgetTester t) async {
    // Een open pincodevenster sluiten, anders wacht de volgende test daarop.
    if (find.text('Annuleren').evaluate().isNotEmpty) {
      await t.tap(find.text('Annuleren'));
    }
    for (var i = 0; i < 3; i++) {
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

  final secret = find.text('Geheim');
  final pinField = find.widgetWithText(TextField, 'Pincode');
  final toggle = find.widgetWithText(SwitchListTile, 'Ook met vinger of gezicht');
  Future<void> openPrivate(WidgetTester t) async {
    await t.tap(find.widgetWithText(ChoiceChip, 'Privé'));
    await settle(t);
  }

  Future<void> typePin(WidgetTester t, String pin) async {
    await t.enterText(pinField, pin);
    await t.tap(find.widgetWithText(FilledButton, 'Openen'));
    await settle(t);
  }

  void life(WidgetTester t, List<AppLifecycleState> l) =>
      l.forEach(t.binding.handleAppLifecycleStateChanged);
  const away = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused
  ];
  const back = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed
  ];

  testWidgets('gelukt: direct open, nooit met de schermcode', (t) async {
    await start(t);
    await openPrivate(t);
    expect(secret, findsOneWidget);
    expect(pinField, findsNothing);
    expect(phone.asked, 1);
    expect(phone.options!.biometricOnly, isTrue);
    await stop(t);
  }, variant: android);

  for (final (name, code) in [
    ('geannuleerd', LocalAuthExceptionCode.userCanceled),
    ('pincode gekozen', LocalAuthExceptionCode.userRequestedFallback),
    ('tijdelijk geblokkeerd', LocalAuthExceptionCode.temporaryLockout),
    ('helemaal geblokkeerd', LocalAuthExceptionCode.biometricLockout),
    ('mislukt', null),
  ]) {
    testWidgets('$name: gewoon de pincode', (t) async {
      await start(t);
      phone.result = () async =>
          code == null ? false : throw LocalAuthException(code: code);
      await openPrivate(t);
      expect(secret, findsNothing);
      expect(pinField, findsOneWidget);
      expect(phone.asked, 1, reason: 'geen herhaalde vraag');
      await typePin(t, '1234');
      expect(secret, findsOneWidget);
      await stop(t);
    }, variant: android);
  }

  testWidgets('niet beschikbaar of uit: alleen de pincode', (t) async {
    await start(t);
    phone.enrolled = [];
    await openPrivate(t);
    expect(pinField, findsOneWidget);
    await t.tap(find.text('Annuleren'));
    await settle(t);
    phone.enrolled = [BiometricType.strong];
    await t.runAsync(() => store.setBioUnlock(false));
    await openPrivate(t);
    expect(pinField, findsOneWidget);
    expect(phone.asked, 0);
    await stop(t);
  }, variant: android);

  testWidgets('geen Android: alleen de pincode', (t) async {
    await start(t);
    await openPrivate(t);
    expect(pinField, findsOneWidget);
    expect(phone.asked, 0);
    await stop(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('zonder pincode wordt er niets gevraagd', (t) async {
    await start(t, pin: false);
    expect(store.bioUnlock, isFalse);
    await openPrivate(t);
    expect(secret, findsOneWidget);
    expect(phone.asked, 0);
    await stop(t);
  }, variant: android);

  testWidgets('wachttijd van de pincode blijft staan', (t) async {
    await start(t);
    await t.runAsync(() async {
      for (var i = 0; i < 5; i++) {
        await store.checkPin('0000');
      }
    });
    expect(store.pinWait, greaterThan(Duration.zero));
    phone.result = () async => false;
    await openPrivate(t);
    await typePin(t, '1234');
    expect(secret, findsNothing);
    expect(find.textContaining('Te vaak fout'), findsOneWidget);
    await t.tap(find.text('Annuleren'));
    await settle(t);
    phone.result = () async => true;
    await openPrivate(t);
    expect(secret, findsOneWidget);
    expect(store.pinWait, greaterThan(Duration.zero));
    await stop(t);
  }, variant: android);

  testWidgets('nieuwe vinger op de telefoon: eerst de pincode', (t) async {
    await start(t);
    phone.changed = true;
    await openPrivate(t);
    expect(phone.asked, 0);
    expect(find.textContaining('zijn gewijzigd'), findsOneWidget);
    expect(store.bioUnlock, isFalse);
    await typePin(t, '1234');
    expect(secret, findsOneWidget);
    await stop(t);
  }, variant: android);

  testWidgets('venster zet de app op inactief: open, zonder tweede vraag',
      (t) async {
    await start(t);
    phone.result = () async {
      life(t, [AppLifecycleState.inactive]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      life(t, [AppLifecycleState.resumed]);
      return true;
    };
    await openPrivate(t);
    expect(secret, findsOneWidget);
    expect(phone.asked, 1);
    // Op slot na de achtergrond, en pas weer vragen als je hem opent.
    life(t, away);
    await settle(t);
    life(t, back);
    await settle(t);
    expect(secret, findsNothing);
    expect(privateUnlocked, isFalse);
    expect(phone.asked, 1);
    await t.tap(find.text('Ontgrendelen'));
    await settle(t);
    expect(secret, findsOneWidget);
    expect(phone.asked, 2);
    await stop(t);
  }, variant: android);

  testWidgets('venster zet de app even in de achtergrond', (t) async {
    await start(t);
    phone.result = () async {
      life(t, away);
      Timer(const Duration(milliseconds: 300), () => life(t, back));
      return true;
    };
    await openPrivate(t);
    await settle(t);
    expect(secret, findsOneWidget);
    expect(phone.asked, 1);
    await stop(t);
  }, variant: android);

  testWidgets('app weg tijdens de controle: blijft op slot', (t) async {
    await start(t);
    phone.result = () async {
      life(t, away);
      return true;
    };
    await openPrivate(t);
    await t.pump(const Duration(seconds: 2));
    expect(privateUnlocked, isFalse);
    life(t, back);
    await settle(t);
    expect(secret, findsNothing);
    await stop(t);
  }, variant: android);

  testWidgets('twee keer openen geeft één venster', (t) async {
    await start(t);
    final wait = Completer<bool>();
    phone.result = () => wait.future;
    final context = t.element(find.byType(NotesScreen));
    final a = unlockPrivate(context), b = unlockPrivate(context);
    await settle(t);
    expect(phone.asked, 1);
    wait.complete(true);
    await settle(t);
    expect(await a && await b, isTrue);
    await stop(t);
  }, variant: android);

  testWidgets('schakelaar aan: eerst pincode en vinger', (t) async {
    await start(t, on: false, settings: true);
    expect(t.widget<SwitchListTile>(toggle).value, isFalse);
    phone.result = () async => false;
    await t.tap(toggle);
    await settle(t);
    // Privé is op slot: een vinger alleen is niet genoeg.
    expect(pinField, findsOneWidget);
    expect(phone.asked, 0);
    await typePin(t, '1234');
    expect(phone.asked, 1);
    expect(store.bioUnlock, isFalse);
    expect(find.textContaining('Niet herkend'), findsOneWidget);

    phone.result = () async => true;
    await t.tap(toggle);
    await settle(t);
    expect((store.bioUnlock, store.bioGuarded), (true, true));
    // Niet in het account en niet in de reservekopie.
    expect(store.backupRecords().toString(), isNot(contains('pinBio')));
    expect(store.dirty.keys.where((k) => k.contains('in')), isEmpty);
    await t.tap(toggle);
    await settle(t);
    expect(store.bioUnlock, isFalse);
    await stop(t);
  }, variant: android);

  testWidgets('andere of geen pincode zet de schakelaar uit', (t) async {
    await start(t, settings: true);
    expect(store.bioUnlock, isTrue);
    await t.runAsync(() => store.setPin('5678'));
    expect(store.bioUnlock, isFalse);
    await t.runAsync(() => store.setBioUnlock(true));
    await t.runAsync(() => store.setPin(null));
    await settle(t);
    expect(store.bioUnlock, isFalse);
    expect(toggle, findsNothing, reason: 'zonder pincode niet te zien');
    await t.runAsync(() => store.setPin('1234'));
    expect(store.bioUnlock, isFalse);
    await stop(t);
  }, variant: android);

  testWidgets('telefoon zonder vinger of gezicht: geen schakelaar', (t) async {
    await start(t, on: false, settings: true);
    phone.enrolled = [];
    life(t, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await settle(t);
    expect(toggle, findsNothing);
    await stop(t);
  }, variant: android);
}

class _Phone extends LocalAuthPlatform {
  List<BiometricType> enrolled = [BiometricType.strong];
  Future<bool> Function() result = () async => true;
  bool changed = false, canGuard = true;
  int asked = 0;
  AuthenticationOptions? options;

  @override
  Future<bool> authenticate(
      {required String localizedReason,
      required Iterable<AuthMessages> authMessages,
      AuthenticationOptions options = const AuthenticationOptions()}) {
    asked++;
    this.options = options;
    return result();
  }

  @override
  Future<List<BiometricType>> getEnrolledBiometrics() async => enrolled;
  @override
  Future<bool> deviceSupportsBiometrics() async => true;
  @override
  Future<bool> isDeviceSupported() async => true;
}
