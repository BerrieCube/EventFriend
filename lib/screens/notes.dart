import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_mode.dart';
import '../biometrics.dart';
import '../device.dart';
import '../format.dart';
import '../merge.dart';
import '../note_color.dart';
import '../note_text.dart';
import '../shared.dart';
import '../store.dart';
import 'common.dart';
import 'drag_scroll.dart';
import 'job_detail.dart';
import 'media.dart';
import 'reminders.dart';
import 'update_card.dart';
import 'web_extras.dart';

const _cardColor = Color(0xFF1B1C1F);
const _line = Color(0xFF2E2F33);

/// Hoogte van de balk onderaan: "Notitie maken…" of de acties bij selecteren.
const _bottomBarHeight = 52.0;

/// NoteFriend: de klus openen in EventFriend.
Future<void> openInEventFriend(BuildContext context, String jobKey) async {
  final key = Uri.encodeComponent(jobKey);
  final uri = kIsWeb
      ? Uri.base.removeFragment().replace(query: '').resolve('../friend/#/klus/$key')
      : Uri.parse('eventfriend://klus/$key');
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('EventFriend staat niet op dit apparaat, of is te oud.')));
  }
}

Color spaceColor(String s) => Color(store.spaceColor(s));

/// Privé is ontgrendeld tot de app naar de achtergrond gaat.
bool privateUnlocked = false;

Future<bool>? _unlocking;

/// Opent Privé als er een pincode op zit: met vinger of gezicht als dat
/// aanstaat, anders met de pincode. true = toegang. Dit is de enige weg naar
/// binnen. Staat er al een venster, dan komt er geen tweede.
Future<bool> unlockPrivate(BuildContext context) {
  if (!store.hasPin || privateUnlocked) return Future.value(true);
  return _unlocking ??=
      _unlockPrivate(context).whenComplete(() => _unlocking = null);
}

Future<bool> _unlockPrivate(BuildContext context) async {
  String? note;
  if (store.bioUnlock && await biometricsAvailable()) {
    if (store.bioGuarded && await enrollmentChanged()) {
      await store.setBioUnlock(false);
      note = 'De vingers of gezichten op deze telefoon zijn gewijzigd. Vul je '
          'pincode in. Daarna kun je openen met vinger of gezicht weer '
          'aanzetten bij Instellingen.';
    } else if (await askBiometrics(
        title: '${store.spaceName('private')} openen')) {
      // De teller van foute pincodes blijft staan: die hoort bij de pincode.
      privateUnlocked = true;
      return true;
    }
  }
  return context.mounted && await _askPin(context, note);
}

Future<bool> _askPin(BuildContext context, String? note) async {
  final ctrl = TextEditingController();
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, setS) {
      Future<void> check() async {
        final ok = await store.checkPin(ctrl.text);
        if (!c.mounted) return;
        if (ok) {
          Navigator.pop(c, true);
          return;
        }
        final wait = store.pinWait;
        setS(() => err = wait == Duration.zero
            ? 'Onjuiste pincode'
            : wait.inSeconds < 90
                ? 'Te vaak fout. Probeer het over ${wait.inSeconds + 1} seconden.'
                : 'Te vaak fout. Probeer het over ${wait.inMinutes + 1} minuten.');
        ctrl.clear();
      }

      return AlertDialog(
        title: Text('${store.spaceName('private')} openen'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (note != null) ...[Text(note), const SizedBox(height: 16)],
          TextField(
            controller: ctrl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: 'Pincode', errorText: err),
            onSubmitted: (_) => check(),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuleren')),
          FilledButton(onPressed: check, child: const Text('Openen')),
        ],
      );
    }),
  );
  if (ok == true) privateUnlocked = true;
  return ok == true;
}

/// Notitie maken of wijzigen. Met [job] wordt hij aan die klus gekoppeld.
/// Op een groot scherm opent de editor als venster, anders schermvullend.
Future<void> editNote(BuildContext context,
    {Note? note,
    Job? job,
    String? tag,
    String space = 'work',
    bool checklist = false,
    bool photo = false,
    bool camera = false,
    SharedContent? shared}) {
  final editor = _NoteEditor(
      note: note,
      job: job,
      tag: tag,
      space: space,
      checklist: checklist,
      photo: photo || camera,
      camera: camera,
      shared: shared);
  final path =
      note == null ? '/notities' : '/notitie/${Uri.encodeComponent(note.id)}';
  if (MediaQuery.sizeOf(context).width >= 800) {
    return withWebPath(
        path,
        showDialog(
          context: context,
          builder: (c) => Dialog(
            clipBehavior: Clip.antiAlias,
            insetPadding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
              child: editor,
            ),
          ),
        ));
  }
  return withWebPath(path,
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => editor)));
}

// ============================================================ Editor

class _NoteEditor extends StatefulWidget {
  final Note? note;
  final Job? job;
  final String? tag;
  final String space;
  final bool checklist;
  final bool photo;

  /// Met [photo]: meteen de camera, zonder eerst te kiezen.
  final bool camera;

  /// Uit een andere app gedeeld. Wordt pas bewaard als je dat kiest, zodat
  /// iets voor Privé niet eerst in Werk terechtkomt.
  final SharedContent? shared;
  const _NoteEditor(
      {this.note,
      this.job,
      this.tag,
      this.space = 'work',
      this.checklist = false,
      this.photo = false,
      this.camera = false,
      this.shared});

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final String _id = widget.note?.id ?? newId();

  /// De notitie en inhoud zoals ze voor het laatst zijn bewaard (eerst: zoals
  /// ze waren bij het openen).
  Map<String, dynamic>? _opened;
  late String _openedContent;
  late final _title = TextEditingController(
      text: widget.note?.title ?? widget.shared?.title ?? '');
  late final QuillController _quill;
  final _focus = FocusNode();
  final _scroll = ScrollController();
  // Eén keer aanmaken (niet bij elke schermverversing): voorkomt haperen
  // terwijl het toetsenbord opkomt.
  final _editorScroll = ScrollController();
  DefaultStyles? _editorStyles;
  late String? _jobKey = widget.note?.jobKey ?? widget.job?.key;

  /// Naam van de gekoppelde klus. Is die klus op dit apparaat niet bekend
  /// (NoteFriend kent geen agenda-klussen), dan blijft de opgeslagen naam staan.
  String? get _jobTitle =>
      store.job(_jobKey)?.title ??
      (_jobKey != null && _jobKey == widget.note?.jobKey
          ? widget.note?.jobTitle
          : null);
  late String _space = widget.note?.space ?? widget.space;
  late bool _lock = widget.note?.lockscreen ?? false;
  late bool _widget = widget.note?.widget ?? false;
  late bool _pinned = widget.note?.pinned ?? false;
  late bool _archived = widget.note?.archived ?? false;
  late String? _color = widget.note?.color;
  late final List<String> _tags = [
    ...?widget.note?.tags,
    if (widget.note == null && widget.tag != null) widget.tag!,
  ];
  bool _format = false;
  bool _saved = false;
  bool _deleted = false;

  /// null = nog niets gewijzigd, false = bezig, true = bewaard.
  final _status = ValueNotifier<bool?>(null);

  // Tussentijds bewaren: kort na het typen en zodra je de app verlaat.
  Timer? _autosave;
  Future<void>? _writing;
  late final AppLifecycleListener _life;

  /// Afgeschermd: eerst de pincode.
  late bool _locked;
  bool _picking = false; // camera of galerij staat ervoor
  // Afgevinkte checklist-items staan los van de editor, ingeklapt onderaan.
  final _checked = <NoteLine>[];
  bool _showChecked = false;
  bool _moving = false;

