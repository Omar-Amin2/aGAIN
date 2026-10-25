/// The swap groups (roadmap §4.9, §4.12; levels doc §9.2): exercises that
/// train the same movement, so one can stand in for another when a machine
/// is taken, a move doesn't suit, or the lifter trains somewhere else. P5b's
/// "Switch exercise" sheet lists a group's other members that the lifter's
/// equipment allows ([SwapGroups.swapsFor]); in P5a the ids make the
/// library's "Beginner-friendly" chip (`beginner_friendly.dart`).
///
/// Plain data. Every starter-program exercise is in exactly one group, and
/// every id is one of the bundled library's (`assets/data/exercises.json` or
/// the seed exercises), both checked by `test/data/starter_programs_test.dart`.
/// Within a group the options run from the most guided (a machine) to the
/// least, so the first swap a Beginner sees is the easiest to set up. The
/// extras beyond the starter programs are beginner-level moves, but for one
/// single-leg deadlift (said where it is).
///
/// With no equipment, the library has nothing like-for-like for the
/// bodyweight squat or the Superman, so their groups offer only gym moves
/// there; P5b's sheet says so rather than offer a different movement.
library;

import '../models/experience_level.dart';

/// One exercise of a [SwapGroup] and what it needs to train it.
class SwapOption {
  /// Needs a gym: a machine, a cable, a barbell, a bench or a bar to hang
  /// from.
  const SwapOption.gym(this.exerciseId) : needs = EquipmentAccess.gym;

  /// Needs a pair of dumbbells or a kettlebell, and nothing a home lacks
  /// (a chair or the floor is fine).
  const SwapOption.dumbbells(this.exerciseId) : needs = EquipmentAccess.dumbbells;

  /// Needs nothing but bodyweight (and a wall, a step or a chair).
  const SwapOption.none(this.exerciseId) : needs = EquipmentAccess.none;

  final String exerciseId;

  /// The least equipment it takes. The library's `equipmentType` can't say
  /// this alone: a pull-up is "Bodyweight" but needs a bar, and a trap bar
  /// deadlift is "Other".
  final EquipmentAccess needs;
}

/// A movement and the exercises that train it.
class SwapGroup {
  const SwapGroup(this.id, this.name, this.options);

  /// Stable: never changes once shipped.
  final String id;

  /// What the sheet calls the movement ("Squat", "Row").
  final String name;
  final List<SwapOption> options;

  Iterable<String> get exerciseIds => options.map((o) => o.exerciseId);
}

