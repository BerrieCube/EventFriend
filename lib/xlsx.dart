/// Klein Excel-bestand (.xlsx) maken: bladen met kopjes, tekst, getallen,
/// datums en tijden.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class XlsxSheet {
  final String name;
  final List<String> head;

  /// String, num, DateTime (datum en tijd), [XlsxDate], [XlsxTime] of null.
  final List<List<Object?>> rows;
  final List<double> widths;
  const XlsxSheet(this.name, this.head, this.rows, {this.widths = const []});
}

class XlsxDate {
  final DateTime d;
  const XlsxDate(this.d);
}

class XlsxTime {
  final DateTime d;
  const XlsxTime(this.d);
}

String _esc(String s) => const HtmlEscape(HtmlEscapeMode.element)
    .convert(s)
    // Stuurtekens mogen niet in XML.
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String _col(int i) {
  var s = '';
  for (var n = i + 1; n > 0; n = (n - 1) ~/ 26) {
    s = String.fromCharCode(65 + (n - 1) % 26) + s;
  }
  return s;
}

int _day(DateTime d) => DateTime.utc(d.year, d.month, d.day)
    .difference(DateTime.utc(1899, 12, 30))
    .inDays;
double _frac(DateTime d) => (d.hour * 60 + d.minute) / 1440;

Uint8List buildXlsx(List<XlsxSheet> sheets) {
  final zip = Archive();
  void add(String name, String xml) => zip.add(ArchiveFile.string(name,
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n$xml'));
  const ns = 'http://schemas.openxmlformats.org';

  add('[Content_Types].xml',
      '<Types xmlns="$ns/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>${[
    for (var i = 1; i <= sheets.length; i++)
      '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
  ].join()}</Types>');
  add('_rels/.rels',
      '<Relationships xmlns="$ns/package/2006/relationships"><Relationship Id="rId1" Type="$ns/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  add('xl/workbook.xml',
      '<workbook xmlns="$ns/spreadsheetml/2006/main" xmlns:r="$ns/officeDocument/2006/relationships"><sheets>${[
    for (final (i, s) in sheets.indexed)
      '<sheet name="${_esc(s.name).replaceAll('"', '&quot;')}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'
  ].join()}</sheets></workbook>');
  add('xl/_rels/workbook.xml.rels',
      '<Relationships xmlns="$ns/package/2006/relationships">${[
    for (var i = 1; i <= sheets.length; i++)
      '<Relationship Id="rId$i" Type="$ns/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>'
  ].join()}<Relationship Id="rId${sheets.length + 1}" Type="$ns/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>');
  // Stijlen: 0 gewoon, 1 kop, 2 datum, 3 tijd, 4 datum en tijd, 5 twee decimalen.
  add('xl/styles.xml',
      '<styleSheet xmlns="$ns/spreadsheetml/2006/main"><numFmts count="2"><numFmt numFmtId="164" formatCode="dd\\-mm\\-yyyy"/><numFmt numFmtId="165" formatCode="dd\\-mm\\-yyyy\\ hh:mm"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="6">${[
    for (final (fmt, font) in const [
      (0, 0), (0, 1), (164, 0), (20, 0), (165, 0), (2, 0) //
    ])
      '<xf numFmtId="$fmt" fontId="$font" fillId="0" borderId="0" xfId="0"${fmt > 0 ? ' applyNumberFormat="1"' : ''}${font > 0 ? ' applyFont="1"' : ''}/>'
  ].join()}</cellXfs></styleSheet>');

  String cell(int r, int c, Object? v, {bool head = false}) {
    final ref = '${_col(c)}$r';
    String number(num x, int style) => '<c r="$ref" s="$style"><v>$x</v></c>';
    return switch (v) {
      null || '' => '',
      XlsxDate(:final d) => number(_day(d), 2),
      XlsxTime(:final d) => number(_frac(d), 3),
      DateTime d => number(_day(d) + _frac(d), 4),
      int n => number(n, 0),
      num n => number((n * 100).round() / 100, 5),
      _ =>
        '<c r="$ref" t="inlineStr"${head ? ' s="1"' : ''}><is><t xml:space="preserve">${_esc('$v')}</t></is></c>',
    };
  }

  for (final (i, s) in sheets.indexed) {
    final b = StringBuffer(
        '<worksheet xmlns="$ns/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"${i == 0 ? ' tabSelected="1"' : ''}><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>');
    if (s.widths.isNotEmpty) {
      b.write('<cols>');
      for (final (c, w) in s.widths.indexed) {
        b.write(
            '<col min="${c + 1}" max="${c + 1}" width="$w" customWidth="1"/>');
      }
      b.write('</cols>');
    }
    b.write('<sheetData><row r="1">');
    for (final (c, h) in s.head.indexed) {
      b.write(cell(1, c, h, head: true));
    }
    b.write('</row>');
    for (final (r, row) in s.rows.indexed) {
      b.write('<row r="${r + 2}">');
      for (final (c, v) in row.indexed) {
        b.write(cell(r + 2, c, v));
      }
      b.write('</row>');
    }
    b.write('</sheetData></worksheet>');
    add('xl/worksheets/sheet${i + 1}.xml', '$b');
  }
  return ZipEncoder().encodeBytes(zip);
}