  @override
  void initState() {
    super.initState();
    final n = widget.note;
    final shared = widget.shared;
    final delta = n?.content ??
        (n != null
            ? plainToDelta(n.text)
            : shared != null
                ? plainToDelta(shared.text)
                : null);
    Document doc;
    try {
      doc = delta != null
          ? Document.fromJson(_splitChecked(jsonDecode(delta) as List))
          : widget.checklist
              ? Document.fromJson([
                  {
                    'insert': '\n',
                    'attributes': {'list': 'unchecked'}
                  }
                ])
              : Document();
    } catch (_) {
      doc = Document()..insert(0, n?.text ?? shared?.text ?? '');
    }
    _quill = QuillController(
        document: doc, selection: const TextSelection.collapsed(offset: 0));
    _quill.addListener(_onChange);
    _opened = widget.note == null
        ? null
        : {...widget.note!.toMap(), 'tags': List.of(widget.note!.tags)};
    _openedContent = _content;
    _title.addListener(_touch);
    HardwareKeyboard.instance.addHandler(_onKey);
    _life = AppLifecycleListener(onInactive: _flush, onHide: _onHide);
    _locked = widget.note != null && _isPrivate && !privateUnlocked;
    device.setPrivate(this, _isPrivate);
    if (widget.photo) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _addImage(widget.camera ? ImageSource.camera : null));
    } else if (shared != null) {
      if (shared.failed > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(shared.failed == 1
                  ? 'Eén foto kon niet worden overgenomen.'
                  : '${shared.failed} foto\'s konden niet worden overgenomen.')));
        });
      }
    } else if (widget.note == null) {
      // Nieuwe notitie: meteen in de tekst beginnen.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _focus.requestFocus());
    }
  }

  /// Gedeelde inhoud waarvan nog niet is gekozen of en waar hij blijft.
  bool get _draft => widget.shared != null && !_saved;

  bool get _isPrivate => _space == 'private' && _jobKey == null && store.hasPin;

  /// Elke wijziging in de editor loopt hierlangs, dus ook meteen bewaren.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    device.setPrivate(this, _isPrivate);
    _touch();
  }

  void _touch() {
    if (_saved || _deleted || _draft) return;
    _autosave?.cancel();
    _autosave = Timer(const Duration(seconds: 2), _flush);
    if (_status.value == true && _content != _openedContent) {
      _status.value = false;
    }
  }

  /// Ctrl+Enter (of Cmd+Enter): opslaan en sluiten. Vóór het tekstvak langs,
  /// want dat maakt er anders een nieuwe regel van.
  bool _onKey(KeyEvent e) {
    final k = HardwareKeyboard.instance;
    if (e is! KeyDownEvent ||
        e.logicalKey != LogicalKeyboardKey.enter ||
        !(k.isControlPressed || k.isMetaPressed) ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    _save();
    return true;
  }

  void _flush() {
    if (_saved || _deleted || _draft) return;
    _write().catchError((Object e) => debugPrint('Bewaren mislukt: $e'));
  }

  void _onHide() {
    _flush();
    if (!_isPrivate || _picking || _saved || _draft) return;
    privateUnlocked = false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      // Geopende foto of menu van deze notitie ook sluiten.
      Navigator.of(context).popUntil((r) => r == route);
    }
    _focus.unfocus();
    setState(() => _locked = true);
  }

  Future<void> _unlock() async {
    if (await unlockPrivate(context) && mounted) {
      setState(() => _locked = false);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _autosave?.cancel();
    _life.dispose();
    // Gesloten zonder op terug te drukken (bijvoorbeeld door een melding).
    // Gedeelde inhoud zonder keuze blijft klaarstaan voor de volgende keer.
    if (!_saved && !_deleted && !_draft) {
      _writeNow().catchError((Object e) => debugPrint('Bewaren mislukt: $e'));
    }
    device.setPrivate(this, false);
    _quill.removeListener(_onChange);
    _editorScroll.dispose();
    _quill.dispose();
    _focus.dispose();
    _scroll.dispose();
    _title.dispose();
    // _status blijft: een laatste keer bewaren kan nog lopen.
    super.dispose();
  }

  /// Haalt afgevinkte regels uit [ops] (naar [_checked]) en geeft de rest.
  List<Map<String, dynamic>> _splitChecked(List ops) {
    final (rest, checked) = splitCheckedGroups(splitLines(ops));
    _checked.addAll(checked);
    return joinLines(rest.isEmpty ? [NoteLine([], null)] : rest);
  }

  List<Map<String, dynamic>> get _docOps =>
      List<Map<String, dynamic>>.from(_quill.document.toDelta().toJson());

  void _setDoc(List<Map<String, dynamic>> ops) {
    _moving = true;
    final sel = _quill.selection.baseOffset;
    _quill.document = Document.fromJson(ops);
    final len = _quill.document.length;
    _quill.updateSelection(
        TextSelection.collapsed(offset: min(max0(sel), len - 1)),
        ChangeSource.local);
    _moving = false;
  }

  static int max0(int v) => v < 0 ? 0 : v;

  /// Net afgevinkt in de editor: naar het blok "afgevinkte items".
  void _onChange() {
    _touch();
    if (_moving) return;
    // Alleen afgevinkte hoofditems verhuizen; sub-items blijven staan.
    final hasChecked = _docOps.any((o) =>
        o['attributes'] is Map &&
        (o['attributes'] as Map)['list'] == 'checked' &&
        (o['attributes'] as Map)['indent'] == null);
    if (!hasChecked) return;
    Future.microtask(() {
      if (!mounted) return;
      final before = _checked.length;
      final ops = _splitChecked(_docOps);
      if (_checked.length == before) return;
      _setDoc(ops);
      setState(() {});
    });
  }

  /// Afgevinkt item terugzetten: na het laatste open checklist-item.
  void _uncheck(int i) {
    // Hele groep (hoofditem + sub-items) terugzetten.
    var start = i;
    while (start > 0 && _checked[start].indent > 0) {
      start--;
    }
    final end = groupEnd(_checked, start);
    final group = _checked.sublist(start, end);
    _checked.removeRange(start, end);
    for (final l in group) {
      if (l.isCheckItem) l.setChecked(false);
    }
    final lines = splitLines(_docOps);
    final last = lines.lastIndexWhere((x) => x.isCheckItem);
    var at = last < 0 ? 0 : groupEnd(lines, last);
    if (last < 0) {
      at = lines.isNotEmpty && lines.last.plain.trim().isEmpty
          ? lines.length - 1
          : lines.length;
    }
    lines.insertAll(at, group);
    _setDoc(joinLines(lines));
    setState(() {});
  }

  // ---------- Checklist-items verslepen ----------

  static bool _isCheckBlock(Block b) {
    final l = b.style.attributes[Attribute.list.key];
    return l == Attribute.checked || l == Attribute.unchecked;
  }

  /// Bij checklists extra ruimte links voor het sleepicoon.
  static HorizontalSpacing _indentWidth(
      Block block, BuildContext context, int count, numberPointWidth) {
    final base = TextBlockUtils.defaultIndentWidthBuilder(
        block, context, count, numberPointWidth);
    if (!_isCheckBlock(block)) return base;
    return HorizontalSpacing(base.left + 22, base.right);
  }

  /// Regelnummer van de regel die op [offset] begint.
  int _lineIndexAt(int offset) {
    final text = _quill.document.toPlainText();
    return '\n'
        .allMatches(text.substring(0, offset.clamp(0, text.length)))
        .length;
  }

  Widget? _leading(Node node, LeadingConfig config) {
    final a = config.attribute;
    if (a != Attribute.checked && a != Attribute.unchecked) return null;
    final line = node as Line;
    final offset = line.documentOffset;
    final box = SizedBox(
      width: 42,
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Draggable<int>(
          data: offset,
          axis: Axis.vertical,
          feedback: Material(
            color: _cardColor,
            elevation: 4,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(line.toPlainText().trim(),
                  style: const TextStyle(fontSize: 15)),
            ),
          ),
          child: const MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              child: Icon(Icons.drag_indicator, size: 18, color: muted),
            ),
          ),
        ),
        const SizedBox(width: 4),
        QuillCheckboxPoint(
          size: config.lineSize ?? 16,
          value: config.value,
          enabled: config.enabled ?? true,
          onChanged: config.onCheckboxTap,
          uiBuilder: config.uiBuilder,
        ),
      ]),
    );
    return DragTarget<int>(
      onWillAcceptWithDetails: (d) => d.data != offset,
      onAcceptWithDetails: (d) =>
          _moveLine(_lineIndexAt(d.data), _lineIndexAt(offset)),
      builder: (c, cand, _) => Container(
        decoration: cand.isEmpty
            ? null
            : BoxDecoration(
                border: Border(
                    top: BorderSide(
                        color: Theme.of(c).colorScheme.primary, width: 2))),
        child: box,
      ),
    );
  }

  /// Regel [from] (met zijn sub-items) naar de plek van regel [to].
  void _moveLine(int from, int to) {
    final lines = splitLines(_docOps);
    if (from < 0 || from >= lines.length || to < 0 || to >= lines.length) {
      return;
    }
    final end = groupEnd(lines, from);
    if (to >= from && to < end) return; // op zichzelf of eigen sub-item
    final group = lines.sublist(from, end);
    lines.removeRange(from, end);
    final at = to > from
        ? groupEnd(lines, to - group.length) // omlaag: na de groep eronder
        : to; // omhoog: vóór het doel
    lines.insertAll(at.clamp(0, lines.length), group);
    _setDoc(joinLines(lines));
    setState(() {});
  }

  /// Opsommingen, genummerde lijsten en tekstregels in een lijst ordenen.
  Future<void> _orderItems() async {
    final lines = splitLines(_docOps);
    // De laatste lege regel hoort er altijd te staan; die niet tonen.
    final trailing = lines.isNotEmpty && lines.last.plain.trim().isEmpty
        ? lines.removeLast()
        : null;
    if (lines.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Er is niets om te ordenen.')));
      return;
    }
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(builder: (c, setS) {
        String prefix(NoteLine l, int i) => switch (l.list) {
              'bullet' => '•  ',
              'ordered' =>
                '${lines.take(i + 1).where((x) => x.list == 'ordered').length}.  ',
              'unchecked' => '☐  ',
              _ => '',
            };
        return SafeArea(
          child: ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Items ordenen',
                    style:
                        TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              Flexible(
                child: ReorderableListView(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  onReorder: (o, n) => setS(() {
                    if (n > o) n--;
                    lines.insert(n, lines.removeAt(o));
                  }),
                  children: [
                    for (var i = 0; i < lines.length; i++)
                      ListTile(
                        key: ValueKey(lines[i]),
                        dense: true,
                        title: Text('${prefix(lines[i], i)}${lines[i].plain}',
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: ReorderableDragStartListener(
                          index: i,
                          child: const Icon(Icons.drag_handle),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Annuleren')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Klaar')),
                ]),
              ),
            ]),
          ),
        );
      }),
    );
    if (ok != true || !mounted) return;
    _setDoc(joinLines([...lines, if (trailing != null) trailing]));
    setState(() {});
  }

  void _deleteChecked() {
    final removed = List.of(_checked);
    setState(_checked.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false,
      content: Text(
          '${count(removed.length, 'afgevinkt item', 'afgevinkte items')} verwijderd'),
      action: SnackBarAction(
          label: 'Ongedaan',
          onPressed: () {
            if (mounted) setState(() => _checked.addAll(removed));
          }),
    ));
  }

  String get _content =>
      jsonEncode(joinLines([...splitLines(_docOps), ..._checked]));

  /// Bewaart de huidige inhoud, de editor blijft open. Eén tegelijk.
  Future<void> _write() {
    _autosave?.cancel();
    final before = _writing;
    return _writing = () async {
      if (before != null) {
        try {
          await before;
        } catch (_) {}
      }
      await _writeNow();
    }();
  }

  /// Niets ingevuld; een checklist met alleen lege vakjes telt ook als leeg.
  static bool _blank(String plain) =>
      plain.replaceAll(RegExp('[☐☑]'), '').trim().isEmpty;

  Future<void> _writeNow() async {
    if (_deleted) return;
    final content = _content;
    final plain = deltaToPlain(content);
    final title = _title.text.trim();
    // Leeg: pas bij het sluiten beslissen wat ermee gebeurt.
    if (_blank(plain) &&
        title.isEmpty &&
        store.noteImages(_id).isEmpty) {
      return;
    }
    final now = DateTime.now();
    final opened = _opened;
    final n = opened == null
        ? Note(id: _id, text: '', created: now, updated: now)
        : Note.fromMap(opened);
    if (opened == null) n.order = store.topOrder;
    // De editor kan de opmaakcode anders opschrijven zonder dat er iets
    // gewijzigd is; vergelijk daarom met de inhoud bij het openen.
    final bodyChanged = opened == null || content != _openedContent;
    final changed = bodyChanged ||
        n.title.trim() != title ||
        n.tags.join(',') != _tags.join(',') ||
        n.jobKey != _jobKey;
    if (n.title.trim() != title) n.title = title;
    if (bodyChanged) {
      n.content = content;
      n.text = plain;
    }
    n.jobKey = _jobKey;
    n.jobTitle = _jobTitle;
    n.space = _jobKey != null ? 'jobs' : (_space == 'jobs' ? 'work' : _space);
    n.lockscreen = _lock;
    n.pinned = _pinned && !_archived;
    n.archived = _archived;
    n.tags = List.of(_tags);
    n.color = _color;
    if (_widget && !n.widget) {
      for (final o in store.notes.where((o) => o.widget && o.id != n.id)) {
        o.widget = false;
        await store.saveNote(o, touch: false);
      }
    }
    n.widget = _widget;
    // Niets gewijzigd: ook niets opslaan. Anders zou alleen bekijken al een
    // wijziging van een ander apparaat of de assistent terugdraaien.
    if (opened == null || !sameJson(n.toMap(), opened)) {
      await store.saveEdited(n, opened, touch: changed);
      _opened = n.toMap();
      _openedContent = content;
      _status.value = true;
    }
  }

  /// Opslaan en sluiten. Lege notities zonder foto's worden niet bewaard.
  Future<void> _save({SnackBar? after}) async {
    if (_saved) return;
    _saved = true;
    final messenger = ScaffoldMessenger.of(context);
    final shared = widget.shared;
    try {
      // Bij een fout blijven alleen de nog niet bewaarde foto's over.
      while (shared != null && shared.images.isNotEmpty) {
        await store.addPhoto('note:$_id', shared.images.first);
        shared.images.removeAt(0);
      }
      await _write();
      if (shared != null) {
        shared.handled = true;
        after ??= SnackBar(
            content: Text(
                'Bewaard in ${store.spaceName(_jobKey != null ? 'jobs' : _space)}'));
      }
    } catch (e) {
      _saved = false; // open laten, anders is de tekst weg
      messenger.showSnackBar(SnackBar(content: Text('Opslaan mislukt: $e')));
      return;
    }
    final content = _content;
    if (_blank(deltaToPlain(content)) &&
        _title.text.trim().isEmpty &&
        store.noteImages(_id).isEmpty) {
      final cur = store.note(_id);
      // Wel een herinnering gekozen, maar niets getypt: ook die vervalt.
      if (cur == null && store.reminderFor(_id) != null) {
        await store.setReminder(_id, null);
      }
      if (_opened != null &&
          cur != null &&
          (content != _openedContent || cur.title.trim().isNotEmpty)) {
        await store.trashNote(cur);
        messenger.showSnackBar(
            const SnackBar(content: Text('Lege notitie naar de prullenbak')));
      }
      if (mounted) Navigator.pop(context);
      return;
    }
    if (after != null) messenger.showSnackBar(after);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _addImage([ImageSource? from]) async {
    final source = from ?? await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Foto maken'),
              onTap: () => Navigator.pop(c, ImageSource.camera)),
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Afbeelding kiezen'),
              onTap: () => Navigator.pop(c, ImageSource.gallery)),
        ]),
      ),
    );
    if (source == null) return;
    _picking = true;
    try {
      final picker = ImagePicker();
      final files = source == ImageSource.gallery
          ? await picker.pickMultiImage(maxWidth: 1800, imageQuality: 80)
          : [
              if (await picker.pickImage(
                      source: source, maxWidth: 1800, imageQuality: 80)
                  case final x?)
                x
            ];
      for (final x in files) {
        await _putImage(await x.readAsBytes());
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Afbeelding toevoegen mislukt: $e')));
      }
    } finally {
      _picking = false;
    }
  }

  Future<void> _putImage(Uint8List bytes) async => _draft
      ? widget.shared!.images.add(bytes)
      : await store.addPhoto('note:$_id', bytes);

  /// Gedeelde inhoud toch niet bewaren.
  void _discard() {
    _saved = _deleted = true;
    widget.shared!.handled = true;
    Navigator.pop(context);
  }

  /// Onderaan bij gedeelde inhoud: waar moet hij heen?
  Widget _shareBar(Color line) => Container(
        width: double.infinity,
        decoration:
            BoxDecoration(border: Border(top: BorderSide(color: line))),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              _jobKey != null
                  ? 'Komt bij ${_jobTitle ?? 'de klus'}'
                  : 'Waar wil je dit bewaren?',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (_jobKey == null)
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: [
                  for (final s in Store.looseSpaces)
                    ButtonSegment(
                        value: s,
                        icon: s == 'private' && store.hasPin
                            ? const Icon(Icons.lock_outline, size: 18)
                            : null,
                        label: Text(store.spaceName(s))),
                ],
                selected: {_space},
                onSelectionChanged: (v) => setState(() => _space = v.first),
              ),
            ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
              TextButton(onPressed: _discard, child: const Text('Weggooien')),
              FilledButton(onPressed: _save, child: const Text('Bewaren')),
            ]),
          ),
        ]),
      );

  /// Oudere versie bekijken en eventueel terugzetten.
  Future<void> _versions() async {
    await _write();
    final list = await store.versionsOf(_id);
    if (!mounted) return;
    final v = await showModalBottomSheet<NoteVersion>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
          child: ListView(shrinkWrap: true, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('Eerdere versies',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('De laatste twintig, bewaard op dit apparaat.',
                  style: TextStyle(color: muted)),
            ),
            if (list.isEmpty)
              const ListTile(
                  title: Text('Nog geen eerdere versies',
                      style: TextStyle(color: muted))),
            for (final v in list)
              ListTile(
                title: Text(
                    '${sameDay(v.at, DateTime.now()) ? 'Vandaag' : dateLong(v.at)} vóór ${hm(v.at)}'),
                subtitle: Text(
                    [
                      if (v.remote)
                        'Daarna gewijzigd op een ander apparaat of door je assistent',
                      [v.title, v.text.replaceAll('\n', ' ')]
                          .where((t) => t.trim().isNotEmpty)
                          .join(' · '),
                    ].join('\n'),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(c, v),
              ),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(v.title.trim().isEmpty ? 'Eerdere versie' : v.title),
        content: SingleChildScrollView(child: SelectableText(v.text)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Sluiten')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Terugzetten')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Wat er nu staat eerst als versie bewaren, zodat ook dit terug kan.
    await store.keepVersionNow(_id);
    _checked.clear();
    List ops;
    try {
      ops = jsonDecode(v.content ?? plainToDelta(v.text)) as List;
    } catch (_) {
      ops = jsonDecode(plainToDelta(v.text)) as List;
    }
    _title.text = v.title;
    _setDoc(_splitChecked(ops));
    setState(() {});
    await _write();
  }

  Future<void> _pickReminder() async {
    await pickReminder(context, _id, job: store.job(_jobKey));
    if (mounted) setState(() {});
  }

  Future<void> _more() async {
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(builder: (c, setS) {
        void both(VoidCallback f) {
          setState(f);
          setS(() {});
        }

        final now = DateTime.now();
        final jobs = store.jobs
            .where((j) =>
                j.start.isAfter(now.subtract(const Duration(days: 30))) &&
                j.start.isBefore(now.add(const Duration(days: 60))))
            .toList();
        final cur = store.job(_jobKey);
        if (cur != null && !jobs.any((j) => j.key == cur.key)) {
          jobs.insert(0, cur);
        }
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Align(
                alignment: Alignment.centerLeft,
                child: NoteColorPicker(
                    value: _color, onPick: (c) => both(() => _setColor(c))),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.label_outline),
                title: const Text('Labels'),
                subtitle: _tags.isEmpty ? null : Text(_tags.join(', ')),
                onTap: () async {
                  Navigator.pop(c);
                  await _editTags();
                },
              ),
              DropdownButtonFormField<String?>(
                initialValue: _jobKey,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Klus'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Geen klus')),
                  if (_jobKey != null && cur == null)
                    DropdownMenuItem(
                        value: _jobKey,
                        child: Text(_jobTitle ?? 'Klus',
                            overflow: TextOverflow.ellipsis)),
                  for (final j in jobs)
                    DropdownMenuItem(
                        value: j.key,
                        child: Text(
                            '${dateShort(j.start)} · ${store.clientName(j)} · ${j.title}',
                            overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => both(() {
                  _jobKey = v;
                  _space =
                      v != null ? 'jobs' : (_space == 'jobs' ? 'work' : _space);
                }),
              ),
              const SizedBox(height: 8),
              if (_jobKey == null)
                Row(children: [
                  const Text('Omgeving'),
                  const Spacer(),
                  SegmentedButton<String>(
                    segments: [
                      for (final s in Store.looseSpaces)
                        ButtonSegment(
                            value: s, label: Text(store.spaceName(s))),
                    ],
                    selected: {_space},
                    onSelectionChanged: (v) => both(() => _space = v.first),
                  ),
                ])
              else
                Text('Klusnotities staan altijd in ${store.spaceName('jobs')}.',
                    style: const TextStyle(color: muted, fontSize: 12)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Op vergrendelscherm'),
                subtitle: Text(device.supported
                    ? 'Vaste melding; punten van een checklist kun je daar afvinken'
                    : 'Verschijnt op je telefoon'),
                value: _lock,
                onChanged: (v) async {
                  if (v &&
                      device.supported &&
                      !await device.requestPermission()) {
                    return;
                  }
                  both(() => _lock = v);
                },
              ),
              if (device.supported)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Op widget'),
                  subtitle:
                      const Text('Toont deze notitie in de notitie-widget'),
                  value: _widget,
                  onChanged: (v) => both(() => _widget = v),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.swap_vert),
                title: const Text('Items ordenen'),
                subtitle: const Text('Voor opsommingen en genummerde lijsten'),
                onTap: () {
                  Navigator.pop(c);
                  _orderItems();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.share_outlined),
                title: const Text('Delen'),
                onTap: () {
                  Navigator.pop(c);
                  final t = _title.text.trim();
                  final body = deltaToPlain(_content);
                  SharePlus.instance.share(ShareParams(
                      text: t.isEmpty ? body : '$t\n\n$body',
                      subject: t.isEmpty ? null : t));
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.copy_outlined),
                title: const Text('Kopie maken'),
                onTap: () async {
                  Navigator.pop(c);
                  final now = DateTime.now();
                  final content = _content;
                  await store.saveNote(Note(
                    id: newId(),
                    title: _title.text.trim(),
                    text: deltaToPlain(content),
                    content: content,
                    jobKey: _jobKey,
                    jobTitle: _jobTitle,
                    created: now,
                    updated: now,
                    tags: List.of(_tags),
                    space: _space,
                    color: noteColorOf(_color)?.id,
                    order: store.topOrder,
                  ));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Kopie gemaakt')));
                  }
                },
              ),
              if (_opened != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history),
                  title: const Text('Eerdere versies'),
                  onTap: () {
                    Navigator.pop(c);
                    _versions();
                  },
                ),
              if (_opened != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Verwijderen'),
                  subtitle:
                      const Text('Naar de prullenbak (7 dagen herstelbaar)'),
                  onTap: () async {
                    Navigator.pop(c);
                    _saved = _deleted = true;
                    _autosave?.cancel();
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await _writing;
                    } catch (_) {}
                    final n = store.note(_id) ?? Note.fromMap(_opened!);
                    await store.trashNote(n);
                    messenger.showSnackBar(SnackBar(
                      persist: false,
                      content: const Text('Notitie naar de prullenbak'),
                      action: SnackBarAction(
                          label: 'Ongedaan',
                          onPressed: () => store.restoreNote(n)),
                    ));
                    if (mounted) Navigator.pop(context);
                  },
                ),
            ]),
          ),
        );
      }),
    );
  }

  void _setColor(String? c) =>
      _color = c ?? (_color == null ? null : Note.noColor);

  Future<void> _editTags() async {
    final r = await pickTags(context,
        selected: _tags.toSet(), space: _jobKey != null ? 'jobs' : _space);
    if (r != null) {
      setState(() => _tags
        ..clear()
        ..addAll(r));
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = store.job(_jobKey);
    final images = store.noteImages(_id);
    final updated = widget.note?.updated;
    final remind = store.reminderFor(_id);
    final primary = Theme.of(context).colorScheme.primary;
    final tint = noteColorOf(_color);
    final back = tint?.background ?? _cardColor;
    final soft = tint == null ? muted : mutedOnColor;
    final line = tint?.border ?? _line;
    if (_locked) {
      return Scaffold(
        backgroundColor: _cardColor,
        appBar: AppBar(backgroundColor: _cardColor),
        body: Center(
          child: EmptyHint(
            icon: Icons.lock_outline,
            title: '${store.spaceName('private')} is vergrendeld',
            body: 'Je tekst is bewaard.',
            action:
                FilledButton(onPressed: _unlock, child: const Text('Openen')),
          ),
        ),
      );
    }
    return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _save();
        },
        child: FileTarget(
          label: 'Loslaten om in de notitie te zetten',
          onFiles: (files) async {
            final images = files.where((f) => isImageFile(f.$1)).toList();
            if (images.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('In een notitie passen alleen afbeeldingen.')));
              return;
            }
            for (final (_, bytes) in withinLimit(context, images, 15)) {
              await _putImage(bytes);
            }
            if (mounted) setState(() {});
          },
          child: Scaffold(
            backgroundColor: back,
            appBar: AppBar(
              backgroundColor: back,
              leading: IconButton(
                  tooltip: 'Opslaan en sluiten',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _save),
              titleSpacing: 0,
              title: ValueListenableBuilder(
                valueListenable: _status,
                builder: (context, v, _) => Row(children: [
                  if (v == true) ...const [
                    Icon(Icons.check, size: 16, color: Color(0xFF4CAF7A)),
                    SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                        switch (v) {
                          true => 'Opgeslagen',
                          false => 'Bezig…',
                          null => updated == null
                              ? ''
                              : sameDay(updated, DateTime.now())
                                  ? 'Bewerkt ${hm(updated)}'
                                  : 'Bewerkt ${dateShort(updated)}',
                        },
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            color:
                                v == true ? const Color(0xFF4CAF7A) : soft)),
                  ),
                ]),
              ),
              actions: [
                IconButton(
                  tooltip: _pinned ? 'Losmaken' : 'Vastzetten',
                  icon:
                      Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
                  onPressed: () => setState(() {
                    _pinned = !_pinned;
                    if (_pinned) _archived = false;
                  }),
                ),
                if (!_draft)
                  IconButton(
                  tooltip: 'Herinnering',
                  icon: Icon(
                      remind == null
                          ? Icons.notification_add_outlined
                          : Icons.notifications_active,
                      color: remind == null ? null : primary),
                  onPressed: _pickReminder,
                ),
                IconButton(
                  tooltip: _archived ? 'Uit archief halen' : 'Archiveren',
                  icon: Icon(_archived
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined),
                  onPressed: () {
                    final was = _archived;
                    setState(() {
                      _archived = !_archived;
                      if (_archived) _pinned = false;
                    });
                    _save(
                        after: SnackBar(
                            content: Text(was
                                ? 'Notitie uit archief gehaald'
                                : 'Notitie gearchiveerd')));
                  },
                ),
              ],
            ),
            body: Column(children: [
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    if (_draft && widget.shared!.images.isNotEmpty) ...[
                      SizedBox(
                        height: 140,
                        child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final b in widget.shared!.images)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.memory(b,
                                        height: 140,
                                        cacheHeight: 420,
                                        fit: BoxFit.cover),
                                  ),
                                ),
                            ]),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (images.isNotEmpty) ...[
                      _ImageStrip(
                          images: images, onChanged: () => setState(() {})),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: _title,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w600),
                      decoration: const InputDecoration(
                        hintText: 'Titel',
                        filled: false,
                        border: InputBorder.none,
                      ),
                    ),
                    Builder(
                        builder: (context) => QuillEditor(
                              controller: _quill,
                              focusNode: _focus,
                              scrollController: _editorScroll,
                              config: QuillEditorConfig(
                                // Checklist: sleepicoon + vinkje vóór elk item (zoals Keep).
                                customStyles: _editorStyles ??= DefaultStyles(
                                  lists: DefaultStyles.getInstance(context)
                                      .lists!
                                      .copyWith(
                                          indentWidthBuilder: _indentWidth),
                                ),
                                // ignore: experimental_member_use
                                customLeadingBlockBuilder: _leading,
                                autoFocus: widget.note == null &&
                                    !widget.photo &&
                                    widget.shared == null,
                                scrollable: false,
                                expands: false,
                                padding: EdgeInsets.zero,
                                minHeight: 160,
                              ),
                            )),
                    if (_checked.isNotEmpty) ...[
                      Divider(color: line, height: 20),
                      InkWell(
                        onTap: () =>
                            setState(() => _showChecked = !_showChecked),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(children: [
                            Icon(_showChecked
                                ? Icons.expand_less
                                : Icons.expand_more),
                            const SizedBox(width: 6),
                            Text(
                                _checked.length == 1
                                    ? '1 afgevinkt item'
                                    : '${_checked.length} afgevinkte items',
                                style: TextStyle(color: soft)),
                          ]),
                        ),
                      ),
                      if (_showChecked) ...[
                        for (var i = 0; i < _checked.length; i++)
                          Row(children: [
                            SizedBox(width: 24.0 * _checked[i].indent),
                            Checkbox(
                              value: true,
                              visualDensity: VisualDensity.compact,
                              onChanged: (_) => _uncheck(i),
                            ),
                            Expanded(
                              child: Text(_checked[i].plain,
                                  style: TextStyle(
                                      color: soft,
                                      decoration: TextDecoration.lineThrough)),
                            ),
                          ]),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _deleteChecked,
                            icon: const Icon(Icons.delete_sweep_outlined,
                                size: 18),
                            label: const Text('Afgevinkte items verwijderen'),
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(height: 12),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      if (remind != null)
                        InputChip(
                          avatar: Icon(Icons.notifications_active_outlined,
                              size: 16,
                              color: remind.isAfter(DateTime.now())
                                  ? primary
                                  : muted),
                          label: Text(remind.isAfter(DateTime.now())
                              ? reminderText(remind)
                              : 'was ${reminderText(remind)}'),
                          visualDensity: VisualDensity.compact,
                          onPressed: _pickReminder,
                          onDeleted: () async {
                            await store.setReminder(_id, null);
                            if (mounted) setState(() {});
                          },
                        ),
                      if (job != null && !isNoteFriend)
                        ActionChip(
                          avatar:
                              Icon(Icons.event_note, size: 16, color: primary),
                          label:
                              Text('${store.clientName(job)} · ${job.title}'),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => openJob(context, job.key),
                        )
                      else if (_jobKey != null && _jobTitle != null)
                        // NoteFriend: alleen de klusnaam, de klus staat in EventFriend.
                        ActionChip(
                          tooltip: 'Openen in EventFriend',
                          onPressed: () => openInEventFriend(context, _jobKey!),
                          avatar:
                              Icon(Icons.event_note, size: 16, color: primary),
                          label: Text(_jobTitle!),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (_jobKey == null &&
                          !_draft &&
                          store.notesSpace == 'all')
                        Chip(
                          label: Text(store.spaceName(_space)),
                          visualDensity: VisualDensity.compact,
                          side: BorderSide(color: spaceColor(_space)),
                        ),
                      for (final t in _tags)
                        InputChip(
                          label: Text(t),
                          visualDensity: VisualDensity.compact,
                          onPressed: _editTags,
                          onDeleted: () => setState(() => _tags.remove(t)),
                        ),
                    ]),
                  ],
                ),
              ),
              if (_draft) _shareBar(line),
              if (_format)
                QuillSimpleToolbar(
                  controller: _quill,
                  config: const QuillSimpleToolbarConfig(
                    multiRowsDisplay: false,
                    showDividers: false,
                    showFontFamily: false,
                    showFontSize: false,
                    showSmallButton: false,
                    showStrikeThrough: false,
                    showInlineCode: false,
                    showColorButton: false,
                    showBackgroundColorButton: false,
                    showClearFormat: false,
                    showAlignmentButtons: false,
                    showHeaderStyle: false,
                    showCodeBlock: false,
                    showQuote: false,
                    showIndent: false,
                    showLink: false,
                    showSearchButton: false,
                    showSubscript: false,
                    showSuperscript: false,
                    showUndo: false,
                    showRedo: false,
                  ),
                ),
              SafeArea(
                top: false,
                child: Container(
                  decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: line))),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: IconButtonTheme(
                    data: const IconButtonThemeData(
                        style:
                            ButtonStyle(visualDensity: VisualDensity.compact)),
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                              tooltip: 'Afbeelding toevoegen',
                              icon: const Icon(Icons.add_box_outlined),
                              onPressed: _addImage),
                          IconButton(
                              tooltip: 'Opmaak',
                              isSelected: _format,
                              icon: const Icon(Icons.text_format),
                              onPressed: () =>
                                  setState(() => _format = !_format)),
                          IconButton(
                              tooltip: 'Inspringen (sub-item)',
                              icon: const Icon(Icons.format_indent_increase),
                              onPressed: () => _quill.indentSelection(true)),
                          IconButton(
                              tooltip: 'Terug inspringen',
                              icon: const Icon(Icons.format_indent_decrease),
                              onPressed: () => _quill.indentSelection(false)),
                          IconButton(
                              tooltip: 'Checklist',
                              icon: const Icon(Icons.check_box_outlined),
                              onPressed: () {
                                final isList = _quill
                                        .getSelectionStyle()
                                        .attributes['list']
                                        ?.value !=
                                    null;
                                _quill.formatSelection(isList
                                    ? Attribute.clone(Attribute.unchecked, null)
                                    : Attribute.unchecked);
                              }),
                          ListenableBuilder(
                            listenable: _quill,
                            builder: (_, __) => Row(children: [
                              IconButton(
                                  tooltip: 'Ongedaan maken',
                                  icon: const Icon(Icons.undo),
                                  onPressed:
                                      _quill.hasUndo ? _quill.undo : null),
                              IconButton(
                                  tooltip: 'Opnieuw',
                                  icon: const Icon(Icons.redo),
                                  onPressed:
                                      _quill.hasRedo ? _quill.redo : null),
                            ]),
                          ),
                          IconButton(
                              tooltip: 'Meer',
                              icon: const Icon(Icons.more_vert),
                              onPressed: _more),
                        ]),
                  ),
                ),
              ),
            ]),
          ),
        ));
  }
}

