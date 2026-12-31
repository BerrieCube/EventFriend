/// Rekenkern voor de voorbeeldfactuur: van klussen en tarieven naar regels,
/// btw en totaal. Kent het scherm, de opslag en boekhoudprogramma's niet; een
/// koppeling kan later een [Invoice] zo overnemen.
///
/// Alles is in hele centen. Een aantal heeft hooguit twee cijfers achter de
/// komma, en een bedrag volgt altijd uit het aantal en de prijs die op de regel
/// staan. Zo klopt elke regel als je hem narekent of ergens overtikt.
library;

/// Delen met afronden op hele getallen, een half gaat van nul af.
int divRound(int a, int b) =>
    a < 0 ? -divRound(-a, b) : (2 * a + b) ~/ (2 * b);

/// Euro's (uit bestaande gegevens) naar hele centen.
int toCents(double euros) => (euros * 100).round();

/// Een aantal in honderdsten: 84,5 km is 8450.
int toQty(double v) => (v * 100).round();
int minutesToQty(int minutes) => divRound(minutes * 100, 60);

/// Het bedrag zonder btw, uit een bedrag met btw erin.
int withoutVat(int cents, int percent) => divRound(cents * 100, 100 + percent);

const vatRates = [21, 9, 0];

/// Tarieven, in centen en zonder btw. null = nog niet ingevuld; 0 = dit reken
/// je niet.
class Rates {
  /// Per uur in plaats van per dag.
  final bool perHour;
  final int? base; // per dag of per uur
  final int dayMinutes; // zo lang duurt een dag; daarna overuren
  final int? overtime; // per uur
  final int? travel; // per uur
  final int travelFree; // minuten die niet meetellen
  /// Het gratis deel geldt per rit (standaard), in plaats van heen en terug
  /// samen. Wie zelf "samen" koos, heeft dat bewaard en houdt dat.
  final bool travelPerRide;
  final int? km;
  final int vat;

  const Rates(
      {this.perHour = false,
      this.base,
      this.dayMinutes = 600,
      this.overtime,
      this.travel,
      this.travelFree = 60,
      this.travelPerRide = true,
      this.km,
      this.vat = 21});

  /// Uit instellingen. Wat bij [own] ontbreekt, komt uit [standard].
  factory Rates.from(Map own, [Map standard = const {}]) {
    Object? get(String k) => own[k] ?? standard[k];
    int? number(String k) => switch (get(k)) {
          final num n when n >= 0 => n.round(),
          _ => null,
        };
    const d = Rates();
    // Bedrag en eenheid horen bij elkaar: een eigen eenheid zonder eigen bedrag
    // mag niet het dagbedrag als uurprijs overnemen.
    final perHour = get('perHour') == true;
    final sameUnit = own['base'] != null || perHour == (standard['perHour'] == true);
    final day = number('dayMinutes'), vat = number('vat');
    return Rates(
      perHour: perHour,
      base: sameUnit ? number('base') : null,
      dayMinutes: day == null || day == 0 ? d.dayMinutes : day,
      overtime: number('overtime'),
      travel: number('travel'),
      travelFree: number('travelFree') ?? d.travelFree,
      travelPerRide: get('travelPerRide') != false,
      km: number('km'),
      vat: vatRates.contains(vat) ? vat! : d.vat,
    );
  }

  Map<String, Object?> toMap() => {
        'perHour': perHour,
        'base': base,
        'dayMinutes': dayMinutes,
        'overtime': overtime,
        'travel': travel,
        'travelFree': travelFree,
        'travelPerRide': travelPerRide,
        'km': km,
        'vat': vat,
      };
}

/// Kosten bij een klus. [vat]: het btw-tarief dat in [cents] zit; null is
/// onbekend, [exVat] betekent dat er geen btw in zit.
class CostItem {
  final String text;
  final int cents;
  final int? vat;
  final bool exVat;

  /// Sleutel van het bonnetje, of null bij een zelf ingevuld bedrag.
  final String? receipt;
  const CostItem(this.text, this.cents,
      {this.vat, this.exVat = false, this.receipt});
}

