// The Routines tab's folders (hevy-reference H15, §3.1; P7): New folder from
// the header's folder icon or the tab's ⋯ (a name and routines to move), a
// folder's ⋯ (Share, Reorder folders, Rename, Add routine, Delete), a
// routine's ⋯ › Move to… (a folder or a program), an empty section's "Add a
// routine" tile, and Hevy's long-press drag of a routine into another folder
// or program. Sections go
// programs, folders (A–Z, or the lifter's order), then "My routines".
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/opened_files.dart';
import '../support/workouts.dart';

Future<void> openRoutinesTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
}

Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;
Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);
double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

/// A phone tall enough for every card of [fill] to be on screen, so a drag
/// can start on any of them.
const tallPhone = Size(390, 1400);

Finder get list =>
    find.ancestor(of: find.byType(SliverMainAxisGroup).first, matching: find.byType(Scrollable)).first;

/// Taps [f], brought on screen first if it isn't (in a sheet, the list).
Future<void> tap(WidgetTester tester, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// The Routines list back at its top.
Future<void> toTop(WidgetTester tester) async {
  await tester.drag(list, const Offset(0, 3000));
  await tester.pumpAndSettle();
}

/// Push / Pull / Legs of the lifter's own, and Arms in the folder Summer.
Future<void> fill(AppHarness app) async {
  await savePushPullLegs(app);
  await app.routines.save(Routine(id: 'arms', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'), [
    const RoutineExercise(id: 'arms-1', routineId: 'arms', exerciseId: 'seed-bicep-curl',
        targetSets: 3, targetReps: 10, targetWeight: 10, orderInRoutine: 0),
  ]);
}

/// The routines as the database has them, by name: (name, folder) in list
/// order.
Future<List<(String, String?)>> saved(AppHarness app) async {
  final fresh = RoutineStore(RoutineRepository(app.db.db));
  await fresh.load();
  return [for (final r in fresh.routines) (r.name, r.folder)];
}

List<String> folderOf(AppHarness app, String? folder) =>
    [for (final r in app.routines.routines) if (r.folder == folder && r.programId == null) r.name];

Future<void> folderMenu(WidgetTester tester, String folder, String item) async {
  await tap(tester, find.byTooltip('$folder options'));
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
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
  testWidgets('New folder: a name and the routines to move; it shows A–Z, before My routines',
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);

    await createFromRoutines(tester, 'Folder');
    expect(find.text('Make folder'), findsOneWidget);
    // Program days aren't offered; the lifter's own routines are, with
    // where each is now.
    expect(find.text('In My routines'), findsNWidgets(3));
    expect(find.text('In Summer'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Folder name'), '  Leg   days ');
    await tester.pump();
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Legs'));
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Push'));
    await tap(tester, find.text('Make folder with 2 routines'));

    expect(find.text('Made "Leg days" with 2 routines.'), findsOneWidget);
    expect(find.text('Leg days · 2'), findsOneWidget);
    expect(top(tester, 'Leg days · 2'), lessThan(top(tester, 'Summer · 1')), reason: 'A–Z');
    expect(top(tester, 'Summer · 1'), lessThan(top(tester, 'My routines · 1')));
    // A new folder has no routine to go after: they stay where they were.
    expect(await saved(app),
        [('Arms', 'Summer'), ('Push', 'Leg days'), ('Pull', null), ('Legs', 'Leg days')]);
  });

  testWidgets('a name already used, or "My routines", is refused in place', (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);
    await createFromRoutines(tester, 'Folder');
    final field = find.widgetWithText(TextField, 'Folder name');
    await tester.enterText(field, 'summer');
    await tester.pump();
    expect(find.text('You already have a folder called "Summer".'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNull);
    await tester.enterText(field, 'My routines');
    await tester.pump();
    expect(find.textContaining('holds the routines in no folder'), findsOneWidget);
    await tester.enterText(field, 'Winter');
    await tester.pump();
    expect(find.textContaining('already'), findsNothing);
    expect(app.routineSections.length, 0, reason: 'nothing made yet');
  });

  testWidgets('an empty folder is kept, with its "Add a routine" tile, across a relaunch',
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);
    await createFromRoutines(tester, 'Folder');
    await tester.enterText(find.widgetWithText(TextField, 'Folder name'), 'Arms day');
    await tester.pump();
    await tap(tester, find.text('Make folder'));
    expect(find.text('Made the folder "Arms day".'), findsOneWidget);
    expect(find.text('Arms day · 0'), findsOneWidget);
    expect(app.routineSections.keptFolders, {'Arms day'});

    // The routines read again and the tab built anew: still there.
    await app.routines.load();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await openRoutinesTab(tester);
    expect(find.text('Arms day · 0'), findsOneWidget);
    expect(find.bySemanticsLabel('Add a routine to Arms day'), findsOneWidget);

    await tap(tester, find.text('Add a routine'));
    expect(find.text('Add to Arms day'), findsOneWidget);
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Arms'));
    await tap(tester, find.text('Move 1 routine'));
    expect(find.text('Moved Arms to Arms day.'), findsOneWidget);
    await toTop(tester);
    expect(find.text('Arms day · 1'), findsOneWidget);
    // Summer, emptied, stays as a folder until it is deleted.
    expect(find.text('Summer · 0'), findsOneWidget);
    expect(await saved(app), contains(('Arms', 'Arms day')));
  });

  testWidgets("a folder's ⋯ › Rename keeps its routines and whether it is collapsed",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);
    await tap(tester, find.text('Summer · 1'));
    expect(find.text('Arms'), findsNothing, reason: 'collapsed');

    await folderMenu(tester, 'Summer', 'Rename');
    final field = find.widgetWithText(TextField, 'Folder name');
    expect(tester.widget<TextField>(field).controller!.text, 'Summer');
    await tester.enterText(field, 'Winter block');
    await tester.pump();
    await tap(tester, find.text('Save'));

    expect(find.text('Renamed "Summer" to "Winter block".'), findsOneWidget);
    expect(find.text('Winter block · 1'), findsOneWidget);
    expect(find.text('Arms'), findsNothing, reason: 'still collapsed');
    expect(app.routineSections.toJson(), {'folder:Winter block': true, 'keptFolder:Winter block': true});
    expect(await saved(app), contains(('Arms', 'Winter block')));
  });

  testWidgets("a folder's ⋯ › Delete goes at once, its routines to My routines; Undo puts it back as it was",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await app.routineSections.setCollapsed('folder:Summer', true);
    await openRoutinesTab(tester);
    final order = [for (final r in app.routines.routines) r.id];
    final box = app.routineSections.toJson();
    await folderMenu(tester, 'Summer', 'Delete folder');
    // No question first (owner feedback, UX round 1): Undo is the way back.
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Deleted "Summer". Its routines are in My routines.'), findsOneWidget);
    expect(find.text('Summer · 1'), findsNothing);
    expect(find.text('My routines · 4'), findsOneWidget);
    expect(await saved(app), [('Push', null), ('Pull', null), ('Legs', null), ('Arms', null)]);
    expect(app.routineSections.toJson(), isNot(box));

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Summer · 1'), findsOneWidget);
    expect(find.text('Arms'), findsNothing, reason: 'collapsed again');
    expect(await saved(app), contains(('Arms', 'Summer')));
    expect([for (final r in app.routines.routines) r.id], order, reason: 'every routine at its place');
    expect(app.routineSections.toJson(), box, reason: 'kept and collapsed as before');
  });

  testWidgets("a folder's ⋯ › Add a routine › Create a routine files the routine the builder saves",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);
    await folderMenu(tester, 'Summer', 'Add a routine');
    await tap(tester, find.widgetWithText(OutlinedButton, kCreateRoutineLabel));
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    // As the builder's Save does: the store saves, then the builder closes.
    await app.routines.save(Routine(id: 'shoulders', name: 'Shoulders', createdAt: DateTime(2026)), [
      const RoutineExercise(id: 'sh-1', routineId: 'shoulders', exerciseId: 'seed-bench-press',
          targetSets: 3, targetReps: 10, targetWeight: 20, orderInRoutine: 0),
    ]);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(app.routines.find('shoulders')!.folder, 'Summer');
    expect(find.text('Summer · 2'), findsOneWidget);
    expect(folderOf(app, 'Summer'), ['Arms', 'Shoulders'], reason: 'at the end of the folder');

    // Closed without saving: nothing moves.
    await folderMenu(tester, 'Summer', 'Add a routine');
    await tap(tester, find.widgetWithText(OutlinedButton, kCreateRoutineLabel));
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(folderOf(app, null), ['Push', 'Pull', 'Legs']);
  });

  testWidgets("a routine's ⋯ › Move to…: another folder, My routines, or a new one",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);

    await routineMenu(tester, 'Push', 'Move to…');
    expect(find.text('Move Push'), findsOneWidget);
    expect(find.text('Now in My routines.'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'My routines'), findsNothing, reason: "it's there now");
    await tap(tester, find.widgetWithText(ListTile, 'Summer'));
    expect(find.text('Moved Push to Summer.'), findsOneWidget);
    expect(folderOf(app, 'Summer'), ['Arms', 'Push']);

    await routineMenu(tester, 'Arms', 'Move to…');
    expect(find.text('Now in Summer.'), findsOneWidget);
    await tap(tester, find.widgetWithText(ListTile, 'My routines'));
    expect(folderOf(app, null), ['Pull', 'Legs', 'Arms']);

    await routineMenu(tester, 'Legs', 'Move to…');
    await tap(tester, find.widgetWithText(ListTile, 'New folder'));
    // The new folder's sheet has Legs ticked already.
    expect(find.text('Make folder with 1 routine'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Folder name'), 'Lower');
    await tester.pump();
    await tap(tester, find.text('Make folder with 1 routine'));
    expect(find.text('Moved Legs to Lower.'), findsOneWidget);
    expect(await saved(app), [('Push', 'Summer'), ('Pull', null), ('Legs', 'Lower'), ('Arms', null)]);
    expect(top(tester, 'Lower · 1'), lessThan(top(tester, 'Summer · 1')));
  });

  testWidgets("a program's day has Move to…, but not the one day a running program has left",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
    await fill(app);
    await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await openRoutinesTab(tester);
    await tap(tester, inCard('Full Body A', find.byTooltip('More')));
    expect(find.text('Move to…'), findsOneWidget);
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    expect(find.text('Now day 1 of Starter Full Body. Moved out, the program goes on without it.'),
        findsOneWidget);
    expect(find.text('Programs'), findsOneWidget, reason: "the tab's heading: no other program to go to");
    expect(find.widgetWithText(ListTile, 'My routines'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Summer'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();

    // A program of one day: it stays (End program is for that).
    await app.routines.createProgram('Solo', ['push']);
    await tester.pumpAndSettle();
    await tap(tester, inCard('Push', find.byTooltip('More')));
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Move to…'), findsNothing);
  });

  testWidgets("Move to… › a program: it becomes the program's last day; Undo takes it back out",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    final program = await app.routines.createProgram('Split', ['push', 'pull']);
    await openRoutinesTab(tester);
    final before = await saved(app);
    await routineMenu(tester, 'Legs', 'Move to…');
    expect(find.text('Now in My routines.'), findsOneWidget);
    expect(find.text('Programs'), findsNWidgets(2), reason: "the tab's heading, and the sheet's");
    expect(find.text('Folders'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'As day 3'), findsOneWidget);
    await tap(tester, find.widgetWithText(ListTile, 'Split'));
    expect(find.text('Moved Legs to Split.'), findsOneWidget);
    expect(find.text('Split · 3'), findsOneWidget);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull', 'legs']);
    expect(top(tester, 'Legs'), lessThan(top(tester, 'Summer · 1')), reason: 'in the program now');

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Split · 2'), findsOneWidget);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull']);
    expect(app.routines.isOwn(app.routines.find('legs')!), isTrue);
    expect(await saved(app), before);
  });

  testWidgets("Move to… › a folder takes a running program's day out of it; Undo puts it back at its day",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    final program = await app.routines.createProgram('Split', ['push', 'pull', 'legs']);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Pull', 'Move to…');
    expect(find.text('Now day 2 of Split. Moved out, the program goes on without it.'), findsOneWidget);
    expect(find.text("Its training maxes and cycle won't count it then."), findsNothing,
        reason: 'no training max in Split');
    await tap(tester, find.widgetWithText(ListTile, 'Summer'));
    expect(find.text('Moved Pull to Summer.'), findsOneWidget);
    expect(folderOf(app, 'Summer'), ['Arms', 'Pull']);
    expect([for (final r in app.routines.routinesIn(program.id)) (r.id, r.programDay)],
        [('push', 0), ('legs', 1)]);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect([for (final r in app.routines.routinesIn(program.id)) (r.id, r.programDay)],
        [('push', 0), ('pull', 1), ('legs', 2)]);
    expect(folderOf(app, 'Summer'), ['Arms']);
  });

  testWidgets("a 5/3/1 day's Move to… says its training maxes and cycle won't count it", (tester) async {
    final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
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
    final pull = app.routines.find('pull')!;
    expect([pull.programId, pull.programDay, pull.folder], [null, null, 'Summer']);
    expect(app.routines.isOwn(pull), isTrue);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'legs']);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    final back = app.routines.find('pull')!;
    expect([back.programId, back.programDay], [program.id, 1]);
    expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull', 'legs']);
  });

  group("Hevy's long-press drag into another folder", () {
    testWidgets('onto a folder\'s header: it lights up, and the routine goes first in it',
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
      expect(folderOf(app, 'Summer'), ['Legs', 'Arms']);
      expect(await saved(app), [('Legs', 'Summer'), ('Arms', 'Summer'), ('Push', null), ('Pull', null)]);
      expect(top(tester, 'Legs'), lessThan(top(tester, 'Arms')));
    });

    testWidgets('between cards it lands where it is let go; back to My routines too',
        (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await app.routines.moveToFolder(['push'], 'Summer');
      await openRoutinesTab(tester);
      expect(folderOf(app, 'Summer'), ['Arms', 'Push']);
      // The lower half of Push, Summer's last card: after it.
      final push = tester.getRect(card('Push'));
      await longPressDrag(tester, tester.getCenter(find.text('Legs')),
          Offset(push.center.dx, push.bottom - 8));
      expect(folderOf(app, 'Summer'), ['Arms', 'Push', 'Legs']);
      // Back onto My routines' header: first in it.
      await longPressDrag(
          tester, tester.getCenter(find.text('Arms')), tester.getCenter(find.text('My routines · 1')));
      expect(folderOf(app, null), ['Arms', 'Pull']);
      expect(folderOf(app, 'Summer'), ['Push', 'Legs']);
      // The upper half of Legs: before it.
      final legs = tester.getRect(card('Legs'));
      await longPressDrag(tester, tester.getCenter(find.text('Pull')),
          Offset(legs.center.dx, legs.top + 8));
      expect(folderOf(app, 'Summer'), ['Push', 'Pull', 'Legs']);
      expect(await saved(app), [('Push', 'Summer'), ('Pull', 'Summer'), ('Legs', 'Summer'), ('Arms', null)]);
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
      expect(folderOf(app, 'Summer'), ['Legs', 'Arms']);
    });

    testWidgets('held at the edge while the list scrolls: it goes where the finger is now',
        (tester) async {
      final app = await pumpApp(tester, size: const Size(390, 800));
      await savePushPullLegs(app);
      // Enough to scroll on past the screen's edge (the cards are shorter
      // since 22 Oct).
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
      /// The header lit up, as "Beta", and what the dragged card says.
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
      expect(app.routines.find('Alpha0')!.folder, now == 'My routines' ? isNull : now);
    });

    testWidgets('onto a collapsed folder: at its end', (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await openRoutinesTab(tester);
      final before = await saved(app);
      await tap(tester, find.text('Summer · 1'));
      await longPressDrag(
          tester, tester.getCenter(find.text('Pull')), tester.getCenter(find.text('Summer · 1')));
      expect(find.text('Summer · 2'), findsOneWidget);
      expect(folderOf(app, 'Summer'), ['Arms', 'Pull']);
      expect(find.text('Pull'), findsNothing, reason: 'in the collapsed folder');

      // Undo, as every other change here has: back in My routines, at its place.
      expect(find.text('Moved Pull to Summer.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Summer · 1'), findsOneWidget);
      expect(folderOf(app, null), ['Push', 'Pull', 'Legs']);
      expect(await saved(app), before);
      expect(card('Pull'), findsOneWidget);
    });

    testWidgets("Move to… › New folder's Undo moves it back, and the folder it emptied goes",
        (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      await openRoutinesTab(tester);
      final before = await saved(app);
      await routineMenu(tester, 'Legs', 'Move to…');
      await tap(tester, find.widgetWithText(ListTile, 'New folder'));
      await tester.enterText(find.widgetWithText(TextField, 'Folder name'), 'Lower');
      await tester.pump();
      await tap(tester, find.text('Make folder with 1 routine'));
      expect(find.text('Moved Legs to Lower.'), findsOneWidget);
      expect(folderOf(app, 'Lower'), ['Legs']);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await saved(app), before);
      expect(find.textContaining('Lower'), findsNothing);
    });

    testWidgets("within its own section it is a reorder, as before; a running program's one day "
        'never leaves', (tester) async {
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
      await longPressDrag(tester, tester.getCenter(find.text('Push')),
          tester.getCenter(find.text('Summer · 1')), whileOver: () async {
        expect(find.text('Let go to move it here'), findsNothing, reason: "Solo's one day");
        expect(find.textContaining('Move to '), findsNothing);
      });
      expect(app.routines.routinesIn(solo.id).map((r) => r.id), ['push']);
      expect(app.routines.find('push')!.folder, isNull);
    });

    testWidgets("onto a program's section: it joins it as a day where it is let go; Undo takes it out",
        (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      final program = await app.routines.createProgram('Split', ['push', 'pull']);
      await openRoutinesTab(tester);
      // The lower half of Pull, Split's last day: after it.
      final pull = tester.getRect(card('Pull'));
      await longPressDrag(tester, tester.getCenter(find.text('Arms')), Offset(pull.center.dx, pull.bottom - 8),
          whileOver: () async {
        expect(find.text('Let go to move it here'), findsOneWidget);
        expect(find.text('Move to Split'), findsOneWidget);
      });
      expect(find.text('Moved Arms to Split.'), findsOneWidget);
      expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull', 'arms']);
      // Onto the header: day 1.
      await longPressDrag(
          tester, tester.getCenter(find.text('Legs')), tester.getCenter(find.text('Split · 3')));
      expect(app.routines.routinesIn(program.id).map((r) => r.id), ['legs', 'push', 'pull', 'arms']);
      expect([for (final r in app.routines.routinesIn(program.id)) r.programDay], [0, 1, 2, 3]);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.routines.routinesIn(program.id).map((r) => r.id), ['push', 'pull', 'arms']);
      expect(folderOf(app, null), ['Legs']);
    });

    testWidgets("a program's day dragged into a folder leaves the program", (tester) async {
      final app = await pumpApp(tester, size: tallPhone);
      await fill(app);
      final program = await app.routines.createProgram('Split', ['push', 'pull']);
      await openRoutinesTab(tester);
      await longPressDrag(
          tester, tester.getCenter(find.text('Push')), tester.getCenter(find.text('Summer · 1')));
      expect(find.text('Moved Push to Summer.'), findsOneWidget);
      expect(folderOf(app, 'Summer'), ['Push', 'Arms']);
      expect([for (final r in app.routines.routinesIn(program.id)) (r.id, r.programDay)], [('pull', 0)]);
    });
  });

  testWidgets("Create › Folder opens New folder; the header's folder icon and the tab's ⋯ went into "
      'Create (UX round 2)', (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);
    expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byTooltip('New folder')), findsNothing);
    expect(find.byTooltip('Routines menu'), findsNothing);
    await createFromRoutines(tester, 'Folder');
    expect(find.text('Make folder'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Folder name'), 'Winter');
    await tester.pump();
    await tap(tester, find.text('Make folder'));
    expect(find.text('Made the folder "Winter".'), findsOneWidget);
    expect(find.text('Winter · 0'), findsOneWidget);
  });

  testWidgets('Move to… › New folder with the routine unticked says what it made',
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await openRoutinesTab(tester);
    await routineMenu(tester, 'Legs', 'Move to…');
    await tap(tester, find.widgetWithText(ListTile, 'New folder'));
    await tester.enterText(find.widgetWithText(TextField, 'Folder name'), 'Lower');
    await tester.pump();
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Legs'));
    await tap(tester, find.text('Make folder'));
    expect(find.text('Made the folder "Lower".'), findsOneWidget);
    expect(find.textContaining('Moved Legs'), findsNothing);
    expect(folderOf(app, null), ['Push', 'Pull', 'Legs']);

    // Unticked, and another ticked instead.
    await routineMenu(tester, 'Legs', 'Move to…');
    await tap(tester, find.widgetWithText(ListTile, 'New folder'));
    await tester.enterText(find.widgetWithText(TextField, 'Folder name'), 'Upper');
    await tester.pump();
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Legs'));
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Push'));
    await tap(tester, find.text('Make folder with 1 routine'));
    expect(find.text('Made "Upper" with 1 routine.'), findsOneWidget);
    expect(folderOf(app, 'Upper'), ['Push']);
  });

  testWidgets("with every routine filed, My routines stays, empty, to drag one back to",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await app.routines.moveToFolder(['push', 'pull', 'legs'], 'Summer');
    await openRoutinesTab(tester);
    expect(find.text('Summer · 4'), findsOneWidget);
    expect(find.text('My routines · 0'), findsOneWidget);
    expect(find.bySemanticsLabel('Add a routine to My routines'), findsOneWidget);

    await longPressDrag(tester, tester.getCenter(find.text('Legs')),
        tester.getCenter(find.text('My routines · 0')), whileOver: () async {
      expect(find.text('Move to My routines'), findsOneWidget);
    });
    expect(find.text('Moved Legs to My routines.'), findsOneWidget);
    expect(folderOf(app, null), ['Legs']);
    expect(find.text('My routines · 1'), findsOneWidget);

    // Its tile, once empty again: routines in folders to move back.
    await app.routines.moveToFolder(['legs'], 'Summer');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Add a routine'));
    expect(find.text('Add to My routines'), findsOneWidget);
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Pull'));
    await tap(tester, find.text('Move 1 routine'));
    expect(find.text('Moved Pull to My routines.'), findsOneWidget);
    expect(folderOf(app, null), ['Pull']);
  });

  testWidgets("Add a routine › Create a routine files only the builder's routine, not a shared one added "
      'over it', (tester) async {
    final files = FakeOpenedFiles();
    final app = await pumpApp(tester, size: tallPhone, openedFiles: files);
    await fill(app);
    await openRoutinesTab(tester);
    const shared = SharedRoutine(name: 'Back Day', exercises: [
      SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
          equipment: 'Cable', sets: 3, reps: 10),
    ]);
    Future<void> addSharedOverBuilder() async {
      files.open(files.at('Back Day.wtroutine', shared.encodeFile()));
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(ElevatedButton, 'Add routine'));
      expect(find.byType(RoutineBuilderScreen), findsOneWidget, reason: 'back on the builder');
    }

    await folderMenu(tester, 'Summer', 'Add a routine');
    await tap(tester, find.widgetWithText(OutlinedButton, kCreateRoutineLabel));
    await addSharedOverBuilder();
    // Left without saving: nothing is filed.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(folderOf(app, 'Summer'), ['Arms']);
    expect(folderOf(app, null), contains('Back Day'));

    // Saved after a shared one was added: only the saved one is filed.
    await folderMenu(tester, 'Summer', 'Add a routine');
    await tap(tester, find.widgetWithText(OutlinedButton, kCreateRoutineLabel));
    await addSharedOverBuilder();
    await app.routines.save(Routine(id: 'shoulders', name: 'Shoulders', createdAt: DateTime(2026)), [
      const RoutineExercise(id: 'sh-1', routineId: 'shoulders', exerciseId: 'seed-bench-press',
          targetSets: 3, targetReps: 10, targetWeight: 20, orderInRoutine: 0),
    ]);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(folderOf(app, 'Summer'), ['Arms', 'Shoulders']);
    expect(folderOf(app, null).where((n) => n == 'Back Day'), hasLength(2));
  });

  testWidgets("a folder's ⋯ › Reorder folders: dragged into the lifter's order, or back to A–Z",
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await app.routineSections.keepFolder('Winter');
    await openRoutinesTab(tester);
    expect(top(tester, 'Summer · 1'), lessThan(top(tester, 'Winter · 0')), reason: 'A–Z');

    await folderMenu(tester, 'Summer', 'Reorder folders');
    expect(find.text('Reorder folders'), findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Sort A–Z')).onPressed, isNull,
        reason: 'already A–Z');
    final handle = find.descendant(
        of: find.widgetWithText(ListTile, 'Winter'), matching: find.byIcon(Icons.drag_indicator_rounded));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(app.routineSections.folderOrder, ['Winter', 'Summer']);
    await tap(tester, find.text('Done'));
    expect(top(tester, 'Winter · 0'), lessThan(top(tester, 'Summer · 1')));
    expect(top(tester, 'Summer · 1'), lessThan(top(tester, 'My routines · 3')));

    // Move to… lists them in that order too.
    await routineMenu(tester, 'Push', 'Move to…');
    expect(tester.getTopLeft(find.widgetWithText(ListTile, 'Winter')).dy,
        lessThan(tester.getTopLeft(find.widgetWithText(ListTile, 'Summer')).dy));
    Navigator.of(tester.element(find.text('Move Push'))).pop();
    await tester.pumpAndSettle();

    await folderMenu(tester, 'Summer', 'Reorder folders');
    await tap(tester, find.text('Sort A–Z'));
    expect(app.routineSections.folderOrder, isEmpty);
    await tap(tester, find.text('Done'));
    expect(top(tester, 'Summer · 1'), lessThan(top(tester, 'Winter · 0')));
  });

  testWidgets("one folder: no Reorder folders; an empty one: no Share", (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await app.routineSections.keepFolder('Winter');
    await openRoutinesTab(tester);
    await tap(tester, find.byTooltip('Winter options'));
    expect(find.text('Share'), findsNothing, reason: 'nothing in it to share');
    expect(find.text('Reorder folders'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await app.routineSections.forgetFolder('Winter');
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Summer options'));
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Reorder folders'), findsNothing, reason: 'one folder has no order');
  });

  testWidgets("a folder's ⋯ › Share: its routines as one message, or a file each", (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await fill(app);
    await app.routines.moveToFolder(['push'], 'Summer');
    await openRoutinesTab(tester);
    await folderMenu(tester, 'Summer', 'Share');
    expect(find.text('Share Summer'), findsOneWidget);
    expect(find.text('Arms · 1 exercise'), findsOneWidget);
    expect(find.text('Push · 1 exercise'), findsOneWidget);

    await tap(tester, find.text('Share as a message'));
    final message = app.sharer.sharedText.single;
    expect(message, startsWith('Summer: 2 routines\n'));
    final back = SharedRoutine.decodeAll(message);
    expect(back.map((r) => r.name), ['Arms', 'Push']);
    expect(back.map((r) => r.folder), ['Summer', 'Summer']);
    expect(back.first.exercises.single.weightKg, isNull, reason: 'weights only when asked');
    expect(find.text('Shared.'), findsOneWidget);

    // Real file I/O: fake time alone never finishes it.
    await tester.tap(find.text('As files'));
    await tester.pump();
    for (var i = 0; i < 300 && app.sharer.shares.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(app.sharer.shares, [2], reason: 'both files in one share');
    expect([for (final (path, _, _) in app.sharer.shared) path.split('/').last],
        ['Arms.wtroutine', 'Push.wtroutine']);
  });

  testWidgets('pasting a shared folder adds every routine into a folder of its name', (tester) async {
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
    expect(find.text('Back A'), findsOneWidget);
    expect(find.text('2 exercises · 1 new exercise to add'), findsOneWidget);
    expect(find.text('Put them in Summer'), findsOneWidget);
    expect(find.text('A new folder.'), findsOneWidget);
    await tap(tester, find.text('Add 2 routines'));

    expect(find.text('Added 2 routines to Summer.'), findsOneWidget);
    expect(folderOf(app, 'Summer'), ['Back A', 'Back B']);
    expect(app.routineSections.keptFolders, {'Summer'});
    expect(app.library.all.where((e) => e.name == 'Meadows Row'), hasLength(1),
        reason: 'the new exercise both use is made once');
    expect(find.text('Summer · 2'), findsOneWidget);

    // Again, on a phone with "summer" already, the switch off: My routines.
    await createFromRoutines(tester, 'Shared routine');
    await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message);
    await tester.pumpAndSettle();
    expect(find.text('Put them in Summer'), findsOneWidget);
    expect(find.text('Your folder of that name.'), findsOneWidget);
    await tap(tester, find.text('Put them in Summer'));
    await tap(tester, find.text('Add 2 routines'));
    expect(find.text('Added 2 routines to your routines.'), findsOneWidget);
    expect(folderOf(app, null), ['Back A', 'Back B']);
  });

  testWidgets('the folder sheets and the empty tile fit 360 × 640 at 200% text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await fill(app);
    await app.routineSections.keepFolder('A folder with a long name of forty char');
    await openRoutinesTab(tester);
    await createFromRoutines(tester, 'Folder');
    await tester.scrollUntilVisible(find.text('Make folder'), 200,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
    expect(find.text('Make folder').hitTestable(), findsOneWidget, reason: 'scrolled to');
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.text('Make folder'))).pop();
    await tester.pumpAndSettle();
    await toTop(tester);
    await tap(tester, find.text('Add a routine', skipOffstage: false));
    expect(find.text('Add to A folder with a long name of forty char'), findsOneWidget);
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.widgetWithText(OutlinedButton, kCreateRoutineLabel))).pop();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Push'), 200, scrollable: list);
    await tester.pumpAndSettle();
    await routineMenu(tester, 'Push', 'Move to…');
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.text('Move Push'))).pop();
    await tester.pumpAndSettle();
    // Reorder folders and a folder's Share.
    await toTop(tester);
    const long = 'A folder with a long name of forty char';
    await folderMenu(tester, long, 'Reorder folders');
    await tester.scrollUntilVisible(find.text('Done'), 200,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
    expect(find.text('Done').hitTestable(), findsOneWidget, reason: 'scrolled to');
    expect(tester.takeException(), isNull);
    await tap(tester, find.text('Done'));
    await tester.scrollUntilVisible(find.byTooltip('Summer options'), 200, scrollable: list);
    await tester.pumpAndSettle();
    await folderMenu(tester, 'Summer', 'Share');
    expect(find.text('Share Summer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS: the folder ⋯ and its sheets at 200% text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await fill(app);
    await openRoutinesTab(tester);
    await folderMenu(tester, 'Summer', 'Rename');
    expect(tester.takeException(), isNull);
    await tap(tester, find.text('Save'));
    await folderMenu(tester, 'Summer', 'Delete folder');
    expect(find.text('Deleted "Summer". Its routines are in My routines.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
