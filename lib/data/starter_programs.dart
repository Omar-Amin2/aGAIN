/// The starter programs (roadmap §4.6, levels doc §7): plain data that
/// `ProgramInstaller` turns into a program and its routines. Every exercise
/// id is one of the bundled library's (`assets/data/exercises.json` or the
/// seed exercises), which `test/data/starter_programs_test.dart` checks.
///
/// Rows read as the docs write them: `exercise` sets × reps (or a range),
/// the start weight in kg, rest in seconds. Rest is the program's
/// ([ProgramTemplate.restSeconds], 90 s) and the rule is the program's
/// unless a row says otherwise. Within each day the barbell compounds come
/// before any accessory work ("main lifts first", tested).
library;

import '../models/experience_level.dart';

/// One exercise of a program day.
class ItemTemplate {
  const ItemTemplate(
    this.exerciseId,
    this.sets,
    this.reps, {
    this.repsMax,
    this.startKg,
    this.rest,
    this.rule,
    this.targetRpe,
  });

  final String exerciseId;

  /// Working sets.
  final int sets;

  /// Reps per set, or the bottom of the range when [repsMax] is set.
  final int reps;

  /// The top of the range ("8–12"); null for a fixed count ("3 × 5").
  final int? repsMax;

  /// What a Beginner starts at, in kg (a dumbbell per hand). Null for none:
  /// bodyweight work, and the Intermediate and Advanced programs, whose
  /// weights come from the lifter's history.
  final double? startKg;

  /// Rest after each set in seconds; null is the program's.
  final int? rest;

  /// How the targets move; null is the program's rule.
  final ProgressionRule? rule;

  /// The planned effort for an RPE rule.
  final double? targetRpe;

  /// "8–12", or "5".
  String get repsLabel => repsMax == null ? '$reps' : '$reps–$repsMax';
}

/// One day of a program: a routine.
class RoutineTemplate {
  const RoutineTemplate(this.name, this.items);

  final String name;
  final List<ItemTemplate> items;
}

/// A starter program: who it is for, what it needs, and its days in the
/// order they rotate.
class ProgramTemplate {
  const ProgramTemplate({
    required this.id,
    required this.code,
    required this.name,
    required this.blurb,
    required this.howItProgresses,
    required this.level,
    required this.equipment,
    required this.rule,
    required this.days,
    this.restSeconds = 90,
  });

  /// Stored as `programs.template_id`; never changes once shipped.
  final String id;

  /// The docs' short name (B1, I2, A1…).
  final String code;
  final String name;
  final String blurb;

  /// One plain line on how the weights move ("Hit the top of the range…").
  final String howItProgresses;
  final ExperienceLevel level;
  final EquipmentAccess equipment;

  /// The rule of every row that doesn't name its own.
  final ProgressionRule rule;
  final List<RoutineTemplate> days;

  /// The rest of every row that doesn't name its own.
  final int restSeconds;

  ProgressionRule ruleOf(ItemTemplate item) => item.rule ?? rule;
  int restOf(ItemTemplate item) => item.rest ?? restSeconds;

  /// Every exercise the program uses, once each.
  Set<String> get exerciseIds => {
        for (final d in days)
          for (final i in d.items) i.exerciseId,
      };
}

/// The starter programs and how one is recommended.
abstract final class StarterPrograms {
  /// **B1 Starter Full Body.** Machines first: most people who find a gym
  /// intimidating don't know how to use the equipment, and a machine guides
  /// the movement.
  static const starterFullBody = ProgramTemplate(
    id: 'beg_full_body',
    code: 'B1',
    name: 'Starter Full Body',
    blurb: 'Two full-body workouts, A and B, on machines first. Learn the moves '
        'with weights you control.',
    howItProgresses: 'Hit the top of the range on every set and the weight goes up next '
        'time. Until then, add a rep.',
    level: ExperienceLevel.beginner,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.doubleProgression,
    days: [
      RoutineTemplate('Full Body A', [
        ItemTemplate('seed-leg-press', 3, 8, repsMax: 12, startKg: 40),
        ItemTemplate('seed-chest-press-machine', 3, 8, repsMax: 12, startKg: 15),
        ItemTemplate('seed-lat-pulldown', 3, 8, repsMax: 12, startKg: 25),
        ItemTemplate('fedb-Dumbbell_Shoulder_Press', 2, 8, repsMax: 12, startKg: 5),
        ItemTemplate('seed-cable-crunch', 2, 10, repsMax: 15, startKg: 10, rest: 60),
      ]),
      RoutineTemplate('Full Body B', [
        ItemTemplate('fedb-Goblet_Squat', 3, 8, repsMax: 12, startKg: 8),
        ItemTemplate('seed-seated-cable-row', 3, 8, repsMax: 12, startKg: 20),
        ItemTemplate('fedb-Dumbbell_Bench_Press', 3, 8, repsMax: 12, startKg: 5),
        ItemTemplate('fedb-Lying_Leg_Curls', 2, 10, repsMax: 15, startKg: 10, rest: 60),
        ItemTemplate('fedb-Dead_Bug', 2, 8, repsMax: 12, rest: 45),
      ]),
    ],
  );

