import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../models/exercise.dart';
import '../models/muscle.dart';
import '../theme/app_palette.dart';
import 'figure_shapes.dart';

/// The parts of the pictogram lifter: the same shapes as the Browse by
/// muscle art (`tool/art/muscle_art.py`, 100 × 100 units), so a thumbnail
/// and the grid draw one figure. They are [FigureShape]s, as the muscle
/// map's front and back are ([MusclePictogramPainter.shapesOf]).
enum PictogramPart {
  head,
  delts,
  upperArms,
  forearms,
  hands,
  thighs,
  calves,
  feet,
  pecs,
  abs,
  hips,
  traps,
  lats,
  lowerBack,
  glutes,
}

/// What a thumbnail without a picture highlights: the figure from the front
/// or the back, and the parts of it the exercise trains.
@immutable
class PictogramView {
  const PictogramView({required this.back, required this.parts});

  /// Seen from behind (back, hamstrings, triceps…).
  final bool back;
  final Set<PictogramPart> parts;

  /// Each of the 17 muscles (P8's [Muscle], the muscle map's), on the side
  /// it is lit from. The map draws each on that side too (tested).
  static const _front = {
    Muscle.abdominals: {PictogramPart.abs},
    Muscle.adductors: {PictogramPart.hips},
    Muscle.biceps: {PictogramPart.upperArms},
    Muscle.chest: {PictogramPart.pecs},
    Muscle.forearms: {PictogramPart.forearms},
    Muscle.quadriceps: {PictogramPart.thighs},
    Muscle.shoulders: {PictogramPart.delts},
  };
  static const _back = {
    Muscle.abductors: {PictogramPart.glutes},
    Muscle.calves: {PictogramPart.calves},
    Muscle.glutes: {PictogramPart.glutes},
    Muscle.hamstrings: {PictogramPart.thighs},
    Muscle.lats: {PictogramPart.lats},
    Muscle.lowerBack: {PictogramPart.lowerBack},
    Muscle.middleBack: {PictogramPart.traps, PictogramPart.lats},
    Muscle.neck: {PictogramPart.traps},
    Muscle.traps: {PictogramPart.traps},
    Muscle.triceps: {PictogramPart.upperArms},
  };

  /// Whether [m] is lit from behind.
  static bool fromBehind(Muscle m) => _back.containsKey(m);

  /// [muscles] on the side that shows the first of them; null for none.
  static PictogramView? ofMuscles(List<Muscle> muscles) {
    if (muscles.isEmpty) return null;
    final back = fromBehind(muscles.first);
    final side = back ? _back : _front;
    return PictogramView(back: back, parts: {for (final m in muscles) ...?side[m]});
  }

  /// [e]'s primary muscles (free-exercise-db names, read as the muscle map
  /// and hard sets read them: [ExerciseMuscles.primaryMuscleList]) on the
  /// side that shows the first of them; without any (a custom exercise), its
  /// muscle group.
  factory PictogramView.of(Exercise e) => ofMuscles(e.primaryMuscleList) ?? PictogramView.ofGroup(e.displayMuscle);

  /// A hard-sets bucket's muscles (Trends' sets per muscle); a coarse
  /// bucket's group, and nothing lit for Other. Each of the 14 muscle
  /// buckets has its own view (tested).
  ///
  /// Hips (abductors and adductors) is the front's hips: its first muscle,
  /// the abductors, is lit from behind as the glutes, which made its row's
  /// figure the Glutes row's (the merge's review). The map draws both of
  /// its muscles on the front too.
  factory PictogramView.ofBucket(MuscleBucket bucket) => switch (bucket) {
        MuscleBucket.hips => const PictogramView(back: false, parts: {PictogramPart.hips}),
        _ => ofMuscles(bucket.members) ??
            switch (bucket) {
              MuscleBucket.legsUnspecified => PictogramView.ofGroup(MuscleGroups.legs),
              MuscleBucket.armsUnspecified => PictogramView.ofGroup(MuscleGroups.arms),
              _ => const PictogramView(back: false, parts: {}),
            },
      };

  /// A muscle group's parts, for an exercise without muscles listed.
  factory PictogramView.ofGroup(String group) {
    return switch (group) {
      MuscleGroups.chest => const PictogramView(back: false, parts: {PictogramPart.pecs}),
      MuscleGroups.back => const PictogramView(
        back: true,
        parts: {PictogramPart.traps, PictogramPart.lats, PictogramPart.lowerBack},
      ),
      MuscleGroups.legs => const PictogramView(
        back: false,
        parts: {PictogramPart.hips, PictogramPart.thighs, PictogramPart.calves},
      ),
      MuscleGroups.shoulders => const PictogramView(back: false, parts: {PictogramPart.delts}),
      MuscleGroups.arms => const PictogramView(back: false, parts: {PictogramPart.upperArms, PictogramPart.forearms}),
      MuscleGroups.core => const PictogramView(back: false, parts: {PictogramPart.abs}),
      _ => const PictogramView(back: false, parts: {}),
    };
  }

