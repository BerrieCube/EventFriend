/// Punten in een afvinklijst verslepen aan het knopje ervoor.
///
/// De greep ligt als laag over de editor. Wat daarop begint, komt nooit bij de
/// editor aan: geen cursor, geen selectie en geen toetsenbord.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' show Line;

import '../checklist.dart';
import '../note_text.dart';
import 'common.dart';
import 'drag_scroll.dart';

/// Breedte van de greep, en van het vak met het vinkje ernaast.
const gripWidth = 40.0, checkWidth = 28.0;

/// Houdt bij waar de punten op het scherm staan.
class ChecklistRows {
  final _rows = <_ChecklistRowState>{};
}

/// Kop van een punt: het sleepicoon en het vinkje [check].
class ChecklistRow extends StatefulWidget {
  final ChecklistRows rows;
  final Line line;
  final Widget check;
  const ChecklistRow(
      {super.key, required this.rows, required this.line, required this.check});

  @override
  State<ChecklistRow> createState() => _ChecklistRowState();
}

class _ChecklistRowState extends State<ChecklistRow> {
  @override
  void initState() {
    super.initState();
    widget.rows._rows.add(this);
  }

  @override
  void dispose() {
    widget.rows._rows.remove(this);
    super.dispose();
  }

  RenderBox? get _head {
    final box = mounted ? context.findRenderObject() : null;
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// De hele regel op het scherm, met alle tekstregels.
  Rect? get rect {
    final line = _head?.parent;
    return line is RenderBox && line.hasSize
        ? line.localToGlobal(Offset.zero) & line.size
        : null;
  }

  /// De greep: alles links van het vinkje, over de volle hoogte.
  Rect? get grip {
    final head = _head, line = rect;
    if (head == null || line == null) return null;
    final check = head.localToGlobal(Offset(head.size.width - checkWidth, 0));
    return Rect.fromLTRB(line.left, line.top, check.dx, line.bottom);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: gripWidth + checkWidth,
        child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          const SizedBox(
              width: gripWidth,
              child: Icon(Icons.drag_indicator, size: 18, color: muted)),
          SizedBox(width: checkWidth, child: widget.check),
        ]),
      );
}

class ChecklistDrag extends StatefulWidget {
  final ChecklistRows rows;

  /// Achtergrond van de notitie, om het punt op zijn oude plek te verbleken.
  final Color background;
  final List<NoteLine> Function() lines;
  final int Function(Line line) indexOf;

  /// Punt [from] met zijn sub-items vóór regel [at] zetten.
  final void Function(int from, int at) onMove;
  final Widget child;
  const ChecklistDrag(
      {super.key,
      required this.rows,
      required this.background,
      required this.lines,
      required this.indexOf,
      required this.onMove,
      required this.child});

  @override
  State<ChecklistDrag> createState() => _ChecklistDragState();
}

class _ChecklistDragState extends State<ChecklistDrag> {
  /// Wint het altijd van scrollen en andere gebaren.
  final _claim = EagerGestureRecognizer();
  final _look = ValueNotifier<(Rect, double?)?>(null);
  final _at = ValueNotifier(Offset.zero);
  _ChecklistRowState? _held;
  int? _pointer;
  bool _moving = false;
  OverlayEntry? _label;

  _ChecklistRowState? _gripAt(Offset global) => widget.rows._rows
      .where((r) => r.grip?.contains(global) ?? false)
      .firstOrNull;

