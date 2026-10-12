// Every bottom sheet has a close (X) (owner feedback, UX round 1: "there
// should be an x to close any bottom sheet"): one sheet scaffold
// (showGlassSheet / GlassSheet) that every sheet goes through, with the X
// at the top trailing corner, read "Close", 48 dp, beside the grabber;
// drag-to-dismiss and the dimmed tap-to-close stay.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/measurement_sheet.dart';

import '../support/harness.dart';

const _p = AppPalettes.competition;

/// An app with one button that opens a sheet of [content]; returns what
/// the sheet completes with, once it does.
Future<List<String?>> _pump(
  WidgetTester tester, {
  Widget content = const Text('Sheet title'),
  TextDirection direction = TextDirection.ltr,
}) async {
  final results = <String?>[];
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(_p),
    // Over the navigator, so the sheet's route has it too.
    builder: (context, child) => Directionality(textDirection: direction, child: child!),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => results.add(await showGlassSheet<String>(context, builder: (_) => content)),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return results;
}

void main() {
  testWidgets('the X: 48 dp, "Close" to a screen reader, at the top trailing corner beside the grabber; '
      'a tap closes the sheet', (tester) async {
    final semantics = tester.ensureSemantics();
    final results = await _pump(tester);
    final close = find.byType(SheetCloseButton);
    expect(close, findsOneWidget);
    expect(tester.getSize(close), const Size(48, 48));
    expect(
      tester.getSemantics(find.byTooltip('Close')),
      isSemantics(tooltip: 'Close', isButton: true, hasTapAction: true, isEnabled: true, hasEnabledState: true,
          isFocusable: true, hasFocusAction: true),
    );
    final panel = tester.getRect(find.byType(BackdropFilter));
    final x = tester.getRect(close);
    expect(x.top - panel.top, lessThanOrEqualTo(2), reason: 'on the top edge');
    expect(panel.right - x.right, lessThanOrEqualTo(12), reason: 'at the trailing corner');
    // The grabber is still there, on the same line.
    final grabber = find.byWidgetPredicate((w) =>
        w is Container && w.constraints == const BoxConstraints.tightFor(width: 36, height: 4));
    expect(grabber, findsOneWidget);
    expect(tester.getCenter(grabber).dy, lessThan(x.bottom));
    // Content starts below the X's disc.
    expect(tester.getTopLeft(find.text('Sheet title')).dy, greaterThanOrEqualTo(x.top + 40));

    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.text('Sheet title'), findsNothing);
    expect(results, [null]);
    semantics.dispose();
  });

  testWidgets('a drag down still closes it, and so does a tap on the dimmed screen', (tester) async {
    final results = await _pump(tester);
    await tester.drag(find.text('Sheet title'), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('Sheet title'), findsNothing);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Sheet title'), findsNothing);
    expect(results, [null, null]);
  });

  testWidgets('a sheet that asks before closing still asks: the X goes through Back', (tester) async {
    var asked = 0;
    await _pump(
      tester,
      content: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) asked++;
        },
        child: const Text('Sheet title'),
      ),
    );
    await tester.tap(find.byType(SheetCloseButton));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('Sheet title'), findsOneWidget);
  });

  testWidgets('right to left, the X is at the top left', (tester) async {
    await _pump(tester, direction: TextDirection.rtl);
    final panel = tester.getRect(find.byType(BackdropFilter));
    expect(tester.getRect(find.byType(SheetCloseButton)).left - panel.left, lessThanOrEqualTo(12));
  });

  testWidgets('at 200% text on a 360 × 640 phone it fits, the X still 48 dp, beside a long title', (tester) async {
    tester.view.physicalSize = const Size(360, 640) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(
      tester,
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('A sheet title long enough to reach the X at large text'),
            for (var i = 0; i < 12; i++) Text('Row $i'),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(SheetCloseButton)), const Size(48, 48));
    final title = tester.getRect(find.textContaining('A sheet title'));
    expect(title.top, greaterThanOrEqualTo(tester.getRect(find.byType(SheetCloseButton)).bottom - 8),
        reason: 'the title starts under the X, at most its padding into it');
  });

  testWidgets('the X has a band of its own: a control at the end of the first row takes its own taps, '
      'its top edge too', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      content: Row(
        children: [
          const Expanded(child: Text('Sheet title')),
          IconButton(tooltip: 'Star', icon: const Icon(Icons.star_border_rounded), onPressed: () => taps++),
        ],
      ),
    );
    final x = tester.getRect(find.byType(SheetCloseButton));
    final star = tester.getRect(find.byTooltip('Star'));
    expect(star.top, greaterThanOrEqualTo(x.bottom), reason: 'the X ends where the content starts');
    expect(x.overlaps(star), isFalse);
    // Its top edge, under where the X's corner reaches.
    await tester.tapAt(Offset(star.right - 4, star.top + 1));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.text('Sheet title'), findsOneWidget, reason: 'the sheet stays open');
  });

  testWidgets("the app's sheets have it: a workout card's ⋮ menu and the set-type sheet", (tester) async {
    await pumpSession(tester);
    await tester.tap(find.byTooltip('Options for Back Squat'));
    await tester.pumpAndSettle();
    expect(find.text('Replace exercise'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Replace exercise'), findsNothing);

    await tester.tap(find.bySemanticsLabel(RegExp(r'^Set 1, normal\. Change set type$')).first);
    await tester.pumpAndSettle();
    expect(find.byType(SheetCloseButton), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(SheetCloseButton), findsNothing);
  });

  testWidgets("P8 part 2's sheets have it too (the merge of main into ux1): Log measurement and its photo "
      'picker', (tester) async {
    final app = await pumpApp(tester);
    final source = File('${app.documents.path}/picked.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF]);
    await app.progressPhotos.add([source.path], takenAt: DateTime.now());
    unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.body));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.byType(MeasurementForm), findsOneWidget);
    expect(find.byType(SheetCloseButton), findsOneWidget);

    await tester.tap(find.text('Add photo'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a progress photo'), findsOneWidget);
    expect(find.byType(SheetCloseButton), findsNWidgets(2), reason: 'the picker over the sheet, each with its X');
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    expect(find.text('Choose a progress photo'), findsNothing);
    expect(find.byType(MeasurementForm), findsOneWidget, reason: 'only the picker closed');

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(MeasurementForm), findsNothing);
    expect(app.body.measurements, isEmpty, reason: 'closed unsaved');
  });

  test('no bottom sheet goes around showGlassSheet', () {
    // No exception: on iOS the adaptive chooser is a glass sheet too, with
    // its X (UX round 1 review), not an action sheet with only Cancel.
    const allowed = {
      'lib/widgets/glass_sheet.dart': ['showModalBottomSheet'],
      // The workout's keypad (P8): a keyboard, closed by its own Hide key
      // (and a tap above it), not a sheet with an X; in the workout it
      // doesn't block the list (owner, 12 Oct), hence showBottomSheet.
      'lib/widgets/session/set_keypad.dart': ['showModalBottomSheet', 'showBottomSheet'],
    };
    final calls = RegExp(
        r'\b(showModalBottomSheet|showBottomSheet|showCupertinoModalPopup|showCupertinoSheet|DraggableScrollableSheet|BottomSheet)\s*(<[^>]*>)?\s*\(');
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      final code = file
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      for (final m in calls.allMatches(code)) {
        if (allowed[path]?.contains(m.group(1)) ?? false) continue;
        found.add('$path: ${m.group(1)}');
      }
    }
    expect(found, isEmpty, reason: 'every bottom sheet opens through showGlassSheet, which has the X');
  });
}
