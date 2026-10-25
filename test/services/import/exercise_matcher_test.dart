import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/import/exercise_matcher.dart';
import 'package:workout_tracker/services/import/known_aliases.dart';

void main() {
  final library = [
    ...seedExercises,
    ...LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync()).exercises,
  ];
  final byId = {for (final e in library) e.id: e};
  final matcher = ExerciseMatcher(library);

  (MatchStatus, MatchReason, String?) verdict(String name, [ExerciseMatcher? m]) {
    final r = (m ?? matcher).match(name);
    return (r.status, r.reason, r.exercise?.name);
  }

  test('every known alias is a bundled exercise', () {
    expect(kKnownAliases.length, greaterThanOrEqualTo(40));
    for (final MapEntry(key: name, value: id) in kKnownAliases.entries) {
      expect(byId[id], isNotNull, reason: '$name → $id');
      expect(name.toLowerCase(), isNot(contains('assisted')),
          reason: 'assistance weight would read as added weight');
    }
  });

  test('the known aliases match the names Strong and Hevy use', () {
    expect(verdict('Bench Press (Barbell)'),
        (MatchStatus.matched, MatchReason.known, 'Barbell Bench Press'));
    expect(verdict('Squat (Barbell)'), (MatchStatus.matched, MatchReason.known, 'Back Squat'));
    expect(verdict('Deadlift (Barbell)').$3, 'Barbell Deadlift');
    expect(verdict('Lat Pulldown (Cable)').$3, 'Lat Pulldown');
    expect(verdict('Overhead Press (Barbell)').$3, 'Overhead Press');
    expect(verdict('Romanian Deadlift (Barbell)').$3, 'Romanian Deadlift');
    expect(verdict('leg press (machine)').$3, 'Leg Press', reason: 'case does not matter');
  });

  test("Strong and Hevy's dumbbell names land on the dumbbell lift, not the barbell's", () {
    for (final (name, expected) in [
      ('Romanian Deadlift (Dumbbell)', 'Dumbbell Romanian Deadlift'),
      ('Hip Thrust (Dumbbell)', 'Dumbbell Hip Thrust'),
      ('Front Squat (Dumbbell)', 'Dumbbell Front Squat'),
      ('Good Morning (Dumbbell)', 'Dumbbell Good Morning'),
      ('Sumo Deadlift (Dumbbell)', 'Dumbbell Sumo Deadlift'),
      ('Skullcrusher (Dumbbell)', 'Lying Dumbbell Tricep Extension'),
    ]) {
      expect(verdict(name), (MatchStatus.matched, MatchReason.known, expected), reason: name);
    }
  });

  test('exact names, ignoring case, punctuation, plurals and word order', () {
    expect(verdict('Pull Up'), (MatchStatus.matched, MatchReason.exact, 'Pullups'));
    expect(verdict('push-ups'), (MatchStatus.matched, MatchReason.exact, 'Pushups'));
    expect(verdict('Triceps Pushdown').$3, 'Tricep Pushdown');
    expect(verdict('CHIN UP').$3, 'Chin-Up');
    expect(verdict('Seated Calf Raise').$1, MatchStatus.matched);
    expect(verdict('Incline Curl (Dumbbell)'),
        (MatchStatus.matched, MatchReason.exact, 'Incline Dumbbell Curl'));
    expect(verdict('Crunch (Weighted)'), (MatchStatus.matched, MatchReason.exact, 'Weighted Crunches'));
    expect(verdict('Pec Deck (Machine)'), (MatchStatus.matched, MatchReason.exact, 'Butterfly'));
    expect(verdict('Reverse Fly (Machine)').$3, 'Reverse Machine Flyes');
  });

  test('a close but uncertain name is a check, with the best guess first', () {
    final press = matcher.match('Seated Shoulder Press (Machine)');
    expect(press.status, MatchStatus.check);
    expect(press.exercise?.equipmentType, 'Machine', reason: 'the equipment in the name counts');
    expect(press.candidates.first, press.exercise);
    expect(press.candidates.length, greaterThan(1));
    expect(verdict('Zercher Squat (Dumbbell)').$1, MatchStatus.check,
        reason: 'the library has it with a barbell only');
    expect(verdict('Preacher Curl (EZ Bar)').$1, MatchStatus.check,
        reason: 'extra words ("Reverse") need a look');
    expect(verdict('Kettlebell Swing').$3, 'One-Arm Kettlebell Swings',
        reason: 'equipment named in the name counts too');
  });

  test("a name the library doesn't have is created, with a guessed group and equipment", () {
    final m = matcher.match('Burpee Broad Jump (Bodyweight)');
    expect((m.status, m.reason, m.exercise), (MatchStatus.create, MatchReason.none, null));
    expect(m.suggestion.name, 'Burpee Broad Jump (Bodyweight)');
    expect(m.suggestion.equipment, 'Bodyweight');
    final arabic = matcher.match('سكوات بلغاري');
    expect(arabic.status, MatchStatus.create);
    expect(arabic.suggestion.name, 'سكوات بلغاري');
  });

  group('Assisted guard', () {
    test('an assisted name never meets the unassisted exercise', () {
      final m = matcher.match('Pull Up (Assisted)');
      expect(m.isAssisted, isTrue);
      expect(m.exercise?.name, isNot('Pullups'));
      expect(m.candidates.every((e) => e.name.toLowerCase().contains('assist')), isTrue,
          reason: m.candidates.map((e) => e.name).join(', '));
      expect(m.status, isNot(MatchStatus.matched));
      expect(m.suggestion.equipment, 'Machine');
    });

    test('with no assisted exercise in the library, a custom one is created', () {
      final plain = ExerciseMatcher(seedExercises);
      expect(plain.match('Lat Pulldown (Assisted)').status, MatchStatus.create);
    });

    test('an exact name or a saved alias still matches', () {
      const mine = Exercise(id: 'mine', name: 'Pull Up (Assisted)', muscleGroup: 'Back',
          equipmentType: 'Machine', isCustom: true);
      expect(verdict('pull up (assisted)', ExerciseMatcher([...library, mine])),
          (MatchStatus.matched, MatchReason.exact, 'Pull Up (Assisted)'));
      final aliased = ExerciseMatcher(library, aliases: {'pull up (assisted)': 'fedb-Pullups'});
      expect(verdict('Pull Up (Assisted)', aliased), (MatchStatus.matched, MatchReason.alias, 'Pullups'),
          reason: 'the lifter chose it');
    });
  });

  test('our own export matches by id first, then keeps its group and equipment', () {
    final byIdMatch = matcher.match('Renamed Since', exerciseId: 'seed-back-squat');
    expect((byIdMatch.status, byIdMatch.reason, byIdMatch.exercise?.id),
        (MatchStatus.matched, MatchReason.id, 'seed-back-squat'));
    final custom = matcher.match('Zorblax', exerciseId: 'uuid-1', muscleGroup: 'Back', equipment: 'Band');
    expect((custom.suggestion.id, custom.suggestion.muscleGroup, custom.suggestion.equipment),
        ('uuid-1', 'Back', 'Band'));
  });

  test('a visible exercise wins over a hidden one of the same name', () {
    final hidden = Exercise(id: 'old', name: 'Barbell Bench Press', muscleGroup: 'Chest',
        equipmentType: 'Barbell', isCustom: true, archivedAt: DateTime(2026));
    final m = ExerciseMatcher([hidden, ...library]).match('barbell bench press');
    expect(m.exercise?.id, 'seed-bench-press');
  });

  test('muscle groups guessed from the name', () {
    final guesses = {
      'Seated Shoulder Press': MuscleGroups.shoulders,
      'Bench Press': MuscleGroups.chest,
      'Leg Press': MuscleGroups.legs,
      'Leg Extension': MuscleGroups.legs,
      'Leg Curl': MuscleGroups.legs,
      'Hanging Leg Raise': MuscleGroups.core,
      'Lateral Raise': MuscleGroups.shoulders,
      'Iso-Lateral Row': MuscleGroups.back,
      'Lat Pulldown': MuscleGroups.back,
      'Triceps Extension': MuscleGroups.arms,
      'Hammer Curls': MuscleGroups.arms,
      'Crunch': MuscleGroups.core,
      'Cable Fly': MuscleGroups.chest,
      'Hip Thrust': MuscleGroups.legs,
      'Running': MuscleGroups.legs,
      'Indoor Cycling': MuscleGroups.legs,
      'Zorblax': null,
    };
    for (final MapEntry(key: name, value: group) in guesses.entries) {
      expect(ExerciseMatcher.guessMuscleGroup(name), group, reason: name);
    }
  });

  test('matching every name of a big file takes milliseconds', () {
    final names = [for (var i = 0; i < 300; i++) 'Exercise Number $i (Machine)'];
    final sw = Stopwatch()..start();
    for (final n in names) {
      matcher.match(n);
    }
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