/// Afbeeldingen bovenaan een notitie.
class _ImageStrip extends StatelessWidget {
  final List<Photo> images;
  final VoidCallback onChanged;
  const _ImageStrip({required this.images, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget img(Photo p, {double? h}) => GestureDetector(
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => PhotoPager(jobKey: p.jobKey, initial: p.id)));
            onChanged();
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            // Verkleind decoderen: scheelt geheugen en rekenwerk.
            child: StoredImage(p.id,
                cacheWidth: 900,
                height: h,
                width: double.infinity,
                fit: BoxFit.cover),
          ),
        );
    if (images.length == 1)
      return RepaintBoundary(child: img(images.first, h: 220));
    return SizedBox(
      height: 140,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: images.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) => SizedBox(width: 160, child: img(images[i])),
      ),
    );
  }
}

// ============================================================ Labels kiezen

/// Laat labels kiezen en nieuwe aanmaken. Geeft null bij annuleren.
Future<Set<String>?> pickTags(BuildContext context,
    {Set<String> selected = const {}, String space = 'work'}) {
  final sel = {...selected};
  final ctrl = TextEditingController();
  return showModalBottomSheet<Set<String>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(builder: (c, setS) {
      final tags = {...store.tagsIn(space), ...sel}.toList()..sort();
      void add() {
        final t = ctrl.text.trim().replaceAll('#', '');
        if (t.isEmpty) return;
        store.addTag(t, space: space == 'all' ? 'work' : space);
        setS(() {
          sel.add(t);
          ctrl.clear();
        });
      }

      return Padding(
        padding: EdgeInsets.fromLTRB(
            16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Labels',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                    hintText: 'Nieuw label, bijv. LED of Barco', isDense: true),
                onSubmitted: (_) => add(),
              ),
            ),
            IconButton(onPressed: add, icon: const Icon(Icons.add)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in tags)
              FilterChip(
                label: Text(t),
                selected: sel.contains(t),
                onSelected: (v) => setS(() => v ? sel.add(t) : sel.remove(t)),
              ),
          ]),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Annuleren')),
            FilledButton(
                onPressed: () => Navigator.pop(c, sel),
                child: const Text('Klaar')),
          ]),
        ]),
      );
    }),
  );
}

