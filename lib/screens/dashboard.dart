import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../calc/defs.dart';
import '../format.dart';
import '../note_text.dart';
import '../store.dart';
import 'apps.dart';
import 'backup_card.dart';
import '../travel.dart';
import 'calendars.dart';
import 'changes.dart';
import 'clashes.dart';
import 'clock.dart';
import 'common.dart';
import '../theme.dart' show amber;
import 'dashboard_drop.dart';
import 'docs.dart';
import 'drag_scroll.dart';
import 'expenses.dart' show askHomeAddress;
import 'job_detail.dart';
import 'notes.dart';
import 'places.dart';
import 'overview.dart';
import 'search.dart';
import 'tools.dart';
import 'update_card.dart';

/// Een blok op het dashboard.
class DashItem {
  final String type;
  bool wide;
  final String? ref; // notitie-id, calculator-id of app-id

  DashItem(this.type, {this.wide = false, this.ref});

  Map<String, dynamic> toMap() => {'type': type, 'wide': wide, 'ref': ref};

  factory DashItem.fromMap(Map<String, dynamic> m) =>
      DashItem(m['type'] as String, wide: m['wide'] == true, ref: m['ref']);
}

/// Standaardindeling bij de eerste keer.
List<DashItem> defaultDashboard() => [
      DashItem('today', wide: true),
      DashItem('quick_note', wide: true),
      DashItem('tomorrow', wide: true),
      DashItem('upcoming', wide: true),
      DashItem('to_process'),
      DashItem('clock_in'),
    ];

