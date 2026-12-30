import 'dart:io';

import 'package:eventfriend/screens/backup.dart';
import 'package:eventfriend/screens/backup_card.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Herinnering voor de reservekopie op Vandaag.
void main() {
  late Directory dir;
  Future<void> open() async {
    dir = await Directory.systemTemp.createTemp('ef_kopie');
    await store.init(path: dir.path);
  }

  Future<void> fill() => store.applyRemote('job', 'manual|1', {
        'key': 'manual|1',
        'calId': 'manual',
        'title': 'Verzonnen klus',
        'start': '2026-01-01T08:00'
      });

  test('na een maand, of als er nog nooit een is gemaakt', () async {
    await open();
    final now = DateTime(2027, 3, 31, 12);
    expect(store.backupDue(now), isFalse, reason: 'nog niets te bewaren');
    await fill();
    expect(store.backupDue(now), isTrue);
    await store.setLastBackup(DateTime(2027, 3, 1));
    expect(store.backupDue(now), isFalse);
    expect(store.backupDue(DateTime(2027, 4, 1, 1)), isTrue);
    await store.snoozeBackup(DateTime(2027, 4, 1, 9));
    expect(store.backupDue(DateTime(2027, 4, 7)), isFalse);
    expect(store.backupDue(DateTime(2027, 4, 8)), isTrue);
    await store.setLastBackup(DateTime(2027, 4, 8));
    expect(store.backupDue(DateTime(2027, 4, 9)), isFalse);
    expect(store.dirty, isEmpty, reason: 'blijft op dit apparaat');
    await store.close();
    await dir.delete(recursive: true);
  });

  testWidgets('kaartje: alleen op de telefoon, uitstellen en maken', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await open();
      await fill();
      final n = DateTime.now();
      await store.setLastBackup(DateTime(n.year, n.month - 2, 5));
    });
    Future<void> show(Widget w) async {
      await t.pumpWidget(MaterialApp(
          theme: appTheme(),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: Scaffold(body: w)));
      await t.pump();
    }

    await show(const BackupCard(phone: false));
    expect(find.text('Nu maken'), findsNothing);
    await show(const BackupCard(phone: true));
    expect(find.textContaining('Je laatste reservekopie is van'), findsOne);
    await t.tap(find.text('Nu maken'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(BackupScreen), findsOne);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Volgende week'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(find.text('Nu maken'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    var done = false;
    store.close().whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    expect(done, isTrue, reason: 'opslag sluit');
    dir.deleteSync(recursive: true);
  });
}
