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

void main() {
  test('the advanced programs are real starter programs, and only they are marked', () {
    final ids = {for (final t in StarterPrograms.all) t.id};
    expect(ids, containsAll(EarlyAccess.advancedPrograms));
    expect(EarlyAccess.advancedPrograms, hasLength(3));
  });

  test("body weight, waist and an InBody scan's own kinds stay free; every other measurement is Pro", () {
    expect(EarlyAccess.isProMeasurement(MeasurementKind.weight), isFalse);
    expect(EarlyAccess.isProMeasurement(MeasurementKind.waist), isFalse);
    for (final k in MeasurementKind.values.where((k) => !EarlyAccess.freeMeasurements.contains(k))) {
      // Typed in, a scan's kinds are free (owner, 18 Oct); reading a sheet is Pro.
      expect(EarlyAccess.isProMeasurement(k), !k.scanOnly, reason: k.name);
    }
  });

  testWidgets('the program picker marks PHUL, 5/3/1 and GZCLP', (tester) async {
    await pumpApp(tester, size: const Size(400, 4000));
    unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.programs));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramPickerScreen), findsOneWidget);
    expect(find.byType(EarlyAccessBadge), findsNWidgets(3));
  });
}