/// Alle bloksoorten voor "Blok toevoegen": (type, naam, icoon, groep).
const _catalog = <(String, String, IconData, String)>[
  ('today', 'Klus vandaag', Icons.today, 'Klussen'),
  ('next', 'Volgende klus', Icons.event_outlined, 'Klussen'),
  ('tomorrow', 'Klus van morgen', Icons.event_available_outlined, 'Klussen'),
  ('upcoming', 'Binnenkort', Icons.date_range_outlined, 'Klussen'),
  (
    'clock_in',
    'In/uitklokken',
    Icons.play_circle_outline,
    'Uren en facturatie'
  ),
  (
    'to_process',
    'Factureren',
    Icons.receipt_long_outlined,
    'Uren en facturatie'
  ),
  ('note', 'Notitie kiezen…', Icons.sticky_note_2_outlined, 'Notities'),
  ('quick_note', 'Snel notitie maken', Icons.edit_note, 'Notities'),
  ('clock', 'Klok en datum', Icons.access_time, 'Tools'),
  ('calc', 'Calculator…', Icons.calculate_outlined, 'Tools'),
  ('app', 'App of link…', Icons.apps, 'Tools'),
  ('docs', 'Documenten & links', Icons.folder_open, 'Tools'),
];

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _editing = false;

  /// Per blok (op volgorde), om te meten waar het staat.
  final _blockKeys = <GlobalKey>[];
  final _blocksKey = GlobalKey();

  /// Waar het gesleepte blok nu zou landen, en bij welke indeling dat hoort.
  final _drop = ValueNotifier<(DashDrop, String)?>(null);

  /// De lijn ligt boven het gesleepte blok (anders zit hij er vaak onder) en
  /// schuift met de lijst mee.
  final _lineLink = LayerLink();
  OverlayEntry? _lineEntry;

  @override
  void dispose() {
    _hideLine();
    _drop.dispose();
    super.dispose();
  }

  static String _print(List<DashItem> items) =>
      jsonEncode([for (final i in items) i.toMap()]);

  List<DashItem> get _items =>
      store.dashboard?.map(DashItem.fromMap).toList() ?? defaultDashboard();

  Future<void> _save(List<DashItem> items) =>
      store.setDashboard(items.map((i) => i.toMap()).toList());

  Future<void> _add() async {
    final type = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) {
        final groups = <String, List<(String, String, IconData, String)>>{};
        for (final e in _catalog) {
          groups.putIfAbsent(e.$4, () => []).add(e);
        }
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final g in groups.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Text(g.key,
                      style: const TextStyle(color: muted, fontSize: 12)),
                ),
                for (final e in g.value)
                  ListTile(
                    leading: Icon(e.$3),
                    title: Text(e.$2),
                    onTap: () => Navigator.pop(c, e.$1),
                  ),
              ],
            ]),
          ),
        );
      },
    );
    if (type == null || !mounted) return;
    String? ref;
    if (type == 'note') {
      ref = await _pickNote();
      if (ref == null) return;
    } else if (type == 'calc') {
      ref = await _pick('Calculator',
          [for (final c in calculators) (c.id, '${c.category} · ${c.title}')]);
      if (ref == null) return;
    } else if (type == 'app') {
      final apps = store.allApps.where((a) => !a.isApp || canPickApps).toList();
      if (apps.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Voeg eerst een app of link toe onder Tools.')));
        return;
      }
      ref = await _pick('App of link', [for (final a in apps) (a.id, a.name)]);
      if (ref == null) return;
    }
    final wide = const {
      'today',
      'next',
      'tomorrow',
      'upcoming',
      'quick_note',
      'clock',
      'note'
    }.contains(type);
    await _save([..._items, DashItem(type, wide: wide, ref: ref)]);
  }

  Future<String?> _pick(String title, List<(String, String)> options) =>
      showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (c) => SafeArea(
          child: ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.7),
            child: ListView(shrinkWrap: true, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              for (final o in options)
                ListTile(
                    title: Text(o.$2), onTap: () => Navigator.pop(c, o.$1)),
            ]),
          ),
        ),
      );

  Future<String?> _pickNote() async {
    final ctrl = TextEditingController();
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(builder: (c, setS) {
        final q = ctrl.text.trim().toLowerCase();
        final notes = store.notes
            .where((n) =>
                (n.space != 'private' ||
                    !store.hasPin ||
                    privateUnlocked) &&
                (q.isEmpty ||
                    n.title.toLowerCase().contains(q) ||
                    n.text.toLowerCase().contains(q)))
            .take(50)
            .toList();
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.75),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: ctrl,
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Notitie zoeken',
                        isDense: true),
                    onChanged: (_) => setS(() {}),
                  ),
                ),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final n in notes)
                      ListTile(
                        leading: Icon(
                            n.pinned
                                ? Icons.push_pin
                                : Icons.sticky_note_2_outlined,
                            size: 20),
                        title: Text(n.heading,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(store.spaceName(n.space),
                            style: TextStyle(color: spaceColor(n.space))),
                        onTap: () => Navigator.pop(c, n.id),
                      ),
                  ]),
                ),
              ]),
            ),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Startscherm indelen' : 'Vandaag'),
        actions: _editing
            ? [
                TextButton(
                    onPressed: () => setState(() => _editing = false),
                    child: const Text('Klaar')),
              ]
            : [
                const SearchAction(),
                IconButton(
                    tooltip: 'Startscherm indelen',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => setState(() => _editing = true)),
                const SettingsAction(),
              ],
      ),
      body: StoreBuilder(builder: (context) {
        final items = _items;
        return LayoutBuilder(builder: (context, box) {
          const gap = 8.0, pad = 12.0;
          final cols = (box.maxWidth / 230).floor().clamp(2, 6);
          final unit = (box.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
          double widthOf(DashItem i) => i.wide ? unit * 2 + gap : unit;
          while (_blockKeys.length < items.length) {
            _blockKeys.add(GlobalKey());
          }
          return RefreshIndicator(
              onRefresh: refreshAll,
              child: DragAutoScroll(
                  child: _dropArea(items, cols, gap, ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(pad, 4, pad, 24),
                children: [
                  if (items.isEmpty && !_editing)
                    EmptyHint(
                      icon: Icons.dashboard_customize_outlined,
                      title: 'Stel je dashboard samen',
                      body:
                          'Zet hier de onderdelen neer die je het meest gebruikt.',
                      action: FilledButton.icon(
                          onPressed: () => setState(() => _editing = true),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Bewerken')),
                    ),
                  if (!_editing) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Text(
                          '${dateLong(DateTime.now())} · week ${isoWeek(DateTime.now())}',
                          style: const TextStyle(color: muted)),
                    ),
                    const UpdateCard(),
                    const ChangesCard(),
                    const ClashCard(),
                    const BackupCard(),
                    if (store.calendars.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          child: EmptyHint(
                            icon: Icons.link,
                            title: 'Koppel Rentman',
                            body:
                                'Voeg de iCal-link van een opdrachtgever toe, dan zie je hier je klus van vandaag.',
                            action: FilledButton.icon(
                                onPressed: () => showAddCalendar(context),
                                icon: const Icon(Icons.add),
                                label: const Text('Agenda toevoegen')),
                          ),
                        ),
                      ),
                  ],
                  if (_editing)
                    CompositedTransformTarget(
                      link: _lineLink,
                      child: SizedBox(
                        key: _blocksKey,
                        width: double.infinity,
                        child: Wrap(spacing: gap, runSpacing: gap, children: [
                          for (var i = 0; i < items.length; i++)
                            SizedBox(
                              key: _blockKeys[i],
                              width: widthOf(items[i]),
                              child: _editable(items, i, widthOf(items[i])),
                            ),
                        ]),
                      ),
                    )
                  else
                    _columns(items, (cols / 2).floor()),
                  if (_editing) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _add,
                      icon: const Icon(Icons.add),
                      label: const Text('Blok toevoegen'),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      const Expanded(
                        child: Text(
                            '${kIsWeb ? 'Sleep een blok' : 'Houd een blok vast en sleep het'} '
                            'naar een andere plek. Met de pijltjes rechtsonder maak je '
                            'een blok breed of smal.',
                            style: TextStyle(color: muted, fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: () async {
                          if (await confirm(
                              context,
                              'Standaardindeling terugzetten?',
                              'Je eigen indeling wordt vervangen.',
                              ok: 'Terugzetten')) {
                            await _save(defaultDashboard());
                          }
                        },
                        child: const Text('Standaard'),
                      ),
                    ]),
                  ],
                ],
              ))));
        });
      }),
    );
  }

  /// Blokken in [n] kolommen onder elkaar, zodat er geen gaten vallen. Twee
  /// smalle blokken na elkaar delen een rij.
  Widget _columns(List<DashItem> items, int n) {
    const gap = 8.0;
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final a = items[i];
      if (a.wide) {
        rows.add(_Block(item: a));
        continue;
      }
      final pair =
          i + 1 < items.length && !items[i + 1].wide ? items[++i] : null;
      rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _Block(item: a)),
        const SizedBox(width: gap),
        Expanded(
            child: pair == null ? const SizedBox() : _Block(item: pair)),
      ]));
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (var c = 0; c < n; c++) ...[
        if (c > 0) const SizedBox(width: gap),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = c; i < rows.length; i += n)
                  Padding(
                      padding: const EdgeInsets.only(bottom: gap),
                      child: rows[i]),
              ]),
        ),
      ],
    ]);
  }

  Widget _editable(List<DashItem> items, int i, double width) {
    final item = items[i];
    final block =
        Stack(clipBehavior: Clip.none, fit: StackFit.passthrough, children: [
      // Absorbeert tikken (blok opent niets tijdens bewerken), maar telt wel
      // als aanraakvlak zodat het blok versleept kan worden.
      AbsorbPointer(
        child: Container(
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF5A5A5A)),
          ),
          child: _Block(item: item),
        ),
      ),
      Positioned(
        top: -6,
        right: -6,
        child: _RoundButton(
          icon: Icons.close,
          tooltip: 'Verwijderen',
          onTap: () => _save([...items]..removeAt(i)),
        ),
      ),
      Positioned(
        bottom: -6,
        right: -6,
        child: _RoundButton(
          icon: Icons.swap_horiz,
          tooltip: item.wide ? 'Smal maken' : 'Breed maken',
          onTap: () {
            item.wide = !item.wide;
            _save(items);
          },
        ),
      ),
    ]);
    return _dragSource(_DragData(i, _print(items)), item, width, block);
  }

  /// De hele lijst vangt het gesleepte blok op, ook de ruimte tussen en onder
  /// de blokken.
  Widget _dropArea(
      List<DashItem> items, int cols, double gap, Widget list) {
    final print = _print(items);
    DashDrop? find(BuildContext c, int from) {
      final at = DragAutoScroll.pointer(c);
      final box = _blocksKey.currentContext?.findRenderObject();
      if (at == null || box is! RenderBox) return null;
      final rects = <Rect>[];
      for (var i = 0; i < items.length; i++) {
        final b = _blockKeys[i].currentContext?.findRenderObject();
        if (b is! RenderBox) return null;
        rects.add(b.localToGlobal(Offset.zero, ancestor: box) & b.size);
      }
      return dashDrop(
          from: from,
          at: box.globalToLocal(at),
          blocks: rects,
          spans: [for (final i in items) i.wide ? 2 : 1],
          cols: cols,
          gap: gap);
    }

    return Builder(
      builder: (c) => DragTarget<_DragData>(
        onMove: (d) {
          final to = d.data.print == print ? find(c, d.data.index) : null;
          if (to == null) return _hideLine();
          _drop.value = (to, print);
          _showLine(c);
        },
        onLeave: (_) => _hideLine(),
        onAcceptWithDetails: (d) {
          // Precies de plek van de lijn die in beeld stond. Is de indeling
          // intussen anders geworden, dan gebeurt er niets.
          final to = _drop.value;
          _hideLine();
          if (to == null || to.$2 != print || d.data.print != print) return;
          final l = [...items];
          final moved = l.removeAt(d.data.index);
          _save(l..insert(to.$1.index, moved));
        },
        builder: (_, __, ___) => list,
      ),
    );
  }

  void _hideLine() {
    _drop.value = null;
    _lineEntry?.remove();
    _lineEntry?.dispose();
    _lineEntry = null;
  }

  /// De lijn op de plek waar het blok komt. [list]: van de lijst zelf, want
  /// daarbuiten (over de titelbalk) hoort geen lijn.
  void _showLine(BuildContext list) {
    if (_lineEntry != null) return;
    final overlay = Overlay.of(context);
    final box = list.findRenderObject() as RenderBox;
    final area = box.localToGlobal(Offset.zero,
            ancestor: overlay.context.findRenderObject()) &
        box.size;
    final color = Theme.of(context).colorScheme.primary;
    overlay.insert(_lineEntry = OverlayEntry(
      builder: (_) => Positioned.fromRect(
        rect: area,
        child: IgnorePointer(
          child: ClipRect(
            child: CompositedTransformFollower(
              link: _lineLink,
              showWhenUnlinked: false,
              child: StoreBuilder(
                builder: (_) => ValueListenableBuilder(
                  valueListenable: _drop,
                  builder: (_, to, __) =>
                      Stack(clipBehavior: Clip.none, children: [
                    if (to != null && to.$2 == _print(_items))
                      Positioned.fromRect(
                        rect: to.$1.line,
                        child: DecoratedBox(
                          key: const ValueKey('dash_line'),
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius:
                                BorderRadius.circular(dashLineWidth / 2),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
  }

  /// Op het web direct slepen met de muis; op de telefoon lang indrukken
  /// (zodat gewoon scrollen blijft werken).
  Widget _dragSource(
      _DragData data, DashItem item, double width, Widget block) {
    final feedback = Material(
      color: Colors.transparent,
      child: SizedBox(
          width: width,
          child: Opacity(opacity: 0.85, child: _Block(item: item))),
    );
    final ghost = Opacity(opacity: 0.3, child: block);
    return Builder(builder: (context) {
      if (kIsWeb) {
        return MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: Draggable<_DragData>(
              data: data,
              onDragStarted: () => DragAutoScroll.start(context),
              feedback: feedback,
              childWhenDragging: ghost,
              child: block),
        );
      }
      return LongPressDraggable<_DragData>(
        data: data,
        onDragStarted: () {
          HapticFeedback.selectionClick();
          DragAutoScroll.start(context);
        },
        feedback: feedback,
        childWhenDragging: ghost,
        child: block,
      );
    });
  }
}

/// Het gesleepte blok, met de indeling van dat moment.
class _DragData {
  final int index;
  final String print;
  const _DragData(this.index, this.print);
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _RoundButton(
      {required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: const Color(0xFF2E2F33),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
                padding: const EdgeInsets.all(6), child: Icon(icon, size: 16)),
          ),
        ),
      );
}

// ============================================================ Blokken

class _Block extends StatelessWidget {
  final DashItem item;
  const _Block({required this.item});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    switch (item.type) {
      case 'clock':
        return const _ClockBlock();
      case 'today':
        return const _TodayBlock();
      case 'upcoming':
        return const _UpcomingBlock();
      case 'next':
        // Eerste klus op een volgende dag (vandaag staat in 'Klus vandaag').
        final tomorrowStart = DateTime(now.year, now.month, now.day + 1);
        final j = store.planningJobs
            .where((j) => !j.start.isBefore(tomorrowStart))
            .firstOrNull;
        return _JobBlock(
            label: j == null
                ? 'Volgende klus'
                : 'Volgende · ${dateShort(j.start)}',
            job: j,
            empty: 'Geen klussen gepland');
      case 'tomorrow':
        final day = DateTime(now.year, now.month, now.day + 1);
        final today = store.jobsOn(now).map((j) => j.key).toSet();
        final jobs =
            store.jobsOn(day).where((j) => !today.contains(j.key)).toList();
        return _JobBlock(
            label: 'Morgen · ${dateShort(day)}',
            job: jobs.firstOrNull,
            empty: 'Morgen geen klus',
            more: jobs.length - 1,
            compact: true);
      case 'clock_in':
        // ignore: prefer_const_constructors (moet meebewegen met de opslag)
        return _ClockInBlock(key: ValueKey(store.running?.id));
      case 'to_process':
        final jobs = store.toProcess;
        final clients = jobs.map(store.clientName).toSet().length;
        return _Tile(
          icon: Icons.receipt_long_outlined,
          title:
              jobs.isEmpty ? 'Alles gefactureerd' : '${jobs.length} te factureren',
          subtitle: jobs.isEmpty
              ? 'Er staat niets open'
              : '$clients opdrachtgever${clients == 1 ? '' : 's'}',
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const OverviewScreen())),
        );
      case 'note':
        return _NoteBlock(noteId: item.ref);
      case 'quick_note':
        // ignore: prefer_const_constructors
        return _QuickNoteBlock();
      case 'calc':
        final c = calculators.where((c) => c.id == item.ref).firstOrNull;
        if (c == null) return const _Missing('Calculator bestaat niet meer');
        return _Tile(
          icon: c.icon,
          title: c.title,
          subtitle: c.category,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => CalcScreen(calc: c))),
        );
      case 'app':
        final a = store.allApps.where((a) => a.id == item.ref).firstOrNull;
        if (a == null) return const _Missing('App of link bestaat niet meer');
        return _Tile(
          icon: a.isApp ? Icons.apps : Icons.link,
          title: a.name,
          subtitle: a.isApp ? 'App' : 'Link',
          onTap: () => launchTile(context, a),
        );
      case 'docs':
        return _Tile(
          icon: Icons.folder_open,
          title: 'Documenten & links',
          subtitle: '${store.libraryDocs.length} items',
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const LibraryScreen())),
        );
    }
    return const _Missing('Onbekend blok');
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? color;
  const _Tile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.color});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Card(
      color: color,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: primary, size: 26),
            const SizedBox(height: 8),
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}

