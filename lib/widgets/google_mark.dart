import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The four-colour Google "G" for the "Continue with Google" button, drawn
/// in code so it stays sharp and needs no bundled asset. Google's branding
/// rules ask for the mark on Google sign-in buttons. Swap in the official
/// asset from Google's branding kit before a store launch
/// (docs/plan/manual-steps.md).
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key, this.size = 20});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: const CustomPaint(painter: _GoogleMarkPainter()),
    ),
  );
}

class _GoogleMarkPainter extends CustomPainter {
  const _GoogleMarkPainter();

  static const _blue = Color(0xFF4285F4);
  static const _green = Color(0xFF34A853);
  static const _yellow = Color(0xFFFBBC05);
  static const _red = Color(0xFFEA4335);

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final stroke = s * 0.2;
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: center, radius: (s - stroke) / 2);
    double rad(double deg) => deg * math.pi / 180;
    void arc(Color color, double from, double to) => canvas.drawArc(
      rect,
      rad(from),
      rad(to - from),
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );

    // Clockwise from three o'clock; the opening sits between -42° and 0°.
    arc(_blue, 0, 44);
    arc(_green, 44, 142);
    arc(_yellow, 142, 218);
    arc(_red, 218, 318);
    // The crossbar, from the centre to the outer edge.
    canvas.drawRect(
      Rect.fromLTRB(center.dx, center.dy - stroke / 2, center.dx + s / 2, center.dy + stroke / 2),
      Paint()..color = _blue,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
