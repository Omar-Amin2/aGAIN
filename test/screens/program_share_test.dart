// A program's ⋯ › Share (owner, 13 Oct; free): its days go as one message or a
// file each, carrying the program they are days of, and Add a shared routine
// can run them as a program of the lifter's own. A Pro starter program goes as
// a note naming it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';
import 'routine_folders_test.dart' show openRoutinesTab, tap, tallPhone;

const _row = SharedExercise(name: 'Meadows Row', muscleGroup: 'Back', equipment: 'Barbell',
    sets: 3, reps: 8);

/// Upper/Lower's two days as a program's Share writes them.
String _message({int? perWeek = 4}) => SharedRoutine.encodeProgramText(
      'Upper Lower',
      [
        SharedRoutine(
            name: 'Upper',
            folder: 'Upper Lower',
            program: SharedProgramDay(name: 'Upper Lower', day: 0, daysPerWeek: perWeek),
            exercises: const [_row]),
        SharedRoutine(
            name: 'Lower',
            folder: 'Upper Lower',
            program: SharedProgramDay(name: 'Upper Lower', day: 1, daysPerWeek: perWeek),
            exercises: const [
              SharedExercise(exerciseId: 'seed-back-squat', name: 'Back Squat',
                  muscleGroup: 'Legs', equipment: 'Barbell', sets: 5, reps: 5),
            ]),
      ],
      WeightUnit.kg,
    );

Future<void> _paste(WidgetTester tester, String message) async {
  await createFromRoutines(tester, 'Shared routine');
  await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message);
  await tester.pumpAndSettle();
}

void main() {
  group('format', () {
    test('a day carries its program, and its name as the folder for older builds', () {
      final r = Routine(id: 'a', name: 'Upper', createdAt: DateTime(2026));
      final shared = SharedRoutine.of(r, const [], const {},
          program: const SharedProgramDay(name: 'Upper Lower', day: 1, daysPerWeek: 4));
      final json = shared.toJson();
      expect(json['program'], {'name': 'Upper Lower', 'day': 1, 'days_per_week': 4});
      expect(json['folder'], 'Upper Lower', reason: 'a build before program shares files it');
      expect(shared.writtenVersion, 1, reason: 'older builds read past "program"');

      final back = SharedRoutine.decodeAll(_message());
      expect(back.map((r) => (r.program?.name, r.program?.day, r.program?.daysPerWeek)),
          [('Upper Lower', 0, 4), ('Upper Lower', 1, 4)]);
      expect(_message().split('\n').first, 'Upper Lower: a program of 2 days');
    });

    test("a program this build can't use is dropped; the routine still reads", () {
      final json = SharedRoutine.decodeAll(_message()).first.toJson();
      SharedProgramDay? read(Object? program) =>
          SharedRoutine.fromJson({...json, 'program': program}).program;
      expect(read({'name': 'P', 'day': -1}), isNull);
      expect(read({'name': '  ', 'day': 0}), isNull);
      expect(read({'day': 0}), isNull);
      expect(read('P'), isNull);
      expect(read({'name': 'P', 'day': '2', 'days_per_week': 9})?.daysPerWeek, isNull);
      expect(read({'name': 'P', 'day': '2'})?.day, 2);
    });
  });

  testWidgets("a program's ⋯ › Share sends its days in order, each a day of it", (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await savePushPullLegs(app);
    await app.routines.createProgram('My PPL', ['legs', 'push'], daysPerWeek: 3);
    await openRoutinesTab(tester);
    await tap(tester, find.byTooltip('My PPL options'));
    await tap(tester, find.text('Share'));
    expect(find.text('Share My PPL'), findsOneWidget);

    await tap(tester, find.text('Share as a message'));
    final message = app.sharer.sharedText.single;
    expect(message, startsWith('My PPL: a program of 2 days\n'));
    final back = SharedRoutine.decodeAll(message);
    expect(back.map((r) => r.name), ['Legs', 'Push']);
    expect(back.map((r) => r.program?.day), [0, 1]);
    expect(back.map((r) => r.program?.daysPerWeek), [3, 3]);
    expect(back.map((r) => r.folder), ['My PPL', 'My PPL']);
  });

  testWidgets('pasted with no program running, it becomes the lifter\'s program, days in order',
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone);
    await openRoutinesTab(tester);
    await _paste(tester, _message());
    expect(find.text('Run it as your program'), findsOneWidget);
    expect(find.text('Upper Lower, with Up next following its days.'), findsOneWidget);
    expect(find.textContaining('Put them in'), findsNothing, reason: 'a program, not a folder');
    await tap(tester, find.text('Add 2 routines'));

    expect(find.text('Added Upper Lower. Up next follows its days.'), findsOneWidget);
    final program = app.routines.programs.single;
    expect(program.name, 'Upper Lower');
    expect(program.isActive, isTrue);
    expect(program.daysPerWeek, 4);
    expect(app.routines.routinesIn(program.id).map((r) => r.name), ['Upper', 'Lower']);
  });

  testWidgets('while a program runs it is off by default: the days go in a folder instead',
      (tester) async {
    final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
    await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await openRoutinesTab(tester);
    final running = app.routines.programs.single.name;
    await _paste(tester, _message());
    expect(find.text('Ends $running; its routines stay.'), findsOneWidget);
    expect(find.text('Put them in Upper Lower'), findsOneWidget);
    await tap(tester, find.text('Add 2 routines'));
    expect(find.text('Added 2 routines to Upper Lower.'), findsOneWidget);
    expect(app.routines.programs.single.name, running);

    // Switched on, it takes over.
    await _paste(tester, _message(perWeek: null));
    await tap(tester, find.text('Run it as your program'));
    await tap(tester, find.text('Add 2 routines'));
    final active = app.routines.programs.where((p) => p.isActive).single;
    expect(active.name, 'Upper Lower');
    expect(active.daysPerWeek, isNull);
  });

  testWidgets('a Pro starter program goes as a note naming it, not as its days', (tester) async {
    final app = await pumpApp(tester, size: tallPhone, librarySeed: bundledLibrary);
    await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.phul, WeightUnit.kg);
    final name = app.routines.programs.single.name;
    await openRoutinesTab(tester);
    await tap(tester, find.byTooltip('$name options'));
    await tap(tester, find.text('Share'));
    expect(find.textContaining('advanced programs'), findsOneWidget);
    await tap(tester, find.text('Share as a message'));
    final note = app.sharer.sharedText.single;
    expect(note, contains('Routines › Create › Starter plan › $name'));
    expect(note, isNot(contains(SharedRoutine.textPrefix)));
  });
}
