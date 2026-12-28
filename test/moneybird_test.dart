import 'dart:convert';
import 'dart:io';

import 'package:eventfriend/invoice.dart';
import 'package:eventfriend/invoice_export.dart' show sectionWhen;
import 'package:eventfriend/invoice_source.dart';
import 'package:eventfriend/moneybird.dart';
import 'package:eventfriend/receipts.dart';
import 'package:eventfriend/screens/invoice.dart';
import 'package:eventfriend/screens/moneybird.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:eventfriend/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// De hele keten: app, echte serverfunctie (in Node) en een nagemaakte
/// Moneybird. Er gaat niets naar buiten. Alle namen en bedragen zijn verzonnen.
class Chain {
  late Process _node;
  late String url;

  Future<void> start() async {
    _node = await Process.start('node', ['test/moneybird/hulp.mjs']);
    _node.stderr.transform(utf8.decoder).listen(stderr.write);
    url = await _node.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
  }

  void stop() => _node.kill();

  /// Bediening van de nagemaakte Moneybird; geeft de facturen en verzoeken.
  Future<Map> ctl([Map<String, Object?>? set]) async => jsonDecode(
      (await http.post(Uri.parse('$url/ctl/'), body: set == null ? '' : jsonEncode(set)))
          .body) as Map;

  Future<List> get invoices async => (await ctl())['invoices'] as List;

  /// Zoals de Supabase-bibliotheek: een foutantwoord wordt een exception.
  Future<Object?> call(Map<String, Object?> body) async {
    final r = await http.post(Uri.parse(url),
        headers: {'authorization': 'Bearer test@example.com'},
        body: jsonEncode(body));
    final d = jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 300) {
      throw FunctionException(status: r.statusCode, details: d);
    }
    return d;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final chain = Chain();
  late Directory dir;
  const tax = {21: '900000000000000021'};
  const contact = '507773494784690098', ledger = '800000000000000001';

  setUpAll(chain.start);
  tearDownAll(chain.stop);

  Job job(int n, String title, DateTime start, DateTime end, [String text = '']) =>
      Job(
          key: 'manual|$n',
          calId: 'manual',
          title: title,
          location: '',
          description: text,
          start: start,
          end: end);

  Future<void> open() async {
    dir = await Directory.systemTemp.createTemp('ef_mb');
    await store.init(path: dir.path);
    // Over middernacht, met halve kilometers en een half uur over.
    await store.saveManualJob(job(1, 'Voorbeeldfeest', DateTime(2026, 6, 1, 16),
        DateTime(2026, 6, 2, 2, 30), 'Projectnummer 2026-000412'));
    await store.saveManualJob(job(2, 'Voorbeeldcongres', DateTime(2026, 6, 3, 9),
        DateTime(2026, 6, 3, 19)));
    await store.saveMeta(JobMeta(id: 'manual|1', km: 84.5));
    await saveRates(null, {'base': 30000, 'overtime': 4000, 'travel': 0, 'km': 25});
    moneybird
      ..call = chain.call
      ..loggedIn = (() => true)
      ..now = DateTime.now
      ..timeout = const Duration(seconds: 20);
    await chain.ctl({
      'delay': 0,
      'env': {'MONEYBIRD_TOKEN': 'nep-sleutel', 'MONEYBIRD_ADMINISTRATIE': '123456789012345678'}
    });
  }

  Future<void> close() async {
    await store.close();
    await dir.delete(recursive: true);
  }

  List<Job> jobs() => [store.job('manual|1')!, store.job('manual|2')!];
  Invoice invoice() => invoiceFor('Voorbeeld BV', jobs());
  Future<Draft> create([Invoice? i]) => moneybird.create(i ?? invoice(),
      contact: contact, tax: tax, ledger: ledger, when: sectionWhen);

