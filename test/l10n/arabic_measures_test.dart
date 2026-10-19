// Arabic on Measures, its sheet, its snackbar and Compare (P8 l10n), with a
// lifter's weigh-ins and a waist: the history header, the change line, the
// "Last:" hint, the saved snackbar and Compare's "apart" are translated, and
// so are the words only a screen reader hears (the row's Delete action, the
// chart's count, a photo's "same day" and "file missing").
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photo_compare_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/measurement_sheet.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';

/// A progress photo taken at [at], with a file the app can find.
Future<String> _photo(WidgetTester tester, AppHarness app, DateTime at) async {
  final source = File(p.join(app.documents.path, 'picked_${at.millisecondsSinceEpoch}.jpg'))
    ..writeAsBytesSync([0xFF, 0xD8, 0xFF]);
  final added = await app.progressPhotos.add([source.path], takenAt: at);
  await tester.pumpAndSettle();
  return added.single.id;
}

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  testWidgets('Measures, the log sheet, its snackbar and Compare show Arabic with data', (tester) async {
    final semantics = tester.ensureSemantics();
    await FakeClock().run(() async {
      final app = await pumpApp(tester, prefs: {SettingsController.languageKey: AppLanguage.arabic.name});
      final now = FakeClock.defaultStart;
      await app.body.add(kind: MeasurementKind.weight, value: 82.4, measuredAt: now.subtract(const Duration(days: 9)));
      await app.body.add(kind: MeasurementKind.weight, value: 81.1, measuredAt: now.subtract(const Duration(days: 1)));
      await app.body.add(kind: MeasurementKind.waist, value: 86, measuredAt: now.subtract(const Duration(days: 1)));
      final older = await _photo(tester, app, now.subtract(const Duration(days: 40)));
      final newer = await _photo(tester, app, now);
      expect(L10n.isArabic, isTrue);

      final report = <String, List<String>>{};
      void look(String screen) {
        final english = englishOnScreen(tester);
        if (english.isNotEmpty) report[screen] = english;
      }

      final nav = Navigator.of(tester.element(find.byType(MainShell)));
      unawaited(nav.pushNamed(AppRoutes.body));
      await tester.pumpAndSettle();
      look('Measures');
      // Under the InBody card (owner, 19 Oct).
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text(tr('{0} history', [MeasurementKind.weight.label])), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -4000), warnIfMissed: false);
      await tester.pumpAndSettle();
      look('Measures (end)');

      // Only a screen reader hears these.
      final delete = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: tr('Delete entry')));
      expect(
          find.semantics.byPredicate((n) => n.getSemanticsData().customSemanticsActionIds?.contains(delete) ?? false),
          findsWidgets,
          reason: "the row's Delete action, in Arabic");
      expect(find.bySemanticsLabel(RegExp(plural(2, 'entry'))), findsOneWidget, reason: "the chart's count");

      // The sheet: the empty field's hint, then the snackbar after Save.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000), warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text(tr('Last: {0}', ['81.1'])), findsOneWidget);
      look('Log measurement');
      expect(find.bySemanticsLabel(RegExp(tr(', the same day'))), findsNothing,
          reason: 'the picker is not open yet');
      await tester.tap(find.text(tr('Add photo')));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(tr(', the same day'))), findsOneWidget);
      Navigator.of(tester.element(find.text(tr('Choose a progress photo')))).pop();
      await tester.pumpAndSettle();
      await tester.enterText(find.descendant(of: find.byType(MeasurementForm), matching: find.byType(TextField)).first, '80.5');
      await tester.tap(find.descendant(of: find.byType(MeasurementForm), matching: find.text(tr('Save'))));
      await tester.pumpAndSettle();
      expect(find.text(tr('{0} logged', [MeasurementKind.weight.label])), findsOneWidget);
      look('Measures, after Save');
      nav.pop();
      await tester.pumpAndSettle();

      // A photo whose file is gone says so to a screen reader.
      app.progressPhotos.fileOf(app.progressPhotos.find(older)!)!.deleteSync();
      unawaited(nav.pushNamed(AppRoutes.progressPhotos));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(tr(', file missing'))), findsOneWidget);
      look('Progress photos');
      nav.pop();
      await tester.pumpAndSettle();

      unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), newer, older));
      await tester.pumpAndSettle();
      expect(find.textContaining(tr('{0} apart', [plural(40, 'day')])), findsOneWidget);
      look('Compare');
      await tester.tap(find.text(CompareMode.slider.label));
      await tester.pumpAndSettle();
      look('Compare, slider');

      final lines = [
        for (final MapEntry(:key, :value) in report.entries) ...['## $key', ...value.map((t) => '  $t')],
      ];
      expect(lines, isEmpty, reason: 'English left on screen in Arabic:\n${lines.join('\n')}');
    });
    semantics.dispose();
  });
}
