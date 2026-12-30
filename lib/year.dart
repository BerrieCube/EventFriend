/// Jaaroverzicht: uren, kilometers en kosten per maand en per opdrachtgever.
library;

import 'dart:typed_data';

import 'format.dart';
import 'invoice_source.dart';
import 'receipts.dart';
import 'store.dart';
import 'xlsx.dart';

class YearRow {
  int jobs = 0;
  Duration hours = Duration.zero;

  /// Deel van [hours] dat uit de planning komt omdat er niet is geklokt.
  Duration planned = Duration.zero;
  double km = 0, costs = 0;

  void add(YearJob j) {
    jobs++;
    hours += j.hours;
    if (!j.clocked) planned += j.hours;
    km += j.km;
    costs += j.costs.total;
  }
}

class YearJob {
  final Job job;
  final String client;
  final Duration hours;
  final bool clocked;
  final double km;
  final JobCosts costs;
  const YearJob(
      this.job, this.client, this.hours, this.clocked, this.km, this.costs);

  DateTime? get invoiced => costs.meta.invoiced;
}

class YearOverview {
  final int year;
  final List<YearJob> jobs;
  final List<YearRow> months; // 12
  final Map<String, YearRow> clients; // meeste uren eerst
  final YearRow total;

  /// Uren die niet bij een klus horen (administratie, reizen).
  final Duration loose;
  const YearOverview(this.year, this.jobs, this.months, this.clients,
      this.total, this.loose);

  Duration get all => total.hours + loose;
}

/// Jaren waarin klussen of uren staan, nieuwste eerst.
List<int> yearsWithData() => ({
      DateTime.now().year,
      for (final j in store.billableJobs)
        if (!j.start.isAfter(DateTime.now())) j.start.year,
      for (final h in store.hours) h.start.year,
    }.toList()
      ..sort((a, b) => b.compareTo(a)));

YearOverview yearOverview(int year) {
  final now = DateTime.now();
  final clocked = <String, Duration>{};
  var loose = Duration.zero;
  for (final h in store.hours) {
    if (h.running) continue;
    if (h.jobKey == null || store.job(h.jobKey) == null) {
      if (h.start.year == year) loose += h.worked;
    } else {
      clocked.update(h.jobKey!, (d) => d + h.worked, ifAbsent: () => h.worked);
    }
  }
  final months = List.generate(12, (_) => YearRow());
  final clients = <String, YearRow>{};
  final total = YearRow();
  final jobs = <YearJob>[];
  for (final j in store.billableJobs) {
    if (j.start.year != year || j.start.isAfter(now)) continue;
    final c = clocked[j.key];
    final y = YearJob(j, store.clientName(j), c ?? plannedFor(j),
        c != null, store.kmFor(j), store.costsFor(j.key));
    jobs.add(y);
    months[j.start.month - 1].add(y);
    (clients[y.client] ??= YearRow()).add(y);
    total.add(y);
  }
  final order = clients.keys.toList()
    ..sort((a, b) => clients[b]!.hours.compareTo(clients[a]!.hours));
  return YearOverview(year, jobs, months, {for (final c in order) c: clients[c]!},
      total, loose);
}

double _h(Duration d) => d.inMinutes / 60;

Uint8List yearXlsx(YearOverview y) {
  List<Object?> row(String name, YearRow r) =>
      [name, r.jobs, _h(r.hours), _h(r.planned), r.km.toDouble(), r.costs];
  const head = [
    'Klussen', 'Uren', 'Waarvan gepland', 'Kilometers', 'Onkosten (€)' //
  ];
  const widths = [28.0, 10.0, 10.0, 17.0, 12.0, 14.0];
  return buildXlsx([
    XlsxSheet(
        'Per maand',
        ['Maand ${y.year}', ...head],
        [
          for (var m = 0; m < 12; m++)
            row(monthYear(DateTime(y.year, m + 1)).split(' ').first,
                y.months[m]),
          row('Totaal', y.total),
          if (y.loose > Duration.zero)
            ['Uren zonder klus', null, _h(y.loose), null, null, null],
        ],
        widths: widths),
    XlsxSheet('Per opdrachtgever', ['Opdrachtgever', ...head],
        [for (final e in y.clients.entries) row(e.key, e.value)],
        widths: widths),
    XlsxSheet(
        'Klussen',
        const [
          'Datum', 'Week', 'Opdrachtgever', 'Project', 'Locatie', 'Begin',
          'Einde', 'Uren', 'Geklokt', 'Kilometers', 'Parkeren (€)',
          'Overig (€)', 'Omschrijving', 'Gefactureerd op', //
        ],
        [
          for (final j in y.jobs)
            [
              XlsxDate(j.job.start),
              isoWeek(j.job.start),
              j.client,
              j.job.title,
              j.job.location,
              XlsxTime(j.job.start),
              XlsxTime(j.job.end),
              _h(j.hours),
              j.clocked ? 'ja' : 'nee',
              j.km.toDouble(),
              j.costs.parking,
              j.costs.other,
              j.costs.otherNote,
              j.invoiced == null ? null : XlsxDate(j.invoiced!),
            ]
        ],
        widths: const [
          12, 7, 24, 34, 34, 8, 8, 8, 9, 12, 13, 12, 24, 16 //
        ]),
    if (y.jobs.any((j) => j.costs.receipts.isNotEmpty))
      XlsxSheet(
          'Bonnetjes',
          const [
            'Datum klus', 'Opdrachtgever', 'Project', 'Soort', 'Omschrijving',
            'Bedrag (€)', 'Gefactureerd op', //
          ],
          [
            for (final j in y.jobs)
              for (final r in j.costs.receipts)
                [
                  XlsxDate(j.job.start),
                  j.client,
                  j.job.title,
                  r.kind.label,
                  r.note,
                  r.amount,
                  j.invoiced == null ? null : XlsxDate(j.invoiced!),
                ]
          ],
          widths: const [12, 24, 34, 14, 34, 12, 16]),
  ]);
}
