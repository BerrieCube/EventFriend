/// De voorbeeldfactuur als pdf, Excel of tekst om te plakken.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'format.dart';
import 'invoice.dart';
import 'pdf_theme.dart';
import 'xlsx.dart';

const sampleTitle = 'Voorbeeld, geen factuur';

String centsText(int? cents) => cents == null ? '–' : euro(cents / 100);
String qtyText(int qty) => qty < 0 ? '-${kmText(-qty / 100)}' : kmText(qty / 100);

String sectionWhen(InvoiceSection s) => span(s.job.start, s.job.end);

/// Per regel met tabs ertussen: zo te plakken in een tabel of formulier.
String invoiceText(Invoice i) {
  String plain(int? c) => c == null ? '' : nf(c / 100, 2);
  return [
    for (final s in i.sections) ...[
      s.heading,
      for (final l in s.lines)
        [
          l.text, '${qtyText(l.qty)} ${l.unit}'.trim(), plain(l.price),
          '${l.vat}%', plain(l.amount), //
        ].join('\t'),
      '',
    ],
    'Totaal zonder btw\t${plain(i.subtotal)}',
    for (final (rate, _, vat) in i.vat) 'Btw $rate%\t${plain(vat)}',
    'Totaal\t${plain(i.total)}',
  ].join('\n');
}

Uint8List invoiceXlsx(Invoice i) {
  double? euros(int? c) => c == null ? null : c / 100;
  List<Object?> total(String name, int cents) =>
      [null, name, null, null, null, null, euros(cents)];
  return buildXlsx([
    XlsxSheet(
        sampleTitle,
        const [
          'Klus', 'Omschrijving', 'Aantal', 'Eenheid', 'Prijs zonder btw (€)',
          'Btw (%)', 'Bedrag zonder btw (€)', //
        ],
        [
          ['$sampleTitle · ${i.client}'],
          for (final s in i.sections)
            for (final l in s.lines)
              [
                s.heading,
                l.text,
                l.qty % 100 == 0 ? l.qty ~/ 100 : l.qty / 100,
                l.unit,
                euros(l.price),
                l.vat,
                euros(l.amount),
              ],
          total('Totaal zonder btw', i.subtotal),
          for (final (rate, base, vat) in i.vat)
            total('Btw $rate% over ${centsText(base)}', vat),
          total('Totaal', i.total),
        ],
        widths: const [44, 40, 10, 10, 20, 9, 22]),
  ]);
}

Future<Uint8List> invoicePdf(Invoice i) async {
  final doc = pw.Document(title: '$sampleTitle – ${i.client}');
  final grey = PdfColor.fromInt(0xFF666666);
  final bold = pw.TextStyle(fontWeight: pw.FontWeight.bold);
  pw.Widget row(String a, String b, {pw.TextStyle? style}) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 3),
        child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [pw.Text(a, style: style), pw.Text(b, style: style)]),
      );
  doc.addPage(pw.MultiPage(
    theme: await pdfTheme(),
    maxPages: 200,
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(36),
    footer: (c) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(sampleTitle, style: pw.TextStyle(fontSize: 9, color: grey)),
          pw.Text('Pagina ${c.pageNumber} van ${c.pagesCount}',
              style: pw.TextStyle(fontSize: 9, color: grey)),
        ]),
    build: (c) => [
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.5)),
        child: pw.Text(sampleTitle.toUpperCase(),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
      ),
      pw.SizedBox(height: 14),
      pw.Text(i.client,
          style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
      pw.Text('Alle prijzen zijn zonder btw. Gemaakt op ${dateLong(DateTime.now())}.',
          style: pw.TextStyle(color: grey)),
      for (final s in i.sections) ...[
        pw.SizedBox(height: 16),
        pw.Text(s.heading,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.Text(sectionWhen(s), style: pw.TextStyle(fontSize: 9, color: grey)),
        pw.SizedBox(height: 4),
        pw.TableHelper.fromTextArray(
          headers: ['Omschrijving', 'Aantal', 'Prijs', 'Btw', 'Bedrag'],
          data: [
            for (final l in s.lines)
              [
                l.vatUnknown ? '${l.text} (btw nog kiezen)' : l.text,
                '${qtyText(l.qty)} ${l.unit}'.trim(),
                centsText(l.price),
                '${l.vat}%',
                centsText(l.amount),
              ]
          ],
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerAlignment: pw.Alignment.centerLeft,
          cellAlignments: {
            for (var n = 1; n < 5; n++) n: pw.Alignment.centerRight
          },
          border: const pw.TableBorder(
              horizontalInside:
                  pw.BorderSide(width: .5, color: PdfColors.grey400),
              bottom: pw.BorderSide(width: .5, color: PdfColors.grey400)),
          columnWidths: {
            0: const pw.FlexColumnWidth(4),
            1: const pw.FlexColumnWidth(1.4),
            2: const pw.FlexColumnWidth(1.4),
            3: const pw.FlexColumnWidth(.8),
            4: const pw.FlexColumnWidth(1.4),
          },
        ),
      ],
      pw.SizedBox(height: 16),
      pw.Inseparable(
        child: pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.SizedBox(
            width: 260,
            child: pw.Column(children: [
              row('Totaal zonder btw', centsText(i.subtotal)),
              for (final (rate, base, vat) in i.vat)
                row('Btw $rate% over ${centsText(base)}', centsText(vat)),
              pw.Divider(),
              row('Totaal', centsText(i.total), style: bold),
            ]),
          ),
        ),
      ),
    ],
  ));
  return doc.save();
}