/// Labels hernoemen, verwijderen en toevoegen.
Future<void> editLabels(BuildContext context, String space) async {
  final ctrl = TextEditingController();
  final target = space == 'all' ? 'work' : space;
  await showDialog(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, setS) {
      final tags = store.tagsIn(space);
      return AlertDialog(
        title: const Text('Labels bewerken'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: ctrl,
                  decoration: const InputDecoration(
                      hintText: 'Nieuw label', isDense: true),
                  onSubmitted: (v) async {
                    if (v.trim().isEmpty) return;
                    await store.addTag(v.trim(), space: target);
                    ctrl.clear();
                    setS(() {});
                  },
                ),
              ),
              IconButton(
                  icon: const Icon(Icons.check),
                  onPressed: () async {
                    if (ctrl.text.trim().isEmpty) return;
                    await store.addTag(ctrl.text.trim(), space: target);
                    ctrl.clear();
                    setS(() {});
                  }),
            ]),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final t in tags)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.label_outline),
                    title: Text(t),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Hernoemen',
                        icon: const Icon(Icons.edit_outlined, size: 20),
                        onPressed: () async {
                          final r = TextEditingController(text: t);
                          final name = await showDialog<String>(
                            context: c,
                            builder: (d) => AlertDialog(
                              title: const Text('Label hernoemen'),
                              content:
                                  TextField(controller: r, autofocus: true),
                              actions: [
                                TextButton(
                                    onPressed: () => Navigator.pop(d),
                                    child: const Text('Annuleren')),
                                FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(d, r.text.trim()),
                                    child: const Text('Opslaan')),
                              ],
                            ),
                          );
                          if (name != null && name.isNotEmpty && name != t) {
                            await store.renameTag(t, name, space: space);
                            setS(() {});
                          }
                        },
                      ),
                      IconButton(
                        tooltip: 'Verwijderen',
                        icon: const Icon(Icons.delete_outline, size: 20),
                        onPressed: () async {
                          if (await confirm(c, 'Label "$t" verwijderen?',
                              'Het label wordt van alle notities gehaald. De notities zelf blijven bestaan.')) {
                            await store.removeTag(t, space: space);
                            setS(() {});
                          }
                        },
                      ),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(c), child: const Text('Klaar')),
        ],
      );
    }),
  );
}