class _Missing extends StatelessWidget {
  final String text;
  const _Missing(this.text);

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Text(text, style: const TextStyle(color: muted)),
        ),
      );
}

class _ClockBlock extends StatefulWidget {
  const _ClockBlock();

  @override
  State<_ClockBlock> createState() => _ClockBlockState();
}

class _ClockBlockState extends State<_ClockBlock> {
  late final Timer _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      // Alleen tikken als het dashboard echt in beeld is.
      if (mounted && TickerMode.valuesOf(context).enabled) setState(() {});
    });
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const ClockScreen())),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(children: [
            Text(dateLong(n),
                style: const TextStyle(color: muted, fontSize: 12)),
            FittedBox(
              child: Text('${hm(n)}:${two(n.second)}',
                  style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ]),
        ),
      ),
    );
  }
}

class _JobBlock extends StatelessWidget {
  final String label;
  final Job? job;
  final String empty;
  final int more;
  final bool compact;
  const _JobBlock(
      {required this.label,
      required this.job,
      required this.empty,
      this.more = 0,
      this.compact = false});

  @override
  Widget build(BuildContext context) {
    final j = job;
    final primary = Theme.of(context).colorScheme.primary;
    if (j == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 4),
            Text(empty, style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
        ),
      );
    }
    final docs = store.docsFor(j.key);
    final phones = j.contacts;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => openJob(context, j.key),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: const TextStyle(color: muted, fontSize: 12)),
                    ClientLabel(j, size: 12),
                    Text(j.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    Text(
                        [
                          '${hm(j.start)}–${hm(j.end)}',
                          if (departureFor(j) case final d?) 'vertrek ${hm(d)}',
                          if (j.location.isNotEmpty) j.location,
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: muted)),
                    if (!compact && (docs.isNotEmpty || phones.isNotEmpty))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(spacing: 6, runSpacing: 6, children: [
                          if (docs.isNotEmpty)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.description_outlined,
                                  size: 16),
                              label: const Text('Callsheet'),
                              onPressed: () =>
                                  openDoc(context, docs.first, siblings: docs),
                            ),
                          if (phones.isNotEmpty)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar:
                                  const Icon(Icons.phone_outlined, size: 16),
                              label: const Text('Bellen'),
                              onPressed: () => callJob(context, j),
                            ),
                        ]),
                      ),
                    if (more > 0)
                      Text('+ $more andere klus${more == 1 ? '' : 'sen'}',
                          style: const TextStyle(color: muted, fontSize: 12)),
                  ]),
            ),
            if (j.location.isNotEmpty)
              IconButton(
                tooltip: 'Route',
                iconSize: 28,
                color: primary,
                icon: const Icon(Icons.navigation_outlined),
                onPressed: () => openRoute(context, j.location),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Alles voor vandaag: vertrek, start en einde, route, bellen en notitie.
class _TodayBlock extends StatelessWidget {
  const _TodayBlock();

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: (context) {
        final now = DateTime.now();
        final jobs = store.todayJobs;
        if (jobs.isEmpty) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.free_breakfast_outlined, color: muted),
              title: Text(store.jobsOn(now).isEmpty
                  ? 'Geen klus vandaag'
                  : 'Klus van vandaag zit erop'),
            ),
          );
        }
        return Column(children: [
          for (final (i, j) in jobs.indexed) ...[
            if (i > 0) const SizedBox(height: 8),
            TodayJobCard(job: j),
          ],
        ]);
      });
}