/// Wat de rekenkern van een klus moet weten.
class InvoiceJob {
  final String key, title;
  final String? project;
  final DateTime start, end;

  /// Zelf ingevulde uren: begin, einde en gewerkte minuten (zonder pauze).
  final List<(DateTime, DateTime, int)> worked;
  final double km;
  final int? travelMinutes; // enkele reis
  final bool zeroKm; // bewust 0, niet vergeten
  final List<CostItem> costs;
  const InvoiceJob(
      {required this.key,
      required this.title,
      this.project,
      required this.start,
      required this.end,
      this.worked = const [],
      this.km = 0,
      this.zeroKm = false,
      this.travelMinutes,
      this.costs = const []});
}

enum LineKind { work, overtime, travel, km, cost, other }

class InvoiceLine {
  LineKind kind;
  String text, unit;
  int qty; // honderdsten
  int? price; // centen; null = tarief ontbreekt
  int vat;

  /// Bij kosten: onbekend of er btw in het bedrag zit.
  bool vatUnknown;
  final String? receipt;

  InvoiceLine(
      {this.kind = LineKind.other,
      required this.text,
      this.unit = '',
      this.qty = 100,
      required this.price,
      required this.vat,
      this.vatUnknown = false,
      this.receipt});

  int? get amount => price == null ? null : divRound(qty * price!, 100);

  /// Er zat [percent] btw in de prijs (0 = geen btw).
  void setPriceVat(int percent) {
    if (price != null) price = withoutVat(price!, percent);
    vatUnknown = false;
  }
}

/// Eén klus op de factuur: een kop met regels.
class InvoiceSection {
  final InvoiceJob job;
  String title;
  String? project;
  final List<InvoiceLine> lines;

  /// Waar de uren vandaan komen, en wat je even moet nakijken.
  final String source;
  final List<String> notes;

  /// Er is een tarief voor, maar het aantal is niet bekend.
  bool kmMissing = false, travelMissing = false;
  bool included = true;

  InvoiceSection(this.job, this.lines, this.source, this.notes)
      : title = job.title,
        project = job.project;

  String get heading => [
        if (project != null && project!.isNotEmpty) 'Projectnummer $project',
        title,
      ].join(' · ');
}

class Invoice {
  final String client;
  final List<InvoiceSection> all;
  const Invoice(this.client, this.all);

  List<InvoiceSection> get sections => all.where((s) => s.included).toList();
  Iterable<InvoiceLine> get lines => sections.expand((s) => s.lines);

  /// Er mist nog een tarief: het totaal klopt dan niet.
  bool get incomplete => lines.any((l) => l.price == null);
  bool get vatUnknown => lines.any((l) => l.vatUnknown);

  int get subtotal => lines.fold(0, (s, l) => s + (l.amount ?? 0));

  /// Per btw-tarief, hoogste eerst: (tarief, bedrag, btw). De btw wordt over
  /// het bedrag per tarief berekend, niet per regel.
  List<(int, int, int)> get vat {
    final per = <int, int>{};
    for (final l in lines) {
      per.update(l.vat, (v) => v + (l.amount ?? 0),
          ifAbsent: () => l.amount ?? 0);
    }
    return [
      for (final r in per.keys.toList()..sort((a, b) => b.compareTo(a)))
        (r, per[r]!, divRound(per[r]! * r, 100))
    ];
  }

  int get total => subtotal + vat.fold(0, (s, v) => s + v.$3);
}

/// Het projectnummer uit de tekst van een klus: "Projectnummer 2026-000412".
String? projectNumber(String text) => RegExp(
        // Op dezelfde regel, en er moet een cijfer in zitten.
        r'project[ \t]*(?:nummer|nr\.?|no\.?)[ \t]*[:#.]?[ \t]*'
        r'(?=[a-z./_-]*\d)([a-z0-9][a-z0-9./_-]*[a-z0-9]|\d)',
        caseSensitive: false)
    .firstMatch(text)?[1];