// ============================================================ Overzicht

/// Weergaven: 'notes', 'jobs', 'past', 'loose', '#label', 'archive', 'trash'.
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final AppLifecycleListener _life;
  String _q = '';
  String _view = 'notes';
  late String _space = store.notesSpace;
  final _selected = <String>{};

  /// Er hangt een notitie onder de laatste: daar een plek vrijmaken.
  final _dropAtEnd = ValueNotifier(false);
  final _lastCard = GlobalKey();

  bool get _selecting => _selected.isNotEmpty;
  bool get _privateClosed => store.hasPin && !privateUnlocked;
  bool get _needsPin => _space == 'private' && _privateClosed;

  @override
  void initState() {
    super.initState();
    tabBack['notes'] = _back;
    // Privé weer op slot zodra de app naar de achtergrond gaat.
    _life = AppLifecycleListener(onHide: () {
      if (store.hasPin) {
        privateUnlocked = false;
        // Ook de selectie: die kan notities bevatten die nu verborgen zijn.
        if (mounted) setState(_selected.clear);
      }
    });
  }

  @override
  void dispose() {
    _life.dispose();
    device.setPrivate(this, false);
    tabBack.remove('notes');
    _search.dispose();
    _searchFocus.dispose();
    _dropAtEnd.dispose();
    super.dispose();
  }

  /// Terugknop: selectie, zoekopdracht en weergave sluiten. Geeft false als er
  /// niets te sluiten is.
  bool _back() {
    if (_scaffold.currentState?.isDrawerOpen == true) {
      _scaffold.currentState!.closeDrawer();
    } else if (_selecting) {
      setState(_selected.clear);
    } else if (_q.isNotEmpty) {
      setState(() {
        _q = '';
        _search.clear();
      });
    } else if (_view != 'notes') {
      setState(() => _view = 'notes');
    } else {
      return false;
    }
    return true;
  }

  Future<void> _setSpace(String s) async {
    if (s == 'private' && !await unlockPrivate(context)) {
      return;
    }
    await store.setNotesSpace(s);
    setState(() {
      _space = s;
      _selected.clear();
      if (_view != 'archive' && _view != 'trash') _view = 'notes';
    });
  }

  /// Omgeving voor nieuwe notities.
  String get _newSpace => Store.looseSpaces.contains(_space) ? _space : 'work';

  bool _inSpace(Note n) {
    if (n.space == 'private' && _privateClosed) return false;
    // Zoeken gaat door alle omgevingen.
    return _space == 'all' || _q.trim().isNotEmpty || n.space == _space;
  }

  bool _matches(Note n) {
    final q = _q.trim().toLowerCase();
    if (q.isNotEmpty) {
      // Zoeken gaat door alles in de omgeving, ook het archief.
      return _inSpace(n) &&
          (n.title.toLowerCase().contains(q) ||
              n.text.toLowerCase().contains(q) ||
              (n.jobTitle ?? '').toLowerCase().contains(q) ||
              n.tags.any((t) => t.toLowerCase().contains(q)));
    }
    if (!_inSpace(n)) return false;
    final now = DateTime.now();
    final j = store.job(n.jobKey);
    return switch (_view) {
      'archive' => n.archived,
      'notes' => !n.archived,
      'loose' => !n.archived && n.jobKey == null,
      'remind' => store.reminderFor(n.id) != null,
      'jobs' => !n.archived &&
          (j != null ? !j.end.isBefore(now) : n.jobKey != null && isNoteFriend),
      'past' => !n.archived && j != null && j.end.isBefore(now),
      _ => !n.archived && n.tags.contains(_view.substring(1)),
    };
  }

  List<Note> get _shown => _view == 'trash'
      ? store.trashedNotes.where(_inSpace).toList()
      : store.notes.where(_matches).toList();

  String get _title => switch (_view) {
        'notes' => 'Notities',
        'jobs' => 'Bij klussen',
        'past' => 'Afgelopen klussen',
        'loose' => 'Losse notities',
        'remind' => 'Herinneringen',
        'archive' => 'Archief',
        'trash' => 'Prullenbak',
        _ => _view.substring(1),
      };

  List<Note> get _selectedNotes => [...store.notes, ...store.trashedNotes]
      .where((n) => _selected.contains(n.id))
      .toList();

  void _toggle(Note n) {
    _closeKeyboard();
    setState(() => _selected.contains(n.id)
        ? _selected.remove(n.id)
        : _selected.add(n.id));
  }

  /// Het toetsenbord van de zoekbalk zou de selectiebalk onderaan bedekken.
  void _closeKeyboard() => _searchFocus.unfocus();

  Future<void> _pinSelected() async {
    final notes = _selectedNotes;
    final pin = notes.any((n) => !n.pinned);
    for (final n in notes) {
      n.pinned = pin;
      if (pin) n.archived = false;
      await store.saveNote(n, touch: false);
    }
    setState(_selected.clear);
  }

  Future<void> _archiveSelected(bool archive) async {
    final notes = _selectedNotes;
    final pinned = {
      for (final n in notes)
        if (n.pinned) n.id
    };
    for (final n in notes) {
      n.archived = archive;
      if (archive) n.pinned = false;
      await store.saveNote(n, touch: false);
    }
    setState(_selected.clear);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        persist: false,
        content: Text(archive
            ? '${count(notes.length, 'notitie', 'notities')} gearchiveerd'
            : '${count(notes.length, 'notitie', 'notities')} uit archief gehaald'),
        action: SnackBarAction(
            label: 'Ongedaan',
            onPressed: () async {
              for (final o in notes) {
                final n = store.note(o.id) ?? o;
                n.archived = !archive;
                if (archive) n.pinned = pinned.contains(n.id);
                await store.saveNote(n, touch: false);
              }
            }),
      ));
    }
  }

  Future<void> _trashSelected() async {
    final notes = _selectedNotes;
    for (final n in notes) {
      await store.trashNote(n);
    }
    setState(_selected.clear);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        persist: false,
        content: Text(
            '${count(notes.length, 'notitie', 'notities')} naar de prullenbak'),
        action: SnackBarAction(
            label: 'Ongedaan',
            onPressed: () async {
              for (final n in notes) {
                await store.restoreNote(n);
              }
            }),
      ));
    }
  }

  Future<void> _restoreSelected() async {
    for (final n in _selectedNotes) {
      await store.restoreNote(n);
    }
    setState(_selected.clear);
  }

  Future<void> _purgeSelected() async {
    final ids = _selected.toList();
    if (!await confirm(
        context,
        '${count(ids.length, 'notitie', 'notities')} definitief verwijderen?',
        'Dit kan niet ongedaan worden gemaakt.')) {
      return;
    }
    for (final id in ids) {
      await store.purgeNote(id);
    }
    setState(_selected.clear);
  }

  Future<void> _tagSelected() async {
    final notes = _selectedNotes;
    final common = notes.isEmpty
        ? <String>{}
        : notes.map((n) => n.tags.toSet()).reduce((a, b) => a.intersection(b));
    final r = await pickTags(context, selected: common, space: _space);
    if (r == null) return;
    final removed = common.difference(r);
    for (final n in notes) {
      n.tags = {...n.tags.where((t) => !removed.contains(t)), ...r}.toList();
      await store.saveNote(n, touch: false);
    }
    setState(_selected.clear);
  }

  Future<void> _colorSelected() async {
    final notes = _selectedNotes;
    final now = {for (final n in notes) noteColorOf(n.color)};
    final picked = await showModalBottomSheet<(String?,)>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Kleur voor ${count(notes.length, 'notitie', 'notities')}',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                NoteColorPicker(
                    value: now.length == 1 ? now.single?.id : null,
                    mixed: now.length != 1,
                    onPick: (v) => Navigator.pop(c, (v,))),
              ]),
        ),
      ),
    );
    if (picked == null) return;
    for (final o in notes) {
      // Vers ophalen: hij kan intussen elders zijn aangevuld.
      final n = store.note(o.id);
      if (n == null) continue;
      n.setColor(picked.$1);
      if (n.color != o.color) await store.saveNote(n, touch: false);
    }
    if (mounted) setState(_selected.clear);
  }

  /// Gesleepte notitie(s) op een label in het zijmenu losgelaten.
  Future<void> _dropOnTag(String id, String tag) async {
    final ids = {..._selected, id};
    for (final n in store.notes.where((n) => ids.contains(n.id))) {
      if (!n.tags.contains(tag)) {
        n.tags.add(tag);
        await store.saveNote(n, touch: false);
      }
    }
    setState(_selected.clear);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${count(ids.length, 'notitie', 'notities')} gelabeld met $tag')));
    }
  }

  /// Gesleepte notitie vóór [target] zetten, of met [after] erachter.
  Future<void> _moveTo(String id, Note target, List<Note> shown,
      {bool after = false}) async {
    if (id == target.id) return;
    final moved = store.note(id);
    if (moved == null) return;
    // Alleen buren uit hetzelfde deel: vastgezet en overige notities hebben
    // elk hun eigen volgorde.
    final list = shown
        .where((n) => n.id != id && n.pinned == target.pinned)
        .toList();
    final i = list.indexWhere((n) => n.id == target.id);
    if (i < 0) return;
    final other = after
        ? (i + 1 < list.length ? list[i + 1] : null)
        : (i > 0 ? list[i - 1] : null);
    moved.order = other == null
        ? target.order + (after ? 1 : -1)
        : (other.order + target.order) / 2;
    moved.pinned = target.pinned;
    await store.saveNote(moved, touch: false);
    setState(_selected.clear);
  }

  void _openNote(Note n) {
    if (_selecting) {
      _toggle(n);
      return;
    }
    if (n.trashed != null) {
      showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(n.heading,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.restore_from_trash_outlined),
              title: const Text('Herstellen'),
              onTap: () {
                Navigator.pop(c);
                store.restoreNote(n);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_forever_outlined),
              title: const Text('Definitief verwijderen'),
              onTap: () async {
                Navigator.pop(c);
                if (await confirm(context, 'Definitief verwijderen?',
                    'Dit kan niet ongedaan worden gemaakt.')) {
                  await store.purgeNote(n.id);
                }
              },
            ),
          ]),
        ),
      );
      return;
    }
    editNote(context, note: n);
  }

  void _new({bool checklist = false, bool photo = false}) => editNote(context,
      tag: _view.startsWith('#') ? _view.substring(1) : null,
      space: _newSpace,
      checklist: checklist,
      photo: photo);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final visible = TickerMode.of(context);
    return StoreBuilder(builder: (context) {
      device.setPrivate(
          this,
          visible &&
              store.hasPin &&
              !_privateClosed &&
              (_space == 'private' || _space == 'all' || _q.isNotEmpty));
      final menu = _Menu(
        space: _space,
        view: _view,
        wide: wide,
        onSpace: (s) {
          if (!wide) Navigator.pop(context);
          _setSpace(s);
        },
        onView: (v) {
          if (!wide) Navigator.pop(context);
          setState(() {
            _view = v;
            _selected.clear();
            _q = '';
            _search.clear();
          });
        },
        onDropTag: _dropOnTag,
      );
      final createHere = !_needsPin &&
          _view != 'trash' &&
          _view != 'archive' &&
          _space != 'jobs'; // klusnotities maak je bij de klus
      final canCreate = createHere && !_selecting;
      return PlainShortcuts(
          keys: {
            if (visible) ...{
              LogicalKeyboardKey.slash: _searchFocus.requestFocus,
              if (canCreate) LogicalKeyboardKey.keyN: _new,
            },
          },
          child: Scaffold(
            key: _scaffold,
            drawer:
                wide ? null : Drawer(backgroundColor: _cardColor, child: menu),
            // Telefoon: acties voor de selectie op de plek van "Notitie maken…",
            // zodat ze altijd in beeld zijn en de lijst niet verspringt.
            bottomNavigationBar: wide
                ? null
                : _selecting
                    ? _selectionBar(bottom: true)
                    : createHere
                        ? _CreateBar(onTap: _new, bottom: true)
                        : null,
            body: SafeArea(
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (wide) SizedBox(width: 260, child: menu),
                Expanded(child: _content(wide, createHere)),
              ]),
            ),
          ));
    });
  }

  Widget _content(bool wide, bool createHere) {
    if (_needsPin) {
      return Column(children: [
        _topBar(wide),
        Expanded(
          child: EmptyHint(
            icon: Icons.lock_outline,
            title: '${store.spaceName('private')} is vergrendeld',
            body: store.bioUnlock
                ? 'Open met je vinger, gezicht of pincode om deze notities te zien.'
                : 'Voer je pincode in om deze notities te zien.',
            action: FilledButton.icon(
              onPressed: () async {
                if (await unlockPrivate(context) && mounted) {
                  setState(() {});
                }
              },
              icon: const Icon(Icons.lock_open),
              label: const Text('Ontgrendelen'),
            ),
          ),
        ),
      ]);
    }
    final shown = _shown;
    final searching = _q.trim().isNotEmpty;
    final sections = <(String?, List<Note>)>[];
    if (!searching && _view != 'trash' && _view != 'archive') {
      final pinned = shown.where((n) => n.pinned).toList();
      final other = shown.where((n) => !n.pinned).toList();
      if (pinned.isNotEmpty) {
        sections.add(('Vastgezet', pinned));
        if (other.isNotEmpty) sections.add(('Overige', other));
      } else {
        sections.add((null, other));
      }
    } else {
      sections.add((null, shown));
    }

    return LayoutBuilder(builder: (context, box) {
      final grid = store.notesGrid;
      final cols = grid ? (box.maxWidth / 250).floor().clamp(2, 5) : 1;
      final list = RefreshIndicator(
          onRefresh: refreshAll,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            // Zonder "Notitie maken…" (archief, prullenbak, klussen) komt de
            // selectiebalk er onderaan bij. Die ruimte is dan al vrij, zodat hij
            // de onderste notitie niet bedekt. Staat de balk er, dan vervalt de
            // ruimte: de lijst scrollt even ver en verspringt niet.
            padding: EdgeInsets.only(
                bottom: 24 +
                    (wide || createHere || _selecting ? 0 : _bottomBarHeight)),
            children: [
              if (!wide) _topBar(wide),
              if (isNoteFriend)
                const UpdateCard(padding: EdgeInsets.fromLTRB(12, 4, 12, 4)),
              if (wide && createHere)
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      // Blijft bij selecteren staan: anders verspringt de lijst.
                      child: IgnorePointer(
                        ignoring: _selecting,
                        child: Opacity(
                            opacity: _selecting ? 0.4 : 1,
                            child: _CreateBar(onTap: _new)),
                      ),
                    ),
                  ),
                ),
              if (_view == 'trash')
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(children: [
                    const Expanded(
                      child: Text(
                          'Notities in de prullenbak worden na 7 dagen definitief verwijderd.',
                          style: TextStyle(color: muted)),
                    ),
                    if (shown.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          if (await confirm(context, 'Prullenbak leegmaken?',
                              '${count(shown.length, 'notitie', 'notities')} definitief verwijderen? Dit kan niet ongedaan worden gemaakt.')) {
                            for (final n in shown) {
                              await store.purgeNote(n.id);
                            }
                          }
                        },
                        child: const Text('Prullenbak leegmaken'),
                      ),
                  ]),
                ),
              if (_privateClosed && (_space == 'all' || searching))
                Center(
                  child: TextButton.icon(
                    onPressed: () async {
                      if (await unlockPrivate(context) && mounted) {
                  setState(() {});
                }
                    },
                    icon: const Icon(Icons.lock_outline, size: 18),
                    label: Text(
                        '${store.spaceName('private')} is niet meegenomen, ontgrendelen'),
                  ),
                ),
              if (shown.isEmpty)
                EmptyHint(
                  icon: switch (_view) {
                    'archive' => Icons.archive_outlined,
                    'trash' => Icons.delete_outline,
                    _ => Icons.lightbulb_outline,
                  },
                  title: searching
                      ? 'Niets gevonden'
                      : switch (_view) {
                          'archive' => 'Geen gearchiveerde notities',
                          'trash' => 'De prullenbak is leeg',
                          _ => 'Hier komen je notities',
                        },
                  body: searching
                      ? 'Probeer een ander woord.'
                      : _view == 'trash' || _view == 'archive'
                          ? ''
                          : 'Maak een notitie met "Notitie maken". Houd een notitie vast '
                              'om te selecteren of te verslepen.',
                ),
              for (final sec in sections) ...[
                if (sec.$1 != null && sec.$2.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 16, 6),
                    child: Text(sec.$1!.toUpperCase(),
                        style: const TextStyle(
                            color: muted, fontSize: 11, letterSpacing: 0.8)),
                  ),
                if (sec.$2.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: _Masonry(
                      columns: cols,
                      width: box.maxWidth - 20,
                      notes: sec.$2,
                      builder: (n, w) => _draggable(n, w, shown,
                          last: identical(n, sec.$2.last),
                          end: identical(n, shown.last)),
                    ),
                  ),
              ],
            ],
          ));
      // Breed scherm: zoekbalk en selectiebalk staan vast boven de lijst.
      // Steeds dezelfde opbouw, zodat de plek in de lijst bewaard blijft als
      // het scherm draait of het venster breder wordt.
      return Column(children: [
        if (wide) _topBar(wide),
        Expanded(child: DragAutoScroll(child: _endTarget(list, shown)))
      ]);
    });
  }

  /// Aantal en acties voor de geselecteerde notities. Staat altijd vast in
  /// beeld: onderaan op de telefoon, bovenaan op een breed scherm.
  Widget _selectionBar({required bool bottom}) {
    final inTrash = _view == 'trash';
    final allArchived = _selectedNotes.every((n) => n.archived);
    final bar = Container(
        // Even hoog als wat hij vervangt: "Notitie maken…" of de zoekbalk.
        height: bottom ? _bottomBarHeight : 60,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: bottom
            ? const BoxDecoration(border: Border(top: BorderSide(color: _line)))
            : null,
        child: Row(children: [
          IconButton(
              tooltip: 'Klaar',
              icon: const Icon(Icons.close),
              onPressed: () => setState(_selected.clear)),
          Expanded(
              child: Align(
            alignment: Alignment.centerLeft,
            // Bij grote letters past het aantal zich aan de balk aan.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('${_selected.length}',
                  style: const TextStyle(fontSize: 18)),
            ),
          )),
          if (inTrash) ...[
            IconButton(
                tooltip: 'Herstellen',
                icon: const Icon(Icons.restore_from_trash_outlined),
                onPressed: _restoreSelected),
            IconButton(
                tooltip: 'Definitief verwijderen',
                icon: const Icon(Icons.delete_forever_outlined),
                onPressed: _purgeSelected),
          ] else ...[
            IconButton(
                tooltip: 'Vastzetten / losmaken',
                icon: const Icon(Icons.push_pin_outlined),
                onPressed: _pinSelected),
            IconButton(
                tooltip: 'Labels',
                icon: const Icon(Icons.label_outline),
                onPressed: _tagSelected),
            IconButton(
                tooltip: 'Kleur',
                icon: const Icon(Icons.palette_outlined),
                onPressed: _colorSelected),
            IconButton(
                tooltip: allArchived ? 'Uit archief halen' : 'Archiveren',
                icon: Icon(allArchived
                    ? Icons.unarchive_outlined
                    : Icons.archive_outlined),
                onPressed: () => _archiveSelected(!allArchived)),
            IconButton(
                tooltip: 'Verwijderen',
                icon: const Icon(Icons.delete_outline),
                onPressed: _trashSelected),
          ],
        ]));
    if (!bottom) return bar;
    // Smalle telefoon: knoppen iets dichter op elkaar, zodat alles past.
    final narrow = MediaQuery.sizeOf(context).width < 360;
    return Material(
        color: _cardColor,
        child: SafeArea(
            top: false,
            child: narrow
                ? IconButtonTheme(
                    data: const IconButtonThemeData(
                        style: ButtonStyle(
                            visualDensity: VisualDensity(horizontal: -2))),
                    child: bar)
                : bar));
  }

  Widget _topBar(bool wide) {
    if (wide && _selecting) return _selectionBar(bottom: false);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: _cardColor,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(children: [
            if (!wide)
              IconButton(
                  tooltip: 'Menu',
                  icon: const Icon(Icons.menu),
                  onPressed: () => _scaffold.currentState?.openDrawer())
            else
              const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(Icons.search, color: muted)),
            Expanded(
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                decoration: InputDecoration(
                  hintText: _view == 'notes'
                      ? 'Zoeken in alle notities'
                      : '$_title · zoeken',
                  filled: false,
                  border: InputBorder.none,
                  isDense: true,
                ),
                // Zoeken tijdens het selecteren: eerst de selectie sluiten,
                // anders raken geselecteerde notities uit beeld.
                onTap: () {
                  if (_selecting) setState(_selected.clear);
                },
                onChanged: (v) => setState(() {
                  _q = v;
                  _selected.clear();
                }),
              ),
            ),
            if (_q.isNotEmpty)
              IconButton(
                  tooltip: 'Wissen',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                        _q = '';
                        _search.clear();
                        _selected.clear();
                      })),
            IconButton(
              tooltip: store.notesGrid ? 'Lijstweergave' : 'Rasterweergave',
              icon: Icon(store.notesGrid
                  ? Icons.view_agenda_outlined
                  : Icons.grid_view_outlined),
              onPressed: () => store.setNotesGrid(!store.notesGrid),
            ),
            const SettingsAction(),
          ]),
        ),
      ),
      if (!wide)
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final s in ['all', ...Store.spaces])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _spaceChip(s),
                ),
            ],
          ),
        ),
    ]);
  }

  Widget _spaceChip(String s) {
    final all = s == 'all', sel = _space == s;
    final c = all ? Theme.of(context).colorScheme.primary : spaceColor(s);
    return ChoiceChip(
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      avatar: s == 'private' && _privateClosed
          ? Icon(Icons.lock_outline, size: 16, color: c)
          : null,
      label: Text(all ? 'Alles' : store.spaceName(s)),
      labelStyle: TextStyle(fontWeight: FontWeight.w600, color: sel ? null : c),
      selected: sel,
      selectedColor: c.withValues(alpha: 0.28),
      backgroundColor: Colors.transparent,
      side: BorderSide(color: sel ? c : const Color(0xFF3A3B40)),
      onSelected: (_) => _setSpace(s),
    );
  }

  /// Vangt op wat niet op een kaartje valt. Onder de laatste notitie betekent
  /// dat: helemaal achteraan.
  Widget _endTarget(Widget list, List<Note> shown) {
    bool below(BuildContext c, String id) {
      final at = DragAutoScroll.pointer(c);
      final box = _lastCard.currentContext?.findRenderObject();
      return shown.isNotEmpty &&
          shown.last.id != id &&
          at != null &&
          box is RenderBox &&
          at.dy > box.localToGlobal(Offset.zero).dy;
    }

    return Builder(
      builder: (c) => DragTarget<String>(
        onMove: (d) => _dropAtEnd.value = below(c, d.data),
        onLeave: (_) => _dropAtEnd.value = false,
        onAcceptWithDetails: (d) {
          final end = below(c, d.data);
          _dropAtEnd.value = false;
          if (end) _moveTo(d.data, shown.last, shown, after: true);
        },
        builder: (_, __, ___) => list,
      ),
    );
  }

  /// [last]: laatste van zijn deel, dus ook erachter neer te zetten. [end]:
  /// laatste van de hele lijst.
  Widget _draggable(Note n, double width, List<Note> shown,
      {required bool last, required bool end}) {
    final card = NoteCard(
      note: n,
      selected: _selected.contains(n.id),
      showSpace: _space == 'all' || _q.trim().isNotEmpty,
      onTap: () => _openNote(n),
    );
    if (n.trashed != null) {
      return GestureDetector(onLongPress: () => _toggle(n), child: card);
    }
    // Lang indrukken = selecteren; meteen slepen = verplaatsen of op label leggen.
    final slot = _DropSlot(
      id: n.id,
      last: last,
      atEnd: end ? _dropAtEnd : null,
      onDrop: (id, after) => _moveTo(id, n, shown, after: after),
      child: Builder(
        builder: (context) => LongPressDraggable<String>(
          data: n.id,
          onDragStarted: () {
            HapticFeedback.selectionClick();
            _closeKeyboard();
            DragAutoScroll.start(context);
            setState(() => _selected.add(n.id));
          },
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: width,
              child: Opacity(opacity: 0.9, child: card),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: card),
          child: card,
        ),
      ),
    );
    return end ? KeyedSubtree(key: _lastCard, child: slot) : slot;
  }
}

