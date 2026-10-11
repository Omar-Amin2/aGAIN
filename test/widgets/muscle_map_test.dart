// The muscle map (`lib/widgets/muscle_map.dart`): every one of the dataset's
// 17 muscles is drawn on the front or the back, a mark is solid or striped
// (never colour alone), a screen reader hears the muscles in words, and the
// marks and the outline keep 3:1 in every palette, dark and light (WCAG
// 1.4.11 for graphics).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';

import '../support/contrast.dart';

Future<void> _pump(WidgetTester tester, Widget child, {AppPalette p = AppPalettes.competition}) =>
    tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(p),
      home: Scaffold(body: Center(child: SizedBox(width: 320, child: child))),
    ));

void main() {
  test('every muscle is drawn on the front or the back', () {
    final drawn = {...muscleMapMuscles(back: false), ...muscleMapMuscles(back: true)};
    expect(drawn, Muscle.values.toSet());
    expect(muscleMapMuscles(back: false), containsAll([Muscle.chest, Muscle.quadriceps, Muscle.abdominals]));
    expect(muscleMapMuscles(back: true), containsAll([Muscle.lats, Muscle.hamstrings, Muscle.glutes]));
  });

  test('an exercise: primary solid, secondary striped', () {
    expect(shadesForExercise([Muscle.quadriceps], [Muscle.glutes, Muscle.quadriceps]), {
      Muscle.quadriceps: MuscleShade.full,
      Muscle.glutes: MuscleShade.light,
    });
  });

  test('a week: solid from the band\'s low end, striped below it, every muscle of a bucket', () {
    final shades = shadesForSets({
      MuscleBucket.back: 12,
      MuscleBucket.hips: 2,
      MuscleBucket.calves: 0,
      MuscleBucket.legsUnspecified: 9,
    }, fullFrom: 10);
    expect(shades, {
      Muscle.lats: MuscleShade.full,
      Muscle.middleBack: MuscleShade.full,
      Muscle.adductors: MuscleShade.light,
      Muscle.abductors: MuscleShade.light,
    });
  });

  testWidgets('one node to a screen reader, the muscles in words; the drawing itself isn\'t read', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
        tester,
        const MuscleMap(
          shades: {Muscle.chest: MuscleShade.full},
          semanticLabel: 'Muscles worked. Primary: Chest.',
        ));
    expect(find.semantics.byLabel('Muscles worked. Primary: Chest.'), findsOne);
    expect(find.semantics.byLabel('Front'), findsNothing);
    expect(find.semantics.byLabel('Back'), findsNothing);
    semantics.dispose();
  });

  testWidgets('a solid mark fills, a striped one draws lines and an edge, both in the mark colour',
      (tester) async {
    final colors = MuscleMapColors.of(AppPalettes.competition);
    Future<RenderObject> front(Map<Muscle, MuscleShade> shades) async {
      await _pump(tester, MuscleMap(shades: shades, semanticLabel: 'map'));
      return tester.renderObject(find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is MuscleMapPainter && !(w.painter! as MuscleMapPainter).back));
    }

    final mark = colors.mark.toARGB32();
    bool fill(Symbol method, List<dynamic> args) =>
        method == #drawPath &&
        (args[1] as Paint).color.toARGB32() == mark &&
        (args[1] as Paint).style == PaintingStyle.fill;
    bool stripe(Symbol method, List<dynamic> args) =>
        method == #drawLine && (args[2] as Paint).color.toARGB32() == mark;
    expect(await front({Muscle.chest: MuscleShade.full}), paints..something(fill));
    expect(await front({Muscle.chest: MuscleShade.full}), isNot(paints..something(stripe)));
    expect(await front({Muscle.chest: MuscleShade.light}), paints..something(stripe));
    expect(await front({Muscle.chest: MuscleShade.light}), isNot(paints..something(fill)));
    expect(await front(const {}), isNot(paints..something((m, a) => fill(m, a) || stripe(m, a))));
  });

  testWidgets('the legend says what each mark means', (tester) async {
    await _pump(tester, const MuscleMapLegend(items: [(MuscleShade.full, 'Primary'), (MuscleShade.light, 'Secondary')]));
    expect(find.text('Primary'), findsOneWidget);
    expect(find.text('Secondary'), findsOneWidget);
  });

  test('a repaint only when something drawn changed', () {
    final c = MuscleMapColors.of(AppPalettes.competition);
    final a = MuscleMapPainter(back: false, shades: const {Muscle.chest: MuscleShade.full}, colors: c);
    expect(a.shouldRepaint(MuscleMapPainter(back: false, shades: const {Muscle.chest: MuscleShade.full}, colors: c)),
        isFalse);
    expect(a.shouldRepaint(MuscleMapPainter(back: false, shades: const {Muscle.chest: MuscleShade.light}, colors: c)),
        isTrue);
    expect(a.shouldRepaint(MuscleMapPainter(back: true, shades: const {Muscle.chest: MuscleShade.full}, colors: c)),
        isTrue);
  });

  for (final p in [...AppPalettes.all, ...AppPalettes.chalk]) {
    group('${p.name} ${p.brightness.name}', () {
      final colors = MuscleMapColors.of(p);
      final card = surfaces(p)['card']!;

      test('a mark is at least 3:1 on the figure, the figure\'s edge 3:1 on the card', () {
        expect(colors.body.a, 1, reason: 'opaque, so the ratio is fixed');
        final mark = contrast(colors.mark, colors.body);
        expect(mark, greaterThanOrEqualTo(3), reason: 'mark on the figure: ${mark.toStringAsFixed(2)}:1');
        final edge = contrast(colors.outline, card);
        expect(edge, greaterThanOrEqualTo(3), reason: 'edge on the card: ${edge.toStringAsFixed(2)}:1');
        final edgeOnFigure = contrast(colors.outline, colors.body);
        expect(edgeOnFigure, greaterThanOrEqualTo(3), reason: 'an unmarked muscle\'s seam on the figure');
      });

      testWidgets('the labels read on the card', (tester) async {
        await _pump(
          tester,
          const Column(children: [
            MuscleMap(shades: {Muscle.chest: MuscleShade.full}, semanticLabel: 'map'),
            MuscleMapLegend(items: [(MuscleShade.full, 'Primary'), (MuscleShade.light, 'Secondary')]),
          ]),
          p: p,
        );
        for (final t in ['Front', 'Back', 'Primary', 'Secondary']) {
          expectReadableText(tester, find.text(t), p);
        }
      });
    });
  }
}
