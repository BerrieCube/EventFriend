/// Telefoonnummers uit de omschrijving van een klus, met de naam erbij.
/// Rentman zet contactgegevens vaak in gewone tekst.
library;

class Contact {
  final String number;
  final String name; // leeg als er geen naam bij staat
  const Contact(this.number, this.name);

  String get label => name.isEmpty ? number : '$name · $number';
}

final _candidate = RegExp(
    r'(?<![\d\w+])((?:\+|00)?\d(?:[ \-./]?(?:\(0\))?[ \-./]?\d){8,14})(?!\d)');
final _notPhone = RegExp(
    r'(project|order|factuur|referentie|ref|offerte|debiteur|klant|kvk|btw|po)\s*(nummer|nr|no)?\s*[.:#]*\s*$',
    caseSensitive: false);
final _label = RegExp(
    r'[\s,;:(\-–|/]*\b(telefoonnummer|telefoon|tel|mobiel|mob|gsm|bel|nummer|nr|t|m)?[.:\s,;(\-–|/]*$',
    caseSensitive: false);

/// Nummer zonder leestekens, of null als het geen telefoonnummer is.
String? _phone(String raw) {
  // Een datum ("01-02-2026 08") lijkt er soms op.
  if (RegExp(r'^\d{1,2}[-/.]\d{1,2}[-/.]\d{4}').hasMatch(raw)) return null;
  final plus = raw.startsWith('+');
  final d = raw.replaceAll('(0)', '').replaceAll(RegExp(r'\D'), '');
  if (plus) return d.length >= 9 && d.length <= 15 ? '+$d' : null;
  if (d.startsWith('00')) {
    return d.length >= 11 && d.length <= 17 ? '+${d.substring(2)}' : null;
  }
  return d.startsWith('0') && d.length == 10 ? d : null;
}

List<Contact> findContacts(String text) {
  final out = <Contact>[];
  for (final line in text.split('\n')) {
    var from = 0;
    for (final m in _candidate.allMatches(line)) {
      final before = line.substring(from, m.start);
      from = m.end;
      final number = _phone(m.group(1)!);
      if (number == null || _notPhone.hasMatch(before)) continue;
      if (out.any((c) => c.number == number)) continue;
      var name = before.replaceFirst(_label, '').trim();
      // "Contact: Jan" -> "Jan"
      final colon = name.lastIndexOf(':');
      if (colon >= 0) name = name.substring(colon + 1).trim();
      name = name.replaceAll(RegExp(r'^[\s,;:|/)\-–]+|[\s,;:|/(\-–]+$'), '');
      if (const ['of', 'en', 'bel', 'via', 'op'].contains(name.toLowerCase())) {
        name = '';
      }
      if (name.length > 40) name = '';
      out.add(Contact(number, name));
    }
  }
  return out;
}