class TodayJobCard extends StatelessWidget {
  final Job job;
  const TodayJobCard({super.key, required this.job});

  @override
  Widget build(BuildContext context) {
    final j = job;
    final docs = store.docsFor(j.key);
    final leave = departureFor(j), now = DateTime.now();
    Widget time(String label, DateTime t, {bool strong = false}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: muted, fontSize: 12)),
            Text(hm(t),
                style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    color: strong ? amber : null)),
          ]),
        );
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => openJob(context, j.key),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClientLabel(j, size: 13),
            const SizedBox(height: 2),
            Text(j.title,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            if (j.location.isNotEmpty)
              Text(j.location, style: const TextStyle(color: muted)),
            const SizedBox(height: 12),
            Row(children: [
              // Eerst wat er het eerst komt: vertrekken, dan beginnen.
              if (leave != null && now.isBefore(j.start))
                time('Vertrek', leave, strong: true),
              time('Start', j.start, strong: leave == null),
              time('Einde', j.end),
            ]),
            if (!store.isPersonal(j) && now.isBefore(j.start))
              TravelLine(job: j),
            const SizedBox(height: 12),
            ActionRow([
              if (j.location.isNotEmpty)
                (
                  Icons.navigation_outlined,
                  'Route',
                  () => openRoute(context, j.location)
                ),
              if (j.contacts.isNotEmpty)
                (Icons.phone_outlined, 'Bellen', () => callJob(context, j)),
              if (docs.isNotEmpty)
                (
                  Icons.description_outlined,
                  'Callsheet',
                  () => openDoc(context, docs.first, siblings: docs)
                ),
              (
                Icons.edit_note,
                'Notitie',
                () => editNote(context, job: j)
              ),
            ], first: true),
          ]),
        ),
      ),
    );
  }
}

