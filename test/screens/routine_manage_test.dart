// UX round 1 (owner feedback: "i am not able to rename that ... not able to
// delete ... routines i added directly ... there should be an undo for
// removing anything"): Rename from a routine's ⋯; the builder's title
// plainly editable (a pencil, a new routine named "Routine N" with the name
// focused and selected); Delete from the ⋯, a swipe or the builder, with no
// confirm and an Undo that brings the routine back exactly; history
// untouched.
import 'package:flutter/cupertino.dart' show CupertinoAlertDialog;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';

Future<void> openRoutinesTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
}

Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;
Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);

Future<void> routineMenu(WidgetTester tester, String routine, String item) async {
  await tester.ensureVisible(inCard(routine, find.byTooltip('More')));
  await tester.pumpAndSettle();
  await tester.tap(inCard(routine, find.byTooltip('More')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

EditableText nameField(WidgetTester tester) => tester.widget<EditableText>(
  find.descendant(
    of: find.widgetWithText(TextFormField, 'Routine name'),
    matching: find.byType(EditableText),
  ),
);

/// Push / Pull / Legs, Push with per-set rest and → Next, Pull in "Summer".
Future<void> fill(AppHarness app) async {
  await savePushPullLegs(app);
  await app.routines.save(app.routines.find('push')!, [
    app.routines
        .itemsFor('push')
        .single
        .copyWith(warmupSets: 2, setRestOverrides: const [null, 150], nextRestSeconds: () => 240),
    const RoutineExercise(
      id: 'push-2',
      routineId: 'push',
      exerciseId: 'seed-overhead-press',
      targetSets: 3,
      targetReps: 10,
      targetWeight: 30,
      orderInRoutine: 1,
    ),
  ]);
  await app.routines.moveToFolder(['pull'], 'Summer');
}

void main() {
  // Real text widths: a card's facts line fits on one line as on a phone.
  setUpAll(loadAppFonts);

  testWidgets("Rename from a routine's ⋯: the old name selected, a blank one refused", (
    tester,
  ) async {
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Legs', 'Rename');
    expect(find.text('Rename routine'), findsOneWidget);
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(TextField, 'Routine name'),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 4));
    expect(field.focusNode.hasFocus, isTrue);
    await tester.enterText(find.widgetWithText(TextField, 'Routine name'), '  ');
    await tester.pump();
    expect(find.text('Give the routine a name.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Routine name'), 'Leg day');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Renamed "Legs" to "Leg day".'), findsOneWidget);
    expect(card('Leg day'), findsOneWidget);
    expect(app.routines.find('legs')!.name, 'Leg day');
    expect(app.routines.itemsFor('legs'), hasLength(1), reason: 'nothing else changed');
  });

  testWidgets('a new name typed and the sheet closed without Save is kept, with Undo; a blank one isn\'t',
      (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Legs', 'Rename');
    await tester.enterText(find.widgetWithText(TextField, 'Routine name'), 'Leg day');
    // The dimmed area above the sheet, as a tap to hide the keyboard lands.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Rename routine'), findsNothing);
    expect(app.routines.find('legs')!.name, 'Leg day');
    expect(find.text('Renamed "Legs" to "Leg day".'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.find('legs')!.name, 'Legs');

    await routineMenu(tester, 'Legs', 'Rename');
    await tester.enterText(find.widgetWithText(TextField, 'Routine name'), '  ');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(app.routines.find('legs')!.name, 'Legs');
  });

  testWidgets('the builder: a new routine is "Routine N", focused with its name selected; the '
      'pencil focuses the name of one being edited', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(
      Routine(id: 'r1', name: 'Routine 1', createdAt: DateTime(2026)),
      const [],
    );
    await openRoutinesTab(tester);
    await createFromRoutines(tester, 'Routine');
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    var field = nameField(tester);
    expect(field.controller.text, 'Routine 2', reason: 'Routine 1 is taken');
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 9));
    expect(tester.testTextInput.isVisible, isTrue);
    // Backing out of an untouched new routine asks nothing.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);

    await tester.tap(find.text('Routine 1'));
    await tester.pumpAndSettle();
    field = nameField(tester);
    expect(field.focusNode.hasFocus, isFalse, reason: 'an existing routine opens as it is');
    await tester.tap(find.byTooltip('Rename routine'));
    await tester.pump();
    field = nameField(tester);
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 9));
  });

  testWidgets(
    'Delete from the ⋯ asks nothing; Undo puts the routine back with its exercises, rest, '
    'folder and place; history untouched',
    (tester) async {
      final app = await pumpApp(tester);
      await fill(app);
      final pushed = await logFinished(
        app,
        app.routines.find('push'),
        ago: const Duration(days: 1),
      );
      final items = [...app.routines.itemsFor('push')];
      await openRoutinesTab(tester);

      await routineMenu(tester, 'Push', 'Delete');
      expect(find.byType(AlertDialog), findsNothing, reason: 'Undo instead of a confirm');
      expect(find.text('Deleted "Push". It stays in Recently deleted for 30 days.'), findsOneWidget);
      expect(find.text('Push'), findsNothing);
      expect(app.routines.find('push'), isNull);
      expect(app.history.sessions.single.id, pushed.id, reason: 'the workout stays');
      expect(app.history.sessions.single.routineId, isNull);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final push = app.routines.find('push')!;
      expect(app.routines.routinesIn(ProgramRepository.holdingId(null)).map((r) => r.id), ['push', 'legs'],
          reason: 'its place in My workouts');
      expect(push.folder, isNull);
      expect(
        app.routines.itemsFor('push').map((i) => i.toMap()),
        items.map((i) => i.toMap()),
        reason: 'warm-ups, per-set rest and → Next too',
      );
      expect(app.history.sessions.single.routineId, 'push');
      expect(card('Push'), findsOneWidget);

      // A filed routine comes back into its folder.
      await routineMenu(tester, 'Pull', 'Delete');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.routines.find('pull')!.folder, 'Summer');
      expect(find.text('Summer · 1', skipOffstage: false), findsOneWidget);
    },
  );

  testWidgets('a swipe left deletes, with Undo', (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    await tester.ensureVisible(card('Legs'));
    await tester.pumpAndSettle();
    await tester.drag(inCard('Legs', find.text('Back Squat')), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(app.routines.find('legs'), isNull);
    expect(find.text('Deleted "Legs". It stays in Recently deleted for 30 days.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.find('legs'), isNotNull);
    expect(card('Legs'), findsOneWidget);
    expect(app.routines.itemsFor('legs').single.exerciseId, 'seed-back-squat');
  });

  // F193: a routine's Undo lasts 5 s; Recently deleted keeps it 30 days,
  // as a workout's delete does.
  testWidgets("once Undo is gone, Recently deleted puts a routine back: in its folder's program, or My workouts, "
      'its workouts naming it again', (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await logFinished(app, app.routines.find('push'), ago: const Duration(days: 1));
    await openRoutinesTab(tester);
    expect(find.byTooltip('Recently deleted'), findsNothing, reason: 'nothing deleted yet');
    await routineMenu(tester, 'Pull', 'Delete');
    await routineMenu(tester, 'Push', 'Delete');
    ScaffoldMessenger.of(tester.element(find.byTooltip('Recently deleted'))).hideCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Recently deleted'));
    await tester.pumpAndSettle();
    expect(find.text('Routines'), findsOneWidget);
    expect(find.text('Push'), findsOneWidget);
    expect(find.text('2 exercises · Removed in 30 days'), findsOneWidget);
    await tester.tap(find.widgetWithText(GlassButton, 'Restore').first);
    await tester.pumpAndSettle();
    expect(find.text('Push is back in My workouts.'), findsOneWidget);
    final push = app.routines.routines.singleWhere((r) => r.name == 'Push');
    expect(app.routines.itemsFor(push.id).map((i) => i.exerciseId), ['seed-bench-press', 'seed-overhead-press']);
    expect(app.history.sessions.single.routineId, push.id);

    await tester.tap(find.widgetWithText(GlassButton, 'Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Pull is back in Summer.'), findsOneWidget, reason: "its folder's program, kept as it emptied");
    expect(app.routines.routines.singleWhere((r) => r.name == 'Pull').programId, ProgramRepository.holdingId('Summer'));
    expect(find.text('Nothing here'), findsOneWidget);
  });

  // Owner, 21 Oct: "Your workouts stay" read as workouts inside the
  // routine. A routine holds none; the ones logged with it stay in History,
  // said only when there are some.
  testWidgets("Delete for good names the workouts logged with a routine, and only when it has some",
      (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await logFinished(app, app.routines.find('push'), ago: const Duration(days: 1));
    await app.routines.delete('push');
    await app.routines.delete('pull');
    await openRoutinesTab(tester);
    await tester.tap(find.byTooltip('Recently deleted'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete Push for good'));
    await tester.pumpAndSettle();
    expect(find.text('This routine is gone for good. Workouts you logged with it stay in History.'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('Push'), findsNothing);
    expect(app.history.sessions, hasLength(1), reason: 'its workout stays');

    await tester.tap(find.byTooltip('Delete Pull for good'));
    await tester.pumpAndSettle();
    expect(find.text('This routine is gone for good.'), findsOneWidget, reason: 'Pull was never logged');
    expect(find.textContaining('Workouts you logged'), findsNothing);
  });

  testWidgets('Recently deleted with a workout and a routine fits a 360 dp phone at 200% text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await fill(app);
    final done = await logFinished(app, app.routines.find('legs'), ago: const Duration(days: 1));
    await app.history.deleteSession(done.id);
    await app.routines.delete('push');
    await openRoutinesTab(tester);
    await tester.tap(find.byTooltip('Recently deleted'));
    await tester.pumpAndSettle();
    expect(find.text('Workouts'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Push'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Routines'), findsOneWidget);
    // A RenderFlex overflow would have failed the test by now.
  });

  testWidgets("the builder's Delete closes it and offers Undo on the tab", (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    await tester.tap(find.text('Legs'));
    await tester.pumpAndSettle();
    // In the bar's ⋯, not beside its +.
    await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('More')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete routine'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Legs?'), findsNothing, reason: 'nothing unsaved: no question');
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    expect(app.routines.find('legs'), isNull);
    expect(find.text('Deleted "Legs". It stays in Recently deleted for 30 days.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(card('Legs'), findsOneWidget);
  });

  testWidgets("the builder's Delete with unsaved edits asks first; Undo brings back the saved routine",
      (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    await tester.tap(find.text('Legs'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Legs B');
    await tester.pump();
    Future<void> delete() async {
      await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete routine'));
      await tester.pumpAndSettle();
    }

    await delete();
    expect(find.text('Delete Legs?'), findsOneWidget);
    expect(find.text('Your unsaved changes go too. Undo brings back the routine as it was last saved.'),
        findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    expect(nameField(tester).controller.text, 'Legs B', reason: 'the edit stays');
    expect(app.routines.find('legs'), isNotNull);

    await delete();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    expect(app.routines.find('legs'), isNull);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.find('legs')!.name, 'Legs', reason: 'as it was last saved');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets("iOS: the builder's Delete with unsaved edits asks in a Cupertino dialog", (tester) async {
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    await tester.tap(find.text('Legs'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Legs B');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('More')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete routine'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(app.routines.find('legs'), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets("deleting the running program's last day ends it; Undo runs it again", (
    tester,
  ) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    final program = await app.routines.createProgram('Push only', ['push']);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Push', 'Delete');
    expect(app.routines.activeProgram, isNull);
    expect(find.text('Push only · 1'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram?.id, program.id);
    // Its section is back, at the top of the list (Programs leads again,
    // UX round 2), above where the menu's tap scrolled to.
    expect(find.text('Push only · 1', skipOffstage: false), findsOneWidget);
  });

  testWidgets('Undo stays up for a screen reader, and a failed Undo says so', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      accessibleNavigation: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpApp(tester);
    final messenger = tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first);
    showUndoSnack(messenger, 'Deleted "X".', undo: () async => throw StateError('test'));
    await tester.pumpAndSettle();
    await tester.pump(kUndoDuration * 2);
    await tester.pumpAndSettle();
    expect(find.text('Deleted "X".'), findsOneWidget, reason: 'no time-out with a screen reader');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't undo that. Try again."), findsOneWidget);

    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pumpAndSettle();
    showUndoSnack(messenger, 'Deleted "Y".', undo: () async {}, undone: 'Back.');
    await tester.pumpAndSettle();
    await tester.pump(kUndoDuration + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Deleted "Y".'), findsNothing, reason: 'it times out otherwise');
    showUndoSnack(messenger, 'Deleted "Z".', undo: () async {}, undone: 'Back.');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Back.'), findsOneWidget);
  });

  testWidgets('the cards and the swipe meet the tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await fill(app);
    await openRoutinesTab(tester);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g), reason: g.description);
    }
    semantics.dispose();
  });
}