/// "Notitie maken…" met snelknoppen voor checklist en afbeelding.
class _CreateBar extends StatelessWidget {
  final void Function({bool checklist, bool photo}) onTap;
  final bool bottom;
  const _CreateBar({required this.onTap, this.bottom = false});

  @override
  Widget build(BuildContext context) {
    final bar = Material(
      color: _cardColor,
      borderRadius: BorderRadius.circular(bottom ? 0 : 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(bottom ? 0 : 12),
        onTap: () => onTap(),
        child: Container(
          height: _bottomBarHeight,
          padding: const EdgeInsets.only(left: 16),
          decoration: bottom
              ? const BoxDecoration(
                  border: Border(top: BorderSide(color: _line)))
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _line)),
          child: Row(children: [
            const Expanded(
                child: Text('Notitie maken…',
                    style: TextStyle(color: muted, fontSize: 15))),
            IconButton(
                tooltip: 'Nieuwe checklist',
                icon: const Icon(Icons.check_box_outlined),
                onPressed: () => onTap(checklist: true)),
            IconButton(
                tooltip: 'Nieuwe notitie met afbeelding',
                icon: const Icon(Icons.image_outlined),
                onPressed: () => onTap(photo: true)),
            const SizedBox(width: 4),
          ]),
        ),
      ),
    );
    // Onderaan: de balkkleur loopt door onder de (doorzichtige)
    // Android-navigatiebalk.
    return bottom
        ? Material(color: _cardColor, child: SafeArea(top: false, child: bar))
        : bar;
  }
}