/// Reistijd onder de tijden, of de knop om die aan te zetten.
class TravelLine extends StatefulWidget {
  final Job job;
  const TravelLine({super.key, required this.job});

  @override
  State<TravelLine> createState() => _TravelLineState();
}

class _TravelLineState extends State<TravelLine> {
  bool _busy = false;

  Future<void> _find() async {
    if (store.homeAddress.isEmpty) {
      final home = await askHomeAddress(context);
      if (home == null || home.isEmpty || !mounted) return;
    }
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      var t = await lookupTravel(widget.job);
      if (t == null && mounted) {
        // Niet zeker genoeg: zelf laten kiezen.
        final home = await knownPlace(store.homeAddress);
        if (home == null && mounted) {
          await pickPlace(context, store.homeAddress,
              title: 'Je thuisadres kiezen');
        }
        if (await knownPlace(widget.job.location) == null && mounted) {
          await pickPlace(context, widget.job.location);
        }
        t = await lookupTravel(widget.job);
      }
      if (t != null && !store.autoTravel) {
        await store.setPref('autoTravel', true);
      }
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text('De reistijd opzoeken lukt nu niet.')));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final j = widget.job, t = store.travelFor(j);
    if (j.location.isEmpty) return const SizedBox.shrink();
    if (t != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(children: [
          const Icon(Icons.directions_car_outlined, size: 16, color: muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
                '${t.text} rijden ${t.own ? '(zelf ingevuld)' : 'zonder files'} + ${store.travelMargin} min speling',
                style: const TextStyle(color: muted, fontSize: 13)),
          ),
        ]),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        style: const ButtonStyle(
            padding: WidgetStatePropertyAll(EdgeInsets.only(right: 8)),
            visualDensity: VisualDensity.compact),
        onPressed: _busy ? null : _find,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.directions_car_outlined, size: 18),
        label: const Text('Vertrektijd berekenen'),
      ),
    );
  }
}