  /// The parts of the figure drawn from this side.
  Set<PictogramPart> get body => back ? _backBody : _frontBody;

  static const _limbs = {
    PictogramPart.head,
    PictogramPart.delts,
    PictogramPart.upperArms,
    PictogramPart.forearms,
    PictogramPart.hands,
    PictogramPart.thighs,
    PictogramPart.calves,
    PictogramPart.feet,
  };
  static const _frontBody = {..._limbs, PictogramPart.pecs, PictogramPart.abs, PictogramPart.hips};
  static const _backBody = {
    ..._limbs,
    PictogramPart.traps,
    PictogramPart.lats,
    PictogramPart.lowerBack,
    PictogramPart.glutes,
  };

  @override
  bool operator ==(Object other) => other is PictogramView && other.back == back && setEquals(other.parts, parts);

  @override
  int get hashCode => Object.hash(back, Object.hashAllUnordered(parts));
}

/// The equipment the figure holds or stands by: the pictogram's hint at
/// what the exercise is done with.
enum EquipmentHint {
  none,
  barbell,
  ezBar,
  dumbbell,
  kettlebell,
  cable,
  machine,
  band,
  medicineBall,
  exerciseBall,
  foamRoller;

  /// The hint for an [Exercise.equipmentType] ([EquipmentTypes]); none for
  /// bodyweight and anything else.
  static EquipmentHint of(String equipmentType) => switch (equipmentType) {
    'Barbell' => barbell,
    'EZ bar' => ezBar,
    'Dumbbell' => dumbbell,
    'Kettlebell' => kettlebell,
    'Cable' => cable,
    'Machine' => machine,
    'Band' => band,
    'Medicine ball' => medicineBall,
    'Exercise ball' => exerciseBall,
    'Foam roller' => foamRoller,
    _ => none,
  };

  /// Stands behind the figure (a tower, a stack, a ball, a roller) rather
  /// than in its hands.
  bool get behind => switch (this) {
    cable || machine || exerciseBall || foamRoller => true,
    _ => false,
  };
}

/// An exercise's thumbnail when it has no picture: a small lifter with the
/// muscles it trains in their plate colour, holding its equipment. Drawn
/// by [MusclePictogramPainter], on its own opaque tile ([tileOf]) so the
/// contrast holds on any surface. Decorative: the thumbnail names the
/// exercise to a screen reader.
class MusclePictogram extends StatelessWidget {
  const MusclePictogram({super.key, required Exercise this.exercise, this.size = 48}) : _view = null, _group = null;

  /// The lifter with [view]'s muscles lit in [group]'s colour and no
  /// equipment: a muscle's own pictogram, as Trends' hard sets per muscle
  /// lead each row with (the merge of main into ux1).
  const MusclePictogram.muscles({super.key, required PictogramView view, required String group, this.size = 48})
    : exercise = null,
      _view = view,
      _group = group;

  /// The exercise drawn, with its equipment; null for [MusclePictogram.muscles].
  final Exercise? exercise;
  final double size;
  final PictogramView? _view;
  final String? _group;

  /// The tile it is drawn on: the theme's base on the dark palettes (a well
  /// the colours read on), near-white strong glass on chalk.
  static Color tileOf(AppPalette p) =>
      p.brightness == Brightness.dark ? p.base : Color.alphaBlend(p.glassFillStrong, p.base);

  /// The figure, faint, so the highlight is what reads. Opaque (blended on
  /// the tile), so where two of its shapes overlap it doesn't darken.
  static Color bodyOf(AppPalette p) =>
      Color.alphaBlend(p.textPrimary.withValues(alpha: p.brightness == Brightness.dark ? 0.2 : 0.16), tileOf(p));

  /// The equipment: tertiary ink, opaque on the tile too.
  static Color equipmentOf(AppPalette p) => Color.alphaBlend(p.textTertiary, tileOf(p));

  /// [group]'s plate colour, shaded where the plate itself is under 3:1
  /// on [tileOf] (`test/widgets/muscle_pictogram_test.dart` checks every
  /// palette): a lighter blue on the dark palettes; on chalk, gold for the
  /// yellow, a deeper green and steel greys for the white plate and core.
  static Color highlightOf(AppPalette p, String group) {
    if (p.brightness == Brightness.dark) {
      return switch (group) {
        MuscleGroups.back => _blueOnDark,
        _ => PlateColors.forMuscle(group),
      };
    }
    return switch (group) {
      MuscleGroups.chest => PlateColors.red,
      MuscleGroups.back => PlateColors.blue,
      MuscleGroups.legs => _goldOnChalk,
      MuscleGroups.shoulders => _greenOnChalk,
      MuscleGroups.arms => _steelOnChalk,
      _ => _coreOnChalk,
    };
  }

