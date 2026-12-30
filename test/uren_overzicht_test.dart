import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:eventfriend/format.dart';
import 'package:eventfriend/invoice.dart';
import 'package:eventfriend/invoice_source.dart';
import 'package:eventfriend/screens/overview.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:eventfriend/year.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Geplande uren in de overzichten zijn dezelfde als op de factuur.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  Job job(String id, DateTime start, DateTime end) => Job(
      key: 'a|$id',
      calId: 'a',
      title: id,
      location: '',
      description: '',
      start: start,
      end: end);

  // Verzonnen klussen in een jaar dat voorbij is: (klus, uren).
  final cases = <(Job, double)>[
    (job('Eén dag', DateTime(2025, 3, 4, 8), DateTime(2025, 3, 4, 18)), 10),
    (job('Drie dagen', DateTime(2025, 3, 11, 8), DateTime(2025, 3, 13, 18)), 30),
    (job('Nacht', DateTime(2025, 4, 1, 18), DateTime(2025, 4, 2, 3)), 9),
    (job('Twee nachten', DateTime(2025, 4, 8, 16), DateTime(2025, 4, 10, 2)), 20),
    (job('Dag zonder tijden', DateTime(2025, 5, 6), DateTime(2025, 5, 7)), 10),
    (job('Drie zonder tijden', DateTime(2025, 5, 13), DateTime(2025, 5, 16)), 30),
    // In deze nacht gaat de klok een uur vooruit.
    (job('Zomertijd', DateTime(2025, 3, 29, 20), DateTime(2025, 3, 30, 5)), 9),
  ];
  final all = cases.fold(0.0, (s, c) => s + c.$2);

  Future<void> open() async {
    dir = await Directory.systemTemp.createTemp('ef_uren');
    await store.init(path: dir.path);
    await store.applyRemote('calendar', 'a',
        {'id': 'a', 'name': 'Klant', 'url': 'https://example.com/a.ics'});
    for (final (j, _) in cases) {
      await store.applyRemote('job', j.key, j.toMap());
    }
  }

  Future<void> shut() async {
    await store.close();
    await dir.delete(recursive: true);
  }

  /// Uren volgens de voorbeeldfactuur, met een uurtarief.
  double invoiced(Job j) =>
      invoiceSection(invoiceJobFor(j), const Rates(perHour: true, base: 1000))
          .lines
          .where((l) => l.kind == LineKind.work)
          .fold(0.0, (s, l) => s + l.qty / 100);

  group('gelijk aan de factuur', () {
    setUp(open);
    tearDown(shut);

    test('per klus, per maand en per opdrachtgever', () {
      final y = yearOverview(2025);
      for (final (j, hours) in cases) {
        expect(invoiced(j), hours, reason: 'factuur ${j.title}');
        expect(plannedFor(j).inMinutes / 60, hours, reason: j.title);
        expect(y.jobs.singleWhere((x) => x.job.key == j.key).hours.inMinutes / 60,
            hours,
            reason: 'jaar ${j.title}');
      }
      expect(y.total.hours.inMinutes / 60, all);
      expect(y.total.planned.inMinutes / 60, all);
      expect(y.months[2].hours.inMinutes / 60, 49);
      expect(y.clients['Klant']!.hours.inMinutes / 60, all);
    });

    test('daglengte bij de opdrachtgever telt bij klussen zonder tijden',
        () async {
      await saveRates('a', {'dayMinutes': 480});
      expect(plannedFor(cases[4].$1).inHours, 8);
      expect(plannedFor(cases[5].$1).inHours, 24);
      expect(plannedFor(cases[1].$1).inHours, 30, reason: 'met tijden niet');
    });

    test('ingevulde uren gaan nog steeds voor', () async {
      await store.saveEntry(TimeEntry(
          id: 'u',
          start: DateTime(2025, 3, 11, 8),
          end: DateTime(2025, 3, 11, 20),
          pauseMin: 30,
          jobKey: 'a|Drie dagen'));
      final y = yearOverview(2025);
      final j = y.jobs.singleWhere((x) => x.job.title == 'Drie dagen');
      expect(j.clocked, isTrue);
      expect(j.hours, const Duration(hours: 11, minutes: 30));
      expect(y.total.planned.inMinutes / 60, all - 30);
    });

    test('Excel-bestand', () {
      final files = {
        for (final f in ZipDecoder().decodeBytes(yearXlsx(yearOverview(2025))))
          if (f.isFile) f.name: utf8.decode(f.content as List<int>)
      };
      String sheet(int n) => files['xl/worksheets/sheet$n.xml']!;
      Iterable<double> numbers(String xml, String column) =>
          RegExp('<c r="$column\\d+"[^>]*>\\s*<v>([^<]*)</v>')
              .allMatches(xml)
              .map((m) => double.tryParse(m[1]!) ?? -1);
      expect(numbers(sheet(1), 'C'), contains(all), reason: 'totaal');
      expect(numbers(sheet(2), 'C'), contains(all), reason: 'opdrachtgever');
      expect(numbers(sheet(3), 'H').where((v) => v > 0).toList()..sort(),
          cases.map((c) => c.$2).toList()..sort());
    });
  });

  testWidgets('kaart, gekopieerde tekst en PDF per opdrachtgever', (t) async {
    t.view.physicalSize = const Size(390, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(open);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = c.arguments['text'];
      return null;
    });
    final card = ClientCard(
        client: 'Klant', jobs: [for (final c in cases) c.$1], weeksText: '1');
    await t.pumpWidget(MaterialApp(
        theme: appTheme(),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: Scaffold(body: SingleChildScrollView(child: card))));
    await t.pump();
    final total = duration(Duration(minutes: (all * 60).round()));
    expect(find.textContaining('$total gepland'), findsOneWidget);
    await t.tap(find.byTooltip('Kopiëren als tekst'));
    await t.pump();
    expect(copied, contains('$total gepland'));
    for (final (j, hours) in cases) {
      final d = duration(Duration(minutes: (hours * 60).round()));
      expect(copied, contains('($d)'), reason: j.title);
    }
    await t.runAsync(() async {
      final pdf = await card.buildPdf();
      expect(pdf.length, greaterThan(1000));
      final out = Platform.environment['PROEF_UIT'];
      if (out != null) {
        File('$out/klant.pdf').writeAsBytesSync(pdf);
        File('$out/jaar.xlsx').writeAsBytesSync(yearXlsx(yearOverview(2025)));
      }
    });
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
    await t.runAsync(shut);
  });
}
