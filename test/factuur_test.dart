import 'package:eventfriend/invoice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Alle bedragen zijn verzonnen.
void main() {
  const rates = Rates(
      base: 30000, overtime: 4000, travel: 2500, km: 25, vat: 21);

  InvoiceJob job(DateTime start, DateTime end,
          {double km = 0,
          int? travel = 0,
          List<(DateTime, DateTime, int)> worked = const [],
          List<CostItem> costs = const []}) =>
      InvoiceJob(
          key: '$start',
          title: 'Klus',
          start: start,
          end: end,
          km: km,
          travelMinutes: travel,
          worked: worked,
          costs: costs);

  DateTime at(int day, int hour, [int minute = 0]) =>
      DateTime(2026, 6, day, hour, minute);

  /// "aantal eenheid prijs = bedrag" per regel.
  List<String> show(InvoiceSection s) => [
        for (final l in s.lines)
          '${l.qty / 100} ${l.unit} ${l.price} = ${l.amount}'
      ];

  test('afronden: een half gaat omhoog, ook onder nul', () {
    expect([divRound(5, 10), divRound(4, 10), divRound(-5, 10)], [1, 0, -1]);
    // 8,75 km × € 0,25 = 2,1875
    expect(
        InvoiceLine(text: '', qty: 875, price: 25, vat: 21).amount, 219);
    // 0,50 × € 0,01 = een halve cent
    expect(InvoiceLine(text: '', qty: 50, price: 1, vat: 21).amount, 1);
    expect(InvoiceLine(text: 'korting', price: -1050, vat: 21).amount, -1050);
    expect([toCents(1.005 + 1e-9), toCents(19.99), toCents(0.29)], [101, 1999, 29]);
    expect([withoutVat(1250, 21), withoutVat(1090, 9), withoutVat(500, 0)],
        [1033, 1000, 500]);
  });

  group('uren', () {
    test('precies 10 uur is één dag zonder overuren', () {
      expect(show(invoiceSection(job(at(1, 8), at(1, 18)), rates)),
          ['1.0 dag 30000 = 30000']);
    });

    test('één minuut en anderhalf uur over', () {
      expect(show(invoiceSection(job(at(1, 8), at(1, 18, 1)), rates)).last,
          '0.02 uur 4000 = 80');
      expect(show(invoiceSection(job(at(1, 8), at(1, 19, 30)), rates)).last,
          '1.5 uur 4000 = 6000');
    });

    test('over middernacht blijft één dag', () {
      expect(show(invoiceSection(job(at(1, 16), at(2, 3)), rates)),
          ['1.0 dag 30000 = 30000', '1.0 uur 4000 = 4000']);
    });

    test('nacht waarin de klok verspringt telt zoals gepland', () {
      final s = invoiceSection(
          job(DateTime(2026, 10, 24, 18), DateTime(2026, 10, 25, 4)), rates);
      expect(show(s), ['1.0 dag 30000 = 30000']);
    });

    test('meerdere dagen, ook met nachten', () {
      final s = invoiceSection(job(at(1, 8), at(3, 19)), rates);
      expect(show(s), ['3.0 dagen 30000 = 90000', '3.0 uur 4000 = 12000']);
      expect(s.notes.single, contains('3 dagen'));
      expect(plannedDays(at(1, 18), at(3, 2)), (days: 2, minutes: 480));
      // Hele dagen in de agenda, zonder tijden.
      expect(plannedDays(at(1, 0), at(3, 0)), (days: 2, minutes: null));
      expect(plannedDays(at(1, 8), at(1, 8)), (days: 1, minutes: null));
    });

    test('ingevulde uren gaan voor de planning', () {
      final s = invoiceSection(
          job(at(1, 8), at(1, 18), worked: [
            (at(1, 14), at(1, 21), 420),
            (at(1, 8), at(1, 13), 300),
          ]),
          rates);
      expect(show(s).last, '2.0 uur 4000 = 8000');
      expect(s.source, 'Ingevulde uren: 12 uur');
      expect(s.notes, isEmpty);
    });

    test('ingevuld: na middernacht verder is dezelfde dag', () {
      expect(
          workedDays([
            (at(1, 18), at(2, 0, 30), 390),
            (at(2, 1), at(2, 4), 180),
            (at(2, 18), at(2, 23), 300),
          ]),
          [570, 300]);
      final s = invoiceSection(
          job(at(1, 8), at(3, 18), worked: [(at(1, 8), at(1, 18), 600)]),
          rates);
      expect(show(s), ['1.0 dag 30000 = 30000']);
      expect(s.notes.single, contains('3 dagen, je hebt uren van 1 dag'));
    });

    test('korte dag: hele dag, met een seintje', () {
      final s = invoiceSection(job(at(1, 8), at(1, 13)), rates);
      expect(show(s), ['1.0 dag 30000 = 30000']);
      expect(s.notes.single, contains('Korte dag'));
      s.lines.single.qty = 50;
      expect(s.lines.single.amount, 15000);
    });

    test('per uur, met en zonder overuurtarief', () {
      final j = job(at(1, 8), at(1, 19, 20));
      expect(show(invoiceSection(j, const Rates(perHour: true, base: 4500))),
          ['11.33 uur 4500 = 50985']);
      expect(
          show(invoiceSection(
              j, const Rates(perHour: true, base: 4500, overtime: 6000))),
          ['10.0 uur 4500 = 45000', '1.33 uur 6000 = 7980']);
    });
  });

  group('reizen', () {
    List<String> travel(int minutes, Rates r) =>
        show(invoiceSection(job(at(1, 8), at(1, 18), travel: minutes), r))
          ..removeAt(0);

    test('per rit is de standaard: van elke rit is het eerste uur gratis', () {
      expect(const Rates().travelPerRide, isTrue);
      expect(Rates.from(const {}).travelPerRide, isTrue);
      expect(travel(60, rates), isEmpty);
      expect(travel(61, rates), ['0.03 uur 2500 = 75']);
      expect(travel(75, rates), ['0.5 uur 2500 = 1250']);
    });

    test('heen en terug samen, na het eerste uur', () {
      final r = Rates.from({'travelPerRide': false}, rates.toMap());
      expect(travel(30, r), isEmpty);
      expect(travel(31, r), ['0.03 uur 2500 = 75']);
      expect(travel(75, r), ['1.5 uur 2500 = 3750']);
    });

    test('een zelf bewaarde keuze blijft staan', () {
      // Standaard "samen" bewaard: geldt ook voor wie niets anders koos.
      expect(Rates.from(const {}, {'travelPerRide': false}).travelPerRide,
          isFalse);
      expect(
          Rates.from({'travelPerRide': true}, {'travelPerRide': false})
              .travelPerRide,
          isTrue);
    });

    test('onbekend: melden, niet gokken', () {
      final s = invoiceSection(job(at(1, 8), at(1, 18), travel: null), rates);
      expect(s.notes.single, contains('reistijd is niet bekend'));
      expect(s.lines, hasLength(1));
    });

    test('halve kilometers', () {
      final s = invoiceSection(job(at(1, 8), at(1, 18), km: 84.5), rates);
      expect(show(s).last, '84.5 km 25 = 2113'); // 21,125
    });
  });

  group('tarieven', () {
    test('niets ingevuld geeft geen nul euro', () {
      final i = buildInvoice('X', [
        (job(at(1, 8), at(1, 20), km: 10, travel: 90), const Rates())
      ]);
      expect(i.lines.map((l) => l.amount), everyElement(isNull));
      expect(i.lines, hasLength(4));
      expect(i.incomplete, isTrue);
    });

    test('nul betekent: reken ik niet', () {
      final s = invoiceSection(
          job(at(1, 8), at(1, 20), km: 10, travel: 90),
          const Rates(base: 30000, overtime: 0, travel: 0, km: 0));
      expect(show(s), ['1.0 dag 30000 = 30000']);
      expect(s.notes, isEmpty);
    });

    test('eigen tarief vult aan op het standaardtarief', () {
      final r = Rates.from({'base': 35000, 'vat': 9}, rates.toMap());
      expect([r.base, r.overtime, r.km, r.vat], [35000, 4000, 25, 9]);
      final hour = Rates.from({'perHour': true}, rates.toMap());
      expect(hour.base, isNull, reason: 'dagbedrag is geen uurprijs');
      expect(Rates.from({'base': 'x', 'vat': 12, 'dayMinutes': 0}).toMap(),
          const Rates().toMap());
      expect(Rates.from(rates.toMap()).toMap(), rates.toMap());
    });
  });

  test('bonnetjes: btw eruit, onbekend geeft een waarschuwing', () {
    final s = invoiceSection(
        job(at(1, 8), at(1, 18), costs: const [
          CostItem('Parkeren', 1250, vat: 21),
          CostItem('Eten', 1090, vat: 9),
          CostItem('Trein', 800, vat: 0),
          CostItem('Tape', 1000, exVat: true),
          CostItem('Tol', 700),
        ]),
        rates);
    expect(s.lines.skip(1).map((l) => l.amount), [1033, 1000, 800, 1000, 700]);
    expect(s.lines.where((l) => l.vatUnknown).single.text, 'Tol');
    s.lines.last.setPriceVat(21);
    expect([s.lines.last.amount, s.lines.last.vatUnknown], [579, false]);
  });

  test('meerdere klussen en btw-tarieven; btw over het totaal per tarief', () {
    final low = Rates.from({'vat': 9}, rates.toMap());
    final i = buildInvoice('X', [
      (job(at(5, 9), at(5, 19), km: 33.3), low),
      (job(at(1, 8), at(1, 19), km: 84.5), rates),
    ]);
    expect(i.sections.map((s) => s.job.start.day), [1, 5]);
    // 30000 + 4000 + 2113, en 30000 + 833 (33,3 × 25 = 832,5)
    expect(i.vat, [(21, 36113, 7584), (9, 30833, 2775)]);
    expect([i.subtotal, i.total], [66946, 77305]);
    i.all.first.included = false;
    expect([i.subtotal, i.total], [30833, 33608]);
  });

  test('btw wordt niet per regel afgerond', () {
    final s = invoiceSection(job(at(1, 8), at(1, 18)), const Rates(base: 0));
    s.lines.addAll([
      for (var n = 0; n < 3; n++) InvoiceLine(text: 'x', price: 2, vat: 21)
    ]);
    // Per regel zou 0,42 cent drie keer nul worden; samen is het 1,26 cent.
    expect(Invoice('X', [s]).vat, [(21, 6, 1)]);
  });

  test('twee klussen op één dag', () {
    final i = buildInvoice('X', [
      (job(at(1, 8), at(1, 12)), rates),
      (job(at(1, 14), at(1, 22)), rates),
    ]);
    expect(i.sections.every((s) => s.notes.last.contains('nog een klus')), isTrue);
  });

  test('projectnummer uit de klustekst', () {
    expect(projectNumber('Functie: Video\nProjectnummer 2026-000412\nHal 3'),
        '2026-000412');
    expect(projectNumber('projectnr: A.17/3.'), 'A.17/3');
    expect(projectNumber('Project nummer #7'), '7');
    expect(projectNumber('Projectleider: Sam'), isNull);
    expect(projectNumber('Projectnummer:'), isNull);
    expect(projectNumber('Projectnummer:\nHal 3'), isNull);
    expect(projectNumber('Projectnummer volgt'), isNull);
  });
}

