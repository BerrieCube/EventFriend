/// Inhoud die op Android vanuit een andere app naar NoteFriend is gedeeld.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SharedContent {
  final String id;
  final String title;
  final String text;
  final List<Uint8List> images;

  /// Aantal foto's dat niet gelezen kon worden.
  final int failed;

  /// Bewaard of weggegooid. Zolang dat niet zo is, blijft de inhoud klaarstaan
  /// en wordt hij de volgende keer opnieuw getoond.
  bool handled = false;

  SharedContent(
      {required this.id,
      this.title = '',
      this.text = '',
      List<Uint8List>? images,
      this.failed = 0})
      : images = images ?? [];
}

const _channel = MethodChannel('notefriend/share');

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// [onShare] wordt aangeroepen als er iets gedeeld is terwijl de app al open
/// was. null = niet meer luisteren.
void listenShares(VoidCallback? onShare) {
  if (!_supported) return;
  _channel.setMethodCallHandler(onShare == null
      ? null
      : (c) async {
          if (c.method == 'shared') onShare();
        });
}

/// Alles wat nog klaarstaat, oudste eerst. [skip]: al geopend.
Future<List<SharedContent>> pendingShares(bool Function(String id) skip) async {
  if (!_supported) return const [];
  final out = <SharedContent>[];
  try {
    final list = await _channel.invokeListMethod<Map>('pending') ?? const [];
    for (final m in list) {
      final id = m['id'] as String;
      if (skip(id)) continue;
      final images = <Uint8List>[];
      var failed = m['failed'] as int? ?? 0;
      for (var i = 0; i < (m['images'] as int? ?? 0); i++) {
        final b = await _channel
            .invokeMethod<Uint8List>('image', {'id': id, 'index': i});
        b == null ? failed++ : images.add(b);
      }
      out.add(SharedContent(
          id: id,
          title: m['title'] as String? ?? '',
          text: m['text'] as String? ?? '',
          images: images,
          failed: failed));
    }
  } catch (e) {
    debugPrint('Gedeelde inhoud ophalen mislukt: $e');
  }
  return out;
}

Future<void> shareDone(String id) async {
  try {
    await _channel.invokeMethod('done', {'id': id});
  } catch (e) {
    debugPrint('Gedeelde inhoud opruimen mislukt: $e');
  }
}
