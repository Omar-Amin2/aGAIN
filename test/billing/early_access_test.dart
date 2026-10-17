// The Pro features that launched free (EarlyAccess, owner 12 Oct): advanced
// programs, measurements beyond weight and waist, and progress photos stay
// free until Pro goes on sale; then a free lifter sees PRO and opens Pro from
// them, while whatever they made before stays theirs.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/widgets/measurement_sheet.dart';

import '../support/harness.dart';

NavigatorState _nav(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

/// The PHUL tile in the starter plans, scrolled into view.
Future<Finder> _phul(WidgetTester tester) async {
  final tile = find.text('PHUL');
  await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
  return tile;
}

void main() {
  test('the level switch and the picker recommend no Pro program to a free lifter on sale', () {
    final all = StarterPrograms.recommend(ExperienceLevel.advanced, 4, EquipmentAccess.gym);
    expect(all.first.id, 'adv_phul');
    final free = StarterPrograms.recommend(ExperienceLevel.advanced, 4, EquipmentAccess.gym,
        withPro: false);
    expect(free.map((t) => t.id), isNot(contains('adv_phul')));
    expect(free, isNotEmpty, reason: 'a free plan is always left to offer');
  });

  testWidgets('before Pro is on sale: PHUL is free for now, and choosing it chooses it',
      (tester) async {
    final app = await pumpApp(tester);
    expect(app.pro.earlyAccessUsable, isTrue);
    final picked = _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    final tile = await _phul(tester);
    expect(find.text('Free for now'), findsWidgets);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(await picked, isA<ProgramTemplate>().having((t) => t.id, 'id', 'adv_phul'));
  });

  testWidgets('on sale, a free lifter: PHUL shows PRO and opens Pro; onboarding leaves it out',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    expect(app.pro.salesOpen, isTrue);
    expect(app.pro.earlyAccessUsable, isFalse);
    _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    final tile = await _phul(tester);
    expect(find.text('Free for now'), findsNothing);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);

    _nav(tester).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    _nav(tester).pushNamed(AppRoutes.programs, arguments: {'onboarding': true});
    await tester.pumpAndSettle();
    expect(find.text('PHUL', skipOffstage: false), findsNothing);
    expect(find.text('Push Pull Legs', skipOffstage: false), findsOneWidget);
  });

  testWidgets('on sale, with lifetime: PHUL is theirs to choose', (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(app.pro.earlyAccessUsable, isTrue);
    final picked = _nav(tester).pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await tester.tap(await _phul(tester));
    await tester.pumpAndSettle();
    expect(await picked, isA<ProgramTemplate>());
  });

  testWidgets('on sale, a free lifter logs weight and waist; the other kinds open Pro',
      (tester) async {
    await pumpApp(tester, proOnSale: true);
    final context = tester.element(find.byType(Navigator).first);
    // Opened on a Pro kind, it starts on body weight instead.
    showMeasurementSheet(context, kind: MeasurementKind.chest);
    await tester.pumpAndSettle();
    expect(find.text('Body weight'), findsOneWidget);
    expect(find.text('Waist'), findsOneWidget);
    expect(find.text('Chest · Pro'), findsOneWidget);
    await tester.tap(find.text('Chest · Pro'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });

  testWidgets("on sale, a free lifter edits an entry in its own kind, Pro or not, but can't switch it to a Pro kind",
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    final context = tester.element(find.byType(Navigator).first);
    final chest = await app.body.add(kind: MeasurementKind.chest, value: 100, measuredAt: DateTime(2026, 9, 1));
    final weight = await app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime(2026, 9, 1));

    // A chest logged while it was free stays editable as chest.
    showMeasurementSheet(context, editing: chest);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Chest')).selected, isTrue);
    expect(find.text('Chest · Pro'), findsNothing);
    expect(find.text('Hips · Pro'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Waist'), findsOneWidget, reason: 'free');
    await tester.enterText(find.byType(TextField).first, '101');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(app.body.latest(MeasurementKind.chest)!.value, 101);

    // A body weight can't become a chest: that would log a Pro kind.
    showMeasurementSheet(context, editing: weight);
    await tester.pumpAndSettle();
    expect(find.text('Chest · Pro'), findsOneWidget);
    await tester.tap(find.text('Chest · Pro'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    expect(app.body.latest(MeasurementKind.weight)!.value, 80, reason: 'the entry as it was');
    expect(app.body.latest(MeasurementKind.chest)!.id, chest.id);
  });

  testWidgets('on sale, a free lifter\'s Add photos opens Pro', (tester) async {
    await pumpApp(tester, proOnSale: true);
    final context = tester.element(find.byType(Navigator).first);
    addProgressPhotos(context);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });
}