  /// **B2 Dumbbell Basics.** A pair of dumbbells, no bench needed.
  static const dumbbellBasics = ProgramTemplate(
    id: 'beg_dumbbell',
    code: 'B2',
    name: 'Dumbbell Basics',
    blurb: 'Two full-body workouts with a pair of dumbbells. No bench needed.',
    howItProgresses: 'Hit the top of the range on every set and the weight goes up next '
        'time. Until then, add a rep.',
    level: ExperienceLevel.beginner,
    equipment: EquipmentAccess.dumbbells,
    rule: ProgressionRule.doubleProgression,
    days: [
      RoutineTemplate('Dumbbell A', [
        ItemTemplate('fedb-Goblet_Squat', 3, 8, repsMax: 12, startKg: 8),
        ItemTemplate('fedb-Dumbbell_Floor_Press', 3, 8, repsMax: 12, startKg: 5),
        ItemTemplate('fedb-One-Arm_Dumbbell_Row', 3, 8, repsMax: 12, startKg: 8),
        ItemTemplate('fedb-Dumbbell_Shoulder_Press', 2, 8, repsMax: 12, startKg: 5),
        ItemTemplate('fedb-Dead_Bug', 2, 8, repsMax: 12, rest: 45),
      ]),
      RoutineTemplate('Dumbbell B', [
        ItemTemplate('fedb-Dumbbell_Lunges', 3, 8, repsMax: 12, startKg: 4),
        ItemTemplate('fedb-Pushups', 3, 5, repsMax: 15, rest: 75),
        ItemTemplate('fedb-Bent_Over_Two-Dumbbell_Row', 3, 8, repsMax: 12, startKg: 6),
        ItemTemplate('fedb-Stiff-Legged_Dumbbell_Deadlift', 3, 8, repsMax: 12, startKg: 8),
        ItemTemplate('seed-bicep-curl', 2, 10, repsMax: 15, startKg: 5, rest: 60),
      ]),
    ],
  );

  /// **B3 No-Equipment Starter.** One routine in reps mode: reps, then
  /// sets, then a harder version ([harderVariant]).
  static const noEquipment = ProgramTemplate(
    id: 'beg_bodyweight',
    code: 'B3',
    name: 'No-Equipment Starter',
    blurb: 'One full-body workout with nothing but your bodyweight, anywhere.',
    howItProgresses: 'Add a rep each workout up to the top of the range, then a set. '
        'After that, a harder version of the move.',
    level: ExperienceLevel.beginner,
    equipment: EquipmentAccess.none,
    rule: ProgressionRule.doubleProgression,
    restSeconds: 60,
    days: [
      RoutineTemplate('Full Body', [
        ItemTemplate('fedb-Bodyweight_Squat', 3, 10, repsMax: 20),
        ItemTemplate('fedb-Incline_Push-Up', 3, 6, repsMax: 15),
        ItemTemplate('fedb-Butt_Lift_Bridge', 3, 10, repsMax: 20),
        ItemTemplate('fedb-Bodyweight_Walking_Lunge', 2, 8, repsMax: 12),
        ItemTemplate('fedb-Superman', 2, 8, repsMax: 15, rest: 45),
        ItemTemplate('fedb-Crunches', 2, 10, repsMax: 20, rest: 45),
      ]),
    ],
  );