  void _onEvent(PointerEvent e) {
    if (e is PointerDownEvent) {
      if (_held != null) return;
      _claim.addPointer(e);
      if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) {
        return;
      }
      _held = _gripAt(e.position);
      _pointer = e.pointer;
      _at.value = e.position;
      HapticFeedback.selectionClick();
      _update();
    } else if (e.pointer != _pointer || _held == null) {
      return;
    } else if (e is PointerMoveEvent) {
      _at.value = e.position;
      if (!_moving) {
        _moving = true;
        DragAutoScroll.start(context);
        _showLabel();
      }
      _update();
    } else if (e is PointerUpEvent) {
      _at.value = e.position;
      final landing = _landing();
      _clear();
      if (landing != null) widget.onMove(landing.from, landing.at);
    } else if (e is PointerCancelEvent) {
      _clear();
    }
  }

  void _clear() {
    _held = null;
    _pointer = null;
    _moving = false;
    _look.value = null;
    _label?.remove();
    _label?.dispose();
    _label = null;
  }

  Map<int, Rect> _rects() => {
        for (final r in widget.rows._rows)
          if (r.rect case final rect?) widget.indexOf(r.widget.line): rect
      };

  /// Landingsplek voor de lijn én voor het loslaten, met de hoogte van de lijn.
  ({int from, int at, double y})? _landing() {
    final held = _held;
    if (held == null || !held.mounted || !_moving) return null;
    final rects = _rects(), y = _at.value.dy;
    if (rects.isEmpty) return null;
    double away(Rect r) =>
        y < r.top ? r.top - y : (y >= r.bottom ? y - r.bottom + .01 : 0);
    final over = rects.entries
        .reduce((a, b) => away(b.value) < away(a.value) ? b : a);
    final from = widget.indexOf(held.widget.line);
    final at = dropIndex(widget.lines(), from, over.key,
        below: y >= over.value.center.dy);
    if (at == null) return null;
    final line = rects[at - 1]?.bottom ?? rects[at]?.top;
    return line == null ? null : (from: from, at: at, y: line);
  }

  void _update() {
    final held = _held, box = context.findRenderObject();
    if (held == null || !held.mounted || box is! RenderBox) return _clear();
    final lines = widget.lines(), rects = _rects();
    final from = widget.indexOf(held.widget.line);
    if (from >= lines.length) return _clear();
    Rect? group;
    for (var i = from; i < groupEnd(lines, from); i++) {
      if (rects[i] case final r?) group = group?.expandToInclude(r) ?? r;
    }
    if (group == null) return _clear();
    final y = _landing()?.y;
    _look.value = (
      box.globalToLocal(group.topLeft) & group.size,
      y == null ? null : box.globalToLocal(Offset(0, y)).dy
    );
  }

  void _showLabel() {
    final text = _held!.widget.line.toPlainText().trim();
    final overlay = Overlay.of(context, rootOverlay: true);
    _label = OverlayEntry(
      builder: (c) => ValueListenableBuilder(
        valueListenable: _at,
        builder: (c, global, child) {
          final box = overlay.context.findRenderObject()! as RenderBox;
          final at = box.globalToLocal(global);
          return Positioned(left: at.dx + 14, top: at.dy - 18, child: child!);
        },
        child: IgnorePointer(
          child: Material(
            color: const Color(0xFF2E2F33),
            elevation: 4,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 240),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(text.isEmpty ? 'Leeg punt' : text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15)),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_label!);
  }

  @override
  void dispose() {
    _clear();
    _claim.dispose();
    _look.dispose();
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
        child: _GripLayer(
          isGrip: (p) => _gripAt(p) != null,
          onEvent: _onEvent,
          child: CustomPaint(
            foregroundPainter: _DropPainter(_look, widget.background,
                Theme.of(context).colorScheme.primary),
            child: widget.child,
          ),
        ),
      );
}

class _DropPainter extends CustomPainter {
  final ValueNotifier<(Rect, double?)?> look;
  final Color background, color;
  _DropPainter(this.look, this.background, this.color) : super(repaint: look);

  @override
  void paint(Canvas canvas, Size size) {
    final v = look.value;
    if (v == null) return;
    final (group, y) = v;
    canvas.drawRect(
        group, Paint()..color = background.withValues(alpha: 0.65));
    if (y == null) return;
    canvas.drawRRect(
        RRect.fromLTRBR(
            0, y - 1.5, size.width, y + 1.5, const Radius.circular(2)),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DropPainter old) =>
      old.background != background || old.color != color;
}

/// Houdt aanrakingen op de greep bij de editor weg; de rest gaat gewoon door.
class _GripLayer extends SingleChildRenderObjectWidget {
  final bool Function(Offset global) isGrip;
  final void Function(PointerEvent e) onEvent;
  const _GripLayer(
      {required this.isGrip, required this.onEvent, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGripLayer(isGrip, onEvent);

  @override
  void updateRenderObject(BuildContext context, _RenderGripLayer r) => r
    ..isGrip = isGrip
    ..onEvent = onEvent;
}

class _RenderGripLayer extends RenderProxyBox implements MouseTrackerAnnotation {
  bool Function(Offset global) isGrip;
  void Function(PointerEvent e) onEvent;
  _RenderGripLayer(this.isGrip, this.onEvent);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position) && isGrip(localToGlobal(position))) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    // Zelf niet meedoen: anders komt ook een tik op de tekst hier binnen.
    return hitTestChildren(result, position: position);
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) => onEvent(event);

  @override
  MouseCursor get cursor => SystemMouseCursors.grab;
  @override
  PointerEnterEventListener? get onEnter => null;
  @override
  PointerExitEventListener? get onExit => null;
  @override
  bool get validForMouseTracker => attached;
}
