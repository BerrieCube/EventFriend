/// Van een voorbeeldfactuur naar een conceptfactuur in Moneybird, via de
/// tussenstap op de eigen server (supabase/functions/moneybird). De
/// toegangssleutel staat alleen daar; deze app kent hem niet.
///
/// Het belangrijkste hier: nooit twee concepten door een haperende verbinding.
/// Elke opdracht krijgt één nummer en wordt bewaard vóórdat hij vertrekt.
/// Opnieuw proberen stuurt precies dezelfde opdracht met hetzelfde nummer;
/// Moneybird voert die binnen 24 uur maar één keer uit.
library;

import 'dart:async';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import 'invoice.dart';
import 'store.dart';
import 'sync.dart';

/// Wat een mislukt verzoek zegt over het concept.
enum Outcome {
  /// Dit verzoek heeft niets gedaan.
  nothing,

  /// Moneybird heeft het bekeken en er is geen concept.
  refused,

  /// Misschien gemaakt; opnieuw met hetzelfde nummer is veilig.
  unknown,

  /// Misschien gemaakt; eerst zelf in Moneybird kijken.
  check,
}

class MoneybirdError implements Exception {
  final String message;
  final Outcome outcome;
  const MoneybirdError(this.message, [this.outcome = Outcome.nothing]);
  @override
  String toString() => message;
}

typedef MbContact = ({String id, String name, String city});
typedef MbTax = ({String id, String name, double percent});
typedef MbLedger = ({String id, String name});

/// Een opdracht om een concept te maken, en later het bewijs dat het er staat.
class Draft {
  final String id; // het unieke nummer
  final String admin, client;
  final DateTime created;
  final List<String> jobs;

  /// Klussen die bij het maken nog niet als gefactureerd stonden: alleen die
  /// gaan bij ongedaan maken weer terug.
  final List<String> marked;
  final int subtotal, total;

  /// De hele opdracht, zolang niet zeker is dat hij is aangekomen.
  final Map<String, Object?>? request;
  final bool done;

  /// Opnieuw sturen heeft geen zin meer: zelf kijken in Moneybird.
  final bool check;
  final String? link;

  const Draft(
      {required this.id,
      required this.admin,
      required this.client,
      required this.created,
      required this.jobs,
      required this.marked,
      required this.subtotal,
      required this.total,
      this.request,
      this.done = false,
      this.check = false,
      this.link});

  Draft copy({bool done = false, bool check = false, String? link}) => Draft(
      id: id,
      admin: admin,
      client: client,
      created: created,
      jobs: jobs,
      marked: marked,
      subtotal: subtotal,
      total: total,
      request: done ? null : request,
      done: done,
      check: check,
      link: link ?? this.link);

  /// Moneybird onthoudt een nummer 24 uur. Ruim daarbinnen blijven.
  bool canRetry(DateTime now) =>
      !done &&
      !check &&
      request != null &&
      now.difference(created).abs() < const Duration(hours: 22);

  Map<String, Object?> toMap() => {
        'admin': admin,
        'client': client,
        'created': created.toUtc().toIso8601String(),
        'jobs': jobs,
        'marked': marked,
        'subtotal': subtotal,
        'total': total,
        if (request != null) 'request': request,
        'done': done,
        'check': check,
        if (link != null) 'link': link,
      };

  static Draft? from(String id, Object? v) {
    if (v is! Map) return null;
    final created = DateTime.tryParse('${v['created']}');
    if (created == null || v['jobs'] is! List) return null;
    int cents(Object? n) => n is num ? n.round() : 0;
    List<String> keys(Object? l) => [if (l is List) for (final k in l) '$k'];
    return Draft(
        id: id,
        admin: '${v['admin']}',
        client: '${v['client']}',
        created: created.toLocal(),
        jobs: keys(v['jobs']),
        marked: keys(v['marked']),
        subtotal: cents(v['subtotal']),
        total: cents(v['total']),
        request: v['request'] is Map
            ? Map<String, Object?>.from(v['request'] as Map)
            : null,
        done: v['done'] == true,
        check: v['check'] == true,
        link: v['link'] is String ? v['link'] as String : null);
  }
}

/// Een willekeurig nummer (UUID versie 4).
String newUuid([Random? random]) {
  final r = random ?? Random.secure();
  final b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// "310.63" naar 31063. null = niet te lezen.
int? parseAmountCents(Object? v) {
  final m = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2})0*)?$').firstMatch('$v');
  if (m == null) return null;
  final c = int.parse(m[2]!) * 100 + int.parse((m[3] ?? '').padRight(2, '0'));
  return m[1]!.isEmpty ? c : -c;
}

/// De regels voor Moneybird. Elke klus begint met zijn kop (projectnummer,
/// naam en datum), boven de tekst van zijn eerste regel.
List<Map<String, Object?>> draftLines(Invoice i, Map<int, String> tax,
    String Function(InvoiceSection s) when) {
  String line(InvoiceLine l) {
    final unit = switch (l.unit) { 'dagen' => 'dag', final u => u };
    return unit.isEmpty ? l.text : '${l.text}, per $unit';
  }

  return [
    for (final s in i.sections)
      for (final (n, l) in s.lines.indexed)
        {
          'tekst': n == 0 ? '${s.heading}\n${when(s)}\n${line(l)}' : line(l),
          'aantal': l.qty,
          'prijs': l.price,
          'btw': tax[l.vat],
        },
  ];
}