  /// **B4 Barbell Basics 3×5.** Linear: weight goes up every workout. Under
  /// "Other plans".
  static const barbellBasics = ProgramTemplate(
    id: 'beg_barbell',
    code: 'B4',
    name: 'Barbell Basics 3×5',
    blurb: 'Squat, press and pull with a barbell: three sets of five, starting with '
        'the empty bar.',
    howItProgresses: 'Finish every set of 5 and the bar gets heavier next time. The '
        'pulldown and crunch add reps first.',
    level: ExperienceLevel.beginner,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.linear,
    days: [
      RoutineTemplate('Barbell A', [
        ItemTemplate('seed-back-squat', 3, 5, startKg: 20, rest: 120),
        ItemTemplate('seed-bench-press', 3, 5, startKg: 20, rest: 120),
        ItemTemplate('fedb-Bent_Over_Barbell_Row', 3, 5, startKg: 30, rest: 120),
        ItemTemplate('seed-lat-pulldown', 2, 8,
            repsMax: 12, startKg: 25, rest: 75, rule: ProgressionRule.doubleProgression),
      ]),
      RoutineTemplate('Barbell B', [
        ItemTemplate('seed-back-squat', 3, 5, startKg: 20, rest: 120),
        ItemTemplate('seed-overhead-press', 3, 5, startKg: 20, rest: 120),
        ItemTemplate('fedb-Barbell_Deadlift', 1, 5, startKg: 40, rest: 150),
        ItemTemplate('seed-cable-crunch', 2, 10,
            repsMax: 15, startKg: 10, rest: 60, rule: ProgressionRule.doubleProgression),
      ]),
    ],
  );

  static const _doubleNote = 'Hit the top of the range on every set and the weight goes up '
      'next time. Until then, add a rep. Weights start from what you lifted last.';

