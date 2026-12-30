import 'dart:io';

import 'package:eventfriend/screens/dashboard.dart';
import 'package:eventfriend/screens/jobs.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// "Factureren" past op een kleine telefoon, met het echte lettertype, en een
/// eerder opgeslagen indeling blijft werken.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final l = FontLoader('Roboto');
    for (final f in ['Regular', 'Medium', 'Bold']) {
      l.addFont(Future.value(ByteData.sublistView(
          File('assets/roboto/Roboto-$f.ttf').readAsBytesSync())));
    }
    await l.load();
  });

  testWidgets('tab en blok', (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late Directory dir;
    await t.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('ef_tab');
      await store.init(path: dir.path);
      for (var i = 0; i < 12; i++) {
        await store.applyRemote('job', 'manual|$i', {
          'key': 'manual|$i',
          'calId': 'manual',
          'title': 'Klus $i',
          'start': '2026-01-0${i % 9 + 1}T08:00',
          'end': '2026-01-0${i % 9 + 1}T18:00',
        });
      }
      // Zo staat het opgeslagen door eerdere versies.
      await store.setDashboard([
        {'type': 'to_process', 'wide': false, 'ref': null}
      ]);
    });
    Future<void> show(Widget w) async {
      await t.pumpWidget(MaterialApp(
          theme: appTheme(),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: w));
      await t.pump();
    }

    await show(const JobsScreen());
    expect(find.text('12'), findsOne);
    for (final name in ['Komend', 'Factureren', 'Afgelopen']) {
      final p = t.renderObject<RenderParagraph>(
          find.descendant(of: find.byType(TabBar), matching: find.text(name)));
      expect(p.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(p.size.width + .5),
          reason: '$name wordt afgekapt');
    }
    await show(const DashboardScreen());
    expect(find.text('12 te factureren'), findsOne);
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
