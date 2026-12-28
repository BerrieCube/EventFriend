import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:eventfriend/invoice_export.dart';
import 'package:eventfriend/invoice_source.dart';
import 'package:eventfriend/receipts.dart';
import 'package:eventfriend/screens/invoice.dart';
import 'package:eventfriend/screens/rates.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Alle namen en bedragen zijn verzonnen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  const standard = {
    'base': 30000, 'overtime': 4000, 'travel': 2500, 'km': 25, //
  };

  Future<void> open({bool rates = true}) async {
    dir = await Directory.systemTemp.createTemp('ef_f');
    await store.init(path: dir.path);
    await store.saveManualJob(Job(
        key: 'manual|1',
        calId: 'manual',
        title: 'Voorbeeldcongres',
        location: 'Zaal 1',
        description: 'Projectnummer 2026-000412',
        start: DateTime(2026, 6, 1, 8),
        end: DateTime(2026, 6, 1, 19, 30)));
    await store.saveManualJob(Job(
        key: 'manual|2',
        calId: 'manual',
        title: 'Voorbeeldfeest',
        location: '',
        description: '',
        start: DateTime(2026, 6, 3, 9),
        end: DateTime(2026, 6, 3, 19)));
    await store.saveMeta(JobMeta(id: 'manual|1', km: 84.5));
    await store.saveMeta(JobMeta(id: 'manual|2', km: 62));
    await store.saveReceipt(Receipt(
        id: 'bon:1',
        jobKey: 'manual|1',
        amount: 12.5,
        kind: ReceiptKind.parking,
        created: DateTime(2026)));
    if (rates) await saveRates(null, {...standard, 'travel': 0});
  }

  Future<void> close() async {
    await store.close();
    await dir.delete(recursive: true);
  }

  List<Job> jobs() => [store.job('manual|1')!, store.job('manual|2')!];

  group('uit de opslag', () {
    setUp(open);
    tearDown(close);

    test('rekenvoorbeeld', () async {
      await store.saveReceipt(
          store.receiptsFor('manual|1').single..vat = ReceiptVat.high);
      final i = invoiceFor('Voorbeeld BV', jobs());
      expect(i.sections.first.heading,
          'Projectnummer 2026-000412 · Voorbeeldcongres');
      expect(i.sections.last.project, isNull);
      // 300 + 1,5 × 40 + 84,5 × 0,25 + 12,50 / 1,21; en 300 + 62 × 0,25
      expect(i.lines.map((l) => l.amount), [30000, 6000, 2113, 1033, 30000, 1550]);
      expect([i.subtotal, i.vat.single.$3, i.total], [70696, 14846, 85542]);
    });

    test('ingevulde uren tellen; een lopende klok niet', () async {
      await store.saveEntry(TimeEntry(
          id: 'a',
          start: DateTime(2026, 6, 3, 9),
          end: DateTime(2026, 6, 3, 21, 30),
          pauseMin: 30,
          km: 5,
          jobKey: 'manual|2'));
      await store.saveEntry(TimeEntry(
          id: 'b', start: DateTime(2026, 6, 4, 9), jobKey: 'manual|2'));
      final s = invoiceFor('X', [store.job('manual|2')!]).sections.single;
      expect(s.source, 'Ingevulde uren: 12 uur');
      expect(s.lines[1].qty, 200);
      expect(s.lines.last.qty, 6200, reason: 'km bij de klus gaan voor');
    });

    test('later tarief wijzigen verandert een gemaakt voorbeeld niet', () async {
      final i = invoiceFor('X', jobs());
      final before = invoiceText(i);
      await saveRates(null, {'base': 99900});
      expect(invoiceText(i), before);
      expect(invoiceFor('X', jobs()).lines.first.price, 99900);
    });

    test('eigen tarief per opdrachtgever, leeg is standaard', () async {
      await saveRates('manual', {'base': 35000, 'km': null});
      final r = ratesFor('manual');
      expect([r.base, r.km, ratesFor('ander').base], [35000, 25, 30000]);
      expect(storedRates('manual'), {'base': 35000});
      expect(ratesStatus('manual'), '€ 350,00 per dag');
    });

    test('btw van de bon blijft bewaard, onbekende waarde ook', () async {
      await store.saveReceipt(
          store.receiptsFor('manual|1').single..vat = ReceiptVat.ex);
      expect(store.localRecord('jobmeta', 'bon:1')!['vat'], 'ex');
      expect(store.receiptsFor('manual|1').single.vat, ReceiptVat.ex);
      await store.applyRemote('jobmeta', 'bon:1',
          {...store.localRecord('jobmeta', 'bon:1')!, 'vat': 19});
      final r = store.receiptsFor('manual|1').single;
      expect(r.vat, isNull);
      await store.saveReceipt(r..amount = 13);
      expect(store.localRecord('jobmeta', 'bon:1')!['vat'], 19);
    });

    test('pdf, Excel en tekst', () async {
      final i = invoiceFor('Voorbeeld & Zn', jobs());
      expect((await invoicePdf(i)).length, greaterThan(5000));
      final book = ZipDecoder().decodeBytes(invoiceXlsx(i));
      final sheet = utf8.decode(book.files
          .firstWhere((f) => f.name.contains('sheet1'))
          .content as List<int>);
      expect(sheet, contains('Voorbeeld, geen factuur'));
      expect(sheet, contains('2026-000412'));
      expect(sheet, contains('<v>84.5</v>'));
      expect(sheet, contains('<v>21.13</v>'));
      final t = invoiceText(i);
      expect(t, contains('Kilometers\t84,5 km\t0,25\t21%\t21,13'));
      expect(t, contains('Totaal\t'));
    });
  });

  test('prijzen invoeren', () {
    expect(parseCents(''), (ok: true, cents: null));
    expect(parseCents('€ 1.250,50'), (ok: true, cents: 125050));
    expect(parseCents('0,29'), (ok: true, cents: 29));
    expect(parseCents('0'), (ok: true, cents: 0));
    expect(parseCents('-5', negative: true), (ok: true, cents: -500));
    expect([parseCents('0,235').ok, parseCents('-5').ok, parseCents('x').ok],
        [false, false, false]);
  });

  group('scherm', () {
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 8)));
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> show(WidgetTester t, Widget home) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 2600);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          theme: appTheme(),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: home));
      await settle(t);
    }

    Future<void> stop(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      var done = false;
      store.close().whenComplete(() => done = true);
      for (var i = 0; i < 200 && !done; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
        await t.pump();
      }
      dir.deleteSync(recursive: true);
    }

    testWidgets('zonder tarief: uitleg in plaats van nul euro', (t) async {
      await t.runAsync(() => open(rates: false));
      await show(t, InvoiceScreen(client: 'Voorbeeld BV', jobs: jobs()));
      expect(find.text('Er is nog geen tarief ingevuld'), findsOneWidget);
      expect(find.textContaining('tarief ontbreekt'), findsWidgets);
      await t.tap(find.text('Delen als pdf'));
      await settle(t);
      expect(find.textContaining('Er mist nog een tarief'), findsOneWidget);

      // Invullen en terug: meteen berekend.
      await t.tap(find.text('Tarieven invullen'));
      await settle(t);
      await t.enterText(find.widgetWithText(TextField, 'Dagtarief'), '300');
      await t.enterText(find.widgetWithText(TextField, 'Overuur'), '40,005');
      await t.tap(find.widgetWithText(FilledButton, 'Opslaan'));
      await settle(t);
      expect(find.textContaining('hele centen'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Overuur'), '40');
      await t.enterText(find.widgetWithText(TextField, 'Kilometer'), '0,25');
      await t.tap(find.widgetWithText(FilledButton, 'Opslaan'));
      await settle(t);
      expect(find.text('Er is nog geen tarief ingevuld'), findsNothing);
      expect(find.textContaining('tarief ontbreekt'), findsNothing);
      expect(find.text('€ 60,00'), findsOneWidget);
      await stop(t);
    });

    testWidgets('btw kiezen, regel aanpassen, klus weglaten', (t) async {
      await t.runAsync(open);
      await show(t, InvoiceScreen(client: 'Voorbeeld BV', jobs: jobs()));
      expect(find.textContaining('Zit er btw in dit bedrag?'), findsOneWidget);
      await t.tap(find.text('21% btw'));
      await settle(t);
      expect(find.text('€ 10,33'), findsOneWidget);
      expect(store.receiptsFor('manual|1').single.vat, ReceiptVat.high);
      expect(find.text('€ 706,96'), findsOneWidget);
      expect(find.text('€ 855,42'), findsOneWidget);

      await t.tap(find.text('Werkzaamheden').first);
      await settle(t);
      await t.tap(find.text('Halve dag'));
      await t.tap(find.widgetWithText(FilledButton, 'Opslaan'));
      await settle(t);
      expect(find.text('€ 556,96'), findsOneWidget);

      await t.tap(find.byType(Checkbox).last);
      await settle(t);
      expect(find.text('€ 241,46'), findsOneWidget);
      await stop(t);
    });

    testWidgets('regel toevoegen met eigen tarief en weer weghalen', (t) async {
      await t.runAsync(open);
      await show(t, InvoiceScreen(client: 'X', jobs: [jobs().last]));
      await t.tap(find.text('Regel toevoegen'));
      await settle(t);
      await t.tap(find.text('Overuren'));
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Aantal'), '2,5');
      await t.tap(find.widgetWithText(FilledButton, 'Opslaan'));
      await settle(t);
      expect(find.text('€ 100,00'), findsOneWidget);
      await t.tap(find.text('Overuren'));
      await settle(t);
      await t.tap(find.byTooltip('Regel weghalen'));
      await settle(t);
      expect(find.text('€ 100,00'), findsNothing);
      await stop(t);
    });
  });
}
