import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import 'app_palette.dart';
import '../l10n/l10n.dart';

/// Background treatments, all drawn from surfaces found in a gym. Chosen in
/// Settings and carried in the theme so screens never pick one themselves.
enum BackdropStyle {
  plain('Plain', 'Matte graphite, nothing else.'),
  rubber('Rubber floor', 'Flecked gym flooring with tile seams.'),
  diamondPlate('Tread plate', 'Raised steel pattern from platforms and ramps.'),
  plateStamp('Plate face', 'A giant bumper plate pressed into the wall.'),
  concrete('Concrete', 'Garage-gym slab with a saw-cut joint.');

  const BackdropStyle(this._label, this._description);
  final String _label;
  String get label => tr(_label);
  final String _description;
  String get description => tr(_description);

  /// The free backgrounds (owner, 14 Oct): the default and plain. The
  /// others launched free and are Pro once it goes on sale (`EarlyAccess`).
  static const free = {plateStamp, plain};

  bool get isPro => !free.contains(this);

  /// The style to show for the chosen one: a Pro one only with [hasPro],
  /// else the default; the choice itself is kept for when Pro comes back.
  BackdropStyle forPro({required bool hasPro}) => isPro && !hasPro ? plateStamp : this;

  static BackdropStyle byName(String? name) => BackdropStyle.values
      .firstWhere((s) => s.name == name, orElse: () => BackdropStyle.plateStamp);
}

@immutable
class AppBackdrop extends ThemeExtension<AppBackdrop> {
  const AppBackdrop(this.style);
  final BackdropStyle style;

  @override
  AppBackdrop copyWith({BackdropStyle? style}) => AppBackdrop(style ?? this.style);

  @override
  AppBackdrop lerp(AppBackdrop? other, double t) =>
      t < 0.5 ? this : (other ?? this);
}

/// Paints the selected backdrop over the palette's base color.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child, this.style});

  final Widget child;

  /// Overrides the theme's style (used for previews in Settings).
  final BackdropStyle? style;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = style ??
        Theme.of(context).extension<AppBackdrop>()?.style ??
        BackdropStyle.plateStamp;
    return ColoredBox(
      color: p.base,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (s != BackdropStyle.plain)
            RepaintBoundary(
              child: CustomPaint(painter: _painterFor(s, p)),
            ),
          child,
        ],
      ),
    );
  }

  static CustomPainter _painterFor(BackdropStyle s, AppPalette p) => switch (s) {
        BackdropStyle.plain => _NoopPainter(),
        BackdropStyle.rubber => _RubberPainter(p.texture),
        BackdropStyle.diamondPlate => _TreadPlatePainter(p.texture),
        BackdropStyle.plateStamp => _PlateFacePainter(p.texture),
        BackdropStyle.concrete => _ConcretePainter(p.texture),
      };
}

class _NoopPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {}
  @override
  bool shouldRepaint(_NoopPainter old) => false;
}

Paint _dot(Color c, double w) => Paint()
  ..color = c
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round;

/// Gym rubber flooring: EPDM flecks (a few in plate colors) and offset seams.
class _RubberPainter extends CustomPainter {
  _RubberPainter(this.fleck);
  final Color fleck;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(1114);
    final light = <Offset>[], dark = <Offset>[], big = <Offset>[];
    final colored = <Color, List<Offset>>{
      PlateColors.red: [],
      PlateColors.blue: [],
      PlateColors.yellow: [],
      PlateColors.green: [],
    };
    final count = (size.width * size.height / 70).round();
    for (var i = 0; i < count; i++) {
      final o = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      final r = rnd.nextDouble();
      if (r < 0.012) {
        colored.values.elementAt(rnd.nextInt(4)).add(o);
      } else if (r < 0.10) {
        big.add(o);
      } else if (r < 0.45) {
        dark.add(o);
      } else {
        light.add(o);
      }
    }
    canvas.drawPoints(PointMode.points, dark, _dot(const Color(0x33000000), 1.6));
    canvas.drawPoints(PointMode.points, light, _dot(fleck, 1.3));
    canvas.drawPoints(PointMode.points, big, _dot(fleck.withValues(alpha: fleck.a * 1.6), 2.2));
    colored.forEach((c, pts) =>
        canvas.drawPoints(PointMode.points, pts, _dot(c.withValues(alpha: 0.45), 2.0)));

    // Seams offset so none runs down the middle of the layout.
    final tile = size.width * 0.62;
    final groove = Paint()
      ..color = const Color(0x2A000000)
      ..strokeWidth = 1.2;
    final edge = Paint()
      ..color = fleck.withValues(alpha: fleck.a * 0.5)
      ..strokeWidth = 1;
    void vLine(double x) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), groove);
      canvas.drawLine(Offset(x + 1.2, 0), Offset(x + 1.2, size.height), edge);
    }

    for (var x = size.width * 0.81; x < size.width; x += tile) {
      vLine(x);
    }
    for (var x = size.width * 0.81 - tile; x > 0; x -= tile) {
      vLine(x);
    }
    for (var y = tile * 0.7; y < size.height; y += tile) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), groove);
      canvas.drawLine(Offset(0, y + 1.2), Offset(size.width, y + 1.2), edge);
    }
  }

  @override
  bool shouldRepaint(_RubberPainter old) => old.fleck != fleck;
}

