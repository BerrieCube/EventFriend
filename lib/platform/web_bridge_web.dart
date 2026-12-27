import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

String startPath() {
  final h = web.window.location.hash;
  return h.startsWith('#/') ? h.substring(1) : '';
}

/// Keuze van de presentatiepagina (?gebruik=offline of database). Gaat daarna
/// uit de adresbalk, zodat verversen of een bladwijzer hem niet herhaalt.
String? takeChoice() {
  final u = Uri.parse(web.window.location.href);
  final v = u.queryParameters['gebruik'];
  if (v == null) return null;
  final rest = Map.of(u.queryParameters)..remove('gebruik');
  final q = rest.isEmpty ? '' : '?${Uri(queryParameters: rest).query}';
  web.window.history.replaceState(web.window.history.state, '',
      '${u.path}$q${u.hasFragment ? '#${u.fragment}' : ''}');
  return v;
}

/// Adres in de adresbalk aanpassen zonder de geschiedenis te veranderen, zodat
/// de terugknop van de browser blijft werken zoals hij deed.
void setPath(String path) {
  if (web.window.location.hash == '#$path') return;
  web.window.history.replaceState(web.window.history.state, '', '#$path');
}

/// Briefje voor ShowFriend in dezelfde browser: deze database komt echt uit
/// EventFriend. ShowFriend hoeft het dan niet te vragen, en wist het meteen.
void leaveShowFriendNote(String host, String key) {
  try {
    web.window.localStorage.setItem(
        'showfriend.koppeling',
        jsonEncode({
          'host': host,
          'key': key,
          'at': DateTime.now().millisecondsSinceEpoch,
        }));
  } catch (_) {
    // Geen opslag (privévenster): dan vraagt ShowFriend het gewoon.
  }
}

/// Bestanden die op het venster worden gesleept of met Ctrl+V geplakt.
void listenFiles(void Function(List<(String, Uint8List)> files) onFiles,
    void Function(bool over) onOver) {
  Future<void> read(web.FileList? list) async {
    if (list == null || list.length == 0) return;
    final out = <(String, Uint8List)>[];
    for (var i = 0; i < list.length; i++) {
      final f = list.item(i)!;
      final b = (await f.arrayBuffer().toDart).toDart.asUint8List();
      out.add((f.name, b));
    }
    onFiles(out);
  }

  bool hasFiles(web.DragEvent e) {
    final t = e.dataTransfer?.types.toDart ?? const <JSString>[];
    return t.any((x) => x.toDart == 'Files');
  }

  Timer? leave;
  void over(web.DragEvent e) {
    if (!hasFiles(e)) return;
    e.preventDefault();
    leave?.cancel();
    onOver(true);
    // Er komt niet altijd een "weg"-gebeurtenis; dragover blijft wel komen.
    leave = Timer(const Duration(milliseconds: 250), () => onOver(false));
  }

  void drop(web.DragEvent e) {
    if (!hasFiles(e)) return;
    e.preventDefault();
    leave?.cancel();
    onOver(false);
    unawaited(read(e.dataTransfer?.files));
  }

  void paste(web.ClipboardEvent e) {
    final files = e.clipboardData?.files;
    if (files != null && files.length > 0) {
      e.preventDefault();
      unawaited(read(files));
    }
  }

  web.document.addEventListener('dragover', over.toJS);
  web.document.addEventListener('drop', drop.toJS);
  web.document.addEventListener('paste', paste.toJS);
}
