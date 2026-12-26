import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../format.dart';
import '../store.dart';
import '../year.dart';
import 'common.dart';

class YearScreen extends StatefulWidget {
  const YearScreen({super.key});

  @override
  State<YearScreen> createState() => _YearScreenState();
}

class _YearScreenState extends State<YearScreen> {
  int _year = DateTime.now().year;

  Future<void> _export(YearOverview y) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final uri = await FilePicker.saveFile(
          fileName: 'Jaaroverzicht $_year.xlsx',
          bytes: yearXlsx(y),
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      if (uri != null) {
        messenger.showSnackBar(
            const SnackBar(content: Text('Excel-bestand bewaard')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Dat is niet gelukt: $e')));
    }
  }

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: (context) {
        final y = yearOverview(_year);
        final years = yearsWithData();
        if (!years.contains(_year)) years.insert(0, _year);
        String hrs(Duration d) => nf(d.inMinutes / 60, 1);
        DataRow row(String name, YearRow r, {bool bold = false, Color? c}) {
          final s = TextStyle(fontWeight: bold ? FontWeight.w700 : null);
          String n(num v, String t) => v == 0 ? '' : t;
          return DataRow(cells: [
            DataCell(Text(name,
                style: s.copyWith(
                    color: c, fontWeight: c == null ? null : FontWeight.w600))),
            DataCell(Text(n(r.jobs, '${r.jobs}'), style: s)),
            DataCell(Text(n(r.hours.inMinutes, hrs(r.hours)), style: s)),
            DataCell(Text(n(r.km, kmText(r.km)), style: s)),
            DataCell(Text(n(r.costs, euro(r.costs)), style: s)),
          ]);
        }

        Widget table(String first, List<DataRow> rows) => Card(
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 16,
                  horizontalMargin: 12,
                  headingRowHeight: 42,
                  dataRowMinHeight: 36,
                  dataRowMaxHeight: 40,
                  columns: [
                    DataColumn(label: Text(first)),
                    for (final h in const ['Klussen', 'Uren', 'Km', 'Kosten'])
                      DataColumn(label: Text(h), numeric: true),
                  ],
                  rows: rows,
                ),
              ),
            );
        final hours = y.all.inMinutes / 60;
        return Scaffold(
          appBar: AppBar(title: const Text('Jaaroverzicht'), actions: [
            DropdownButton<int>(
              value: _year,
              underline: const SizedBox(),
              items: [
                for (final v in years)
                  DropdownMenuItem(value: v, child: Text('$v')),
              ],
              onChanged: (v) => setState(() => _year = v!),
            ),
            IconButton(
                tooltip: 'Bewaren als Excel-bestand',
                icon: const Icon(Icons.table_view_outlined),
                onPressed: () => _export(y)),
          ]),
          body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${nf(hours, 1)} uur',
                              style: const TextStyle(
                                  fontSize: 28, fontWeight: FontWeight.w700)),
                          Text(
                              [
                                count(y.total.jobs, 'klus', 'klussen'),
                                '${kmText(y.total.km)} km',
                                '${euro(y.total.costs)} onkosten',
                              ].join(' · '),
                              style: const TextStyle(color: muted)),
                          const SizedBox(height: 14),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                                value: (hours / 1225).clamp(0, 1),
                                minHeight: 7),
                          ),
                          const SizedBox(height: 6),
                          Text(
                              hours >= 1225
                                  ? 'Boven de 1.225 uur van het urencriterium'
                                  : 'Nog ${nf(1225 - hours, 0)} uur tot de 1.225 van het urencriterium',
                              style: const TextStyle(color: muted)),
                          const SizedBox(height: 4),
                          Text(
                              [
                                if (y.total.planned > Duration.zero)
                                  '${hrs(y.total.planned)} uur komt uit de planning, omdat er bij die klussen geen uren zijn ingevuld.',
                                if (y.loose > Duration.zero)
                                  '${hrs(y.loose)} uur staat los van een klus.',
                                'Reistijd en administratie tellen alleen mee als je die zelf bij Uren zet.',
                              ].join(' '),
                              style:
                                  const TextStyle(color: muted, fontSize: 12)),
                        ]),
                  ),
                ),
                const SectionTitle('Per maand'),
                table('Maand', [
                  for (var m = 0; m < 12; m++)
                    if (y.months[m].jobs > 0)
                      row(
                          monthYear(DateTime(_year, m + 1)).split(' ').first,
                          y.months[m]),
                  row('Totaal', y.total, bold: true),
                ]),
                const SectionTitle('Per opdrachtgever'),
                table('Opdrachtgever', [
                  for (final e in y.clients.entries)
                    row(e.key, e.value,
                        c: Color(store.clientColor(y.jobs
                            .firstWhere((j) => j.client == e.key)
                            .job))),
                ]),
                const SizedBox(height: 16),
                FilledButton.icon(
                    onPressed: () => _export(y),
                    icon: const Icon(Icons.table_view_outlined),
                    label: const Text('Bewaren als Excel-bestand')),
                const SizedBox(height: 8),
                const Text(
                    'Alleen klussen die op dit apparaat staan. Klussen van vóór je de agenda koppelde ontbreken.',
                    style: TextStyle(color: muted, fontSize: 12)),
              ]),
        );
      });
}
