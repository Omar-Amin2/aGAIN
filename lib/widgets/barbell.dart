import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../config/training_limits.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../l10n/l10n.dart';

/// A plate as loaded on one sleeve.
class Plate {
  const Plate(this.weight, this.color, this.heightFactor, this.thickness);

  /// In the unit it was computed in (kg or lb).
  final double weight;
  final Color color;

  /// Relative diameter (bumpers are full height, change plates smaller).
  final double heightFactor;

  /// Relative thickness on the sleeve.
  final double thickness;
}

/// How a total weight splits onto a standard bar.
class PlateLoad {
  const PlateLoad({
    required this.barWeight,
    required this.perSide,
    required this.unloadable,
  });

  final double barWeight;

  /// Heaviest first (closest to the collar).
  final List<Plate> perSide;

  /// Weight (total, both sides) that standard plates can't make up.
  final double unloadable;

  bool get isEmptyBar => perSide.isEmpty;
}

class PlateMath {
  PlateMath._();

  static const _kg = [
    Plate(25, PlateColors.red, 1, 1),
    Plate(20, PlateColors.blue, 1, 0.86),
    Plate(15, PlateColors.yellow, 1, 0.72),
    Plate(10, PlateColors.green, 1, 0.6),
    Plate(5, PlateColors.white, 0.68, 0.5),
    Plate(2.5, PlateColors.red, 0.5, 0.36),
    Plate(1.25, PlateColors.steel, 0.42, 0.3),
  ];

  static const _lb = [
    Plate(55, PlateColors.red, 1, 1),
    Plate(45, PlateColors.blue, 1, 0.86),
    Plate(35, PlateColors.yellow, 1, 0.72),
    Plate(25, PlateColors.green, 1, 0.6),
    Plate(10, PlateColors.white, 0.68, 0.5),
    Plate(5, PlateColors.rubber, 0.5, 0.36),
    Plate(2.5, PlateColors.steel, 0.42, 0.3),
  ];

  /// Greedy plate selection per side for a 20 kg / 45 lb bar
  /// ([TrainingLimits.barWeight]).
  static PlateLoad load(double totalKg, WeightUnit unit) {
    final total = unit.fromKg(totalKg);
    final bar = TrainingLimits.barWeight(unit);
    final plates = unit == WeightUnit.kg ? _kg : _lb;
    if (total <= bar) {
      return PlateLoad(barWeight: bar, perSide: const [], unloadable: 0);
    }
    var side = (total - bar) / 2;
    final out = <Plate>[];
    for (final p in plates) {
      while (side + 1e-6 >= p.weight) {
        out.add(p);
        side -= p.weight;
      }
    }
    return PlateLoad(
      barWeight: bar,
      perSide: out,
      unloadable: side < 1e-6 ? 0 : side * 2,
    );
  }
}

/// The load on one line, bar first: "20 + 2×25 + 2×2.5" for 75 kg. Each
/// count is the plates of that weight on the whole bar (half on each
/// side). [totalKg] below the bar reads "Lighter than the bar".
String plateSummary(double totalKg, WeightUnit unit) {
  final load = PlateMath.load(totalKg, unit);
  final bar = formatPlateWeight(load.barWeight);
  if (load.isEmptyBar) {
    return unit.fromKg(totalKg) < load.barWeight - 1e-6
        ? tr('Lighter than the {0} {1} bar', [bar, unit.label])
        : tr('Empty bar ({0} {1})', [bar, unit.label]);
  }
  final counts = <double, int>{};
  for (final p in load.perSide) {
    counts[p.weight] = (counts[p.weight] ?? 0) + 2;
  }
  return [
    bar,
    for (final c in counts.entries) '${c.value}×${formatPlateWeight(c.key)}',
    if (load.unloadable > 0) '${formatPlateWeight(load.unloadable)} micro',
  ].join(' + ');
}

/// The app's signature element: a weight drawn as a loaded barbell, with
/// the right competition plates on each sleeve.
class BarbellLoadout extends StatelessWidget {
  const BarbellLoadout({
    super.key,
    required this.weightKg,
    required this.unit,
    this.height = 64,
    this.showCaption = true,
  });

  final double weightKg;
  final WeightUnit unit;
  final double height;
  final bool showCaption;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final load = PlateMath.load(weightKg, unit);
    final perSide = load.perSide.fold<double>(0, (s, x) => s + x.weight);
    final caption = load.isEmptyBar
        ? tr('Empty bar ({0} {1})', [formatNumber(load.barWeight), unit.label])
        : tr('{0} {1} a side on a {2} {3} bar{4}', [formatPlateWeight(perSide), unit.label, formatNumber(load.barWeight), unit.label, load.unloadable > 0 ? tr(', plus {0} {1} in micro plates', [formatPlateWeight(load.unloadable), unit.label]) : '']);

    return Semantics(
      label: tr('Barbell: {0}', [caption]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: CustomPaint(painter: _BarbellPainter(load.perSide, p.base)),
          ),
          if (showCaption) ...[
            const SizedBox(height: 6),
            Text(caption,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textTertiary, fontSize: 12.5)),
          ],
        ],
      ),
    );
  }
}

