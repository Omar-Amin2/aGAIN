// Moving a day between programs (owner request, 1.0.1; owner, 4 Dec: only
// programs since Routines and folders went, every routine a program's day):
// a day's ⋯ › Move to… and Hevy's long-press drag onto another program's
// section, each with Undo. The lifter's routines are in "My workouts", a
// folder's in a program of its name (file_loose_test.dart).
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';

Future<void> openRoutinesTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
}

Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;
Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);

/// A phone tall enough for every card of [fill] to be on screen, so a drag
/// can start on any of them.
const tallPhone = Size(390, 1400);

/// Taps [f], brought on screen first if it isn't (in a sheet, the list).
Future<void> tap(WidgetTester tester, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Push / Pull / Legs in My workouts, and Arms in Summer (a folder's, so a
/// program of its name).
Future<void> fill(AppHarness app) async {
  await savePushPullLegs(app);
  await app.routines.save(Routine(id: 'arms', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'), [
    const RoutineExercise(id: 'arms-1', routineId: 'arms', exerciseId: 'seed-bicep-curl',
        targetSets: 3, targetReps: 10, targetWeight: 10, orderInRoutine: 0),
  ]);
}

/// The days of the program called [name], by name, in day order.
List<String> daysOf(AppHarness app, String name) {
  final program = app.routines.programs.where((p) => p.name == name).firstOrNull;
  return program == null ? const [] : [for (final r in app.routines.routinesIn(program.id)) r.name];
}

Future<void> routineMenu(WidgetTester tester, String routine, String item) async {
  await tap(tester, inCard(routine, find.byTooltip('More')));
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

/// Long-presses [from] and drags it to [to] in steps; [whileOver] runs
/// before letting go.
Future<void> longPressDrag(WidgetTester tester, Offset from, Offset to,
    {Future<void> Function()? whileOver}) async {
  final gesture = await tester.startGesture(from);
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
  for (var i = 1; i <= 10; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / 10)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await whileOver?.call();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("a day's ⋯ › Move to… lists the other programs only; not for the one day a running program "
      'has left', (tester) async {
    final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
    await fill(app);
    await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Full Body A', 'Move to…');
    expect(find.text('Now day 1 of Starter Full Body. Moved out, the program goes on without it.'),
        findsOneWidget);
    expect(find.widgetWithText(ListTile, 'My workouts'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Summer'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Starter Full Body'), findsNothing, reason: 'its own');
    for (final gone in ['Folders', 'New folder', 'My routines']) {
      expect(find.text(gone), findsNothing, reason: '$gone: folders became programs');
    }
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();

    // A program of one day: it stays (End program is for that).
    await app.routines.createProgram('Solo', ['push']);
    await tester.pumpAndSettle();
    await tap(tester, inCard('Push', find.byTooltip('More')));
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Move to…'), findsNothing);
  });

  testWidgets('with no other program to go to, a day has no Move to…', (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await openRoutinesTab(tester);
    await tap(tester, inCard('Push', find.byTooltip('More')));
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Move to…'), findsNothing);
  });

  testWidgets("Move to… › a program: it becomes the program's last day; Undo takes it back", (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    final program = await app.routines.createProgram('Split', ['push', 'pull']);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Legs', 'Move to…');
    expect(find.text('Now in My workouts.'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'As day 3'), findsOneWidget, reason: 'Split');
    await tap(tester, find.widgetWithText(ListTile, 'Split'));
    expect(find.text('Moved Legs to Split.'), findsOneWidget);
    expect(find.text('Split · 3'), findsOneWidget);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull', 'legs']);
    expect(find.textContaining('My workouts ·'), findsNothing, reason: 'emptied: it shows nowhere');

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Split · 2'), findsOneWidget);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull']);
    expect(app.routines.find('legs')!.programId, ProgramRepository.holdingId(null));
    expect(find.text('My workouts · 1'), findsOneWidget);
  });

  testWidgets("a 5/3/1 day's Move to… says its training maxes and cycle won't count it", (tester) async {
    final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
    await fill(app);
    final maxes = {for (final id in StarterPrograms.fiveThreeOne.trainingMaxLifts) id: 100.0};
    final plan = await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.fiveThreeOne, WeightUnit.kg, trainingMaxes: maxes);
    await openRoutinesTab(tester);
    await routineMenu(tester, plan.first.name, 'Move to…');
    expect(find.text("Its training maxes and cycle won't count it then."), findsOneWidget);
  });

  testWidgets("an ended program's day: Move to… takes it out of the program; Undo puts it back at its day",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    final program = await app.routines.createProgram('Split', ['push', 'pull', 'legs']);
    await app.routines.endProgram(program.id);
    await openRoutinesTab(tester);
    // Its section is collapsed once ended.
    await tap(tester, find.textContaining('Split ·'));
    await routineMenu(tester, 'Pull', 'Move to…');
    expect(find.text("It leaves Split. Start again won't include it."), findsOneWidget);
    await tap(tester, find.widgetWithText(ListTile, 'Summer'));
    expect(find.text('Moved Pull to Summer.'), findsOneWidget);
    expect(daysOf(app, 'Summer'), ['Arms', 'Pull']);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'legs']);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    final back = app.routines.find('pull')!;
    expect([back.programId, back.programDay], [program.id, 1]);
    expect(daysOf(app, 'Summer'), ['Arms']);
  });

  group("Hevy's long-press drag onto another program", () {
    testWidgets("onto a program's header: it lights up, and the day goes first in it; Undo takes it back",
        (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await openRoutinesTab(tester);
      final header = tester.getCenter(find.text('Summer · 1'));
      await longPressDrag(tester, tester.getCenter(find.text('Legs')), header, whileOver: () async {
        expect(find.text('Let go to move it here'), findsOneWidget);
        // The card under the finger covers the header, so it says it too.
        expect(find.text('Move to Summer'), findsOneWidget);
      });
      expect(find.text('Moved Legs to Summer.'), findsOneWidget);
      expect(find.text('Let go to move it here'), findsNothing);
      expect(daysOf(app, 'Summer'), ['Legs', 'Arms']);
      expect(daysOf(app, 'My workouts'), ['Push', 'Pull']);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(daysOf(app, 'Summer'), ['Arms']);
      expect(daysOf(app, 'My workouts'), ['Push', 'Pull', 'Legs']);
    });

    testWidgets('between cards it lands where it is let go', (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await openRoutinesTab(tester);
      // The lower half of Arms, Summer's last card: after it.
      var arms = tester.getRect(card('Arms'));
      await longPressDrag(tester, tester.getCenter(find.text('Legs')), Offset(arms.center.dx, arms.bottom - 8));
      expect(daysOf(app, 'Summer'), ['Arms', 'Legs']);
      // The upper half of Arms: before it.
      arms = tester.getRect(card('Arms'));
      await longPressDrag(tester, tester.getCenter(find.text('Pull')), Offset(arms.center.dx, arms.top + 8));
      expect(daysOf(app, 'Summer'), ['Pull', 'Arms', 'Legs']);
      expect(daysOf(app, 'My workouts'), ['Push']);
    });

    testWidgets('a second finger neither ends the drag nor drops it', (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await openRoutinesTab(tester);
      final from = tester.getCenter(find.text('Legs'));
      final header = tester.getCenter(find.text('Summer · 1'));
      final gesture = await tester.startGesture(from, pointer: 1);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      Future<void> moveTo(int step) async {
        await gesture.moveTo(Offset.lerp(from, header, step / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }

      for (var i = 1; i <= 4; i++) {
        await moveTo(i);
      }
      // A tap with another finger, on the list's margin.
      final other = await tester.startGesture(Offset(4, from.dy), pointer: 2);
      await tester.pump(const Duration(milliseconds: 16));
      await other.up();
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 5; i <= 10; i++) {
        await moveTo(i);
      }
      expect(find.text('Let go to move it here'), findsOneWidget, reason: 'still dragging');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Moved Legs to Summer.'), findsOneWidget);
      expect(daysOf(app, 'Summer'), ['Legs', 'Arms']);
    });

    testWidgets('held at the edge while the list scrolls: it goes where the finger is now', (tester) async {
      final app = await pumpApp(tester, size: const Size(390, 800));
      await savePushPullLegs(app);
      // Enough to scroll on past the screen's edge.
      for (final folder in ['Alpha', 'Beta', 'Gamma']) {
        for (var k = 0; k < 4; k++) {
          await app.routines.save(
              Routine(id: '$folder$k', name: '$folder $k', createdAt: DateTime(2026), folder: folder), [
            RoutineExercise(id: '$folder$k-1', routineId: '$folder$k', exerciseId: 'seed-bicep-curl',
                targetSets: 3, targetReps: 10, targetWeight: 10, orderInRoutine: 0),
          ]);
        }
      }
      await openRoutinesTab(tester);
      /// The header lit up, as "Beta".
      String? lit() {
        final f = find.text('Let go to move it here');
        if (f.evaluate().isEmpty) return null;
        final column = find.ancestor(of: f, matching: find.byType(Column)).first;
        final label = (tester.widget<Text>(find.descendant(of: column, matching: find.byType(Text)).first)).data!;
        return label.substring(0, label.indexOf(' · '));
      }

      String? badge() => find.textContaining('Move to ').evaluate().map((e) => (e.widget as Text).data).firstOrNull;

      final from = tester.getCenter(find.text('Alpha 0'));
      final gesture = await tester.startGesture(from);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      final edge = Offset(from.dx, 760);
      for (var i = 1; i <= 10; i++) {
        await gesture.moveTo(Offset.lerp(from, edge, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      final before = lit();
      expect(before, isNotNull);
      // Held still: the list scrolls on under the finger.
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final now = lit();
      expect(now, isNot(before), reason: 'another section under the finger now');
      expect(badge(), 'Move to $now', reason: 'the card follows, with no move');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(app.routines.findProgram(app.routines.find('Alpha0')!.programId)!.name, now);
    });

    testWidgets('onto a collapsed program: at its end; Undo puts it back', (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await openRoutinesTab(tester);
      await tap(tester, find.text('Summer · 1'));
      await longPressDrag(tester, tester.getCenter(find.text('Pull')), tester.getCenter(find.text('Summer · 1')));
      expect(find.text('Summer · 2'), findsOneWidget);
      expect(daysOf(app, 'Summer'), ['Arms', 'Pull']);
      expect(find.text('Pull'), findsNothing, reason: 'in the collapsed program');

      expect(find.text('Moved Pull to Summer.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Summer · 1'), findsOneWidget);
      expect(daysOf(app, 'My workouts'), ['Push', 'Pull', 'Legs']);
      expect(card('Pull'), findsOneWidget);
    });

    testWidgets("within its own program it is a reorder; a running program's one day never leaves",
        (tester) async {
      final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
      await fill(app);
      final plan = await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
          .install(StarterPrograms.starterFullBody, WeightUnit.kg);
      await openRoutinesTab(tester);
      await longPressDrag(tester, tester.getCenter(find.text('Full Body A')),
          tester.getCenter(find.text('Full Body B')).translate(0, 40));
      expect(app.routines.routinesIn(plan.program.id).map((r) => r.name), ['Full Body B', 'Full Body A']);

      final solo = await app.routines.createProgram('Solo', ['push']);
      await tester.pumpAndSettle();
      await longPressDrag(tester, tester.getCenter(find.text('Push')), tester.getCenter(find.text('Summer · 1')),
          whileOver: () async {
        expect(find.text('Let go to move it here'), findsNothing, reason: "Solo's one day");
        expect(find.textContaining('Move to '), findsNothing);
      });
      expect(app.routines.routinesIn(solo.id).map((r) => r.id), ['push']);
    });
  });

  testWidgets('pasting a shared folder adds every routine into a program of its name', (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    const meadows = SharedExercise(name: 'Meadows Row', muscleGroup: 'Back', equipment: 'Barbell',
        sets: 3, reps: 8);
    const routines = [
      SharedRoutine(name: 'Back A', folder: 'Summer', exercises: [meadows]),
      SharedRoutine(name: 'Back B', folder: 'Summer', exercises: [
        meadows,
        SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
            equipment: 'Cable', sets: 3, reps: 10),
      ]),
    ];
    final message = SharedRoutine.encodeFolderText('Summer', routines, WeightUnit.kg);
    await openRoutinesTab(tester);
    await createFromRoutines(tester, 'Shared routine');
    await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message);
    await tester.pumpAndSettle();
    expect(find.text('2 routines'), findsOneWidget);
    expect(find.text('Put them in Summer'), findsOneWidget);
    await tap(tester, find.text('Add 2 routines'));

    expect(find.text('Added 2 routines to Summer.'), findsOneWidget);
    expect(daysOf(app, 'Summer'), ['Back A', 'Back B']);
    expect(app.library.all.where((e) => e.name == 'Meadows Row'), hasLength(1),
        reason: 'the new exercise both use is made once');
    expect(find.text('Summer · 2'), findsOneWidget);

    // Again, the switch off: My workouts.
    await createFromRoutines(tester, 'Shared routine');
    await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Put them in Summer'));
    await tap(tester, find.text('Add 2 routines'));
    expect(daysOf(app, 'My workouts'), ['Back A', 'Back B']);
    expect(daysOf(app, 'Summer'), ['Back A', 'Back B']);
  });
}