/// De projectnummers op deze factuur, elk één keer.
String draftReference(Invoice i) {
  final t = {
    for (final s in i.sections)
      if (s.lines.isNotEmpty && (s.project ?? '').isNotEmpty) s.project!
  }.join(', ');
  return t.length > 250 ? t.substring(0, 250) : t;
}

class Moneybird {
  static const _link = 'moneybird', _draft = 'moneybird_concept_';

  /// Vervangbaar in tests.
  Future<Object?> Function(Map<String, Object?> body) call =
      (body) => sync.callFunction('moneybird', body);
  bool Function() loggedIn = () => sync.loggedIn;
  DateTime Function() now = DateTime.now;
  Duration timeout = const Duration(seconds: 45);

  // ---------- Instellingen ----------
  Map get _admin => switch (store.pref(_link)) { final Map m => m, _ => const {} };

  /// De administratie waar concepten heen gaan, of null zonder koppeling.
  String? get admin => _admin['id'] as String?;
  String get adminName => '${_admin['naam'] ?? ''}';
  bool get linked => admin != null;

  Future<void> unlink() => store.removePref(_link);

  /// Keuzes horen bij één administratie: na de test geldt niets meer van daar.
  Map get _choices => switch (store.pref('${_link}_$admin')) {
        final Map m => m,
        _ => const {},
      };
  Map _part(String k) => switch (_choices[k]) { final Map m => m, _ => const {} };
  Future<void> _choose(Map<String, Object?> v) =>
      store.setPref('${_link}_$admin', {..._choices, ...v});

  /// Onthouden contact van een opdrachtgever. Eigen klussen kunnen voor
  /// iedereen zijn: daar wordt niets onthouden.
  ({String id, String name})? contactFor(String calId) =>
      switch (_part('contacten')[calId]) {
        {'id': final String id, 'naam': final String name} when calId != 'manual' =>
          (id: id, name: name),
        _ => null,
      };
  Future<void> saveContact(String calId, MbContact c) async {
    if (calId == 'manual') return;
    await _choose({
      'contacten': {..._part('contacten'), calId: {'id': c.id, 'naam': c.name}}
    });
  }

  String? taxFor(int percent) => _part('btw')['$percent'] as String?;
  Future<void> saveTax(int percent, String id) =>
      _choose({'btw': {..._part('btw'), '$percent': id}});
  String? get ledger => _choices['omzet'] as String?;
  Future<void> saveLedger(String id) => _choose({'omzet': id});

  // ---------- Verzoeken ----------
  Future<Map> _ask(String action, [Map<String, Object?> body = const {}]) async {
    if (!loggedIn()) {
      throw const MoneybirdError(
          'Log eerst in, bij Instellingen, Account en synchroniseren.');
    }
    final Object? r;
    try {
      r = await call({'actie': action, 'administratie': admin, ...body})
          .timeout(timeout);
    } on FunctionException catch (e) {
      final d = e.details;
      if (d is Map && d['fout'] is String) {
        throw MoneybirdError(
            d['fout'] as String,
            switch (d['uitkomst']) {
              'niets' => Outcome.nothing,
              'geweigerd' => Outcome.refused,
              'nakijken' => Outcome.check,
              _ => Outcome.unknown,
            });
      }
      throw switch (e.status) {
        404 => const MoneybirdError(
            'De tussenstap voor Moneybird staat nog niet op je server.'),
        401 => const MoneybirdError('Je inlog is verlopen. Log opnieuw in.'),
        _ => const MoneybirdError(
            'De server gaf geen goed antwoord.', Outcome.unknown),
      };
    } catch (_) {
      throw const MoneybirdError(
          'Geen antwoord. Controleer je internetverbinding.', Outcome.unknown);
    }
    if (r is! Map) {
      throw const MoneybirdError(
          'De server gaf geen goed antwoord.', Outcome.unknown);
    }
    return r;
  }

  /// Kijkt of de server klaarstaat en onthoudt de administratie. Geeft wat er
  /// nog ontbreekt; leeg = klaar.
  Future<List<String>> connect() async {
    final r = await _ask('status');
    final a = r['administratie'];
    if (r['klaar'] != true || a is! Map) {
      return [
        for (final n in r['ontbreekt'] as List? ?? const ['de instellingen'])
          '$n'
      ];
    }
    await store.setPref(_link, {'id': '${a['id']}', 'naam': '${a['naam']}'});
    return const [];
  }

  Future<List<MbContact>> contacts(String query) async => [
        for (final c in (await _ask('contacten', {'zoek': query}))['contacten']
            as List)
          (id: '${c['id']}', name: '${c['naam']}', city: '${c['plaats']}')
      ];