/// De eerstvolgende drie klussen na morgen.
class _UpcomingBlock extends StatelessWidget {
  const _UpcomingBlock();

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: (context) {
        final now = DateTime.now();
        final from = DateTime(now.year, now.month, now.day + 2);
        final jobs = store.planningJobs
            .where((j) => !j.start.isBefore(from))
            .take(3)
            .toList();
        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Binnenkort',
                  style: TextStyle(color: muted, fontSize: 12)),
              if (jobs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('Geen klussen gepland',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              for (final j in jobs)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => openJob(context, j.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(children: [
                      SizedBox(
                        width: 86,
                        child: Text('${dateShort(j.start)}\n${hm(j.start)}',
                            style: const TextStyle(color: muted, height: 1.3)),
                      ),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClientLabel(j, size: 12),
                              Text(j.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                            ]),
                      ),
                      const Icon(Icons.chevron_right, color: muted),
                    ]),
                  ),
                ),
            ]),
          ),
        );
      });
}

class _ClockInBlock extends StatefulWidget {
  const _ClockInBlock({super.key});

  @override
  State<_ClockInBlock> createState() => _ClockInBlockState();
}

class _ClockInBlockState extends State<_ClockInBlock> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = store.running;
    final primary = Theme.of(context).colorScheme.primary;
    if (r == null) {
      final jobs = store
          .jobsOn(DateTime.now())
          .where((j) => !store.isPersonal(j))
          .toList();
      return _Tile(
        icon: Icons.play_circle_outline,
        title: 'Inklokken',
        subtitle: switch (jobs) {
          [] => 'Zonder klus',
          [final j] => j.title,
          _ => 'Kies uit ${jobs.length} klussen',
        },
        color: primary.withValues(alpha: 0.16),
        onTap: () async {
          if (await clockInFlow(context) && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Ingeklokt om ${hm(DateTime.now())}')));
          }
        },
      );
    }
    return _Tile(
      icon: Icons.stop_circle_outlined,
      title: 'Uitklokken · ${duration(r.worked)}',
      subtitle:
          'Sinds ${hm(r.start)}${r.jobTitle.isEmpty ? '' : ' · ${r.jobTitle}'}',
      color: const Color(0xFFE24B4A).withValues(alpha: 0.18),
      onTap: () async {
        if (await confirm(
            context, 'Uitklokken?', 'Je hebt ${duration(r.worked)} gewerkt.',
            ok: 'Uitklokken')) {
          await store.clockOut();
        }
      },
    );
  }
}

