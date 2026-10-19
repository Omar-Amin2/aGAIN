// Progress photo Compare (H21, ux.md §5.13): picking two in the grid,
// side by side and as a before/after slider, each with its date and the
// nearest weigh-in (or the one it was logged with), at large text and in
// every palette.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photo_compare_screen.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/progress_photo_image.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

/// A progress photo taken at [at], with a file the app can find.
Future<String> _photo(WidgetTester tester, AppHarness app, DateTime at) async {
  final source = File(p.join(app.documents.path, 'picked_${at.millisecondsSinceEpoch}.jpg'))
    ..writeAsBytesSync([0xFF, 0xD8, 0xFF]);
  final added = await app.progressPhotos.add([source.path], takenAt: at);
  await tester.pumpAndSettle();
  return added.single.id;
}

Future<void> _weigh(AppHarness app, double kg, DateTime at) =>
    app.body.add(kind: MeasurementKind.weight, value: kg, measuredAt: at);

Future<void> _openGrid(WidgetTester tester) async {
  unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.progressPhotos));
  await tester.pumpAndSettle();
  expect(find.byType(ProgressPhotosScreen), findsOneWidget);
}

Finder _tile(DateTime day) =>
    find.bySemanticsLabel(RegExp('^Progress photo, ${RegExp.escape(DateFormat.yMMMd().format(day))}'));

PrimaryButton _compareButton(WidgetTester tester) =>
    tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Compare'));