  test('bedragen en nummers', () {
    expect(['310.63', '5', '-10.5', '0.00', '12.340', 'x', '', null].map(parseAmountCents),
        [31063, 500, -1050, 0, 1234, null, null, null]);
    final ids = {for (var i = 0; i < 200; i++) newUuid()};
    expect(ids, hasLength(200));
    expect(
        ids,
        everyElement(matches(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
  });

  group('concept maken', () {
    setUp(() async {
      await open();
      expect(await moneybird.connect(), isEmpty);
    });
    tearDown(close);

    test('koppelen, contact en keuzes', () async {
      expect([moneybird.admin, moneybird.adminName],
          ['123456789012345678', 'Testadministratie']);
      expect((await moneybird.contacts('events')).single,
          (id: contact, name: 'Voorbeeld Events B.V.', city: 'Utrecht'));
      expect((await moneybird.choices()).tax, hasLength(4));
      await moneybird.saveContact('ag', (id: '7', name: 'Zeven', city: ''));
      await moneybird.saveContact('manual', (id: '8', name: 'Acht', city: ''));
      await moneybird.saveTax(0, '900000000000000002');
      expect(moneybird.contactFor('ag')!.id, '7');
      expect(moneybird.contactFor('manual'), isNull);
      // Een andere administratie begint met lege keuzes.
      await store.setPref('moneybird', {'id': '999', 'naam': 'Echt'});
      expect([moneybird.contactFor('ag'), moneybird.taxFor(0)], [null, null]);
    });

    test('regels, kop, middernacht, halve kilometers en centen', () async {
      final n = (await chain.invoices).length;
      final d = await create();
      final v = (await chain.invoices)[n] as Map;
      expect(v['reference'], '2026-000412');
      expect(v['contact_id'], contact);
      final lines = [
        for (final l in v['details_attributes'] as List)
          '${l['amount']} x ${l['price']} ${'${l['description']}'.split('\n').last}'
      ];
      expect(lines, [
        '1.00 x 300.00 Werkzaamheden, per dag',
        '0.50 x 40.00 Overuren na 10 uur, per uur',
        '84.50 x 0.25 Kilometers, per km', // 21,125 wordt 21,13
        '1.00 x 300.00 Werkzaamheden, per dag',
      ]);
      expect(v['details_attributes'][0]['description'],
          startsWith('Projectnummer 2026-000412 · Voorbeeldfeest\n'));
      expect(v['details_attributes'][3]['description'],
          startsWith('Voorbeeldcongres\n'));
      expect([d.subtotal, d.total], [64113, 77577]);
      expect([d.subtotal, d.total], [invoice().subtotal, invoice().total]);
      expect(d.link, endsWith('/sales_invoices/${v['id']}'));
      expect(store.toProcess, isEmpty);
      expect(moneybird.drafts.single.request, isNull);
    });

    test('ongedaan maken zet alleen terug wat door dit concept wegging', () async {
      await store.setInvoiced([jobs().last], true);
      final d = await create();
      expect(d.marked, ['manual|1']);
      await moneybird.undo(d);
      expect(store.toProcess.map((j) => j.key), ['manual|1']);
      expect(moneybird.drafts, isEmpty);
    });

    test('twee keer tikken: één factuur', () async {
      final n = (await chain.invoices).length;
      await chain.ctl({'delay': 150});
      final r = await Future.wait([
        for (var i = 0; i < 2; i++)
          create().then<Object>((d) => d, onError: (Object e) => e)
      ]);
      expect(r.whereType<Draft>(), hasLength(1));
      expect('${r.whereType<MoneybirdError>().single}', contains('al een concept'));
      expect(await chain.invoices, hasLength(n + 1));
      expect(moneybird.drafts.single.done, isTrue);
    });

    test('antwoord valt weg: opnieuw geeft dezelfde factuur', () async {
      final n = (await chain.invoices).length;
      await chain.ctl({'next': ['na']});
      await expectLater(create(), throwsA(isA<MoneybirdError>()));
      expect(await chain.invoices, hasLength(n + 1));
      final d = moneybird.drafts.single;
      expect([d.done, d.canRetry(DateTime.now())], [false, true]);
      expect(store.toProcess, hasLength(2), reason: 'nog niet zeker');
      // Tarief intussen gewijzigd: toch precies dezelfde opdracht.
      await saveRates(null, {'base': 99900});
      // De app is intussen opnieuw gestart.
      final again = Moneybird()
        ..call = chain.call
        ..loggedIn = () => true;
      final made = await again.retry(again.drafts.single);
      expect(made.subtotal, 64113);
      expect(await chain.invoices, hasLength(n + 1));
      expect(store.toProcess, isEmpty);
    });

    test('geen internet: bewaren en later alsnog', () async {
      final n = (await chain.invoices).length;
      moneybird.call = (_) => throw const SocketException('weg');
      await expectLater(create(), throwsA(isA<MoneybirdError>()));
      moneybird.call = chain.call;
      await moneybird.retry(moneybird.drafts.single);
      expect(await chain.invoices, hasLength(n + 1));
    });

    test('eerst onzeker, dan inlog verlopen: poging blijft bewaard', () async {
      await chain.ctl({'next': ['na']});
      await expectLater(create(), throwsA(anything));
      moneybird.loggedIn = () => false;
      await expectLater(
          moneybird.retry(moneybird.drafts.single), throwsA(anything));
      expect(moneybird.drafts.single.done, isFalse);
    });

    test('na een dag niet meer opnieuw sturen, maar nakijken', () async {
      await chain.ctl({'next': ['na']});
      await expectLater(create(), throwsA(anything));
      final n = (await chain.invoices).length;
      moneybird.now = () => DateTime.now().add(const Duration(hours: 23));
      await expectLater(
          moneybird.retry(moneybird.drafts.single), throwsA(anything));
      expect(await chain.invoices, hasLength(n));
      expect(moneybird.drafts.single.check, isTrue);
      await moneybird.settle(moneybird.drafts.single, exists: true);
      expect([moneybird.drafts.single.done, store.toProcess.length], [true, 0]);
    });

    test('Moneybird weet het zelf niet: staat er niet, dan opnieuw', () async {
      await chain.ctl({
        'next': [
          {'status': 500, 'headers': {'Should-Retry': 'false'}}
        ]
      });
      await expectLater(create(), throwsA(anything));
      expect(moneybird.drafts.single.check, isTrue);
      await moneybird.settle(moneybird.drafts.single, exists: false);
      expect([moneybird.drafts.length, store.toProcess.length], [0, 2]);
    });

    test('onbekend contact of geweigerd: niets blijft hangen', () async {
      await expectLater(
          moneybird.create(invoice(), contact: '1', tax: tax, when: sectionWhen),
          throwsA(isA<MoneybirdError>()
              .having((e) => e.outcome, 'uitkomst', Outcome.refused)));
      expect([moneybird.drafts.length, store.toProcess.length], [0, 2]);
    });

    test('server wisselde van administratie: niets gemaakt', () async {
      final n = (await chain.invoices).length;
      await chain.ctl({'env': {'MONEYBIRD_ADMINISTRATIE': '999'}});
      await expectLater(create(),
          throwsA(isA<MoneybirdError>().having((e) => e.message, '', contains('andere administratie'))));
      expect(await chain.invoices, hasLength(n));
      expect(moneybird.drafts, isEmpty);
      expect(await moneybird.connect(), isEmpty);
      expect(moneybird.adminName, 'Een andere');
    });

    test('onvolledig voorbeeld gaat nooit weg', () async {
      await store.saveReceipt(Receipt(
          id: 'bon:1', jobKey: 'manual|1', amount: 12.5,
          kind: ReceiptKind.parking, created: DateTime(2026)));
      expect(create, throwsA(isA<MoneybirdError>()));
      final i = invoice();
      i.lines.first.price = null;
      expect(() => create(i), throwsA(isA<MoneybirdError>()));
      expect(() => create(Invoice('X', const [])), throwsA(isA<MoneybirdError>()));
      expect(moneybird.drafts, isEmpty);
    });

    test('vreemde gegevens in een concept breken de lijst niet', () async {
      await store.setPref('moneybird_concept_x', 'stuk');
      await store.setPref('moneybird_concept_y', {'created': '2026-06-01', 'jobs': 5});
      expect(moneybird.drafts, isEmpty);
    });
  });

  group('scherm', () {
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 15)));
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> show(WidgetTester t, Widget home) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 2600);
      addTearDown(t.view.reset);
      await t.pumpWidget(const SizedBox()); // na een eerder scherm: opnieuw
      await t.pumpWidget(MaterialApp(
          theme: appTheme(),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: Builder(
              builder: (c) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.push(
                          c, MaterialPageRoute<void>(builder: (_) => home)),
                      child: const Text('begin'))))));
      await t.tap(find.text('begin'));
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

    Widget screen() => InvoiceScreen(client: 'Voorbeeld BV', jobs: jobs());

    testWidgets('zonder koppeling: geen knop en geen verzoek', (t) async {
      await t.runAsync(open);
      moneybird.call = (_) => throw StateError('geen verzoek verwacht');
      await show(t, screen());
      expect(find.textContaining('Moneybird'), findsNothing);
      expect(find.text('Delen als pdf'), findsOneWidget);
      await stop(t);
    });

    testWidgets('koppelen, maken, ongedaan maken', (t) async {
      await t.runAsync(open);
      await t.runAsync(() => chain.ctl({'env': {'MONEYBIRD_TOKEN': ''}}));
      await show(t, const MoneybirdScreen());
      await t.tap(find.text('Verbinding controleren'));
      await settle(t);
      expect(find.textContaining('ontbreekt nog: de toegangssleutel'), findsOneWidget);
      await t.runAsync(() => chain.ctl({'env': {'MONEYBIRD_TOKEN': 'nep-sleutel'}}));
      await t.tap(find.text('Verbinding controleren'));
      await settle(t);
      expect(find.textContaining('"Testadministratie"'), findsOneWidget);

      await show(t, screen());
      await t.tap(find.text('Concept maken in Moneybird'));
      await settle(t);
      await t.tap(find.text('Concept maken'));
      await settle(t);
      expect(find.text('Kies eerst een contact.'), findsOneWidget);
      await t.tap(find.text('Kies een contact'));
      await settle(t);
      await t.tap(find.text('Voorbeeld Events B.V.'));
      await settle(t);
      await t.tap(find.text('Concept maken'));
      await settle(t);
      expect(find.text('Concept staat in Moneybird'), findsOneWidget);
      expect(find.text('€ 775,77'), findsOneWidget);
      expect(find.textContaining('rondt'), findsNothing);
      expect(store.toProcess, isEmpty);

      await t.tap(find.text('Ongedaan maken'));
      await settle(t);
      await t.tap(find.text('Terugzetten'));
      await settle(t);
      expect(find.text('Klussen teruggezet'), findsOneWidget);
      expect(store.toProcess, hasLength(2));
      await t.tap(find.text('Klaar'));
      await settle(t);
      expect(find.text('begin'), findsOneWidget, reason: 'voorbeeld is dicht');
      await stop(t);
    });

    testWidgets('al op een concept: eerst een waarschuwing', (t) async {
      await t.runAsync(() async {
        await open();
        await moneybird.connect();
        await create();
      });
      final n = (await t.runAsync(() => chain.invoices))!.length;
      await show(t, screen());
      await t.tap(find.text('Concept maken in Moneybird'));
      await settle(t);
      await t.tap(find.text('Kies een contact'));
      await settle(t);
      await t.enterText(find.widgetWithText(TextField, 'Zoeken in Moneybird'), 'bestaat niet');
      await t.tap(find.byTooltip('Zoeken'));
      await settle(t);
      expect(find.textContaining('Niets gevonden'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Zoeken in Moneybird'), 'sam');
      await t.tap(find.byTooltip('Zoeken'));
      await settle(t);
      await t.tap(find.text('Sam Voorbeeld'));
      await settle(t);
      await t.tap(find.text('Concept maken'));
      await settle(t);
      expect(find.textContaining('Dan krijg je ze dubbel'), findsOneWidget);
      await t.tap(find.text('Annuleren'));
      await settle(t);
      expect(await t.runAsync(() => chain.invoices), hasLength(n));
      expect(find.text('Concept maken'), findsOneWidget);
      await stop(t);
    });

    testWidgets('antwoord weg: opnieuw proberen op het scherm', (t) async {
      await t.runAsync(() async {
        await open();
        await moneybird.connect();
        await chain.ctl({'next': ['na']});
        await create().then((_) {}, onError: (_) {});
      });
      await show(t, screen());
      await t.tap(find.text('Concept maken in Moneybird'));
      await settle(t);
      expect(find.textContaining('nooit een dubbele factuur'), findsOneWidget);
      expect(find.text('Concept maken'), findsNothing);
      await t.tap(find.text('Opnieuw proberen'));
      await settle(t);
      expect(find.text('Concept staat in Moneybird'), findsOneWidget);
      await stop(t);
    });

    testWidgets('nul procent: zelf kiezen welk tarief', (t) async {
      await t.runAsync(() async {
        await open();
        await saveRates(null, {'base': 30000, 'overtime': 0, 'travel': 0, 'km': 0, 'vat': 0});
        await moneybird.connect();
      });
      await show(t, screen());
      await t.tap(find.text('Concept maken in Moneybird'));
      await settle(t);
      await t.tap(find.text('Kies een contact'));
      await settle(t);
      await t.tap(find.text('Voorbeeld Events B.V.'));
      await settle(t);
      await t.tap(find.text('Concept maken'));
      await settle(t);
      expect(find.text('Kies eerst het btw-tarief.'), findsOneWidget);
      await t.tap(find.text('Welk tarief van 0% in Moneybird?'));
      await settle(t);
      await t.tap(find.text('Btw verlegd').last);
      await settle(t);
      await t.tap(find.text('Concept maken'));
      await settle(t);
      final v = (await t.runAsync(() => chain.invoices))!.last as Map;
      expect(v['details_attributes'][0]['tax_rate_id'], '900000000000000002');
      expect(moneybird.taxFor(0), '900000000000000002');
      await stop(t);
    });
  });

  // Als laatste: daarna is de verbinding voorgoed gesloten.
  test('met een echte inlog, en zonder tussenstap op de server', () async {
    SharedPreferences.setMockInitialValues({});
    await open();
    final server = FakeSupabase();
    await server.start();
    await sync.init(url: server.url);
    expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    final m = Moneybird();
    await expectLater(m.connect(),
        throwsA(isA<MoneybirdError>().having((e) => e.message, '', contains('nog niet op je server'))));
    server.moneybird = chain.url;
    await chain.ctl({'env': {'MONEYBIRD_TOKEN': ''}});
    expect(await m.connect(), ['MONEYBIRD_TOKEN']);
    expect(m.linked, isFalse);
    await chain.ctl({'env': {'MONEYBIRD_TOKEN': 'nep-sleutel'}});
    expect(await m.connect(), isEmpty);
    final d = await m.create(invoice(), contact: contact, tax: tax, when: sectionWhen);
    await sync.run();
    // Op je andere apparaat is het concept ook bekend; de sleutel nergens.
    expect(server.data('setting', 'moneybird_concept_${d.id}')!['v']['done'], isTrue);
    expect(server.data('jobmeta', 'manual|1')!['invoiced'], isNotNull);
    expect(jsonEncode(server.records), isNot(contains('nep-sleutel')));
    sync.cancelAuto();
    await Supabase.instance.dispose();
    await close();
    await server.stop();
  });
}
