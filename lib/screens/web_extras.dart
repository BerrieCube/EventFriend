/// Voor de website: bestanden slepen en plakken, sneltoetsen en een eigen
/// adres per scherm.
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../platform/web_bridge.dart' as bridge;
import '../store.dart';
import '../sync.dart';

typedef DroppedFiles = List<(String, Uint8List)>;

/// Wie de bestanden krijgt: het laatst geopende scherm dat ze kan gebruiken.
final _targets = <_FileTargetState>[];
bool _listening = false;
final _over = ValueNotifier(false);

/// Maakt van [child] een plek waar je bestanden op kunt slepen (alleen web).
class FileTarget extends StatefulWidget {
  final String label; // "Loslaten om bij deze klus te zetten"
  final Future<void> Function(DroppedFiles files) onFiles;
  final Widget child;
  const FileTarget(
      {super.key,
      required this.label,
      required this.onFiles,
      required this.child});

  @override
  State<FileTarget> createState() => _FileTargetState();
}

class _FileTargetState extends State<FileTarget> {
  @override
  void initState() {
    super.initState();
    if (!kIsWeb) return;
    _targets.add(this);
    if (_listening) return;
    _listening = true;
    bridge.listenFiles((files) async {
      final t = _top;
      if (t == null) return;
      final messenger = ScaffoldMessenger.maybeOf(t.context);
      try {
        await t.widget.onFiles(files);
      } catch (e) {
        messenger?.showSnackBar(
            SnackBar(content: Text('Toevoegen mislukt: $e')));
      }
    }, (over) => _over.value = over && _top != null);
  }

  /// Alleen als het scherm echt in beeld is (niet achter een ander tabblad).
  static _FileTargetState? get _top => _targets.reversed
      .where((t) => t.mounted && TickerMode.valuesOf(t.context).enabled)
      .firstOrNull;

  @override
  void dispose() {
    _targets.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !kIsWeb
      ? widget.child
      : Stack(children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: _over,
                builder: (context, over, _) => !over || _top != this
                    ? const SizedBox.shrink()
                    : Container(
                        margin: const EdgeInsets.all(8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xDD15161A),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Text(widget.label,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w600)),
                        ),
                      ),
              ),
            ),
          ),
        ]);
}

/// Sneltoetsen zonder Ctrl: werken alleen als dit scherm bovenop ligt en je
/// niet aan het typen bent.
class PlainShortcuts extends StatefulWidget {
  final Map<LogicalKeyboardKey, VoidCallback> keys;
  final bool enabled;
  final Widget child;
  const PlainShortcuts(
      {super.key,
      required this.keys,
      this.enabled = true,
      required this.child});

  @override
  State<PlainShortcuts> createState() => _PlainShortcutsState();
}

class _PlainShortcutsState extends State<PlainShortcuts> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || !widget.enabled) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final k = HardwareKeyboard.instance;
    if (k.isControlPressed || k.isMetaPressed || k.isAltPressed) return false;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return false;
    }
    // "/" zit op sommige toetsenborden onder Shift; kijk dus naar het teken.
    final f = widget.keys[e.logicalKey] ??
        (e.character == '/' ? widget.keys[LogicalKeyboardKey.slash] : null);
    if (f == null) return false;
    f();
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Adres in de adresbalk, bijvoorbeeld /klussen of /klus/123.
void setWebPath(String path) {
  _path = path;
  if (kIsWeb) bridge.setPath(path);
}

String _path = '/';

/// Zolang [open] duurt (een scherm of venster) hoort daar [path] bij.
Future<T> withWebPath<T>(String path, Future<T> open) async {
  final before = _path;
  setWebPath(path);
  try {
    return await open;
  } finally {
    if (_path == path) setWebPath(before);
  }
}

/// Afbeelding aan de naam te zien?
bool isImageFile(String name) =>
    RegExp(r'\.(jpe?g|png|gif|webp)$', caseSensitive: false).hasMatch(name);

/// Te grote bestanden overslaan; geeft de rest.
DroppedFiles withinLimit(BuildContext context, DroppedFiles files, int mb) {
  final ok = files.where((f) => f.$2.length <= mb * 1024 * 1024).toList();
  if (ok.length < files.length) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text('Te groot en overgeslagen (hooguit $mb MB): '
            '${files.length - ok.length}')));
  }
  return ok;
}

/// Adres waarmee de site is geopend, in stukken. Eén keer gelezen, vóór
/// Flutter er zelf iets van maakt.
List<String> webStart = const [];
String? webChoice; // 'offline' of 'database', zie LoginGate
void readWebStart() {
  if (!kIsWeb) return;
  webChoice = bridge.takeChoice();
  webStart = [
    for (final p in bridge.startPath().split('/'))
      if (p.isNotEmpty) Uri.decodeComponent(p)
  ];
}

/// Opent ShowFriend, bij een [job] met de show van die klus.
Future<void> openShowFriend({Job? job}) async {
  final loggedIn = sync.loggedIn, own = store.database;
  final note = kIsWeb && loggedIn && own != null ? showFriendNote(own) : null;
  if (note != null) bridge.leaveShowFriendNote(note.host, note.key);
  await launchUrl(
      showFriendUrl(
          title: job?.title,
          jobKey: job?.key,
          date: job?.start,
          web: kIsWeb,
          loggedIn: loggedIn,
          own: own),
      mode: LaunchMode.externalApplication);
}