/// Zijmenu: omgeving, weergaven, labels, archief en prullenbak.
class _Menu extends StatelessWidget {
  final String space;
  final String view;
  final bool wide;
  final ValueChanged<String> onSpace;
  final ValueChanged<String> onView;
  final Future<void> Function(String id, String tag) onDropTag;
  const _Menu(
      {required this.space,
      required this.view,
      required this.wide,
      required this.onSpace,
      required this.onView,
      required this.onDropTag});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final accent = space == 'all' ? primary : spaceColor(space);
    final tags = store.tagsIn(space);

    Widget item(IconData icon, String label, String v) {
      final sel = view == v;
      return Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Material(
          color: sel ? accent.withValues(alpha: 0.2) : Colors.transparent,
          borderRadius:
              const BorderRadius.horizontal(right: Radius.circular(24)),
          child: InkWell(
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(24)),
            onTap: () => onView(v),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
              child: Row(children: [
                Icon(icon, size: 22, color: sel ? accent : null),
                const SizedBox(width: 18),
                Expanded(
                    child: Text(label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: sel ? FontWeight.w600 : null))),
              ]),
            ),
          ),
        ),
      );
    }

    Widget spaceChip(String s, String label, Color c) => ChoiceChip(
          label: Text(label),
          selected: space == s,
          selectedColor: c.withValues(alpha: 0.25),
          side: BorderSide(color: space == s ? c : _line),
          onSelected: (_) => onSpace(s),
        );

    return ListView(
      padding: EdgeInsets.only(
          top: wide ? 8 : 16 + MediaQuery.paddingOf(context).top, bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
          child: Text('Notities',
              style: TextStyle(
                  color: accent, fontSize: 20, fontWeight: FontWeight.w600)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in Store.spaces)
              spaceChip(s, store.spaceName(s), spaceColor(s)),
            spaceChip('all', 'Alles', primary),
          ]),
        ),
        item(Icons.lightbulb_outline, 'Notities', 'notes'),
        if (space == 'jobs' || space == 'all') ...[
          item(Icons.event_note_outlined, 'Bij klussen', 'jobs'),
          item(Icons.history, 'Afgelopen klussen', 'past'),
        ],
        if (space == 'all') item(Icons.notes, 'Losse notities', 'loose'),
        item(Icons.notifications_none, 'Herinneringen', 'remind'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
          child: Row(children: [
            const Expanded(
                child: Text('LABELS',
                    style: TextStyle(
                        color: muted, fontSize: 11, letterSpacing: 0.8))),
            InkWell(
              onTap: () => editLabels(context, space),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Text('Bewerken',
                    style: TextStyle(color: muted, fontSize: 12)),
              ),
            ),
          ]),
        ),
        for (final t in tags)
          DragTarget<String>(
            onAcceptWithDetails: (d) => onDropTag(d.data, t),
            builder: (c, cand, _) => Container(
              color: cand.isEmpty ? null : accent.withValues(alpha: 0.15),
              child: item(Icons.label_outline, t, '#$t'),
            ),
          ),
        item(Icons.edit_outlined, 'Labels bewerken', '__edit')
            ._withTap(() => editLabels(context, space)),
        const Divider(color: _line, height: 24),
        item(Icons.archive_outlined, 'Archief', 'archive'),
        item(Icons.delete_outline, 'Prullenbak', 'trash'),
      ],
    );
  }
}

