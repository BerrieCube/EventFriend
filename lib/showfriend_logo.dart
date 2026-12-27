/// Het logo van ShowFriend (lintletter S), zonder achtergrond.
library;

import 'package:flutter/material.dart';

/// Zelfde vormen en kleuren als `web_show/icons/icon.svg`. Getekend in plaats
/// van een plaatje, zodat het op elk scherm en formaat scherp is.
class ShowFriendLogo extends StatelessWidget {
  final double size;
  const ShowFriendLogo({super.key, this.size = 24});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // De letter beslaat in het bronbestand 104..416 bij 112..400.
    canvas.scale(size.width / 312);
    canvas.translate(-104, -100);
    Path shape(List<Offset> points) => Path()..addPolygon(points, true);
    final paint = Paint()..isAntiAlias = true;

    canvas.drawPath(
        shape(const [
          Offset(168, 112),
          Offset(400, 112),
          Offset(336, 176),
          Offset(104, 176),
        ]),
        paint..color = const Color(0xFFFFA08F));
    canvas.drawPath(
        shape(const [
          Offset(168, 112),
          Offset(416, 336),
          Offset(352, 400),
          Offset(104, 176),
        ]),
        paint..color = const Color(0xFF98301F));
    // Schaduw waar het lint omvouwt.
    canvas.drawPath(
        shape(const [
          Offset(294, 226),
          Offset(416, 336),
          Offset(352, 400),
          Offset(230, 290),
        ]),
        Paint()
          ..isAntiAlias = true
          ..shader = const LinearGradient(
            begin: Alignment.bottomRight,
            end: Alignment.topLeft,
            colors: [Color(0x992A0700), Color(0x002A0700)],
          ).createShader(
              Rect.fromPoints(const Offset(330, 290), const Offset(416, 336))));
    canvas.drawPath(
        shape(const [
          Offset(120, 400),
          Offset(184, 336),
          Offset(416, 336),
          Offset(352, 400),
        ]),
        paint..color = const Color(0xFFF0654F));
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}
