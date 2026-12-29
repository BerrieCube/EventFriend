import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:eventfriend/backup.dart';
import 'package:eventfriend/pdf_export.dart';
import 'package:eventfriend/receipts.dart';
import 'package:eventfriend/screens/job_detail.dart';
import 'package:eventfriend/screens/overview.dart';
import 'package:eventfriend/screens/receipts.dart';
import 'package:eventfriend/store.dart';
import 'package:eventfriend/theme.dart';
import 'package:eventfriend/year.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Kleine echte afbeelding (1 bij 1 beeldpunt).
final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final start = DateTime(DateTime.now().year, 1, 1);

  Job makeJob(String key) => Job(
      key: key,
      calId: 'manual',
      title: 'Gala',
      location: '',
      description: '',
      start: start,
      end: start.add(const Duration(hours: 1)));

  Receipt bon(String id, double amount, ReceiptKind kind,
          {String note = '', String job = 'manual|1'}) =>
      Receipt(
          id: '$receiptPrefix$id',
          jobKey: job,
          amount: amount,
          kind: kind,
          note: note,
          created: start);

  Future<void> open() async {
    dir = await Directory.systemTemp.createTemp('ef_bon');
    await store.init(path: dir.path);
    await store.saveManualJob(makeJob('manual|1'));
  }

  Future<void> close() async {
    await store.close();
    await dir.delete(recursive: true);
  }

  group('optellen', () {
    setUp(open);
    tearDown(close);

    test('zonder bonnetjes verandert er niets', () async {
      await store.saveMeta(
          JobMeta(id: 'manual|1', parking: 7.5, costs: 3, costNote: 'tol'));
      final c = store.costsFor('manual|1');
      expect([c.parking, c.other, c.total, c.otherNote], [7.5, 3, 10.5, 'tol']);
      expect(c.lines, [('Parkeren', 7.5), ('tol', 3.0)]);
      expect(store.costsFor('onbekend').total, 0);
    });

    test('bonnetjes komen erbij, per soort', () async {
      await store.saveMeta(
          JobMeta(id: 'manual|1', parking: 7.5, costs: 3, costNote: 'tol'));
      await store.saveReceipt(bon('a', 12.5, ReceiptKind.parking), photo: png);
      await store.saveReceipt(bon('b', 40, ReceiptKind.fuel, note: 'Shell'),
          photo: png);
      await store.saveReceipt(bon('c', 9.95, ReceiptKind.food), photo: png);
      await store.saveReceipt(
          bon('x', 99, ReceiptKind.food, job: 'manual|2'), photo: png);
      final c = store.costsFor('manual|1');
      expect(c.receipts, hasLength(3));
      expect(c.parking, 20);
      expect(c.total, closeTo(72.95, .001));
      expect(c.lines.map((l) => l.$1), ['Parkeren', 'Brandstof', 'Eten', 'tol']);
      expect(c.otherNote, 'tol, Brandstof · Shell, Eten');

      final y = yearOverview(start.year);
      expect(y.total.costs, closeTo(72.95, .001));
      expect(y.clients.values.single.costs, closeTo(72.95, .001));
      final book = ZipDecoder().decodeBytes(yearXlsx(y));
      final text = [
        for (final f in book.files)
          if (f.isFile) utf8.decode(f.content as List<int>, allowMalformed: true)
      ].join();
      expect(text, contains('Bonnetjes'));
      expect(text, contains('Shell'));
      expect(text, contains('Brandstof'));

      // Foto's bij de klus zelf blijven gewone foto's.
      expect(store.photosFor('manual|1'), isEmpty);
      expect(store.photosFor('bon:a'), hasLength(1));
    });

    test('al ingevuld bedrag telt niet dubbel', () {
      final m = JobMeta(id: 'k', parking: 7.5, costs: 30, costNote: 'eten');
      takeFromEntered(m, ReceiptKind.parking, 7.5);
      expect(m.parking, 0);
      takeFromEntered(m, ReceiptKind.food, 12.35);
      expect([m.costs, m.costNote], [17.65, 'eten']);
      takeFromEntered(m, ReceiptKind.fuel, 100);
      expect([m.costs, m.costNote], [0, '']);
    });

    test('andere foto, verwijderen, en de klus verwijderen', () async {
      final r = bon('a', 5, ReceiptKind.other);
      await store.saveReceipt(r, photo: png);
      final first = store.photosFor(r.id).single.id;
      await store.saveReceipt(r, photo: png);
      expect(store.photosFor(r.id).single.id, isNot(first));
      await store.saveReceipt(r..amount = 6);
      expect(store.photosFor(r.id), hasLength(1), reason: 'foto blijft');
      expect(store.costsFor('manual|1').total, 6);
      await store.deleteReceipt(r);
      expect(store.costsFor('manual|1').total, 0);
      expect(store.photosFor(r.id), isEmpty);
      await store.saveReceipt(r, photo: png);
      await store.deleteJob('manual|1');
      expect(store.receiptsFor('manual|1'), isEmpty);
      expect(store.photosFor(r.id), isEmpty);
    });

    test('velden en soorten van een nieuwere versie blijven staan', () async {
      await store.applyRemote('jobmeta', 'bon:n', {
        'id': 'bon:n', 'type': 'receipt', 'jobKey': 'manual|1', 'amount': 8,
        'category': 'tol', 'note': '', 'btw': 1.39,
        'created': '2027-01-01T10:00:00',
      });
      final r = store.receiptsFor('manual|1').single;
      expect(r.kind, ReceiptKind.other);
      await store.saveReceipt(r..amount = 9);
      final m = store.localRecord('jobmeta', 'bon:n')!;
      expect([m['btw'], m['category'], m['amount']], [1.39, 'tol', 9]);
      await store.saveReceipt(r..kind = ReceiptKind.fuel);
      expect(store.localRecord('jobmeta', 'bon:n')!['category'], 'fuel');
      expect(store.unreadable, isEmpty);
    });

    test('kapot bonnetje houdt de rest niet tegen', () async {
      await Hive.box('jobmeta').put('bon:stuk', {'id': 'bon:stuk'});
      await store.saveReceipt(bon('a', 5, ReceiptKind.food), photo: png);
      expect(store.costsFor('manual|1').total, 5);
    });

    test('reservekopie: bedrag en foto komen terug', () async {
      await store.saveReceipt(bon('a', 12.5, ReceiptKind.material, note: 'Tape'),
          photo: png);
      final b = Backup.read(await createBackup());
      await store.wipe();
      expect(store.receiptsFor('manual|1'), isEmpty);
      expect(await b.restore(overwrite: false), b.total);
      final r = store.receiptsFor('manual|1').single;
      expect([r.amount, r.kind, r.note], [12.5, ReceiptKind.material, 'Tape']);
      expect(await store.mediaBytes('photo', store.photosFor(r.id).single.id),
          png);
    });

    test('foto\'s in de PDF van de klus en van het overzicht', () async {
      int images(Uint8List pdf) => '/Subtype/Image'
          .allMatches(latin1.decode(pdf).replaceAll(' ', ''))
          .length;
      final job = store.job('manual|1')!;
      final card = ClientCard(client: 'X', jobs: [job], weeksText: '1');
      final before = images(await buildJobPdf(job, [], []));
      final cardBefore = images(await card.buildPdf());
      await store.saveReceipt(bon('a', 5, ReceiptKind.food), photo: png);
      expect(images(await buildJobPdf(job, [], [])), greaterThan(before));
      expect(images(await card.buildPdf()), greaterThan(cardBefore));
      // Een bestand dat geen gewone foto is, houdt de PDF niet tegen.
      await store.saveReceipt(bon('b', 6, ReceiptKind.food),
          photo: Uint8List.fromList([1, 2, 3]));
      expect(await buildJobPdf(job, [], []), isNotEmpty);
    });
  });

  group('formulier', () {
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(WidgetTester t, {Receipt? receipt}) async {
      late BuildContext context;
      await t.pumpWidget(MaterialApp(
          theme: appTheme(),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: Scaffold(body: Builder(builder: (c) {
            context = c;
            return ListenableBuilder(
                listenable: store,
                builder: (_, __) =>
                    ReceiptsSection(job: store.job('manual|1')!));
          }))));
      editReceipt(context, store.job('manual|1')!,
          receipt: receipt, photo: receipt == null ? png : null);
      await settle(t);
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
      dir.deleteSync(recursive: true);
    }

    for (final (answer, parking, total) in [
      ('Ja, hoort erbij', 0.0, 7.5),
      ('Nee, komt erbij', 7.5, 15.0),
    ]) {
      testWidgets('parkeren was al ingevuld: $answer', (t) async {
        await t.runAsync(open);
        await t.runAsync(
            () => store.saveMeta(JobMeta(id: 'manual|1', km: 80, parking: 7.5)));
        await show(t);
        await t.tap(find.text('Opslaan'));
        await settle(t);
        expect(find.textContaining('Vul het bedrag in'), findsOneWidget);
        await t.enterText(find.byType(TextField).first, '7,50');
        await t.tap(find.text('Opslaan'));
        await settle(t);
        expect(find.textContaining('al € 7,50 parkeren'), findsOneWidget);
        await t.tap(find.text(answer));
        await settle(t);
        final c = store.costsFor('manual|1');
        expect([c.meta.parking, c.meta.km, c.total], [parking, 80, total]);
        expect(find.text('€ 7,50'), findsOneWidget);
        await stop(t);
      });
    }

    testWidgets('andere soort vraagt niets; wijzigen vraagt ook niets',
        (t) async {
      await t.runAsync(open);
      await t.runAsync(
          () => store.saveMeta(JobMeta(id: 'manual|1', parking: 7.5)));
      await show(t);
      await t.enterText(find.byType(TextField).first, '20');
      await t.tap(find.text('Eten'));
      await t.pump();
      await t.tap(find.text('Opslaan'));
      await settle(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.costsFor('manual|1').total, 27.5);
      await show(t, receipt: store.receiptsFor('manual|1').single);
      await t.enterText(find.byType(TextField).first, '21');
      await t.tap(find.text('Opslaan'));
      await settle(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.costsFor('manual|1').total, 28.5);
      await stop(t);
    });

    for (final personal in [false, true]) {
      testWidgets(
          'knop naast het kopje${personal ? ', niet bij een eigen afspraak' : ''}',
          (t) async {
        await t.runAsync(open);
        await t.runAsync(() async {
          await store.applyRemote(
              'calendar',
              'c',
              CalendarSource(
                      id: 'c', name: 'Agenda', url: '', personal: personal)
                  .toMap());
          await Hive.box('jobs')
              .put('c|1', {...makeJob('c|1').toMap(), 'calId': 'c'});
          await store.saveReceipt(
              bon('a', 12.5, ReceiptKind.food, job: 'c|1'),
              photo: png);
        });
        t.view.physicalSize = const Size(390, 1600);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
            theme: appTheme(),
            supportedLocales: supportedLocales,
            localizationsDelegates: localizationsDelegates,
            home: const JobDetailScreen(jobKey: 'c|1')));
        await settle(t);
        final button = find.widgetWithText(TextButton, 'Bonnetje');
        expect(button, personal ? findsNothing : findsOneWidget);
        expect(find.text('Bonnetje toevoegen'), findsNothing);
        if (!personal) {
          final head = t.getCenter(find.text('Kilometers en onkosten'));
          expect(t.getCenter(button).dy, closeTo(head.dy, 2));
          await t.tap(button);
          await settle(t);
          expect(find.text('Foto maken'), findsOneWidget);
        }
        await stop(t);
      });
    }
  });
}
