/// Samenvoegen van twee wijzigingen in hetzelfde gegeven, bijvoorbeeld als
/// je offline een notitie aanpast en je assistent dezelfde notitie aanvult.
library;

import 'note_text.dart';

/// Vergelijkt JSON-achtige waarden; 1 en 1.0 zijn gelijk.
bool sameJson(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    // Een ontbrekend veld telt als null.
    return {...a.keys, ...b.keys}.every((k) => sameJson(a[k], b[k]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

class Merged {
  /// Het samengevoegde gegeven.
  final Map<String, dynamic> data;

  /// Titel/tekst die moest wijken omdat beide kanten hem hadden gewijzigd.
  /// Wordt als aparte notitie bewaard, zodat er niets verloren gaat.
  final Map<String, dynamic>? loser;
  const Merged(this.data, this.loser);
}

/// Voegt [local] en [remote] samen, beide ontstaan uit [base]. Per veld telt
/// wie het gewijzigd heeft; deden beide dat, dan wint de nieuwste.
Merged merge3(String kind, Map<String, dynamic> base,
    Map<String, dynamic> local, Map<String, dynamic> remote,
    {required bool localNewer}) {
  final out = <String, dynamic>{};
  var clash = false;
  final note = kind == 'note';
  if (note) {
    // Oudere app-versies en assistenten laten de kleur soms weg. Dat is geen
    // wijziging; bewust weghalen staat er als 'none'.
    Map<String, dynamic> keep(Map<String, dynamic> m) =>
        m['color'] == null && base['color'] != null
            ? {...m, 'color': base['color']}
            : m;
    local = keep(local);
    remote = keep(remote);
  }

  bool changed(Map m, String k) => !sameJson(m[k], base[k]);

  for (final k in {...remote.keys, ...local.keys}) {
    if (note && (k == 'text' || k == 'content')) continue;
    final l = changed(local, k), r = changed(remote, k);
    if (k == 'updated' && l && r) {
      out[k] = localNewer ? local[k] : remote[k];
    } else if (k == 'tags' && l && r) {
      out[k] = _mergeTags(base[k], local[k], remote[k]);
    } else if (l && r && !sameJson(local[k], remote[k])) {
      out[k] = localNewer ? local[k] : remote[k];
      if (note && k == 'title') clash = true;
    } else {
      out[k] = l ? local[k] : remote[k];
    }
  }

  if (note) {
    // Tekst en opmaak horen bij elkaar en worden samen gekozen.
    bool body(Map m) => changed(m, 'text') || changed(m, 'content');
    final l = body(local), r = body(remote);
    final same = plainOf(local) == plainOf(remote) &&
        '${local['text'] ?? ''}'.trim() == '${remote['text'] ?? ''}'.trim();
    if (l && r && !same) clash = true;
    final from = l && (!r || localNewer) ? local : remote;
    out['text'] = from['text'];
    out['content'] = from['content'];
  }
  return Merged(out, clash ? (localNewer ? remote : local) : null);
}

/// Leesbare tekst van een notitie, los van de opmaak.
String plainOf(Map n) =>
    deltaToPlain(n['content'] as String?, fallback: '${n['text'] ?? ''}')
        .trim();

List<dynamic> _mergeTags(dynamic base, dynamic local, dynamic remote) {
  // Tags die niet als lijst zijn aangeleverd, tellen als één tag.
  Set<dynamic> set(dynamic v) => {...(v is List ? v : [if (v != null) v])};
  final b = set(base), l = set(local), r = set(remote);
  return {
    ...r.where((t) => l.contains(t) || !b.contains(t)),
    ...l.difference(b)
  }.toList();
}