/// Klokverschil in minuten, los van zomer- en wintertijd: 16:00 tot 02:00 is
/// tien uur, zoals het in de planning staat.
int _minutes(DateTime a, DateTime b) {
  DateTime u(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day, d.hour, d.minute);
  return u(b).difference(u(a)).inMinutes;
}

const _day = 24 * 60;

/// Gewerkte minuten per dag volgens de planning. Een klus over middernacht is
/// één dag. Duurt hij langer dan een etmaal, dan is elke dag even lang: van de
/// begintijd tot de eindtijd. null = hele dagen zonder tijden.
({int days, int? minutes}) plannedDays(DateTime start, DateTime end) {
  final total = _minutes(start, end);
  if (total <= 0) return (days: 1, minutes: null);
  final a = start.hour * 60 + start.minute, b = end.hour * 60 + end.minute;
  if (a == 0 && b == 0) return (days: total ~/ _day, minutes: null);
  if (total <= _day) return (days: 1, minutes: total);
  final length = (b - a + _day) % _day;
  return length == 0
      ? (days: total ~/ _day, minutes: null)
      : (days: (total - length) ~/ _day + 1, minutes: length);
}

/// Een afspraak zonder tijd: een of meer hele dagen. Een herinnering om 14:00
/// zonder eindtijd heeft wel een tijd.
bool isWholeDays(DateTime start, DateTime end) =>
    plannedDays(start, end).minutes == null &&
    start.hour == 0 &&
    start.minute == 0;

/// Geplande minuten per dag, voor de factuur en alle overzichten. Een klus
/// zonder tijden telt als hele dagen van [dayMinutes].
List<int> plannedMinutes(DateTime start, DateTime end, int dayMinutes) {
  final p = plannedDays(start, end);
  return List.filled(p.days, p.minutes ?? dayMinutes);
}

/// Gewerkte minuten per dag uit ingevulde uren. Doorgaan na middernacht hoort
/// nog bij de dag ervoor.
List<int> workedDays(List<(DateTime, DateTime, int)> worked) {
  final list = [...worked]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = <int>[];
  DateTime? first, last;
  for (final (start, end, minutes) in list) {
    final same = first != null &&
        (start.year == first.year &&
                start.month == first.month &&
                start.day == first.day ||
            _minutes(last!, start) < 6 * 60);
    if (same) {
      out.last += minutes;
      if (end.isAfter(last!)) last = end;
    } else {
      out.add(minutes);
      first = start;
      last = end;
    }
  }
  return out;
}

String _hours(int minutes) {
  final m = minutes % 60;
  return m == 0
      ? '${minutes ~/ 60} uur'
      : '${minutes ~/ 60} u ${m.toString().padLeft(2, '0')}';
}