  Future<({List<MbTax> tax, List<MbLedger> ledgers})> choices() async {
    final r = await _ask('keuzes');
    return (
      tax: [
        for (final t in r['btw'] as List)
          (
            id: '${t['id']}',
            name: '${t['naam']}',
            percent: (t['procent'] as num).toDouble()
          )
      ],
      ledgers: [
        for (final l in r['omzet'] as List)
          (id: '${l['id']}', name: '${l['naam']}')
      ],
    );
  }

  // ---------- Concepten ----------
  /// Nieuwste eerst.
  List<Draft> get drafts => [
        for (final k in store.prefKeys(_draft))
          if (Draft.from(k.substring(_draft.length), store.pref(k))
              case final d?)
            d
      ]..sort((a, b) => b.created.compareTo(a.created));

  /// Concepten (ook onzekere) waar een van deze klussen op staat.
  List<Draft> draftsWith(Iterable<String> jobs) {
    final set = jobs.toSet();
    return drafts.where((d) => d.jobs.any(set.contains)).toList();
  }

  Future<void> _save(Draft d) => store.setPref('$_draft${d.id}', d.toMap());
  Future<void> _drop(Draft d) => store.removePref('$_draft${d.id}');

  Future<void> _process(Draft d, bool invoiced) => store.setInvoiced(
      [
        for (final k in d.marked)
          if (store.job(k) case final j?) j
      ], invoiced);

  final _busy = <String>{};

  /// Maakt van een compleet voorbeeld een concept.
  Future<Draft> create(Invoice i,
      {required String contact,
      required Map<int, String> tax,
      String? ledger,
      required String Function(InvoiceSection s) when}) {
    final sections = i.sections.where((s) => s.lines.isNotEmpty).toList();
    if (sections.isEmpty ||
        i.incomplete ||
        i.vatUnknown ||
        i.lines.any((l) => !tax.containsKey(l.vat))) {
      throw const MoneybirdError('Deze factuur is nog niet compleet.');
    }
    final jobs = [for (final s in sections) s.job.key];
    return _send(
        Draft(
            id: newUuid(),
            admin: admin!,
            client: i.client,
            created: now(),
            jobs: jobs,
            marked: [
              for (final k in jobs)
                if (store.job(k) case final j? when !store.isInvoiced(j)) k
            ],
            subtotal: i.subtotal,
            total: i.total,
            request: {
              'administratie': admin,
              'contact': contact,
              'kenmerk': draftReference(i),
              'omzet': ledger,
              'regels': draftLines(i, tax, when),
            }),
        first: true);
  }

  /// Nog een keer dezelfde opdracht, met hetzelfde nummer.
  Future<Draft> retry(Draft d) async {
    if (!d.canRetry(now())) {
      await _save(d.copy(check: true));
      throw const MoneybirdError(
          'Dit is te lang geleden om veilig opnieuw te proberen. Kijk in Moneybird of het concept er staat.',
          Outcome.check);
    }
    return _send(d, first: false);
  }

  Future<Draft> _send(Draft d, {required bool first}) async {
    // Dezelfde klus niet twee keer tegelijk, ook niet bij dubbel tikken.
    if (d.jobs.any(_busy.contains)) {
      throw const MoneybirdError('Er wordt al een concept gemaakt.');
    }
    _busy.addAll(d.jobs);
    try {
      // Eerst bewaren: ook als de app nu stopt, is het nummer bekend.
      await _save(d);
      final Map r;
      try {
        r = await _ask('concept', {...d.request!, 'nummer': d.id});
      } on MoneybirdError catch (e) {
        if (e.outcome == Outcome.refused ||
            // Een eerdere poging kan wel zijn aangekomen: dan bewaren.
            (first && e.outcome == Outcome.nothing)) {
          await _drop(d);
        } else if (e.outcome == Outcome.check) {
          await _save(d.copy(check: true));
        }
        rethrow;
      }
      final made = Draft(
          id: d.id,
          admin: d.admin,
          client: d.client,
          created: d.created,
          jobs: d.jobs,
          marked: d.marked,
          // Wat er echt in Moneybird staat.
          subtotal: parseAmountCents(r['zonderBtw']) ?? d.subtotal,
          total: parseAmountCents(r['totaal']) ?? d.total,
          done: true,
          link: r['link'] is String ? r['link'] as String : null);
      await _process(d, true);
      await _save(made);
      return made;
    } finally {
      _busy.removeAll(d.jobs);
    }
  }

  /// Zelf nagekeken in Moneybird: staat het concept er?
  Future<void> settle(Draft d, {required bool exists}) async {
    if (!exists) return _drop(d);
    await _process(d, true);
    await _save(d.copy(
        done: true, link: 'https://moneybird.com/${d.admin}/sales_invoices'));
  }

  /// Klussen terug naar "Te verwerken". Het concept in Moneybird blijft staan;
  /// verwijderen kan de koppeling met opzet niet.
  Future<void> undo(Draft d) async {
    await _process(d, false);
    await _drop(d);
  }
}

final moneybird = Moneybird();
