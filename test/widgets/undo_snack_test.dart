// The one Undo every removal offers (owner feedback, UX round 1: "there
// should be an undo for removing anything"): showUndoSnack's 5 s snackbar,
// read by a screen reader and kept up for one, which either puts back what
// went or makes a hidden removal real once it closes; and UndoBanner, the
// same inside a sheet, whose barrier would cover a snackbar.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';

const _p = AppPalettes.competition;

/// [screenReader]: TalkBack or VoiceOver on, as the platform says.
Future<ScaffoldMessengerState> _pump(WidgetTester tester, {bool screenReader = false, Widget? body}) async {
  if (screenReader) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(_p),
    home: Scaffold(body: body ?? const SizedBox.expand()),
  ));
  return tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger));
}

void main() {
  test('Undo lasts 5 seconds', () => expect(kUndoDuration, const Duration(seconds: 5)));

  testWidgets('it says what went, for 5 s; left alone, the removal is made real once', (tester) async {
    final messenger = await _pump(tester);
    var undone = 0;
    var committed = 0;
    showUndoSnack(messenger, 'Removed Bench Press', undo: () => undone++, commit: () => committed++);
    await tester.pumpAndSettle();
    expect(find.text('Removed Bench Press'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Removed Bench Press'), findsOneWidget, reason: 'still up at 4 s');
    expect(committed, 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Removed Bench Press'), findsNothing);
    expect((undone, committed), (0, 1));
  });

  testWidgets('Undo puts it back and makes nothing real; [undone] says what came back', (tester) async {
    final messenger = await _pump(tester);
    var undone = 0;
    var committed = 0;
    showUndoSnack(messenger, 'Photo deleted',
        undo: () async => undone++, commit: () => committed++, undone: 'Photo back');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Photo back'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect((undone, committed), (1, 0));
  });

  testWidgets('the next removal replaces it, and the first is made real then', (tester) async {
    final messenger = await _pump(tester);
    final committed = <String>[];
    showUndoSnack(messenger, 'Removed set 2', undo: () {}, commit: () => committed.add('set 2'));
    await tester.pumpAndSettle();
    showUndoSnack(messenger, 'Removed set 3', undo: () {}, commit: () => committed.add('set 3'));
    await tester.pumpAndSettle();
    expect(find.text('Removed set 2'), findsNothing);
    expect(find.text('Removed set 3'), findsOneWidget);
    expect(committed, ['set 2']);
  });

  testWidgets('a failed Undo says so; a failed commit is quiet (the thing stays hidden)', (tester) async {
    final messenger = await _pump(tester);
    showUndoSnack(messenger, 'Deleted "Summer".', undo: () => throw StateError('test'), failed: 'Not back.');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Not back.'), findsOneWidget);

    showUndoSnack(messenger, 'Deleted Sled Push', undo: () {}, commit: () => throw StateError('test'));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a screen reader hears it (a live region with an Undo button), and it waits for one', (tester) async {
    final semantics = tester.ensureSemantics();
    final messenger = await _pump(tester, screenReader: true);
    var undone = 0;
    showUndoSnack(messenger, 'Removed Leg Press', undo: () => undone++);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.text('Removed Leg Press')), isSemantics(isLiveRegion: true));
    expect(find.bySemanticsLabel('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Removed Leg Press'), findsOneWidget, reason: 'no time-out with a screen reader');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    semantics.dispose();
  });

  group('UndoBanner (in a sheet)', () {
    Widget banner({required VoidCallback onUndo, required VoidCallback onDone}) =>
        Center(child: UndoBanner(message: 'Set 2 deleted', onUndo: onUndo, onDone: onDone));

    testWidgets('a live region with a 48 dp Undo; Undo runs and it goes', (tester) async {
      final semantics = tester.ensureSemantics();
      var undone = 0;
      var done = 0;
      await _pump(tester, body: banner(onUndo: () => undone++, onDone: () => done++));
      expect(tester.getSemantics(find.byType(UndoBanner)), isSemantics(isLiveRegion: true));
      final undo = find.widgetWithText(TextButton, 'Undo');
      expect(tester.getSize(undo).height, greaterThanOrEqualTo(48));
      await tester.tap(undo);
      await tester.pump();
      expect((undone, done), (1, 1));
      await tester.pump(const Duration(seconds: 6));
      expect(done, 1, reason: 'its time stopped with Undo');
      semantics.dispose();
    });

    testWidgets('it goes after 5 s, but waits for a screen reader', (tester) async {
      var done = 0;
      await _pump(tester, body: banner(onUndo: () {}, onDone: () => done++));
      await tester.pump(const Duration(seconds: 4));
      expect(done, 0);
      await tester.pump(const Duration(seconds: 2));
      expect(done, 1);

      done = 0;
      await _pump(tester, screenReader: true, body: banner(onUndo: () {}, onDone: () => done++));
      await tester.pump(const Duration(seconds: 30));
      expect(done, 0);
    });
  });

  group('ScreenUndo (UX round 1 review)', () {
    testWidgets("dismiss takes the screen's Undo away, and only it", (tester) async {
      final messenger = await _pump(tester);
      final undo = ScreenUndo();
      var committed = 0;
      undo.show(messenger, 'Removed Bench Press', undo: () {}, commit: () => committed++);
      await tester.pumpAndSettle();
      expect(undo.showing, isTrue);
      undo.dismiss();
      await tester.pumpAndSettle();
      expect(find.text('Removed Bench Press'), findsNothing);
      expect(undo.showing, isFalse);
      expect(committed, 1, reason: 'gone without Undo: made real');

      // Another message took its place: it stays.
      undo.show(messenger, 'Removed Squat', undo: () {});
      await tester.pumpAndSettle();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Started Full Body')));
      await tester.pump();
      undo.dismiss();
      await tester.pumpAndSettle();
      expect(find.text('Removed Squat'), findsNothing);
      expect(find.text('Started Full Body'), findsOneWidget);

      // Queued behind one closing: it never shows.
      messenger.showSnackBar(const SnackBar(content: Text('Saved')));
      await tester.pumpAndSettle();
      undo.show(messenger, 'Removed Deadlift', undo: () {});
      await tester.pump();
      undo.dismiss();
      await tester.pumpAndSettle();
      expect(find.text('Removed Deadlift'), findsNothing);
    });

    testWidgets('an older Undo closing never forgets the newer one', (tester) async {
      final messenger = await _pump(tester);
      final undo = ScreenUndo();
      undo.show(messenger, 'Removed A', undo: () {});
      await tester.pump();
      undo.show(messenger, 'Removed B', undo: () {});
      await tester.pumpAndSettle();
      expect(undo.showing, isTrue, reason: "A's close doesn't clear B");
      undo.dismiss();
      await tester.pumpAndSettle();
      expect(find.text('Removed B'), findsNothing);
    });

    testWidgets('disposeLater, with a screen reader on: after the frame, no locked tree', (tester) async {
      final messenger = await _pump(tester, screenReader: true);
      final undo = ScreenUndo();
      undo.show(messenger, 'Removed A', undo: () {});
      await tester.pumpAndSettle();
      undo.disposeLater();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Removed A'), findsNothing);
    });
  });
}