InvoiceSection invoiceSection(InvoiceJob job, Rates r) {
  final lines = <InvoiceLine>[], notes = <String>[];
  var travelMissing = false;
  final plan = plannedDays(job.start, job.end);
  final List<int> days;
  final String source;

  if (job.worked.isNotEmpty) {
    days = workedDays(job.worked);
    source = 'Ingevulde uren: ${days.map(_hours).join(', ')}';
    if (days.length != plan.days) {
      notes.add('In de planning staan ${plan.days} '
          '${plan.days == 1 ? 'dag' : 'dagen'}, je hebt uren van '
          '${days.length} ${days.length == 1 ? 'dag' : 'dagen'} ingevuld.');
    }
  } else {
    days = plannedMinutes(job.start, job.end, r.dayMinutes);
    source = plan.minutes == null
        ? 'Planning zonder tijden'
        : 'Planning: ${plan.days > 1 ? '${plan.days} dagen van ' : ''}'
            '${_hours(plan.minutes!)}';
    if (plan.minutes == null) {
      notes.add('Deze klus heeft geen begin- en eindtijd. Gerekend als '
          '${plan.days == 1 ? 'één dag' : '${plan.days} dagen'} van '
          '${_hours(r.dayMinutes)}.');
    } else if (plan.days > 1) {
      notes.add('Deze klus loopt over ${plan.days} dagen. Elke dag is even '
          'lang gerekend.');
    }
  }

  final total = days.fold(0, (s, m) => s + m);
  final over = days.fold(
      0, (s, m) => s + (m > r.dayMinutes ? m - r.dayMinutes : 0));
  // Per uur zonder eigen overuurtarief: dan telt elk uur gewoon mee.
  final split = !r.perHour || (r.overtime ?? 0) > 0;
  if (r.perHour) {
    if (r.base != 0) {
      lines.add(InvoiceLine(
          kind: LineKind.work,
          text: 'Werkzaamheden',
          unit: 'uur',
          qty: minutesToQty(split ? total - over : total),
          price: r.base,
          vat: r.vat));
    }
  } else if (r.base != 0) {
    lines.add(InvoiceLine(
        kind: LineKind.work,
        text: 'Werkzaamheden',
        unit: days.length == 1 ? 'dag' : 'dagen',
        qty: days.length * 100,
        price: r.base,
        vat: r.vat));
    if (days.any((m) => m * 2 <= r.dayMinutes)) {
      notes.add('Korte dag, gerekend als hele dag. Tik op de regel voor een '
          'halve dag of een eigen bedrag.');
    }
  }
  if (split && over > 0 && r.overtime != 0) {
    lines.add(InvoiceLine(
        kind: LineKind.overtime,
        text: 'Overuren na ${_hours(r.dayMinutes)}',
        unit: 'uur',
        qty: minutesToQty(over),
        price: r.overtime,
        vat: r.vat));
  }

  if (r.travel != 0) {
    final one = job.travelMinutes;
    if (one == null) {
      if (r.travel != null) {
        notes.add('De reistijd is niet bekend en telt niet mee.');
        travelMissing = true;
      }
    } else {
      final paid = r.travelPerRide
          ? 2 * (one > r.travelFree ? one - r.travelFree : 0)
          : (2 * one > r.travelFree ? 2 * one - r.travelFree : 0);
      if (paid > 0) {
        lines.add(InvoiceLine(
            kind: LineKind.travel,
            text: r.travelFree == 0
                ? 'Reistijd'
                : 'Reistijd na ${_hours(r.travelFree)}'
                    '${r.travelPerRide ? ' per rit' : ''}',
            unit: 'uur',
            qty: minutesToQty(paid),
            price: r.travel,
            vat: r.vat));
      }
    }
  }

  if (job.km > 0 && r.km != 0) {
    lines.add(InvoiceLine(
        kind: LineKind.km,
        text: 'Kilometers',
        unit: 'km',
        qty: toQty(job.km),
        price: r.km,
        vat: r.vat));
  }
  final kmMissing = job.km == 0 && !job.zeroKm && (r.km ?? 0) != 0;
  if (days.length > 1 &&
      lines.any((l) => l.kind == LineKind.km || l.kind == LineKind.travel)) {
    notes.add('Kilometers en reistijd zijn voor één keer heen en terug.');
  }

  for (final c in job.costs) {
    final known = c.exVat || c.vat != null;
    lines.add(InvoiceLine(
        kind: LineKind.cost,
        text: c.text,
        price: c.exVat || c.vat == null ? c.cents : withoutVat(c.cents, c.vat!),
        vat: r.vat,
        vatUnknown: !known,
        receipt: c.receipt));
  }
  return InvoiceSection(job, lines, source, notes)
    ..kmMissing = kmMissing
    ..travelMissing = travelMissing;
}

Invoice buildInvoice(String client, List<(InvoiceJob, Rates)> jobs) {
  final sections = [for (final (j, r) in jobs) invoiceSection(j, r)]
    ..sort((a, b) => a.job.start.compareTo(b.job.start));
  for (final (i, s) in sections.indexed) {
    final d = s.job.start;
    if (sections.indexed.any((o) =>
        o.$1 != i &&
        o.$2.job.start.year == d.year &&
        o.$2.job.start.month == d.month &&
        o.$2.job.start.day == d.day)) {
      s.notes.add('Er is nog een klus op deze dag. Dag, overuren en reistijd '
          'zijn per klus gerekend.');
    }
  }
  return Invoice(client, sections);
}