/// Three photos (Sep 1, Sep 20, Oct 1) and weigh-ins near the first and
/// the last; the middle one's nearest is Sep 15's.
Future<AppHarness> _withPhotos(WidgetTester tester, {Size size = phoneSize, Map<String, Object> prefs = const {}}) async {
  final app = await pumpApp(tester, size: size, prefs: prefs);
  await _photo(tester, app, DateTime(2026, 9, 1, 8));
  await _photo(tester, app, DateTime(2026, 9, 20, 8));
  await _photo(tester, app, DateTime(2026, 10, 1, 8));
  await _weigh(app, 84.2, DateTime(2026, 9, 1, 7));
  await _weigh(app, 83.0, DateTime(2026, 9, 15, 7));
  await _weigh(app, 82.4, DateTime(2026, 10, 2, 7));
  return app;
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => AppPlatform.debugIsIOS = null);

  testWidgets('no Compare with fewer than two photos', (tester) async {
    final app = await pumpApp(tester);
    await _openGrid(tester);
    expect(find.byTooltip('Compare photos'), findsNothing);
    await _photo(tester, app, DateTime(2026, 9, 1));
    expect(find.byTooltip('Compare photos'), findsNothing);
    await _photo(tester, app, DateTime(2026, 9, 2));
    expect(find.byTooltip('Compare photos'), findsOneWidget, reason: 'it follows the box');
  });

  testWidgets('pick two (a third replaces the first), then see them side by side with their '
      'weigh-ins, older first', (tester) async {
    final semantics = tester.ensureSemantics();
    await _withPhotos(tester);
    await _openGrid(tester);
    await tester.tap(find.byTooltip('Compare photos'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Pick 2 photos'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing, reason: 'no adding while picking');
    expect(_compareButton(tester).onPressed, isNull);

    await tester.tap(_tile(DateTime(2026, 10, 1)));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Pick 1 more'), findsOneWidget);
    expect(tester.getSemantics(_tile(DateTime(2026, 10, 1))), isSemantics(isSelected: true));
    await tester.tap(_tile(DateTime(2026, 9, 20)));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '2 photos picked'), findsOneWidget);
    // A third replaces the first picked.
    await tester.tap(_tile(DateTime(2026, 9, 1)));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(_tile(DateTime(2026, 10, 1))), isSemantics(isSelected: false));
    expect(_compareButton(tester).onPressed, isNotNull);

    await tester.tap(find.widgetWithText(PrimaryButton, 'Compare'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgressPhotoCompareScreen), findsOneWidget);
    // Sep 1 is before Sep 20, whatever order they were picked in.
    expect(tester.getTopLeft(find.text('Sep 1, 2026')).dx,
        lessThan(tester.getTopLeft(find.text('Sep 20, 2026')).dx));
    expect(find.text('84.2 kg'), findsOneWidget, reason: 'weighed the same morning');
    expect(find.text('83 kg · weighed Sep 15'), findsOneWidget, reason: 'the nearest');
    expect(find.text('19 days apart · −1.2 kg body weight'), findsOneWidget);
    expect(find.bySemanticsLabel('Before: progress photo, Sep 1, 2026'), findsOneWidget);
    expect(find.bySemanticsLabel('After: progress photo, Sep 20, 2026'), findsOneWidget);

    // Back on the grid, the pick is over.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Progress photos'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the slider: one frame, the line moved by the slider or a drag', (tester) async {
    final app = await _withPhotos(tester);
    final [newest, _, oldest] = _ids(app);
    unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), newest, oldest));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Slider'));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 0.5);
    expect(find.text('Before'), findsNWidgets(2), reason: 'on the picture and under it');
    expect(find.text('30 days apart · −1.8 kg body weight'), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 0);
    // A tap on the picture moves the line there.
    final frame = find.ancestor(of: find.text('After').first, matching: find.byType(GestureDetector)).first;
    final box = tester.getRect(frame);
    await tester.tapAt(Offset(box.left + box.width * 0.75, box.center.dy));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, closeTo(0.75, 0.02));

    await tester.tap(find.text('Side by side'));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets("the grid's header says Compare in words, and starts the pick", (tester) async {
    final app = await pumpApp(tester);
    await _photo(tester, app, DateTime(2026, 9, 1, 8));
    await _openGrid(tester);
    expect(find.widgetWithText(AdaptiveTextButton, 'Compare'), findsNothing, reason: 'one photo');
    await _photo(tester, app, DateTime(2026, 9, 20, 8));
    expect(find.text('2 photos · kept in the app, not in your gallery'), findsOneWidget, reason: 'its promise kept');
    await tester.tap(find.widgetWithText(AdaptiveTextButton, 'Compare'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Pick 2 photos'), findsOneWidget);
  });

  testWidgets("a photo's viewer compares it with one picked, from the grid and from Measures", (tester) async {
    final app = await _withPhotos(tester);
    final [_, _, oldest] = _ids(app);
    await _openGrid(tester);
    await tester.tap(_tile(DateTime(2026, 9, 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compare with another photo'));
    await tester.pumpAndSettle();
    expect(find.text('Compare with'), findsOneWidget);
    expect(find.descendant(of: find.byType(ProgressPhotoPicker), matching: find.bySemanticsLabel(RegExp('^Progress photo, '))),
        findsNWidgets(2),
        reason: 'the other two');
    await tester.tap(find.bySemanticsLabel('Progress photo, Oct 1, 2026'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgressPhotoCompareScreen), findsOneWidget);
    expect(find.text('11 days apart · −0.6 kg body weight'), findsOneWidget);

    // From a measurement's photo button: no grid under the viewer.
    final weighIn = app.body.latest(MeasurementKind.weight)!;
    await app.progressPhotos.linkMeasurement(weighIn.id, oldest);
    Navigator.of(tester.element(find.byType(MainShell, skipOffstage: false))).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.body));
    await tester.pumpAndSettle();
    // The history row's photo button, under the InBody card.
    await tester.scrollUntilVisible(find.byTooltip('Open the progress photo'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open the progress photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compare with another photo'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('^Progress photo, Sep 1, 2026')), findsNothing, reason: 'the one shown');
    await tester.tap(find.bySemanticsLabel(RegExp('^Progress photo, Sep 20, 2026')));
    await tester.pumpAndSettle();
    expect(find.byType(ProgressPhotoCompareScreen), findsOneWidget);
    expect(find.text('19 days apart · +0.6 kg body weight'), findsOneWidget, reason: 'its own linked weigh-in');
  });

  testWidgets("a photo's viewer has no Compare while it is the only one", (tester) async {
    final app = await pumpApp(tester);
    final only = await _photo(tester, app, DateTime(2026, 9, 1, 8));
    openProgressPhoto(tester.element(find.byType(MainShell)), only);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Compare with another photo'), findsNothing);
    await _photo(tester, app, DateTime(2026, 9, 2, 8));
    expect(find.byTooltip('Compare with another photo'), findsOneWidget, reason: 'it follows the box');
  });

  testWidgets('right to left (Arabic): the line, the tags and the slider mirror together', (tester) async {
    await L10n.init();
    addTearDown(L10n.reset);
    final app = await _withPhotos(tester, prefs: {SettingsController.languageKey: AppLanguage.arabic.name});
    final [newest, _, oldest] = _ids(app);
    unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), newest, oldest));
    await tester.pumpAndSettle();
    await tester.tap(find.text(CompareMode.slider.label));
    await tester.pumpAndSettle();
    final before = find.text(tr('Before')), after = find.text(tr('After'));
    // On the picture first, then the captions under the slider.
    double x(Finder f) => tester.getCenter(f).dx;
    expect(x(before.first), greaterThan(x(after.first)), reason: 'Before on the right, as side by side has it');
    expect(x(before.last), greaterThan(x(after.last)), reason: 'each tag over its caption');

    // A tap a quarter from the left is three quarters from the start.
    final frame = find.ancestor(of: after.first, matching: find.byType(GestureDetector)).first;
    final box = tester.getRect(frame);
    await tester.tapAt(Offset(box.left + box.width * 0.25, box.center.dy));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, closeTo(0.75, 0.02));
    // The slider's thumb grows to the left too: dragged left, all before.
    await tester.drag(find.byType(Slider), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 1);
  });

  testWidgets('a photo logged with a weigh-in shows that one, in lb when Settings says so',
      (tester) async {
    final app = await _withPhotos(tester);
    final ids = _ids(app);
    final middle = ids[1];
    final linked = await app.body.add(
        kind: MeasurementKind.weight, value: 90, measuredAt: DateTime(2026, 9, 25, 7));
    await app.progressPhotos.linkMeasurement(linked.id, middle);
    await app.settings.setUnit(WeightUnit.lb);
    unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), ids[2], middle));
    await tester.pumpAndSettle();
    expect(find.text('198.4 lb · weighed Sep 25'), findsOneWidget, reason: 'the linked one');
    expect(find.text('185.6 lb'), findsOneWidget);
  });

  testWidgets('without weigh-ins: the dates only', (tester) async {
    final app = await pumpApp(tester);
    final a = await _photo(tester, app, DateTime(2026, 9, 1));
    final b = await _photo(tester, app, DateTime(2026, 9, 1, 18));
    unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), a, b));
    await tester.pumpAndSettle();
    expect(find.text('No weigh-in'), findsNWidgets(2));
    expect(find.text('Taken the same day'), findsOneWidget);
  });

  testWidgets('days apart are calendar days, across a daylight-saving change too', (tester) async {
    final app = await pumpApp(tester);
    // The US moves its clocks on Mar 8, Egypt on Apr 24, Europe on Mar 29.
    final a = await _photo(tester, app, DateTime(2026, 3, 1, 9));
    final b = await _photo(tester, app, DateTime(2026, 4, 30, 8));
    unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), b, a));
    await tester.pumpAndSettle();
    expect(find.text('60 days apart'), findsOneWidget);
  });

  testWidgets('Back while picking ends the pick, not the screen', (tester) async {
    await _withPhotos(tester);
    await _openGrid(tester);
    await tester.tap(find.byTooltip('Compare photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stop comparing'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Progress photos'), findsOneWidget);

    await tester.tap(find.byTooltip('Compare photos'));
    await tester.pumpAndSettle();
    final popped = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(popped, isTrue);
    expect(find.byType(ProgressPhotosScreen), findsOneWidget, reason: 'still here');
    expect(find.widgetWithText(AppBar, 'Progress photos'), findsOneWidget);
  });

  testWidgets('the grid in pick mode and the compare meet the tap-target and label guidelines',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _withPhotos(tester);
    await _openGrid(tester);
    await tester.tap(find.byTooltip('Compare photos'));
    await tester.pumpAndSettle();
    await tester.tap(_tile(DateTime(2026, 9, 1)));
    await tester.tap(_tile(DateTime(2026, 10, 1)));
    await tester.pumpAndSettle();
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    await tester.tap(find.widgetWithText(PrimaryButton, 'Compare'));
    await tester.pumpAndSettle();
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    semantics.dispose();
  });

  group('large text (200%) on a 360 × 640 phone', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('${platform.name}: the pick and both views', (tester) async {
        AppPlatform.debugIsIOS = platform == TargetPlatform.iOS;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _withPhotos(tester, size: const Size(360, 640));
        await _openGrid(tester);
        await tester.tap(find.byTooltip('Compare photos'));
        await tester.pumpAndSettle();
        await tester.tap(_tile(DateTime(2026, 9, 1)));
        await tester.tap(_tile(DateTime(2026, 9, 20)));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(PrimaryButton, 'Compare').hitTestable(), findsOneWidget);
        await tester.tap(find.widgetWithText(PrimaryButton, 'Compare'));
        await tester.pumpAndSettle();
        for (final mode in ['Slider', 'Side by side']) {
          for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
            if (!list.mounted || list.position.axis != Axis.vertical) continue;
            list.position.jumpTo(list.position.maxScrollExtent);
            await tester.pumpAndSettle();
            list.position.jumpTo(0);
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text(mode));
          await tester.pumpAndSettle();
        }
        // A RenderFlex overflow anywhere would have failed the test by now.
      });
    }
  });

  group('text contrast (4.5:1) in every palette', () {
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name})', (tester) async {
        final app = await _withPhotos(tester, prefs: {
          'settings.theme': palette.id,
          SettingsController.themeModeKey: palette.brightness.name,
        });
        final ids = _ids(app);
        unawaited(openPhotoCompare(tester.element(find.byType(MainShell)), ids[2], ids[1]));
        await tester.pumpAndSettle();
        for (final text in [
          find.text('19 days apart · −1.2 kg body weight'),
          find.text('Before'),
          find.text('Sep 1, 2026'),
          find.text('84.2 kg'),
          find.text('83 kg · weighed Sep 15'),
        ]) {
          expectReadableText(tester, text, palette);
        }
      });
    }
  });
}

/// The photos' ids, newest first.
List<String> _ids(AppHarness app) => [for (final ph in app.progressPhotos.photos) ph.id];
