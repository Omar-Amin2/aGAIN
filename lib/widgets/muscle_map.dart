import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/muscle.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'figure_shapes.dart';
import '../l10n/l10n.dart';

/// How strongly the map marks a muscle. Two marks that differ in pattern,
/// not only in colour: solid and striped (and the legend and the label say
/// which is which).
enum MuscleShade {
  none,

  /// Striped: a secondary muscle, or some hard sets but fewer than the
  /// band's low end.
  light,

  /// Solid: a primary muscle, or a week in the band or above it.
  full,
}

/// The muscle map's colours in [AppPalette] terms, so tests can check them:
/// a mark is at least 3:1 on the body (WCAG 1.4.11 for graphics), and the
/// body's outline at least 3:1 on the card it sits on.
@immutable
class MuscleMapColors {
  const MuscleMapColors({required this.body, required this.outline, required this.mark});

  factory MuscleMapColors.of(AppPalette p) => MuscleMapColors(
        // A step off the card, opaque, so a mark's contrast on it is fixed.
        body: Color.alphaBlend(p.textPrimary.withValues(alpha: 0.06), p.cardSurface),
        outline: p.controlBorder,
        mark: p.accentLarge,
      );

  /// The figure's fill, and an unmarked muscle's.
  final Color body;

  /// The figure's edge (translucent, like every control's border).
  final Color outline;

  /// A marked muscle: solid, or as stripes.
  final Color mark;
}

/// A front and a back figure with each muscle shaded by [shades]
/// (hevy-reference §4.1's highlighted muscles, §4.3's body heat map): on
/// Trends by the week's hard sets, on an exercise's detail its primary
/// (solid) and secondary (striped) muscles. Drawn by a [CustomPainter]
/// from simple shapes, the same on every phone; it isn't an anatomy chart.
///
/// Colour is never the only cue: a mark is solid or striped, a
/// [MuscleMapLegend] says what each means, and [semanticLabel] lists the
/// muscles in words for a screen reader (the drawing itself is excluded).
class MuscleMap extends StatelessWidget {
  const MuscleMap({
    super.key,
    required this.shades,
    required this.semanticLabel,
    this.height = 180,
  });

  final Map<Muscle, MuscleShade> shades;

  /// The map in words: which muscles are marked, and how.
  final String semanticLabel;

  /// The figures' height; each is half as wide.
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final colors = MuscleMapColors.of(p);
    Widget figure(bool back) => Expanded(
          child: Column(
            children: [
              SizedBox(
                height: height,
                width: double.infinity,
                child: CustomPaint(
                  painter: MuscleMapPainter(back: back, shades: shades, colors: colors),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(back ? tr('Back') : tr('Front'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
            ],
          ),
        );
    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [figure(false), figure(true)],
        ),
      ),
    );
  }
}

/// The key under a [MuscleMap]: a swatch of each mark and what it means.
class MuscleMapLegend extends StatelessWidget {
  const MuscleMapLegend({super.key, required this.items});

  final List<(MuscleShade, String)> items;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final colors = MuscleMapColors.of(p);
    // The map's label already says it all to a screen reader.
    return ExcludeSemantics(
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: AppSpacing.lg,
        runSpacing: AppSpacing.xs,
        children: [
          for (final (shade, label) in items)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: CustomPaint(painter: _SwatchPainter(shade, colors)),
                ),
                const SizedBox(width: AppSpacing.xs),
                Flexible(child: Text(label, style: TextStyle(color: p.textSecondary, fontSize: 13))),
              ],
            ),
        ],
      ),
    );
  }
}

/// The figure's outline, front and back alike, in a 100 × 200 box of the
/// shapes the thumbnail pictogram is drawn with too ([FigureShape]).
const _silhouette = <FigureShape>[
  FigureOval(50, 12, 8.5, 10.5, mirrored: false),
  FigureBox(45, 19, 55, 31, 2, mirrored: false),
  FigureBox(31, 29, 69, 98, 9, mirrored: false),
  FigureBox(19, 33, 30, 70, 5.5),
  FigureBox(14, 69, 26.5, 103, 5),
  FigureOval(19.5, 109, 5, 6.5),
  FigureBox(33, 92, 67, 114, 7, mirrored: false),
  FigureBox(33, 106, 49.3, 154, 8),
  FigureBox(35, 152, 47.5, 188, 6),
  FigureOval(41, 193, 6.5, 4),
];

const _front = <(Muscle, FigureShape)>[
  (Muscle.neck, FigureBox(46.5, 22, 53.5, 30, 2, mirrored: false)),
  (Muscle.traps, FigurePoly([(45.5, 27), (45.5, 33), (34, 34), (38, 30)])),
  (Muscle.shoulders, FigureOval(28.5, 38, 6.5, 7)),
  (Muscle.chest, FigureBox(35, 34, 49.4, 51, 6)),
  (Muscle.biceps, FigureOval(24.5, 53, 4.6, 11)),
  (Muscle.forearms, FigureOval(20, 86, 5, 13.5)),
  (Muscle.abdominals, FigureBox(42, 54, 58, 92, 5, mirrored: false)),
  (Muscle.abdominals, FigurePoly([(35.5, 56), (41, 58), (41, 88), (37, 84)])),
  (Muscle.quadriceps, FigureOval(39.8, 130, 6.2, 19)),
  (Muscle.adductors, FigurePoly([(46.4, 110), (49.2, 110), (49.2, 140), (46.4, 132)])),
  (Muscle.abductors, FigureOval(34.5, 104, 2.6, 7)),
  (Muscle.calves, FigureOval(41, 170, 4.8, 13.5)),
];