  static const _blueOnDark = Color(0xFF5B8FEA);
  static const _goldOnChalk = Color(0xFFA67C00);
  static const _greenOnChalk = Color(0xFF25914F);
  static const _steelOnChalk = Color(0xFF6B7178);
  static const _coreOnChalk = Color(0xFF767D84);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final e = exercise;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: MusclePictogramPainter(
          view: _view ?? PictogramView.of(e!),
          equipment: e == null ? EquipmentHint.none : EquipmentHint.of(e.displayEquipment),
          body: bodyOf(p),
          highlight: highlightOf(p, _group ?? e!.displayMuscle),
          ink: equipmentOf(p),
          tile: tileOf(p),
        ),
      ),
    );
  }
}

/// Paints the pictogram lifter in a square: [view]'s side with its parts
/// in [highlight], and the [equipment] in [ink].
class MusclePictogramPainter extends CustomPainter {
  const MusclePictogramPainter({
    required this.view,
    required this.equipment,
    required this.body,
    required this.highlight,
    required this.ink,
    required this.tile,
  });

  final PictogramView view;
  final EquipmentHint equipment;
  final Color body;
  final Color highlight;
  final Color ink;

  /// The tile it is drawn on (and the cut lines on a medicine ball).
  final Color tile;

  /// The figure fills this share of the square, centred.
  static const fill = 0.86;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final scale = side * fill / 100;
    // Strokes stay at least a device-independent pixel wide when small.
    double w(double units) => math.max(units, 1.0 / scale);
    // Its own tile, so it reads the same wherever it is shown (a photo that
    // failed to load falls back to it inside a glass tile).
    canvas.drawRect(Offset.zero & size, _fill(tile));
    canvas.save();
    canvas.translate((size.width - side * fill) / 2, (size.height - side * fill) / 2);
    canvas.scale(scale);
    if (equipment.behind) _equipment(canvas, w);
    for (final part in view.body) {
      _part(canvas, part, view.parts.contains(part) ? highlight : body);
    }
    if (!equipment.behind) _equipment(canvas, w);
    canvas.restore();
  }

  static Paint _fill(Color c) => Paint()
    ..color = c
    ..isAntiAlias = true;

  static Paint _stroke(Color c, double width) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  /// Draws a shape and then its mirror image across the body (x → 100 − x).
  static void _both(void Function(bool mirrored) draw) {
    draw(false);
    draw(true);
  }

  static double _x(double x, bool mirrored) => mirrored ? 100 - x : x;

  /// [part]'s shapes, in the pictogram's 100 × 100 units: the shared
  /// [FigureShape]s the muscle map is drawn with too.
  static List<FigureShape> shapesOf(PictogramPart part) => switch (part) {
    PictogramPart.head => const [FigureOval(50, 10.5, 7, 7, mirrored: false)],
    PictogramPart.delts => const [FigureOval(34.6, 27.2, 6.2, 5.8)],
    PictogramPart.upperArms => const [FigureLimb(30.2, 34.5, 27.6, 46.5, 7.4)],
    PictogramPart.forearms => const [FigureLimb(26.9, 51.2, 24.6, 62.8, 6.2)],
    PictogramPart.hands => const [FigureOval(23.9, 67.6, 3.2, 3.2)],
    PictogramPart.thighs => const [FigureLimb(44.8, 68.6, 43.6, 80.6, 9.6)],
    PictogramPart.calves => const [FigureLimb(43.4, 85.6, 42.9, 94.2, 7)],
    PictogramPart.feet => const [FigureOval(41.6, 97.4, 4.2, 1.9)],
    PictogramPart.pecs => const [FigureBox(38.6, 21.4, 49.3, 33.8, 3.6)],
    PictogramPart.abs => const [
      FigureBox(40.8, 35.4, 49.3, 41.6, 1.8),
      FigureBox(40.8, 43.0, 49.3, 49.2, 1.8),
      FigureBox(40.8, 50.6, 49.3, 56.8, 1.8),
    ],
    PictogramPart.hips => const [
      FigurePoly([(40.6, 58.4), (59.4, 58.4), (57.2, 64.6), (42.8, 64.6)], mirrored: false),
    ],
    PictogramPart.traps => const [
      FigurePoly([(44.2, 18.6), (55.8, 18.6), (61.2, 23.8), (50, 33.6), (38.8, 23.8)], mirrored: false),
    ],
    PictogramPart.lats => const [
      FigurePoly([(38.6, 27.8), (48.4, 37.8), (48.4, 47), (41.2, 44.2), (38.4, 34.4)]),
    ],
    PictogramPart.lowerBack => const [FigureBox(42.8, 49.6, 57.2, 56.6, 2.2, mirrored: false)],
    PictogramPart.glutes => const [FigureBox(40.6, 58.4, 49.6, 65.6, 3)],
  };

  void _part(Canvas canvas, PictogramPart part, Color c) {
    for (final shape in shapesOf(part)) {
      shape.paint(canvas, FigureFrame.units, c);
      // A round join softens a polygon's corners, like the other shapes.
      if (shape is FigurePoly) {
        for (final path in shape.paths(FigureFrame.units)) {
          canvas.drawPath(path, _stroke(c, 1.6));
        }
      }
    }
  }

  /// The hands are at (23.9, 67.6) and (76.1, 67.6).
  static const _handY = 67.6;

  void _equipment(Canvas canvas, double Function(double) w) {
    final fill = _fill(ink);
    void plates() => _both((m) {
      for (final (x, top, pw, ph) in const [(8.0, 59.0, 4.4, 17.2), (12.8, 62.0, 2.8, 11.2)]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(m ? 100 - x - pw : x, top, pw, ph), const Radius.circular(1.2)),
          fill,
        );
      }
    });
    switch (equipment) {
      case EquipmentHint.none:
        return;
      case EquipmentHint.barbell:
        canvas.drawLine(const Offset(6, _handY), const Offset(94, _handY), _stroke(ink, w(2.4)));
        plates();
      case EquipmentHint.ezBar:
        final bar = Path()
          ..addPolygon(const [
            Offset(6, _handY),
            Offset(33, _handY),
            Offset(38, 63.8),
            Offset(44, 70.6),
            Offset(50, 64.8),
            Offset(56, 70.6),
            Offset(62, 63.8),
            Offset(67, _handY),
            Offset(94, _handY),
          ], false);
        canvas.drawPath(bar, _stroke(ink, w(2.4)));
        plates();
      case EquipmentHint.dumbbell:
        _both((m) {
          final cx = _x(23.9, m);
          canvas.drawLine(Offset(cx - 6, _handY), Offset(cx + 6, _handY), _stroke(ink, w(2.2)));
          for (final dx in const [-9.0, 5.4]) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(Rect.fromLTWH(cx + dx, _handY - 5.4, 3.6, 10.8), const Radius.circular(1)),
              fill,
            );
          }
        });
      case EquipmentHint.kettlebell:
        final handle = Path()
          ..moveTo(72.2, 77)
          ..cubicTo(71.4, 67.4, 80.8, 67.4, 80, 77);
        canvas
          ..drawPath(handle, _stroke(ink, w(2.2)))
          ..drawOval(Rect.fromCenter(center: const Offset(76.1, 80.4), width: 12.4, height: 11.6), fill);
      case EquipmentHint.cable:
        final s = _stroke(ink, w(1.8));
        canvas
          ..drawLine(const Offset(93, 12), const Offset(93, 99), s)
          ..drawCircle(const Offset(93, 8.4), 3.4, s)
          ..drawLine(const Offset(91, 10.6), const Offset(76.1, _handY), _stroke(ink, w(1.3)));
      case EquipmentHint.machine:
        final s = _stroke(ink, w(1.3));
        canvas
          ..drawLine(const Offset(84, 50), const Offset(96, 50), _stroke(ink, w(2)))
          ..drawLine(const Offset(85, 50), const Offset(85, 99), s)
          ..drawLine(const Offset(95, 50), const Offset(95, 99), s);
        for (var i = 0; i < 6; i++) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(83.6, 72.4 + i * 4.6, 12.8, 3.6), const Radius.circular(0.8)),
            fill,
          );
        }
      case EquipmentHint.band:
        final band = Path()
          ..moveTo(23.9, 70.4)
          ..cubicTo(20, 104, 80, 104, 76.1, 70.4);
        canvas.drawPath(band, _stroke(ink, w(2.2)));
      case EquipmentHint.medicineBall:
        canvas
          ..drawCircle(const Offset(84, 89.4), 8.6, fill)
          ..drawArc(
            Rect.fromCircle(center: const Offset(84, 89.4), radius: 5.2),
            math.pi * 1.1,
            math.pi * 0.8,
            false,
            _stroke(tile, w(1.2)),
          );
      case EquipmentHint.exerciseBall:
        canvas.drawCircle(const Offset(80, 84.6), 14.2, _stroke(ink, w(2.2)));
      case EquipmentHint.foamRoller:
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(27, 92.4, 46, 7), const Radius.circular(3.5)),
          _stroke(ink, w(1.6)),
        );
    }
  }

  @override
  bool shouldRepaint(MusclePictogramPainter old) =>
      old.view != view ||
      old.equipment != equipment ||
      old.body != body ||
      old.highlight != highlight ||
      old.ink != ink ||
      old.tile != tile;
}
