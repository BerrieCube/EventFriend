/// Laat een lijst vanzelf meescrollen tijdens het verslepen (Draggable en
/// LongPressDraggable doen dat niet uit zichzelf).
///
/// Zet [DragAutoScroll] om de lijst en roep in `onDragStarted` van het
/// gesleepte onderdeel [DragAutoScroll.start] aan. Stoppen gaat vanzelf bij
/// loslaten of annuleren.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

class DragAutoScroll extends StatefulWidget {
  final Widget child;
  const DragAutoScroll({super.key, required this.child});

  /// [context]: van iets in de lijst.
  static void start(BuildContext context) => context
      .findAncestorStateOfType<_DragAutoScrollState>()
      ?._start(Scrollable.of(context, axis: Axis.vertical));

  /// Waar de vinger of muis nu is tijdens het slepen, op het hele scherm.
  static Offset? pointer(BuildContext context) =>
      context.findAncestorStateOfType<_DragAutoScrollState>()?._last?.position;

  @override
  State<DragAutoScroll> createState() => _DragAutoScrollState();
}

class _DragAutoScrollState extends State<DragAutoScroll>
    with SingleTickerProviderStateMixin {
  /// Hoogte van de zone aan de boven- en onderrand.
  static const _zone = 80.0;

  /// Pixels per seconde: aan het begin van de zone en op de rand zelf.
  static const _slow = 60.0, _fast = 1400.0;

  late final Ticker _ticker = createTicker(_tick);
  Duration _before = Duration.zero;

  /// Aangeraakte plekken. Het slepen volgt de laatst neergezette vinger.
  final _down = <int, PointerEvent>{};
  PointerEvent? _last;
  Offset _from = Offset.zero;
  ScrollableState? _list;

  /// Pas scrollen als er echt gesleept wordt: alleen inhouden (selecteren)
  /// vlak bij de rand mag de lijst niet laten bewegen.
  bool _moved = false;
  bool _refreshing = false;

  void _start(ScrollableState list) {
    if (_down.isEmpty) return;
    _list = list;
    _last = _down.values.last;
    _from = _last!.position;
    _moved = false;
  }


  void _onMove(PointerMoveEvent e) {
    if (_down.containsKey(e.pointer)) _down[e.pointer] = e;
    if (e.pointer != _last?.pointer) return;
    _last = e;
    _moved = _moved || (e.position - _from).distance > kTouchSlop;
    if (_speed() != 0 && !_ticker.isActive) {
      _before = Duration.zero;
      _ticker.start();
    }
  }

  void _onEnd(PointerEvent e) {
    _down.remove(e.pointer);
    if (e.pointer != _last?.pointer) return;
    _list = null;
    _ticker.stop();
    // Het doel hoort pas hierna dat er is losgelaten en vraagt dan nog waar.
    scheduleMicrotask(() {
      if (_last?.pointer == e.pointer) _last = null;
    });
  }

  /// Negatief = omhoog, 0 = niet scrollen. De zone ligt in het zichtbare deel
  /// van de lijst, dus binnen vaste balken. Voorbij de rand (over zo'n balk)
  /// gaat het op volle snelheid door; ernaast, bijvoorbeeld boven een
  /// zijmenu, staat de lijst stil.
  double _speed() {
    final list = _list, at = _last?.position;
    if (list == null || at == null || !_moved || !list.mounted) return 0;
    final box = list.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return 0;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (at.dx < rect.left || at.dx > rect.right) return 0;
    final zone = min(_zone, rect.height / 4);
    double v(double depth) =>
        _slow + (_fast - _slow) * pow(min(depth / zone, 1), 2);
    final up = rect.top + zone - at.dy, down = at.dy - (rect.bottom - zone);
    if (up > 0) return -v(up);
    if (down > 0) return v(down);
    return 0;
  }

  void _tick(Duration now) {
    final speed = _speed();
    if (speed == 0) return _ticker.stop();
    // Een haperend beeld mag geen sprong geven.
    final dt = min((now - _before).inMicroseconds / 1e6, 0.05);
    _before = now;
    final position = _list!.position;
    final to = (position.pixels + speed * dt)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    // Aan het einde blijven kijken: de lijst kan nog iets langer worden als er
    // onderaan een plek openschuift.
    if (to != position.pixels) position.jumpTo(to);
  }

  /// Flutter zoekt alleen bij een beweging op waar je boven hangt. Schuift de
  /// lijst onder een stilstaande vinger door, dan zou het onderdeel op de oude
  /// plek landen. Een beweging van nul pixels werkt dat bij.
  bool _onScroll(ScrollNotification n) {
    if (_last != null && n is ScrollUpdateNotification && !_refreshing) {
      _refreshing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshing = false;
        final e = _last;
        if (!mounted || e == null) return;
        GestureBinding.instance.handlePointerEvent(PointerMoveEvent(
            viewId: e.viewId,
            timeStamp: e.timeStamp,
            pointer: e.pointer,
            kind: e.kind,
            device: e.device,
            position: e.position,
            buttons: e.buttons,
            synthesized: true));
      });
    }
    return false;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  // De Listener blijft de aanraking volgen, ook als het gesleepte onderdeel
  // zelf uit beeld scrolt en verdwijnt.
  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (e) => _down[e.pointer] = e,
        onPointerMove: _onMove,
        onPointerUp: _onEnd,
        onPointerCancel: _onEnd,
        child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll, child: widget.child),
      );
}
