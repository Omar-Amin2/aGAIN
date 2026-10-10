// The pictogram an exercise's thumbnail shows without a picture: which side
// of the lifter and which muscles light up, the equipment hint for every
// equipment type, and its colours on every palette, dark and Chalk (the
// highlight and the equipment at 3:1 on its tile, the highlight apart from
// the figure).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';

import '../support/contrast.dart';

Exercise _exercise({
  String group = MuscleGroups.legs,
  String equipment = 'Barbell',
  List<String> primary = const [],
}) =>
    Exercise(
      id: 'x',
      name: 'X',
      muscleGroup: group,
      equipmentType: equipment,
      primaryMuscles: primary,
    );

void main() {
  group('which muscles light up', () {
    PictogramView view(List<String> primary, [String group = MuscleGroups.legs]) =>
        PictogramView.of(_exercise(group: group, primary: primary));

    test('the primary muscle, on the side that shows it', () {
      expect(view(['quadriceps']), const PictogramView(back: false, parts: {PictogramPart.thighs}));
      expect(view(['hamstrings']), const PictogramView(back: true, parts: {PictogramPart.thighs}));
      expect(view(['chest'], MuscleGroups.chest),
          const PictogramView(back: false, parts: {PictogramPart.pecs}));
      expect(view(['biceps'], MuscleGroups.arms).back, isFalse);
      expect(view(['triceps'], MuscleGroups.arms),
          const PictogramView(back: true, parts: {PictogramPart.upperArms}));
      expect(view(['lats'], MuscleGroups.back).parts, {PictogramPart.lats});
      expect(view(['middle back'], MuscleGroups.back).parts, {PictogramPart.traps, PictogramPart.lats});
      expect(view(['lower back'], MuscleGroups.back).parts, {PictogramPart.lowerBack});
      expect(view(['calves']).parts, {PictogramPart.calves});
      expect(view(['glutes']), const PictogramView(back: true, parts: {PictogramPart.glutes}));
      expect(view(['abdominals'], MuscleGroups.core).parts, {PictogramPart.abs});
      expect(view(['shoulders'], MuscleGroups.shoulders).parts, {PictogramPart.delts});
      expect(view(['Forearms'], MuscleGroups.arms).parts, {PictogramPart.forearms},
          reason: 'any case');
    });

    test('two primary muscles on the first one\'s side', () {
      expect(view(['quadriceps', 'hamstrings']).back, isFalse);
      expect(view(['quadriceps', 'hamstrings']).parts, {PictogramPart.thighs},
          reason: 'the thighs, seen from the front');
      expect(view(['glutes', 'hamstrings']).parts, {PictogramPart.glutes, PictogramPart.thighs});
    });

    test('a custom exercise with no muscles goes by its group', () {
      expect(view([], MuscleGroups.chest).parts, {PictogramPart.pecs});
      expect(view([], MuscleGroups.back),
          const PictogramView(back: true, parts: {PictogramPart.traps, PictogramPart.lats, PictogramPart.lowerBack}));
      expect(view([], MuscleGroups.legs).parts,
          {PictogramPart.hips, PictogramPart.thighs, PictogramPart.calves});
      expect(view([], MuscleGroups.shoulders).parts, {PictogramPart.delts});
      expect(view([], MuscleGroups.arms).parts, {PictogramPart.upperArms, PictogramPart.forearms});
      expect(view([], MuscleGroups.core).parts, {PictogramPart.abs});
      expect(view(['not a muscle'], 'Cardio').parts, isEmpty, reason: 'just the figure');
    });

    test('a lit part is always one the side draws', () {
      for (final m in [
        'abdominals', 'abductors', 'adductors', 'biceps', 'calves', 'chest', 'forearms', 'glutes',
        'hamstrings', 'lats', 'lower back', 'middle back', 'neck', 'quadriceps', 'shoulders',
        'traps', 'triceps', // every primary muscle in the library
      ]) {
        final v = view([m]);
        expect(v.parts, isNotEmpty, reason: m);
        expect(v.body.containsAll(v.parts), isTrue, reason: m);
      }
      for (final g in MuscleGroups.all) {
        final v = view([], g);
        expect(v.body.containsAll(v.parts), isTrue, reason: g);
      }
    });
  });

  test('every equipment type has its hint; bodyweight and other have none', () {
    final hints = {for (final t in EquipmentTypes.all) t: EquipmentHint.of(t)};
    expect(hints['Bodyweight'], EquipmentHint.none);
    expect(hints['Other'], EquipmentHint.none);
    final drawn = {...hints.values}..remove(EquipmentHint.none);
    expect(drawn, hasLength(EquipmentTypes.all.length - 2), reason: 'one hint each');
    expect(drawn, containsAll(EquipmentHint.values.where((h) => h != EquipmentHint.none)));
    expect(EquipmentHint.of('Smith machine'), EquipmentHint.none, reason: 'unknown');
    expect(EquipmentHint.machine.behind, isTrue);
    expect(EquipmentHint.barbell.behind, isFalse);
  });

  for (final p in [...AppPalettes.all, ...AppPalettes.chalk]) {
    test('${p.name} ${p.brightness.name}: the highlight and the equipment read at 3:1 on the tile', () {
      final tile = MusclePictogram.tileOf(p);
      expect(tile.a, 1, reason: 'opaque, so the contrast holds on any surface');
      final body = MusclePictogram.bodyOf(p);
      expect(body.a, 1, reason: 'overlapping shapes don\'t darken');
      final ink = contrast(MusclePictogram.equipmentOf(p), tile);
      expect(ink, greaterThanOrEqualTo(3), reason: 'equipment ${ink.toStringAsFixed(2)}:1');
      for (final g in [...MuscleGroups.all, 'Other']) {
        final c = MusclePictogram.highlightOf(p, g);
        final onTile = contrast(c, tile);
        expect(onTile, greaterThanOrEqualTo(3), reason: '$g on its tile: ${onTile.toStringAsFixed(2)}:1');
        final onBody = contrast(c, body);
        expect(onBody, greaterThanOrEqualTo(1.8),
            reason: '$g against the figure: ${onBody.toStringAsFixed(2)}:1');
      }
      // The figure shows, faintly, behind the highlight.
      expect(contrast(body, tile), inInclusiveRange(1.3, 2.5));
    });
  }

  testWidgets('it paints every side, muscle and hint at every size, in both themes', (tester) async {
    for (final palette in [AppPalettes.competition, AppPalettes.competitionChalk]) {
      for (final size in [32.0, 36.0, 44.0, 48.0]) {
        await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(palette),
          home: Scaffold(
            body: Wrap(children: [
              for (final t in EquipmentTypes.all)
                for (final g in MuscleGroups.all)
                  MusclePictogram(exercise: _exercise(group: g, equipment: t), size: size),
              MusclePictogram(exercise: _exercise(primary: ['hamstrings'], equipment: 'Machine'), size: size),
            ]),
          ),
        ));
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.byType(MusclePictogram).first), Size.square(size));
      }
    }
  });

  test('it repaints only when what it shows changes', () {
    MusclePictogramPainter painter({Color highlight = PlateColors.red, bool back = false}) =>
        MusclePictogramPainter(
          view: PictogramView(back: back, parts: const {PictogramPart.pecs}),
          equipment: EquipmentHint.barbell,
          body: Colors.grey,
          highlight: highlight,
          ink: Colors.white,
          tile: Colors.black,
        );
    expect(painter().shouldRepaint(painter()), isFalse);
    expect(painter().shouldRepaint(painter(highlight: PlateColors.blue)), isTrue);
    expect(painter().shouldRepaint(painter(back: true)), isTrue);
  });
}