/// Notitie op het dashboard; checklist-items zijn hier direct af te vinken.
class _NoteBlock extends StatelessWidget {
  final String? noteId;
  const _NoteBlock({required this.noteId});

  @override
  Widget build(BuildContext context) {
    final n = noteId == null ? null : store.note(noteId!);
    if (n == null || n.trashed != null) {
      return const _Missing('Notitie bestaat niet meer');
    }
    if (n.space == 'private' && store.hasPin && !privateUnlocked) {
      return Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            if (await unlockPrivate(context)) store.refresh();
          },
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Row(children: [
              Icon(Icons.lock_outline, color: muted),
              SizedBox(width: 8),
              Expanded(child: Text('Vergrendelde notitie · tik om te openen')),
            ]),
          ),
        ),
      );
    }
    final lines = n.content != null ? linesOf(n.content) : <NoteLine>[];
    // Afgevinkte hoofditems (met sub-items) verbergen; afgevinkte
    // sub-items onder een open hoofditem blijven zichtbaar.
    final open = <(int, NoteLine)>[];
    var checked = 0;
    for (var i = 0; i < lines.length;) {
      if (lines[i].isChecked && lines[i].indent == 0) {
        final end = groupEnd(lines, i);
        checked += end - i;
        i = end;
      } else {
        open.add((i, lines[i]));
        i++;
      }
    }
    final plainLines =
        n.content == null ? openPlainLines(n.text).$1.take(10).toList() : null;

    Future<void> toggle(int index, bool value) async {
      final c = n.content;
      if (c == null) return;
      n.content = setLineChecked(c, index, value);
      n.text = deltaToPlain(n.content);
      await store.saveNote(n);
    }

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => editNote(context, note: n),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(n.title.trim().isEmpty ? 'Notitie' : n.title.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 15)),
              ),
              if (n.pinned)
                Icon(Icons.push_pin,
                    size: 14, color: Theme.of(context).colorScheme.primary),
            ]),
            const SizedBox(height: 4),
            if (plainLines != null)
              for (final l in plainLines)
                Text(l, maxLines: 3, overflow: TextOverflow.ellipsis)
            else
              for (final (i, l) in open.take(12))
                l.isCheckItem
                    ? InkWell(
                        onTap: () => toggle(i, !l.isChecked),
                        child: Padding(
                          padding: EdgeInsets.only(
                              left: 22.0 * l.indent, top: 2, bottom: 2),
                          child: Row(children: [
                            Icon(
                                l.isChecked
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                size: 20,
                                color: muted),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(l.plain,
                                    style: l.isChecked
                                        ? const TextStyle(
                                            color: muted,
                                            decoration:
                                                TextDecoration.lineThrough)
                                        : null)),
                          ]),
                        ),
                      )
                    : l.plain.trim().isEmpty
                        ? const SizedBox(height: 6)
                        : Text('${l.list == 'bullet' ? '• ' : ''}${l.plain}',
                            maxLines: 3, overflow: TextOverflow.ellipsis),
            if (open.length > 12)
              const Text('…', style: TextStyle(color: muted)),
            if (checked > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    checked == 1
                        ? '+ 1 afgevinkt item'
                        : '+ $checked afgevinkte items',
                    style: const TextStyle(color: muted, fontSize: 12)),
              ),
          ]),
        ),
      ),
    );
  }
}

class _QuickNoteBlock extends StatelessWidget {
  const _QuickNoteBlock();

  @override
  Widget build(BuildContext context) {
    final space = Store.looseSpaces.contains(store.notesSpace)
        ? store.notesSpace
        : 'work';
    void go({bool checklist = false, bool photo = false}) async {
      if (space == 'private' && !await unlockPrivate(context)) return;
      if (!context.mounted) return;
      editNote(context, space: space, checklist: checklist, photo: photo);
    }

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: go,
        child: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Row(children: [
            const Expanded(
                child: Text('Notitie maken…',
                    style: TextStyle(color: muted, fontSize: 15))),
            Text(store.spaceName(space),
                style: TextStyle(color: spaceColor(space), fontSize: 12)),
            IconButton(
                tooltip: 'Nieuwe checklist',
                icon: const Icon(Icons.check_box_outlined),
                onPressed: () => go(checklist: true)),
            IconButton(
                tooltip: 'Nieuwe notitie met afbeelding',
                icon: const Icon(Icons.image_outlined),
                onPressed: () => go(photo: true)),
          ]),
        ),
      ),
    );
  }
}