abstract final class SwapGroups {
  static const all = <SwapGroup>[
    SwapGroup('squat', 'Squat', [
      SwapOption.gym('seed-leg-press'),
      SwapOption.gym('fedb-Hack_Squat'),
      SwapOption.gym('fedb-Smith_Machine_Squat'),
      SwapOption.gym('seed-back-squat'),
      SwapOption.gym('fedb-Front_Barbell_Squat'),
      SwapOption.dumbbells('fedb-Goblet_Squat'),
      SwapOption.dumbbells('fedb-Dumbbell_Squat'),
      SwapOption.dumbbells('again-Dumbbell_Front_Squat'),
      SwapOption.none('fedb-Bodyweight_Squat'),
    ]),
    SwapGroup('lunge', 'Lunge and split squat', [
      SwapOption.gym('fedb-Smith_Single-Leg_Split_Squat'),
      SwapOption.gym('fedb-Barbell_Walking_Lunge'),
      SwapOption.dumbbells('fedb-Split_Squat_with_Dumbbells'),
      SwapOption.dumbbells('fedb-Dumbbell_Lunges'),
      SwapOption.dumbbells('fedb-Dumbbell_Step_Ups'),
      SwapOption.none('fedb-Bodyweight_Walking_Lunge'),
      SwapOption.none('fedb-Step-up_with_Knee_Raise'),
    ]),
    SwapGroup('hinge', 'Hip hinge', [
      SwapOption.gym('fedb-Cable_Deadlifts'),
      SwapOption.gym('fedb-Trap_Bar_Deadlift'),
      SwapOption.gym('fedb-Romanian_Deadlift'),
      SwapOption.gym('fedb-Barbell_Deadlift'),
      SwapOption.dumbbells('fedb-Stiff-Legged_Dumbbell_Deadlift'),
      SwapOption.dumbbells('again-Dumbbell_Romanian_Deadlift'),
      // Intermediate in the library, but the only other hinge a pair of
      // dumbbells (or a kettlebell) allows.
      SwapOption.dumbbells('fedb-Kettlebell_One-Legged_Deadlift'),
    ]),
    SwapGroup('bridge', 'Glute bridge', [
      SwapOption.gym('fedb-Barbell_Hip_Thrust'),
      SwapOption.dumbbells('again-Dumbbell_Hip_Thrust'),
      SwapOption.none('fedb-Butt_Lift_Bridge'),
      SwapOption.none('fedb-Single_Leg_Glute_Bridge'),
      SwapOption.none('fedb-Glute_Kickback'),
    ]),
    SwapGroup('leg_curl', 'Leg curl', [
      SwapOption.gym('fedb-Lying_Leg_Curls'),
      SwapOption.gym('fedb-Seated_Leg_Curl'),
      SwapOption.gym('fedb-Standing_Leg_Curl'),
    ]),
    SwapGroup('leg_extension', 'Leg extension', [
      SwapOption.gym('fedb-Leg_Extensions'),
      SwapOption.gym('fedb-Single-Leg_Leg_Extension'),
    ]),
    SwapGroup('calf', 'Calf raise', [
      SwapOption.gym('fedb-Standing_Calf_Raises'),
      SwapOption.gym('fedb-Seated_Calf_Raise'),
      SwapOption.gym('fedb-Smith_Machine_Calf_Raise'),
      SwapOption.dumbbells('fedb-Standing_Dumbbell_Calf_Raise'),
      SwapOption.dumbbells('fedb-Dumbbell_Seated_One-Leg_Calf_Raise'),
    ]),
    SwapGroup('chest_press', 'Chest press', [
      SwapOption.gym('seed-chest-press-machine'),
      SwapOption.gym('fedb-Machine_Bench_Press'),
      SwapOption.gym('fedb-Leverage_Incline_Chest_Press'),
      SwapOption.gym('fedb-Smith_Machine_Bench_Press'),
      SwapOption.gym('seed-bench-press'),
      SwapOption.gym('fedb-Barbell_Incline_Bench_Press_-_Medium_Grip'),
      SwapOption.gym('fedb-Close-Grip_Barbell_Bench_Press'),
      SwapOption.gym('fedb-Dumbbell_Bench_Press'),
      SwapOption.gym('fedb-Incline_Dumbbell_Press'),
      SwapOption.dumbbells('fedb-Dumbbell_Floor_Press'),
      SwapOption.none('fedb-Incline_Push-Up'),
      SwapOption.none('fedb-Pushups'),
      SwapOption.none('fedb-Push-Ups_With_Feet_Elevated'),
    ]),
    SwapGroup('chest_fly', 'Chest fly', [
      SwapOption.gym('fedb-Butterfly'),
      SwapOption.gym('fedb-Incline_Dumbbell_Flyes'),
      // On the floor, without a bench.
      SwapOption.dumbbells('fedb-Dumbbell_Flyes'),
      SwapOption.none('fedb-Push-Up_Wide'),
    ]),
    SwapGroup('overhead_press', 'Overhead press', [
      SwapOption.gym('fedb-Leverage_Shoulder_Press'),
      SwapOption.gym('fedb-Machine_Shoulder_Military_Press'),
      SwapOption.gym('seed-overhead-press'),
      SwapOption.dumbbells('fedb-Dumbbell_Shoulder_Press'),
      // On a chair, without a bench.
      SwapOption.dumbbells('fedb-Seated_Dumbbell_Press'),
    ]),
    SwapGroup('lateral_raise', 'Lateral raise', [
      SwapOption.gym('fedb-Cable_Seated_Lateral_Raise'),
      SwapOption.dumbbells('fedb-Side_Lateral_Raise'),
      SwapOption.dumbbells('fedb-Seated_Side_Lateral_Raise'),
    ]),
    SwapGroup('rear_delt', 'Rear delts', [
      SwapOption.gym('fedb-Reverse_Machine_Flyes'),
      SwapOption.gym('fedb-Face_Pull'),
      SwapOption.gym('fedb-Cable_Rear_Delt_Fly'),
      SwapOption.dumbbells('fedb-Reverse_Flyes'),
    ]),
    SwapGroup('row', 'Row', [
      SwapOption.gym('fedb-Leverage_Iso_Row'),
      SwapOption.gym('seed-seated-cable-row'),
      SwapOption.gym('fedb-Bent_Over_Barbell_Row'),
      SwapOption.gym('fedb-Inverted_Row'),
      SwapOption.dumbbells('fedb-One-Arm_Dumbbell_Row'),
      SwapOption.dumbbells('fedb-Bent_Over_Two-Dumbbell_Row'),
    ]),
    SwapGroup('pulldown', 'Pulldown and pull-up', [
      SwapOption.gym('seed-lat-pulldown'),
      SwapOption.gym('fedb-Close-Grip_Front_Lat_Pulldown'),
      SwapOption.gym('fedb-Underhand_Cable_Pulldowns'),
      SwapOption.gym('fedb-Chin-Up'),
      SwapOption.gym('fedb-Pullups'),
    ]),
    SwapGroup('biceps', 'Biceps curl', [
      SwapOption.gym('fedb-Machine_Bicep_Curl'),
      SwapOption.gym('fedb-Cable_Hammer_Curls_-_Rope_Attachment'),
      SwapOption.gym('fedb-Barbell_Curl'),
      SwapOption.gym('fedb-EZ-Bar_Curl'),
      SwapOption.gym('fedb-Incline_Dumbbell_Curl'),
      SwapOption.dumbbells('seed-bicep-curl'),
      SwapOption.dumbbells('fedb-Hammer_Curls'),
    ]),
    SwapGroup('triceps', 'Triceps', [
      SwapOption.gym('seed-tricep-pushdown'),
      SwapOption.gym('fedb-Triceps_Pushdown_-_Rope_Attachment'),
      SwapOption.gym('fedb-Machine_Triceps_Extension'),
      SwapOption.dumbbells('fedb-Standing_Dumbbell_Triceps_Extension'),
      SwapOption.dumbbells('fedb-Tricep_Dumbbell_Kickback'),
      SwapOption.none('fedb-Bench_Dips'),
    ]),
    SwapGroup('abs', 'Abs', [
      SwapOption.gym('seed-cable-crunch'),
      SwapOption.none('fedb-Dead_Bug'),
      SwapOption.none('fedb-Crunches'),
      SwapOption.none('fedb-Reverse_Crunch'),
      SwapOption.none('fedb-Plank'),
    ]),
    SwapGroup('back_extension', 'Back extension', [
      SwapOption.gym('fedb-Hyperextensions_Back_Extensions'),
      SwapOption.none('fedb-Superman'),
    ]),
  ];

  static final Map<String, SwapGroup> _byExercise = {
    for (final g in all)
      for (final id in g.exerciseIds) id: g,
  };

  /// Every exercise in a group.
  static final Set<String> ids = Set.unmodifiable(_byExercise.keys);

  /// The group [exerciseId] is in; null when it is in none.
  static SwapGroup? groupOf(String exerciseId) => _byExercise[exerciseId];

  /// What [exerciseId] can be switched for with [equipment]: the other
  /// exercises of its group that [equipment] covers, in the group's order.
  /// Empty when it is in no group. P5b's sheet also leaves out what the
  /// workout already has.
  static List<String> swapsFor(String exerciseId, EquipmentAccess equipment) {
    final group = groupOf(exerciseId);
    if (group == null) return const [];
    return [
      for (final o in group.options)
        if (o.exerciseId != exerciseId && equipment.covers(o.needs)) o.exerciseId,
    ];
  }
}
