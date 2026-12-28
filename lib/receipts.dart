/// Bonnetjes bij een klus: een foto met bedrag, soort en omschrijving.
///
/// Elk bonnetje is een eigen gegeven van de soort `jobmeta` (kilometers en
/// onkosten per klus), met sleutel `bon:<id>`. De foto is een gewone foto met
/// die sleutel als `jobKey`, net als `note:<id>` bij notities. Zo hoeft de
/// database niet te veranderen, en blijft een bonnetje heel als je op een ander
/// apparaat nog een oudere versie hebt: die kent deze sleutels niet en schrijft
/// er dus nooit overheen.
library;

import 'store.dart' show JobMeta;

const receiptPrefix = 'bon:';

enum ReceiptKind {
  parking('Parkeren'),
  fuel('Brandstof'),
  food('Eten'),
  material('Materiaal'),
  other('Overig');

  final String label;
  const ReceiptKind(this.label);

  static ReceiptKind of(Object? name) =>
      values.where((k) => k.name == name).firstOrNull ?? other;
}

/// Welk btw-tarief er in het bedrag op de bon zit.
enum ReceiptVat {
  high('21% btw', 21, 21),
  low('9% btw', 9, 9),
  zero('0% btw', 0, 0),
  ex('Al zonder btw', null, 'ex');

  final String label;
  final int? percent;
  final Object stored;
  const ReceiptVat(this.label, this.percent, this.stored);

  static ReceiptVat? of(Object? v) =>
      values.where((x) => x.stored == v).firstOrNull;
}

class Receipt {
  final String id; // bon:<id>
  final String jobKey;
  double amount;
  ReceiptKind kind;
  String note;

  /// null = nog niet gekozen.
  ReceiptVat? vat;
  final DateTime created;

  /// Velden van een nieuwere versie: ongewijzigd meebewaren.
  final Map<String, dynamic> _all;

  Receipt(
      {required this.id,
      required this.jobKey,
      required this.amount,
      required this.kind,
      this.note = '',
      this.vat,
      required this.created,
      Map<String, dynamic> all = const {}})
      : _all = all;

  Map<String, dynamic> toMap() => {
        ..._all,
        'id': id,
        'type': 'receipt',
        'jobKey': jobKey,
        'amount': amount,
        // Een soort die deze versie niet kent blijft staan.
        'category': kind == ReceiptKind.other &&
                ReceiptKind.of(_all['category']) == ReceiptKind.other
            ? _all['category'] ?? kind.name
            : kind.name,
        'note': note,
        if (vat != null) 'vat': vat!.stored,
        'created': created.toIso8601String(),
      };

  factory Receipt.fromMap(Map<String, dynamic> m) => Receipt(
        id: '${m['id']}',
        jobKey: '${m['jobKey']}',
        amount: switch (m['amount']) {
          final num n => n.toDouble(),
          final v => double.tryParse('$v') ?? 0,
        },
        kind: ReceiptKind.of(m['category']),
        note: m['note'] is String ? m['note'] as String : '',
        vat: ReceiptVat.of(m['vat']),
        created: DateTime.tryParse('${m['created']}') ?? DateTime(2000),
        all: m,
      );

  String get title => note.isEmpty ? kind.label : '${kind.label} · $note';
}

/// Alle kosten van een klus: wat je zelf invulde (zonder bon) plus de
/// bonnetjes. Dit is de enige plek waar ze worden opgeteld.
class JobCosts {
  final JobMeta meta;
  final List<Receipt> receipts;
  const JobCosts(this.meta, this.receipts);

  static double _sum(Iterable<Receipt> l) =>
      l.fold(0.0, (s, r) => s + r.amount);

  double get withReceipt => _sum(receipts);
  double get parking =>
      meta.parking + _sum(receipts.where((r) => r.kind == ReceiptKind.parking));
  double get other =>
      meta.costs + _sum(receipts.where((r) => r.kind != ReceiptKind.parking));
  double get total => meta.expenses + withReceipt;

  /// Per soort, voor een korte opsomming: ('Parkeren', 12.5).
  List<(String, double)> get lines => [
        if (parking > 0) (ReceiptKind.parking.label, parking),
        for (final k in ReceiptKind.values.skip(1))
          if (_sum(receipts.where((r) => r.kind == k)) case final s when s > 0)
            (k == ReceiptKind.other ? 'Overig (bon)' : k.label, s),
        if (meta.costs > 0)
          (meta.costNote.isEmpty ? 'Overige kosten' : meta.costNote, meta.costs),
      ];

  /// Omschrijving bij de overige kosten, voor het Excel-bestand.
  String get otherNote => {
        if (meta.costNote.isNotEmpty) meta.costNote,
        for (final r in receipts)
          if (r.kind != ReceiptKind.parking) r.title,
      }.join(', ');
}

/// Hoeveel er zonder bon al is ingevuld waar dit bonnetje onder valt.
double enteredFor(JobMeta m, ReceiptKind kind) =>
    kind == ReceiptKind.parking ? m.parking : m.costs;

/// Het ingevulde bedrag hoorde bij dit bonnetje: eraf halen, zodat het maar
/// één keer telt. Is de bon lager, dan blijft het verschil staan.
void takeFromEntered(JobMeta m, ReceiptKind kind, double amount) {
  double left(double v) {
    final cents = (v * 100).round() - (amount * 100).round();
    return cents <= 0 ? 0 : cents / 100;
  }

  if (kind == ReceiptKind.parking) {
    m.parking = left(m.parking);
  } else {
    m.costs = left(m.costs);
    if (m.costs == 0) m.costNote = '';
  }
}
