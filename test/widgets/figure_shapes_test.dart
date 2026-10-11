// The merge of main into ux1: P8's muscle map and UX round 1's thumbnail
// pictogram draw one way. Both are built of the shared FigureShapes
// (ovals, rounded boxes, polygons and limbs, mirrored across the body),
// both read an exercise's muscles as the same 17 `Muscle`s, and the side the
// pictogram lights a muscle from is one the map draws it on. Trends' hard
// sets per muscle lead each muscle with its pictogram.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/figure_shapes.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';

/// [r] reflected across the body's middle (x = 50) in [frame].
Rect _mirror(Rect r, FigureFrame frame) {
  final middle = frame.at(50, 0).dx;
  return Rect.fromLTRB(2 * middle - r.right, r.top, 2 * middle - r.left, r.bottom);
}

void main() {
  group('the shared shapes', () {
    const frame = FigureFrame(Offset(10, 20), 2);

    test('a frame places units: origin plus scale per unit', () {
      expect(frame.at(0, 0), const Offset(10, 20));
      expect(frame.at(50, 100), const Offset(110, 220));
      expect(FigureFrame.units.at(12.5, 7), const Offset(12.5, 7));
    });

    test('each kind is drawn once, or mirrored on both sides of the body', () {
      const shapes = <FigureShape>[
        FigureOval(30, 40, 5, 8),
        FigureBox(20, 10, 35, 30, 3),
        FigurePoly([(30, 10), (40, 20), (32, 30)]),
        FigureLimb(30, 34, 27, 46, 7),
      ];
      for (final shape in shapes) {
        final [left, right] = shape.paths(frame).toList();
        final a = left.getBounds();
        final b = right.getBounds();
        expect(b.left, closeTo(_mirror(a, frame).left, 1e-6), reason: '$shape');
        expect(b.right, closeTo(_mirror(a, frame).right, 1e-6), reason: '$shape');
        expect((b.top, b.bottom), (a.top, a.bottom), reason: '$shape');
      }
      expect(const FigureOval(50, 10, 7, 7, mirrored: false).paths(frame), hasLength(1));
      expect(const FigureBox(40, 50, 60, 60, 2, mirrored: false).paths(frame).single.getBounds(),
          Rect.fromPoints(frame.at(40, 50), frame.at(60, 60)));
    });

    test('sizes scale with the frame: an oval, a box, a limb', () {
      expect(const FigureOval(50, 50, 5, 10, mirrored: false).paths(frame).single.getBounds().size,
          const Size(20, 40));
      expect(const FigureBox(0, 0, 10, 10, 2, mirrored: false).paths(frame).single.getBounds().size,
          const Size(20, 20));
      // A limb is its centre line; painting strokes it width × scale wide.
      expect(const FigureLimb(10, 10, 10, 30, 6, mirrored: false).paths(frame).single.getBounds(),
          Rect.fromLTRB(30, 40, 30, 80));
    });
  });

  group('the pictogram is built of them', () {
    test('every part of the lifter has shapes inside its 100 × 100 square', () {
      for (final part in PictogramPart.values) {
        final shapes = MusclePictogramPainter.shapesOf(part);
        expect(shapes, isNotEmpty, reason: '$part');
        for (final shape in shapes) {
          for (final path in shape.paths(FigureFrame.units)) {
            final r = path.getBounds();
            expect(r.left >= 0 && r.top >= 0 && r.right <= 100 && r.bottom <= 100, isTrue, reason: '$part $r');
          }
        }
      }
    });

    test('the body is symmetric: the head, hips, traps and lower back once on the middle, the rest on both sides',
        () {
      const once = {PictogramPart.head, PictogramPart.hips, PictogramPart.traps, PictogramPart.lowerBack};
      for (final part in PictogramPart.values) {
        for (final shape in MusclePictogramPainter.shapesOf(part)) {
          expect(shape.mirrored, !once.contains(part), reason: '$part');
          if (!shape.mirrored) {
            final r = shape.paths(FigureFrame.units).single.getBounds();
            expect(r.center.dx, closeTo(50, 0.01), reason: '$part on the middle');
          }
        }
      }
    });
  });

  group('one muscle vocabulary', () {
    test('the side the pictogram lights a muscle from is one the map draws it on', () {
      for (final m in Muscle.values) {
        final back = PictogramView.fromBehind(m);
        expect(muscleMapMuscles(back: back), contains(m), reason: '${m.label} from the ${back ? 'back' : 'front'}');
        expect(PictogramView.ofMuscles([m])!.back, back);
        expect(PictogramView.ofMuscles([m])!.parts, isNotEmpty, reason: '${m.label} lights a part');
      }
    });

    test("an exercise's muscles are read as the map and hard sets read them", () {
      Exercise e(List<String> primary) =>
          Exercise(id: 'x', name: 'X', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell',
              primaryMuscles: primary);
      // Case and spaces as stored by an import, and an unknown name, as
      // `primaryMuscleList` reads them.
      expect(PictogramView.of(e([' Hamstrings ', 'gluteus'])),
          const PictogramView(back: true, parts: {PictogramPart.thighs}));
      expect(PictogramView.of(e(['unknown'])), PictogramView.ofGroup(MuscleGroups.legs), reason: 'its group');
    });

    test("a hard-sets bucket's pictogram: its muscles, a coarse bucket's group, nothing for Other", () {
      for (final b in MuscleBucket.muscles) {
        if (b != MuscleBucket.hips) {
          expect(PictogramView.ofBucket(b), PictogramView.ofMuscles(b.members), reason: b.label);
        }
        expect(b.muscleGroup, isNotEmpty, reason: b.label);
      }
      // Hips from the front, where the map draws both its muscles: lit
      // from its first (the abductors, from behind) it was the Glutes row's.
      expect(PictogramView.ofBucket(MuscleBucket.hips),
          const PictogramView(back: false, parts: {PictogramPart.hips}));
      for (final m in MuscleBucket.hips.members) {
        expect(muscleMapMuscles(back: false), contains(m), reason: m.label);
      }
      expect(PictogramView.ofBucket(MuscleBucket.back),
          const PictogramView(back: true, parts: {PictogramPart.lats, PictogramPart.traps}));
      expect(PictogramView.ofBucket(MuscleBucket.legsUnspecified), PictogramView.ofGroup(MuscleGroups.legs));
      expect(PictogramView.ofBucket(MuscleBucket.armsUnspecified), PictogramView.ofGroup(MuscleGroups.arms));
      expect(PictogramView.ofBucket(MuscleBucket.other).parts, isEmpty);
      expect(MuscleBucket.quads.muscleGroup, MuscleGroups.legs);
      expect(MuscleBucket.trapsNeck.muscleGroup, MuscleGroups.back);
      expect(MuscleBucket.abs.muscleGroup, MuscleGroups.core);
    });

    test('each of the 14 muscle buckets has a figure of its own (the merge\'s review: Hips was Glutes\')', () {
      final views = <PictogramView, MuscleBucket>{};
      for (final b in MuscleBucket.muscles) {
        final view = PictogramView.ofBucket(b);
        expect(view.parts, isNotEmpty, reason: b.label);
        expect(views[view], isNull, reason: '${b.label} looks like ${views[view]?.label}');
        views[view] = b;
      }
      expect(views, hasLength(14));
    });
  });

  testWidgets("a muscle's own pictogram paints every bucket at 32 dp (Trends' size) in both themes, with no equipment",
      (tester) async {
    for (final palette in [AppPalettes.competition, AppPalettes.competitionChalk]) {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(palette),
        home: Scaffold(
          body: Wrap(children: [
            for (final b in MuscleBucket.values)
              MusclePictogram.muscles(view: PictogramView.ofBucket(b), group: b.muscleGroup, size: 32),
          ]),
        ),
      ));
      expect(tester.takeException(), isNull);
      final painters = [
        for (final w in tester.widgetList<CustomPaint>(find.byType(CustomPaint)))
          if (w.painter case final MusclePictogramPainter painter) painter,
      ];
      expect(painters, hasLength(MuscleBucket.values.length));
      expect(painters.every((p) => p.equipment == EquipmentHint.none), isTrue);
      expect(painters.first.highlight, MusclePictogram.highlightOf(palette, MuscleGroups.chest));
    }
  });
}