  /// **I1 Upper/Lower** (levels doc §7.3): four days.
  static const upperLower = ProgramTemplate(
    id: 'int_upper_lower',
    code: 'I1',
    name: 'Upper/Lower',
    blurb: 'Four workouts: two for the upper body, two for the lower body.',
    howItProgresses: _doubleNote,
    level: ExperienceLevel.intermediate,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.doubleProgression,
    days: [
      RoutineTemplate('Upper A', [
        ItemTemplate('seed-bench-press', 4, 6, repsMax: 10, rest: 150),
        ItemTemplate('fedb-Bent_Over_Barbell_Row', 4, 6, repsMax: 10, rest: 150),
        ItemTemplate('fedb-Dumbbell_Shoulder_Press', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('seed-lat-pulldown', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('seed-tricep-pushdown', 2, 10, repsMax: 15),
        ItemTemplate('seed-bicep-curl', 2, 10, repsMax: 15),
      ]),
      RoutineTemplate('Lower A', [
        ItemTemplate('seed-back-squat', 4, 6, repsMax: 10, rest: 180),
        ItemTemplate('fedb-Romanian_Deadlift', 3, 8, repsMax: 12, rest: 150),
        ItemTemplate('seed-leg-press', 3, 10, repsMax: 15, rest: 120),
        ItemTemplate('fedb-Lying_Leg_Curls', 3, 10, repsMax: 15),
        ItemTemplate('fedb-Standing_Calf_Raises', 3, 10, repsMax: 15),
      ]),
      RoutineTemplate('Upper B', [
        ItemTemplate('seed-overhead-press', 4, 6, repsMax: 10, rest: 150),
        ItemTemplate('fedb-Pullups', 3, 6, repsMax: 10, rest: 150),
        ItemTemplate('fedb-Incline_Dumbbell_Press', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('seed-seated-cable-row', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Side_Lateral_Raise', 3, 12, repsMax: 15),
        ItemTemplate('fedb-Hammer_Curls', 2, 10, repsMax: 15),
      ]),
      RoutineTemplate('Lower B', [
        ItemTemplate('fedb-Barbell_Deadlift', 3, 5, repsMax: 8, rest: 180),
        ItemTemplate('fedb-Split_Squat_with_Dumbbells', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Barbell_Hip_Thrust', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Leg_Extensions', 3, 10, repsMax: 15),
        ItemTemplate('fedb-Seated_Calf_Raise', 3, 10, repsMax: 15),
        ItemTemplate('seed-cable-crunch', 3, 10, repsMax: 15),
      ]),
    ],
  );

  /// **I2 Push Pull Legs**: three days, run twice a week at six.
  static const pushPullLegs = ProgramTemplate(
    id: 'int_ppl',
    code: 'I2',
    name: 'Push Pull Legs',
    blurb: 'Push, pull and legs on three days. Train six days and it runs twice a week.',
    howItProgresses: _doubleNote,
    level: ExperienceLevel.intermediate,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.doubleProgression,
    days: [
      RoutineTemplate('Push', [
        ItemTemplate('seed-bench-press', 4, 6, repsMax: 10, rest: 150),
        ItemTemplate('seed-overhead-press', 3, 6, repsMax: 10, rest: 150),
        ItemTemplate('fedb-Incline_Dumbbell_Press', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Side_Lateral_Raise', 3, 12, repsMax: 15),
        ItemTemplate('seed-tricep-pushdown', 3, 10, repsMax: 15),
      ]),
      RoutineTemplate('Pull', [
        ItemTemplate('fedb-Bent_Over_Barbell_Row', 4, 6, repsMax: 10, rest: 150),
        ItemTemplate('seed-lat-pulldown', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('seed-seated-cable-row', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Face_Pull', 3, 12, repsMax: 15),
        ItemTemplate('seed-bicep-curl', 3, 10, repsMax: 15),
      ]),
      RoutineTemplate('Legs', [
        ItemTemplate('seed-back-squat', 4, 6, repsMax: 10, rest: 180),
        ItemTemplate('fedb-Romanian_Deadlift', 3, 8, repsMax: 12, rest: 150),
        ItemTemplate('seed-leg-press', 3, 10, repsMax: 15, rest: 120),
        ItemTemplate('fedb-Lying_Leg_Curls', 3, 10, repsMax: 15),
        ItemTemplate('fedb-Standing_Calf_Raises', 3, 10, repsMax: 15),
      ]),
    ],
  );

  /// **I3 Dumbbell Upper/Lower**: two days with dumbbells.
  static const dumbbellUpperLower = ProgramTemplate(
    id: 'int_db_upper_lower',
    code: 'I3',
    name: 'Dumbbell Upper/Lower',
    blurb: 'An upper-body and a lower-body day with dumbbells and a bench or step.',
    howItProgresses: _doubleNote,
    level: ExperienceLevel.intermediate,
    equipment: EquipmentAccess.dumbbells,
    rule: ProgressionRule.doubleProgression,
    days: [
      RoutineTemplate('Upper', [
        ItemTemplate('fedb-Dumbbell_Floor_Press', 4, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-One-Arm_Dumbbell_Row', 4, 8, repsMax: 12),
        ItemTemplate('fedb-Seated_Dumbbell_Press', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Dumbbell_Flyes', 3, 10, repsMax: 15),
        ItemTemplate('fedb-Hammer_Curls', 3, 10, repsMax: 15, rest: 60),
        ItemTemplate('fedb-Standing_Dumbbell_Triceps_Extension', 3, 10, repsMax: 15, rest: 60),
      ]),
      RoutineTemplate('Lower', [
        ItemTemplate('fedb-Goblet_Squat', 4, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Stiff-Legged_Dumbbell_Deadlift', 4, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Split_Squat_with_Dumbbells', 3, 8, repsMax: 12),
        ItemTemplate('fedb-Dumbbell_Step_Ups', 3, 10, repsMax: 12),
        ItemTemplate('fedb-Standing_Dumbbell_Calf_Raise', 3, 12, repsMax: 15, rest: 60),
        ItemTemplate('fedb-Dead_Bug', 3, 10, repsMax: 15, rest: 60),
      ]),
    ],
  );

  /// **A1 PHUL** (power, hypertrophy, upper, lower): four days. Barbell
  /// compounds follow RPE with a target of 8; everything else is double.
  static const phul = ProgramTemplate(
    id: 'adv_phul',
    code: 'A1',
    name: 'PHUL',
    blurb: 'Power and hypertrophy, upper and lower: two heavy days and two volume days '
        'a week.',
    howItProgresses: 'The barbell lifts move with how hard your top set felt, aiming for '
        'RPE 8. The rest add reps up the range, then weight.',
    level: ExperienceLevel.advanced,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.doubleProgression,
    days: [
      RoutineTemplate('Power Upper', [
        ItemTemplate('seed-bench-press', 4, 3,
            repsMax: 5, rest: 180, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('fedb-Bent_Over_Barbell_Row', 4, 3,
            repsMax: 5, rest: 180, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('seed-overhead-press', 3, 5,
            repsMax: 8, rest: 150, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('seed-lat-pulldown', 3, 6, repsMax: 10, rest: 120),
        ItemTemplate('fedb-Close-Grip_Barbell_Bench_Press', 2, 6,
            repsMax: 10, rest: 120, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('fedb-Barbell_Curl', 2, 6, repsMax: 10),
      ]),
      RoutineTemplate('Power Lower', [
        ItemTemplate('seed-back-squat', 4, 3,
            repsMax: 5, rest: 240, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('fedb-Barbell_Deadlift', 3, 3,
            repsMax: 5, rest: 240, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('seed-leg-press', 3, 8, repsMax: 12, rest: 150),
        ItemTemplate('fedb-Lying_Leg_Curls', 3, 6, repsMax: 10),
        ItemTemplate('fedb-Standing_Calf_Raises', 4, 6, repsMax: 10),
      ]),
      RoutineTemplate('Hypertrophy Upper', [
        ItemTemplate('fedb-Incline_Dumbbell_Press', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-Butterfly', 3, 10, repsMax: 15),
        ItemTemplate('seed-seated-cable-row', 3, 8, repsMax: 12, rest: 120),
        ItemTemplate('fedb-One-Arm_Dumbbell_Row', 3, 8, repsMax: 12),
        ItemTemplate('fedb-Side_Lateral_Raise', 3, 12, repsMax: 15, rest: 60),
        ItemTemplate('fedb-Triceps_Pushdown_-_Rope_Attachment', 3, 10, repsMax: 15, rest: 60),
        ItemTemplate('fedb-Incline_Dumbbell_Curl', 3, 10, repsMax: 15, rest: 60),
      ]),
      RoutineTemplate('Hypertrophy Lower', [
        ItemTemplate('fedb-Front_Barbell_Squat', 3, 8,
            repsMax: 12, rest: 150, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('fedb-Romanian_Deadlift', 3, 8,
            repsMax: 12, rest: 150, rule: ProgressionRule.rpe, targetRpe: 8),
        ItemTemplate('fedb-Split_Squat_with_Dumbbells', 3, 10, repsMax: 12),
        ItemTemplate('fedb-Leg_Extensions', 3, 12, repsMax: 15, rest: 60),
        ItemTemplate('fedb-Seated_Leg_Curl', 3, 12, repsMax: 15, rest: 60),
        ItemTemplate('fedb-Seated_Calf_Raise', 4, 10, repsMax: 15, rest: 60),
      ]),
    ],
  );

  /// Every starter program, by level, the order "All plans" lists them.
  static const all = [
    starterFullBody,
    dumbbellBasics,
    noEquipment,
    barbellBasics,
    upperLower,
    pushPullLegs,
    dumbbellUpperLower,
    phul,
  ];

  /// The program installed as [id] (`programs.template_id`); null for an id
  /// this build doesn't ship.
  static ProgramTemplate? byId(String? id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// The programs for a lifter at [level] who trains [daysPerWeek] days a
  /// week with [equipment], best first (roadmap §4.6's recommender). Never
  /// empty. The days only set how often the plan comes round: rotation is
  /// cyclic, so any count works with any program.
  ///
  /// | | Gym | Dumbbells | None |
  /// |---|---|---|---|
  /// | Beginner | B1, then B4 | B2 | B3 |
  /// | Intermediate | 2 or 4 days: I1, then I2; 3, 5 or 6: I2, then I1 | I3 | B3 |
  /// | Advanced | 4 days: A1, then I2; otherwise I2, then A1 | I3 | B3 |
  ///
  /// Advanced lifters see their own logbook first; these are what "Pick a
  /// program" offers them.
  static List<ProgramTemplate> recommend(
      ExperienceLevel level, int daysPerWeek, EquipmentAccess equipment) {
    switch (equipment) {
      case EquipmentAccess.none:
        return const [noEquipment];
      case EquipmentAccess.dumbbells:
        return level == ExperienceLevel.beginner
            ? const [dumbbellBasics]
            : const [dumbbellUpperLower];
      case EquipmentAccess.gym:
        return switch (level) {
          ExperienceLevel.beginner => const [starterFullBody, barbellBasics],
          ExperienceLevel.intermediate => daysPerWeek == 2 || daysPerWeek == 4
              ? const [upperLower, pushPullLegs]
              : const [pushPullLegs, upperLower],
          ExperienceLevel.advanced =>
            daysPerWeek == 4 ? const [phul, pushPullLegs] : const [pushPullLegs, phul],
        };
    }
  }

  /// The harder version of a bodyweight exercise, for reps mode's tip once
  /// the lifter tops out ("Ready for the harder version: Push-ups"). P5b's
  /// progression reads it; the lifter swaps by hand.
  static const harderVariant = {
    'fedb-Incline_Push-Up': 'fedb-Pushups',
    'fedb-Pushups': 'fedb-Push-Ups_With_Feet_Elevated',
    'fedb-Butt_Lift_Bridge': 'fedb-Single_Leg_Glute_Bridge',
  };
}
