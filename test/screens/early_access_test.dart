// Pro features built before Pro (owner, 12 Oct): the advanced programs,
// the measurements beyond body weight and waist, and progress photos are
// free until Pro goes on sale, and say so with "PRO · Free for now".
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  test('the advanced programs are real starter programs, and only they are marked', () {
    final ids = {for (final t in StarterPrograms.all) t.id};
    expect(ids, containsAll(EarlyAccess.advancedPrograms));
    expect(EarlyAccess.advancedPrograms, hasLength(3));
  });

  test('body weight and waist stay free; every other measurement is Pro', () {
    expect(EarlyAccess.isProMeasurement(MeasurementKind.weight), isFalse);
    expect(EarlyAccess.isProMeasurement(MeasurementKind.waist), isFalse);
    for (final k in MeasurementKind.values.where((k) => !EarlyAccess.freeMeasurements.contains(k))) {
      expect(EarlyAccess.isProMeasurement(k), isTrue, reason: k.name);
    }
  });

  testWidgets('the program picker marks PHUL, 5/3/1 and GZCLP', (tester) async {
    await pumpApp(tester, size: const Size(400, 4000));
    unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.programs));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramPickerScreen), findsOneWidget);
    expect(find.byType(EarlyAccessBadge), findsNWidgets(3));
  });

  testWidgets('the drawer marks Progress photos', (tester) async {
    await pumpApp(tester);
    await openDrawer(tester);
    final row = find.ancestor(of: find.text('Progress photos'), matching: find.byType(ListTile));
    expect(find.descendant(of: row, matching: find.byType(EarlyAccessBadge)), findsOneWidget);
  });
}