/// Steel tread plate: raised lentils alternating direction on a grid, each
/// lit from the top-left.
class _TreadPlatePainter extends CustomPainter {
  _TreadPlatePainter(this.light);
  final Color light;

  static const _cell = 20.0;

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Paint()..color = const Color(0x26000000);
    final body = Paint()..color = light.withValues(alpha: light.a * 0.28);
    final highlight = Paint()
      ..color = light.withValues(alpha: light.a * 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    final lentil = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 11, height: 2.8),
      const Radius.circular(1.4),
    );
    var row = 0;
    for (var y = _cell / 2; y < size.height + _cell; y += _cell, row++) {
      var col = 0;
      for (var x = _cell / 2; x < size.width + _cell; x += _cell, col++) {
        final angle = ((row + col).isEven ? 1 : -1) * math.pi / 4;
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(angle);
        canvas.drawRRect(lentil.shift(const Offset(0.8, 1.2)), shadow);
        canvas.drawRRect(lentil, body);
        canvas.drawRRect(lentil.shift(const Offset(-0.3, -0.4)), highlight);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_TreadPlatePainter old) => old.light != light;
}

/// One huge bumper-plate face, embossed into the wall at the top right.
class _PlateFacePainter extends CustomPainter {
  _PlateFacePainter(this.light);
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.92, size.height * 0.2);
    final r = size.width * 0.78;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = light.withValues(alpha: light.a * 0.9);
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x38000000);

    // Embossed rings: dark groove with a lit edge just inside it.
    void emboss(double radius, double width) {
      canvas.drawCircle(c, radius, groove..strokeWidth = width + 1.5);
      canvas.drawCircle(c, radius - width * 0.6, ring..strokeWidth = width * 0.5);
    }

    // Rubber face fill, a touch lighter than the wall.
    canvas.drawCircle(c, r, Paint()..color = light.withValues(alpha: light.a * 0.35));
    emboss(r, 3);
    emboss(r * 0.93, 1.5);
    emboss(r * 0.36, 2.5);
    // Steel hub.
    canvas.drawCircle(c, r * 0.2, Paint()..color = light.withValues(alpha: light.a * 0.9));
    emboss(r * 0.2, 2);
    canvas.drawCircle(c, r * 0.09, Paint()..color = const Color(0x55000000));

    // Raised lettering around the lower-left of the rim.
    // Two runs of lettering on opposite sides of the rim, like a real plate.
    _arcText(canvas, c, r * 0.8, tr('20 KG'), 2.25, light, r * 0.13);
    _arcText(canvas, c, r * 0.8, tr('COMPETITION'), 4.35, light, r * 0.11);
  }

  void _arcText(Canvas canvas, Offset center, double radius, String text,
      double startAngle, Color color, double fontSize) {
    var angle = startAngle;
    for (final ch in text.characters) {
      final tp = TextPainter(
        text: TextSpan(
          text: ch,
          style: TextStyle(
            fontFamily: 'BigShoulders',
            fontWeight: FontWeight.w800,
            fontSize: fontSize,
            color: color.withValues(alpha: color.a * 1.4),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      canvas.translate(center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle));
      canvas.rotate(angle - math.pi / 2);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      angle -= (tp.width + fontSize * 0.1) / radius;
    }
  }

  @override
  bool shouldRepaint(_PlateFacePainter old) => old.light != light;
}

/// Poured concrete: soft mottling, aggregate specks, one saw-cut joint and a
/// hairline crack.
class _ConcretePainter extends CustomPainter {
  _ConcretePainter(this.light);
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(2026);
    final blur = const MaskFilter.blur(BlurStyle.normal, 40);
    for (var i = 0; i < 26; i++) {
      final lighter = rnd.nextBool();
      canvas.drawCircle(
        Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height),
        40 + rnd.nextDouble() * 110,
        Paint()
          ..maskFilter = blur
          ..color = lighter
              ? light.withValues(alpha: light.a * 0.6)
              : const Color(0x22000000),
      );
    }
    final specksDark = <Offset>[], specksLight = <Offset>[];
    final count = (size.width * size.height / 55).round();
    for (var i = 0; i < count; i++) {
      final o = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      (rnd.nextDouble() < 0.6 ? specksDark : specksLight).add(o);
    }
    canvas.drawPoints(PointMode.points, specksDark, _dot(const Color(0x2E000000), 1.4));
    canvas.drawPoints(PointMode.points, specksLight, _dot(light.withValues(alpha: light.a * 0.7), 1.1));

    // Saw-cut control joint.
    final y = size.height * 0.64;
    canvas.drawLine(Offset(0, y), Offset(size.width, y),
        Paint()
          ..color = const Color(0x4D000000)
          ..strokeWidth = 2);
    canvas.drawLine(Offset(0, y + 2), Offset(size.width, y + 2),
        Paint()
          ..color = light.withValues(alpha: light.a * 0.7)
          ..strokeWidth = 1);

    // Hairline crack wandering down from the top.
    final crack = Path()..moveTo(size.width * 0.18, 0);
    var p = Offset(size.width * 0.18, 0);
    while (p.dy < y) {
      p = p + Offset((rnd.nextDouble() - 0.45) * 26, 12 + rnd.nextDouble() * 22);
      crack.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      crack,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x40000000),
    );
  }

  @override
  bool shouldRepaint(_ConcretePainter old) => old.light != light;
}
