/// Haalt uit de opslag wat de rekenkern (invoice.dart) nodig heeft: tarieven,
/// uren, reistijd, kilometers en kosten.
library;

import 'invoice.dart';
import 'receipts.dart';
import 'store.dart';

/// Tarieven staan bij de instellingen: 'rates' is het standaardtarief,
/// 'rates_<agenda>' wat er bij een opdrachtgever anders is.
String _key(String? calId) => calId == null ? 'rates' : 'rates_$calId';

/// Alleen wat hier zelf is ingevuld.
Map<String, dynamic> storedRates(String? calId) => switch (store.pref(_key(calId))) {
      final Map m => Map<String, dynamic>.from(m),
      _ => {},
    };

Future<void> saveRates(String? calId, Map<String, Object?> rates) =>
    store.setPref(_key(calId),
        {for (final e in rates.entries) if (e.value != null) e.key: e.value});

Rates ratesFor(String? calId) => calId == null
    ? Rates.from(storedRates(null))
    : Rates.from(storedRates(calId), storedRates(null));

/// Geplande uren van een klus, zoals de factuur ze rekent: nachten tussen de
/// dagen tellen niet mee.
Duration plannedFor(Job j) => Duration(
    minutes: plannedMinutes(j.start, j.end, ratesFor(j.calId).dayMinutes)
        .fold(0, (s, m) => s + m));

InvoiceJob invoiceJobFor(Job j) {
  final costs = store.costsFor(j.key), m = costs.meta;
  return InvoiceJob(
    key: j.key,
    title: j.title,
    project: projectNumber('${j.title}\n${j.description}'),
    start: j.start,
    end: j.end,
    worked: [
      for (final h in store.hours)
        if (h.jobKey == j.key && !h.running)
          (h.start, h.end!, h.worked.inMinutes)
    ],
    km: store.kmFor(j),
    zeroKm: store.zeroKm(j.key),
    travelMinutes: store.travelFor(j)?.minutes,
    costs: [
      if (m.parking > 0) CostItem('Parkeren', toCents(m.parking)),
      if (m.costs > 0)
        CostItem(m.costNote.isEmpty ? 'Overige kosten' : m.costNote,
            toCents(m.costs)),
      for (final r in costs.receipts)
        if (r.amount > 0)
          CostItem(r.title, toCents(r.amount),
              vat: r.vat?.percent,
              exVat: r.vat == ReceiptVat.ex,
              receipt: r.id),
    ],
  );
}

Invoice invoiceFor(String client, List<Job> jobs) => buildInvoice(
    client, [for (final j in jobs) (invoiceJobFor(j), ratesFor(j.calId))]);