const _back = <(Muscle, FigureShape)>[
  (Muscle.neck, FigureBox(46.5, 22, 53.5, 30, 2, mirrored: false)),
  (
    Muscle.traps,
    FigurePoly([
      (50, 24), (44, 27), (34, 34), (40, 38), (46, 48), (50, 52), //
      (54, 48), (60, 38), (66, 34), (56, 27),
    ], mirrored: false)
  ),
  (Muscle.shoulders, FigureOval(28.5, 38, 6.5, 7)),
  (Muscle.triceps, FigureOval(24.5, 53, 4.6, 11)),
  (Muscle.forearms, FigureOval(20, 86, 5, 13.5)),
  (Muscle.lats, FigurePoly([(36, 42), (43, 47), (46.5, 62), (44, 80), (37, 72), (34, 56)])),
  (Muscle.middleBack, FigurePoly([(47, 52), (50, 54), (53, 52), (53.5, 72), (46.5, 72)], mirrored: false)),
  (Muscle.lowerBack, FigureBox(43, 76, 57, 94, 5, mirrored: false)),
  (Muscle.glutes, FigureOval(42.5, 106, 7.5, 8.5)),
  (Muscle.abductors, FigureOval(34, 99, 2.4, 5.5)),
  (Muscle.hamstrings, FigureOval(41, 133, 6.5, 17)),
  (Muscle.adductors, FigurePoly([(47.9, 118), (49.2, 118), (49.2, 142), (47.9, 138)])),
  (Muscle.calves, FigureOval(41, 167, 5.6, 13)),
];

/// The muscles each view draws.
Set<Muscle> muscleMapMuscles({required bool back}) => {for (final (m, _) in back ? _back : _front) m};

/// Paints one figure, the front or the [back], with [shades].
class MuscleMapPainter extends CustomPainter {
  const MuscleMapPainter({required this.back, required this.shades, required this.colors});

  final bool back;
  final Map<Muscle, MuscleShade> shades;
  final MuscleMapColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 100, size.height / 200);
    final frame = FigureFrame(Offset((size.width - 100 * scale) / 2, (size.height - 200 * scale) / 2), scale);
    Iterable<Path> paths(FigureShape s) => s.paths(frame);

    final body = Path();
    for (final s in _silhouette) {
      for (final p in paths(s)) {
        body.addPath(p, Offset.zero);
      }
    }
    // Overlapping parts would cut holes with the default even-odd rule.
    body.fillType = PathFillType.nonZero;
    canvas.drawPath(body, Paint()..color = colors.body);
    canvas.drawPath(
      body,
      Paint()
        ..color = colors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    final seam = Paint()
      ..color = colors.outline.withValues(alpha: colors.outline.a * 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final (muscle, shape) in back ? _back : _front) {
      final shade = shades[muscle] ?? MuscleShade.none;
      for (final p in paths(shape)) {
        _fill(canvas, p, shade, colors, stripe: 4 * scale / 1.6);
        canvas.drawPath(p, seam);
      }
    }
  }

  @override
  bool shouldRepaint(MuscleMapPainter old) =>
      old.back != back || old.colors != colors || !_sameShades(old.shades, shades);

  static bool _sameShades(Map<Muscle, MuscleShade> a, Map<Muscle, MuscleShade> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

/// Fills [path] for [shade]: nothing, stripes [stripe] apart, or solid.
void _fill(Canvas canvas, Path path, MuscleShade shade, MuscleMapColors colors, {required double stripe}) {
  switch (shade) {
    case MuscleShade.none:
      return;
    case MuscleShade.full:
      canvas.drawPath(path, Paint()..color = colors.mark);
    case MuscleShade.light:
      final bounds = path.getBounds();
      final gap = math.max(3.0, stripe);
      final line = Paint()
        ..color = colors.mark
        ..strokeWidth = math.max(1.2, gap * 0.4);
      canvas.save();
      canvas.clipPath(path);
      // Diagonal stripes, bottom left to top right.
      for (var x = bounds.left - bounds.height; x < bounds.right; x += gap) {
        canvas.drawLine(Offset(x, bounds.bottom), Offset(x + bounds.height, bounds.top), line);
      }
      canvas.restore();
      canvas.drawPath(
        path,
        Paint()
          ..color = colors.mark
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
  }
}

class _SwatchPainter extends CustomPainter {
  const _SwatchPainter(this.shade, this.colors);
  final MuscleShade shade;
  final MuscleMapColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)));
    canvas.drawPath(box, Paint()..color = colors.body);
    _fill(canvas, box, shade, colors, stripe: 4);
    canvas.drawPath(
      box,
      Paint()
        ..color = colors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_SwatchPainter old) => old.shade != shade || old.colors != colors;
}

/// The marks of a lifter's week (Trends): solid from [fullFrom] hard sets
/// (the band's low end), striped below it, none at 0. Every muscle of a
/// bucket takes the bucket's mark.
Map<Muscle, MuscleShade> shadesForSets(Map<MuscleBucket, double> sets, {required double fullFrom}) => {
      for (final MapEntry(key: bucket, value: n) in sets.entries)
        if (n > 0)
          for (final m in bucket.members) m: n >= fullFrom ? MuscleShade.full : MuscleShade.light,
    };

/// The marks of an exercise: its primary muscles solid, its secondary ones
/// striped.
Map<Muscle, MuscleShade> shadesForExercise(List<Muscle> primary, List<Muscle> secondary) => {
      for (final m in secondary) m: MuscleShade.light,
      for (final m in primary) m: MuscleShade.full,
    };
