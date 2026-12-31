import 'dart:io';

import 'package:eventfriend/app_mode.dart';
import 'package:eventfriend/config.dart';
import 'package:eventfriend/screens/settings.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  Future<void> start(WidgetTester t, Size size) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_i');
      await store.init(path: dir.path);
    });
    await t.pumpWidget(MaterialApp(
        theme: appTheme(),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: const SettingsScreen()));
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

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  const phone = Size(390, 844), laptop = Size(1280, 800);
  // Alles wat vóór het opruimen in de lange lijst stond.
  const everything = {
    'Account en gegevens': [
      'Account en synchroniseren',
      'Automatisch bijwerken',
      'Database',
      'Reservekopie',
    ],
    'Klussen en reistijd': [
      'Tarieven',
      'Moneybird',
      'Agenda\'s',
      'Thuisadres',
      'Vertrektijd berekenen',
    ],
    'Meldingen': ['Wijzigingen in klussen', 'Calltime-herinnering'],
    'Notities': [
      'Omgevingen',
      'Beveiliging',
      'Notities importeren uit Google Keep',
      'Vergrendelscherm en widget',
    ],
    'Weergave': ['Vandaag', 'Klussen', 'Uren', 'Notities', 'Tools'],
    'Over en hulp': ['Uitleg', 'Feedback geven'],
  };

  testWidgets('telefoon: zes regels, elk met een eigen scherm', (t) async {
    await start(t, phone);
    for (final e in everything.entries) {
      await t.tap(find.text(e.key));
      await settle(t);
      for (final item in e.value) {
        await t.scrollUntilVisible(find.text(item), 200,
            scrollable: find.byType(Scrollable).last);
        expect(find.text(item), findsWidgets, reason: '${e.key}: $item');
      }
      await t.pageBack();
      await settle(t);
      expect(find.text('Instellingen'), findsOneWidget);
    }
    await stop(t);
  });

  testWidgets('laptop: onderdelen links, inhoud rechts', (t) async {
    await start(t, laptop);
    // Het eerste onderdeel staat al open.
    expect(find.text('Reservekopie'), findsOneWidget);
    await t.tap(find.text('Weergave'));
    await settle(t);
    expect(find.text('Reservekopie'), findsNothing);
    expect(find.text('Account en gegevens'), findsOneWidget);
    // Een wijziging rechts is links meteen te zien.
    expect(find.text('5 van 5 tabs aan'), findsOneWidget);
    await t.tap(find.widgetWithText(SwitchListTile, 'Uren'));
    await settle(t);
    expect(find.text('4 van 5 tabs aan'), findsOneWidget);
    await stop(t);
  });

  testWidgets('zonder meldingen op dit apparaat: geen onderdeel Meldingen',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await start(t, laptop);
    expect(find.text('Meldingen'), findsNothing);
    await t.tap(find.text('Notities'));
    await settle(t);
    expect(find.text('Vergrendelscherm en widget'), findsNothing);
    await stop(t);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('NoteFriend: drie onderdelen', (t) async {
    appMode = AppMode.noteFriend;
    addTearDown(() => appMode = AppMode.eventFriend);
    await start(t, phone);
    for (final s in everything.keys) {
      final own = const ['Account en gegevens', 'Notities', 'Over en hulp']
          .contains(s);
      expect(find.text(s), own ? findsOneWidget : findsNothing, reason: s);
    }
    await stop(t);
  });

  testWidgets('uitloggen: waarschuwt alleen voor klussen die nergens staan',
      (t) async {
    await start(t, const Size(360, 740));
    final now = DateTime.now();
    Map<String, dynamic> job(String cal, String id, int day) => {
          'key': '$cal|$id', 'calId': cal, 'title': id, //
          'start': DateTime(now.year, now.month, now.day + day, 8)
              .toIso8601String(),
          'end': DateTime(now.year, now.month, now.day + day, 17)
              .toIso8601String(),
        };
    // Bewaard en verzonden, nog komend, of persoonlijk: geen waarschuwing.
    final sent = job('A', 'Verzonden', -9);
    await t.runAsync(() async {
      for (final (id, personal) in [('A', false), ('P', true)]) {
        await store.applyRemote('calendar', id, {
          'id': id, 'name': 'Klant $id', 'url': 'https://example.com/$id', //
          'enabled': true, 'personal': personal
        });
      }
      for (final j in [sent, job('A', 'Straks', 9), job('P', 'Eten', -9)]) {
        await store.applyRemote('job', j['key'] as String, j);
      }
      await store.applyRemote(
          'setting', Store.keptId(sent['key'] as String), {'v': sent});
    });

    Future<void> ask() async {
      askSignOut(t.element(find.byType(SettingsScreen))).ignore();
      await settle(t);
      expect(find.text('Uitloggen en wissen'), findsOneWidget);
    }

    Future<void> close() async {
      await t.tap(find.text('Annuleren'));
      await settle(t);
    }

    await ask();
    expect(find.textContaining('afgelopen'), findsNothing);
    expect(find.textContaining('Rentman'), findsNothing);
    await close();

    // Wel bewaard, nog niet verzonden: de tip over een notitie hoort er niet.
    final waiting = job('A', 'Wacht', -8);
    await t.runAsync(() async {
      await store.applyRemote('job', waiting['key'] as String, waiting);
      await store.setPref(Store.keptId(waiting['key'] as String), waiting);
    });
    await ask();
    expect(find.textContaining('1 afgelopen klus staat nog niet'),
        findsOneWidget);
    expect(find.textContaining('Zet er een notitie bij'), findsNothing);
    await close();

    // Twijfelgeval: niet bewaard.
    final unsure = job('A', 'Twijfel', -7);
    await t.runAsync(
        () => store.applyRemote('job', unsure['key'] as String, unsure));
    await ask();
    expect(find.textContaining('2 afgelopen klussen staan nog niet'),
        findsOneWidget);
    expect(find.textContaining('Zet er een notitie bij'), findsOneWidget);
    expect(t.takeException(), isNull);
    await close();
    await stop(t);
  });

  test('links naar de uitleg', () {
    expect(startPageUrl('eventfriend/', part: 'feedback').toString(),
        'https://eventfriend.app/eventfriend/#feedback');
    expect(databaseGuideUrl().toString(),
        'https://eventfriend.app/database/');
  });
}
