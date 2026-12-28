import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'format.dart';
import 'pdf_theme.dart';
import 'receipts.dart';
import 'store.dart';

/// Maakt een PDF met de notities en foto's van een klus en opent het
/// deelmenu (mail, WhatsApp, Drive, ...).
Future<void> exportJobPdf(BuildContext context, Job job) async {
  try {
    await _exportJobPdf(context, job);
  } catch (e) {
    debugPrint('PDF maken mislukt: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF maken is mislukt: $e')));
    }
  }
}

Future<void> _exportJobPdf(BuildContext context, Job job) async {
  final notes = store.notesFor(job.key);
  final photos = store.photosFor(job.key);
  if (notes.isEmpty && photos.isEmpty && store.receiptsFor(job.key).isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Voeg eerst een notitie, foto of bonnetje toe om te exporteren.')));
    return;
  }

  final bytes = await buildJobPdf(job, notes, photos);
  final safe = job.title.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
  final d = job.start;
  await Printing.sharePdf(
      bytes: bytes,
      filename:
          '${d.year}-${two(d.month)}-${two(d.day)} ${safe.isEmpty ? 'klus' : safe}.pdf');
}

Future<Uint8List> buildJobPdf(
    Job job, List<Note> notes, List<Photo> photos) async {
  final doc = pw.Document(title: job.title, author: 'EventFriend');
  final grey = PdfColor.fromInt(0xFF666666);
  final bytes = <String, Uint8List>{};
  for (final p in [
    for (final n in notes) ...store.noteImages(n.id),
    ...photos,
  ]) {
    final b = await store.mediaBytes('photo', p.id);
    if (b != null) bytes[p.id] = b;
  }

  final receipts = await receiptPages([(job, store.receiptsFor(job.key))]);
  final theme = await pdfTheme();
  doc.addPage(pw.MultiPage(
    theme: theme,
    maxPages: 1000,
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(36),
    footer: (c) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('Pagina ${c.pageNumber} van ${c.pagesCount}',
          style: pw.TextStyle(fontSize: 9, color: grey)),
    ),
    build: (c) => [
      pw.Text(job.title,
          style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      pw.Text('${dateLong(job.start)} · ${hm(job.start)}–${hm(job.end)} · week ${isoWeek(job.start)}',
          style: pw.TextStyle(color: grey)),
      if (job.location.isNotEmpty)
        pw.Text(job.location, style: pw.TextStyle(color: grey)),
      pw.SizedBox(height: 16),
      if (notes.isNotEmpty) ...[
        pw.Text('Notities',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        for (final n in notes) ...[
          // Losse regels, geen kader eromheen: een kader past nooit over
          // twee pagina's, losse tekst loopt gewoon door.
          pw.Divider(color: PdfColors.grey300, height: 14),
          pw.Text('${dateShort(n.created)} ${hm(n.created)}',
              style: pw.TextStyle(fontSize: 9, color: grey)),
          if (n.title.trim().isNotEmpty)
            pw.Text(n.title.trim(),
                overflow: pw.TextOverflow.span,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          linkedText(n.text.replaceAll('☐', '[ ]').replaceAll('☑', '[x]'),
              overflow: pw.TextOverflow.span),
          pw.SizedBox(height: 8),
          // Foto's die in de notitie zelf staan (los, zodat ze over
          // pagina's kunnen doorlopen).
          for (final img in store.noteImages(n.id))
            if (bytes[img.id] case final b?)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: pw.Image(pw.MemoryImage(b),
                  height: 260, fit: pw.BoxFit.contain),
            ),
        ],
        pw.SizedBox(height: 12),
      ],
      if (photos.isNotEmpty) ...[
        pw.Text('Foto\'s',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        for (final p in photos) ...[
          if (bytes[p.id] case final b?)
            pw.Image(pw.MemoryImage(b), height: 300, fit: pw.BoxFit.contain),
          if (p.caption.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            linkedText(p.caption,
                overflow: pw.TextOverflow.span,
                style: pw.TextStyle(fontSize: 10, color: grey)),
          ],
          pw.SizedBox(height: 12),
        ],
      ],
      ...receipts,
    ],
  ));

  return doc.save();
}

/// Bonnetjes met foto, voor onder een klus of overzicht. Leeg als er geen zijn.
/// [titles]: ook de naam van de klus erbij (bij meer klussen).
Future<List<pw.Widget>> receiptPages(List<(Job, List<Receipt>)> jobs,
    {bool titles = false}) async {
  final grey = PdfColor.fromInt(0xFF666666);
  final out = <pw.Widget>[];
  var total = 0.0;
  for (final (job, list) in jobs) {
    for (final r in list) {
      total += r.amount;
      pw.ImageProvider? image;
      final photo = store.photosFor(r.id).firstOrNull;
      final bytes =
          photo == null ? null : await store.mediaBytes('photo', photo.id);
      if (bytes != null) {
        try {
          image = pw.MemoryImage(bytes);
        } catch (_) {
          // Geen gewone foto: dan alleen de regel met het bedrag.
        }
      }
      // Bedrag en foto altijd samen op één pagina.
      out.add(pw.Inseparable(
        child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('${r.title} · ${euro(r.amount)}',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              if (titles)
                pw.Text('${dateShort(job.start)} ${job.title}',
                    style: pw.TextStyle(fontSize: 10, color: grey)),
              pw.SizedBox(height: 4),
              image == null
                  ? pw.Text('Foto niet beschikbaar op dit apparaat',
                      style: pw.TextStyle(fontSize: 10, color: grey))
                  : pw.Image(image, height: 300, fit: pw.BoxFit.contain),
              pw.SizedBox(height: 14),
            ]),
      ));
    }
  }
  if (out.isEmpty) return out;
  return [
    pw.SizedBox(height: 12),
    pw.Text('Bonnetjes, samen ${euro(total)}',
        style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 6),
    ...out,
  ];
}