extension on Widget {
  /// Vervangt de tik-actie van een menu-item (voor "Labels bewerken").
  Widget _withTap(VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AbsorbPointer(child: this),
      );
}

/// Plek van een notitie waar je een andere op kunt laten vallen: die komt
/// ervoor. Bij de [last] van een deel kan het ook erachter, op de onderste
/// helft. Er schuift ruimte open waar de notitie terechtkomt.
class _DropSlot extends StatefulWidget {
  final String id;
  final bool last;

  /// Er hangt een notitie in de lege ruimte onder deze.
  final ValueListenable<bool>? atEnd;
  final void Function(String id, bool after) onDrop;
  final Widget child;
  const _DropSlot(
      {required this.id,
      required this.last,
      required this.onDrop,
      required this.child,
      this.atEnd});

  @override
  State<_DropSlot> createState() => _DropSlotState();
}

class _DropSlotState extends State<_DropSlot> {
  bool _after = false;

  bool _below() {
    final at = DragAutoScroll.pointer(context);
    final box = context.findRenderObject();
    return widget.last &&
        at != null &&
        box is RenderBox &&
        box.globalToLocal(at).dy > box.size.height / 2;
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
        // Ook de notitie zelf: loslaten op zijn eigen plek verandert niets, en
        // telt zo niet als loslaten in de lege ruimte eronder.
        onMove: (_) {
          final v = _below();
          if (v != _after) setState(() => _after = v);
        },
        onAcceptWithDetails: (d) {
          if (d.data != widget.id) widget.onDrop(d.data, _below());
        },
        builder: (context, cand, _) => ValueListenableBuilder(
          valueListenable: widget.atEnd ?? const AlwaysStoppedAnimation(false),
          builder: (context, atEnd, child) {
            final other = cand.any((id) => id != widget.id);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: EdgeInsets.only(
                  top: other && !_after ? 24 : 0,
                  bottom: other && _after || atEnd ? 24 : 0),
              child: child,
            );
          },
          child: widget.child,
        ),
      );
}

/// Kolommen met kaarten van verschillende hoogte (zoals Keep).
class _Masonry extends StatelessWidget {
  final int columns;
  final double width;
  final List<Note> notes;
  final Widget Function(Note n, double width) builder;
  const _Masonry(
      {required this.columns,
      required this.width,
      required this.notes,
      required this.builder});

  double _estimate(Note n, double w) {
    final charsPerLine = (w / 7.5).clamp(10, 200);
    var h = 28.0;
    if (store.noteImages(n.id).isNotEmpty) h += 130;
    if (n.title.trim().isNotEmpty) h += 24;
    var lines = 0.0;
    for (final l in n.text.split('\n').take(10)) {
      lines += (l.length / charsPerLine).ceil().clamp(1, 4);
    }
    h += lines.clamp(0, 10) * 19;
    if (n.tags.isNotEmpty || n.jobKey != null) h += 30;
    return h;
  }

  @override
  Widget build(BuildContext context) {
    final colW = width / columns;
    final cols = List.generate(columns, (_) => <Note>[]);
    final heights = List.filled(columns, 0.0);
    for (final n in notes) {
      var i = 0;
      for (var c = 1; c < columns; c++) {
        if (heights[c] < heights[i] - 1) i = c;
      }
      cols[i].add(n);
      heights[i] += _estimate(n, colW);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final c in cols)
        Expanded(
          child: Column(children: [
            for (final n in c)
              Padding(
                padding: const EdgeInsets.all(5),
                child: builder(n, colW - 10),
              ),
          ]),
        ),
    ]);
  }
}

/// Kaartje van één notitie in het raster of de lijst.
class NoteCard extends StatelessWidget {
  final Note note;
  final bool selected;
  final bool showSpace;
  final VoidCallback onTap;
  const NoteCard(
      {super.key,
      required this.note,
      required this.selected,
      required this.onTap,
      this.showSpace = false});

  @override
  Widget build(BuildContext context) {
    final n = note;
    final primary = Theme.of(context).colorScheme.primary;
    final job = store.job(n.jobKey);
    final jobTitle = job?.title ?? (n.jobKey != null ? n.jobTitle : null);
    final remind = store.reminderFor(n.id);
    final tint = noteColorOf(n.color);
    final soft = tint == null ? muted : mutedOnColor;
    final images = store.noteImages(n.id);
    final (open, checkedCount) =
        n.text.trim().isEmpty ? (<String>[], 0) : openPlainLines(n.text.trim());
    final lines = open.take(10).toList();
    final more = open.length > 10;

    Widget line(String raw) {
      final l = raw.trimLeft();
      final indent = (raw.length - l.length) / 2;
      final checked = l.startsWith('☑');
      final open = l.startsWith('☐');
      if (checked || open) {
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 14.0 * indent),
          Padding(
            padding: const EdgeInsets.only(top: 2, right: 6),
            child: Icon(
                checked ? Icons.check_box : Icons.check_box_outline_blank,
                size: 16,
                color: soft),
          ),
          Expanded(
            child: Text(l.substring(1).trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: checked ? soft : const Color(0xFFD9D7D0),
                    decoration: checked ? TextDecoration.lineThrough : null)),
          ),
        ]);
      }
      return Text(l,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Color(0xFFD9D7D0)));
    }

    final card = Material(
      color: tint?.background ?? _cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
            color: selected ? primary : tint?.border ?? _line, width: selected ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (images.isNotEmpty)
            StoredImage(images.first.id,
                cacheWidth: 600,
                width: double.infinity,
                height: images.length == 1 ? 140 : 110,
                fit: BoxFit.cover),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (n.title.trim().isNotEmpty || n.pinned || n.lockscreen)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(n.title.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 15)),
                        ),
                        if (n.lockscreen)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child:
                                Icon(Icons.lock_outline, size: 14, color: soft),
                          ),
                        if (n.pinned)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child:
                                Icon(Icons.push_pin, size: 14, color: primary),
                          ),
                      ]),
                ),
              for (final l in lines)
                Padding(
                    padding: const EdgeInsets.only(bottom: 2), child: line(l)),
              if (more) Text('…', style: TextStyle(color: soft)),
              if (checkedCount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                      checkedCount == 1
                          ? '+ 1 afgevinkt item'
                          : '+ $checkedCount afgevinkte items',
                      style: TextStyle(color: soft, fontSize: 12)),
                ),
              if (jobTitle != null ||
                  n.tags.isNotEmpty ||
                  showSpace ||
                  remind != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 4, runSpacing: 4, children: [
                    if (remind != null)
                      _Tag(reminderText(remind),
                          remind.isAfter(DateTime.now()) ? primary : null,
                          icon: Icons.notifications_none),
                    if (showSpace && jobTitle == null)
                      _Tag(store.spaceName(n.space), spaceColor(n.space)),
                    if (jobTitle != null)
                      _Tag(jobTitle, primary, icon: Icons.event_note),
                    for (final t in n.tags) _Tag(t, null),
                  ]),
                ),
              if (n.trashed != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Verwijderd op ${dateShort(n.trashed!)}',
                      style: TextStyle(color: soft, fontSize: 11)),
                ),
            ]),
          ),
        ]),
      ),
    );
    if (!showSpace) return card;
    // In "Alles" zie je aan de streep waar een notitie thuishoort.
    return Stack(children: [
      card,
      Positioned(
        left: 0,
        top: 10,
        bottom: 10,
        child: Container(
          width: 3,
          decoration: BoxDecoration(
              color: spaceColor(n.space),
              borderRadius: BorderRadius.circular(2)),
        ),
      ),
    ]);
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color? color;
  final IconData? icon;
  const _Tag(this.text, this.color, {this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color?.withValues(alpha: 0.15) ?? const Color(0xFF2A2B2F),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11, color: color ?? const Color(0xFFC9C7C0))),
          ),
        ]),
      );
}