class _BarbellPainter extends CustomPainter {
  _BarbellPainter(this.plates, this.base);

  final List<Plate> plates;
  final Color base;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final steel = Paint()..color = PlateColors.steel;
    final steelDark = Paint()..color = PlateColors.steel.withValues(alpha: 0.55);

    // Proportions (relative to width): shaft in the middle, collar, sleeve.
    final w = size.width;
    final collarInset = w * 0.30; // distance from center to inner collar
    final sleeveLen = w * 0.20;
    final shaftH = size.height * 0.07;
    final sleeveH = size.height * 0.16;

    // Shaft with knurl hint.
    final shaft = Rect.fromCenter(
        center: Offset(w / 2, cy), width: collarInset * 2, height: shaftH);
    canvas.drawRRect(
        RRect.fromRectAndRadius(shaft, Radius.circular(shaftH / 2)), steelDark);

    // Thickness scale so any stack fits on the sleeve.
    final totalThickness = plates.fold<double>(0, (s, x) => s + x.thickness);
    final unit = totalThickness == 0
        ? 0.0
        : ((sleeveLen * 0.92) / (totalThickness + plates.length * 0.12))
            .clamp(0.0, size.height * 0.34);

    for (final dir in [-1.0, 1.0]) {
      final collarX = w / 2 + dir * collarInset;
      // Collar.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset(collarX, cy), width: 5, height: sleeveH * 1.9),
          const Radius.circular(2),
        ),
        steel,
      );
      // Sleeve.
      final sleeveStart = collarX + dir * 2.5;
      final sleeve = Rect.fromLTRB(
        dir > 0 ? sleeveStart : sleeveStart - sleeveLen,
        cy - sleeveH / 2,
        dir > 0 ? sleeveStart + sleeveLen : sleeveStart,
        cy + sleeveH / 2,
      );
      canvas.drawRRect(
          RRect.fromRectAndRadius(sleeve, Radius.circular(sleeveH / 2)), steel);

      // Plates, heaviest against the collar.
      var x = sleeveStart + dir * 1.5;
      for (final plate in plates) {
        final t = plate.thickness * unit;
        final h = size.height * plate.heightFactor;
        final rect = Rect.fromLTWH(dir > 0 ? x : x - t, cy - h / 2, t, h);
        final r = RRect.fromRectAndRadius(rect, Radius.circular(t * 0.35));
        canvas.drawRRect(r, Paint()..color = plate.color);
        // Face edge so adjacent plates of the same color stay distinct.
        canvas.drawRRect(
          r,
          Paint()
            ..color = base.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        x += dir * (t + unit * 0.12);
      }
    }
  }

  @override
  bool shouldRepaint(_BarbellPainter old) =>
      !listEquals(old.plates, plates) || old.base != base;
}

/// A bumper plate seen face-on: used as the icon for empty states and
/// section markers instead of generic gradient circles.
class PlateGlyph extends StatelessWidget {
  const PlateGlyph({
    super.key,
    required this.color,
    this.size = 72,
    this.icon,
  });

  final Color color;
  final double size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final onPlate = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : p.base;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          boxShadow: const [
            BoxShadow(color: Color(0x40000000), blurRadius: 14, offset: Offset(0, 6)),
          ],
        ),
        child: Padding(
          padding: EdgeInsets.all(size * 0.12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: onPlate.withValues(alpha: 0.25), width: 1.5),
            ),
            child: Center(
              child: Container(
                width: size * 0.38,
                height: size * 0.38,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: PlateColors.steel,
                ),
                child: icon == null
                    ? null
                    : Icon(icon, size: size * 0.22, color: p.base),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Muscle group tag in its plate color.
class MuscleTag extends StatelessWidget {
  const MuscleTag(this.group, {super.key, this.label});
  final String group;

  /// What it reads instead of the group ("Hamstrings"), the dot still the
  /// group's colour.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.palette.muscle(group);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        // [group] is the stored English name, which picks the colour.
        Text(label ?? trMuscle(group),
            style: TextStyle(
                color: context.palette.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500)),
      ],
    );
  }
}

/// Loaded-bar hero sized to the width it gets.
class BarbellHero extends StatelessWidget {
  const BarbellHero({super.key, this.height = 88});
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: CustomPaint(
          painter: _BarbellPainter(
            PlateMath.load(140, WeightUnit.kg).perSide,
            context.palette.base,
          ),
        ),
      );
}

/// Numeric value set in the display face with a small unit beside it.
class BigNumber extends StatelessWidget {
  const BigNumber(this.value, {super.key, this.unit, this.size = 44, this.color});
  final String value;
  final String? unit;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(value, style: AppType.numeral(size, color: color ?? p.textPrimary)),
        if (unit != null) ...[
          const SizedBox(width: 4),
          Text(unit!,
              style: TextStyle(
                  fontFamily: AppType.display,
                  fontWeight: FontWeight.w700,
                  fontSize: size * 0.42,
                  color: p.textSecondary)),
        ],
      ],
    );
  }
}
