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
import '../config/pro_features.dart';
import '../models/routine_exercise.dart';
import '../models/set_plan.dart';
import '../l10n/l10n.dart';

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
    this.plan,
    this.warmups = 0,
  });

  final String exerciseId;

  /// Warm-up sets planned before the working ones, ramping up to the first
  /// (the routine item's `warmupSets`): the heavy main lifts of 5/3/1 and
  /// Strength Wave, so they aren't added by hand in every routine.
  final int warmups;

  /// Its sets one by one (P8's 5/3/1 and GZCLP): reps, AMRAP, and loads as
  /// percentages of a training max the lifter gives when starting the
  /// program ([ProgramTemplate.trainingMaxLifts]). Null for one target for
  /// every set. With it, [sets] and [reps] are the plan's count and first
  /// set's reps.
  final List<PlannedSet>? plan;

  /// Whether its loads are shares of a training max.
  bool get usesTrainingMax => plan?.any((s) => s.percent != null) ?? false;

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

  /// The lifts whose loads are shares of a training max (5/3/1's four), in
  /// the order the program first does them; empty for most programs.
  /// Starting the program asks for each one's training max.
  List<String> get trainingMaxLifts => [
        ...{
          for (final d in days)
            for (final i in d.items)
              if (i.usesTrainingMax) i.exerciseId,
        },
      ];
}

/// Wendler's 5/3/1 weeks (P8 roadmap: free fixed templates): three working
/// sets as percentages of the training max, the last as many reps as
/// possible, and a deload week.
abstract final class _Wendler {
  /// Warm-ups before a main lift's working sets (Wendler's 40/50/60%,
  /// here the app's ramp to the first set); none in the deload, whose sets
  /// are a warm-up's weights.
  static const mainWarmups = 3;

  static const week1 = [
    PlannedSet(reps: 5, percent: 65),
    PlannedSet(reps: 5, percent: 75),
    PlannedSet(reps: 5, percent: 85, amrap: true),
  ];
  static const week2 = [
    PlannedSet(reps: 3, percent: 70),
    PlannedSet(reps: 3, percent: 80),
    PlannedSet(reps: 3, percent: 90, amrap: true),
  ];
  static const week3 = [
    PlannedSet(reps: 5, percent: 75),
    PlannedSet(reps: 3, percent: 85),
    PlannedSet(reps: 1, percent: 95, amrap: true),
  ];
  static const deload = [
    PlannedSet(reps: 5, percent: 40),
    PlannedSet(reps: 5, percent: 50),
    PlannedSet(reps: 5, percent: 60),
  ];

  static ItemTemplate main(String id, List<PlannedSet> week, {required int warmups}) => ItemTemplate(
      id, week.length, week.first.reps, plan: week, rest: 180, rule: ProgressionRule.none, warmups: warmups);

  /// One week: squat, bench, deadlift and press days, each with one
  /// assistance lift; [warmups] before each main lift.
  static List<RoutineTemplate> days(String week, List<PlannedSet> sets, {int warmups = mainWarmups}) {
    ItemTemplate main(String id, List<PlannedSet> sets) => _Wendler.main(id, sets, warmups: warmups);
    return [
        RoutineTemplate(tr('5/3/1 {0} Squat', [week]), [
          main('seed-back-squat', sets),
          const ItemTemplate('seed-leg-press', 3, 10, rest: 90),
          const ItemTemplate('seed-cable-crunch', 3, 12, rest: 60),
        ]),
        RoutineTemplate(tr('5/3/1 {0} Bench', [week]), [
          main('seed-bench-press', sets),
          const ItemTemplate('seed-tricep-pushdown', 3, 12, rest: 90),
          const ItemTemplate('fedb-One-Arm_Dumbbell_Row', 3, 10, rest: 90),
        ]),
        RoutineTemplate(tr('5/3/1 {0} Deadlift', [week]), [
          main('fedb-Barbell_Deadlift', sets),
          const ItemTemplate('fedb-Romanian_Deadlift', 3, 8, rest: 120),
          const ItemTemplate('seed-cable-crunch', 3, 12, rest: 60),
        ]),
        RoutineTemplate(tr('5/3/1 {0} Press', [week]), [
          main('seed-overhead-press', sets),
          const ItemTemplate('fedb-Pullups', 3, 8, rest: 120),
          const ItemTemplate('fedb-Face_Pull', 3, 15, rest: 60),
        ]),
      ];
  }
}

/// GZCLP's tiers (P8 roadmap: free fixed templates): T1 heavy at 5 × 3
/// with the last set AMRAP, T2 at 3 × 10, T3 at 3 × 15 with the last set
/// AMRAP. Loads are the lifter's own (from history), not percentages.
abstract final class _Gzcl {
  static const t1 = [
    PlannedSet(reps: 3),
    PlannedSet(reps: 3),
    PlannedSet(reps: 3),
    PlannedSet(reps: 3),
    PlannedSet(reps: 3, amrap: true),
  ];
  static const t2 = [PlannedSet(reps: 10), PlannedSet(reps: 10), PlannedSet(reps: 10)];
  static const t3 = [PlannedSet(reps: 15), PlannedSet(reps: 15), PlannedSet(reps: 15, amrap: true)];

  static ItemTemplate tier(String id, List<PlannedSet> sets, int rest) =>
      ItemTemplate(id, sets.length, sets.first.reps, plan: sets, rest: rest, rule: ProgressionRule.none);
}

/// A2 Strength Wave's weeks (Pro's periodized blocks, roadmap §5.1
/// `top_set`): a heavy top set of the main lift, then back-off sets of
/// five whose number climbs each week (the volume ramp), the top set
/// heavier each week and as many reps as possible in week 3; week 4
/// deloads (every set at 60% or less, so `TrainingMaxRaise` knows the
/// cycle is done). Accessories go from 3 sets to 4.
abstract final class _Wave {
  /// Warm-ups before a main lift's top set; none in the deload.
  static const mainWarmups = 3;

  static const week1 = [
    PlannedSet(reps: 5, percent: 75),
    PlannedSet(reps: 5, percent: 65),
    PlannedSet(reps: 5, percent: 65),
    PlannedSet(reps: 5, percent: 65),
  ];
  static const week2 = [
    PlannedSet(reps: 4, percent: 80),
    PlannedSet(reps: 5, percent: 67.5),
    PlannedSet(reps: 5, percent: 67.5),
    PlannedSet(reps: 5, percent: 67.5),
    PlannedSet(reps: 5, percent: 67.5),
  ];
  static const week3 = [
    PlannedSet(reps: 3, percent: 85, amrap: true),
    PlannedSet(reps: 5, percent: 70),
    PlannedSet(reps: 5, percent: 70),
    PlannedSet(reps: 5, percent: 70),
    PlannedSet(reps: 5, percent: 70),
    PlannedSet(reps: 5, percent: 70),
  ];
  static const deload = [
    PlannedSet(reps: 5, percent: 50),
    PlannedSet(reps: 5, percent: 55),
    PlannedSet(reps: 5, percent: 55),
  ];

  static ItemTemplate main(String id, List<PlannedSet> week, {required int warmups}) => ItemTemplate(
      id, week.length, week.first.reps, plan: week, rest: 180, rule: ProgressionRule.none, warmups: warmups);

  /// One week: squat, bench, deadlift and press days, two accessories each;
  /// [warmups] before each main lift.
  static List<RoutineTemplate> days(String week, List<PlannedSet> sets,
      {required int accessorySets, int warmups = mainWarmups}) {
    ItemTemplate main(String id, List<PlannedSet> sets) => _Wave.main(id, sets, warmups: warmups);
    ItemTemplate acc(String id, int reps, int repsMax, int rest) =>
        ItemTemplate(id, accessorySets, reps, repsMax: repsMax, rest: rest);
    return [
      RoutineTemplate(tr('Wave {0} Squat', [week]), [
        main('seed-back-squat', sets),
        acc('fedb-Romanian_Deadlift', 8, 10, 120),
        acc('seed-cable-crunch', 10, 15, 60),
      ]),
      RoutineTemplate(tr('Wave {0} Bench', [week]), [
        main('seed-bench-press', sets),
        acc('fedb-One-Arm_Dumbbell_Row', 8, 12, 90),
        acc('seed-tricep-pushdown', 10, 15, 60),
      ]),
      RoutineTemplate(tr('Wave {0} Deadlift', [week]), [
        main('fedb-Barbell_Deadlift', sets),
        acc('seed-leg-press', 10, 12, 90),
        acc('fedb-Face_Pull', 12, 15, 60),
      ]),
      RoutineTemplate(tr('Wave {0} Press', [week]), [
        main('seed-overhead-press', sets),
        acc('seed-lat-pulldown', 8, 12, 90),
        acc('fedb-Pullups', 5, 10, 120),
      ]),
    ];
  }
}

/// A3 Hypertrophy PPL's weeks (Pro's periodized blocks, roadmap §5.1's
/// mesocycle volume ramps): Renaissance Periodization's hypertrophy
/// mesocycle (Israetel, Hoffmann and Smith, "Scientific Principles of
/// Hypertrophy Training") on the six-day push, pull and legs split, each
/// muscle twice a week. Each day's main lift works from its training max
/// and adds a set a week as its load climbs, 3, 4, then 5 sets of 10 at 70,
/// 72.5 and 75% (about 3, 2, then 1 rep in reserve; the last set of week 3
/// as many as possible, which the raise reads); the other lifts keep 3 sets
/// and move up their rep range (double). Week 4 deloads: the main lift 2 ×
/// 10 at 55% (60% or less, so `TrainingMaxRaise` knows the cycle is done),
/// the rest 2 sets at the weights they had, on no rule.
abstract final class _Ppl {
  /// Warm-ups before a main lift's first set; none in the deload.
  static const mainWarmups = 2;

  static const week1 = [
    PlannedSet(reps: 10, percent: 70),
    PlannedSet(reps: 10, percent: 70),
    PlannedSet(reps: 10, percent: 70),
  ];
  static const week2 = [
    PlannedSet(reps: 10, percent: 72.5),
    PlannedSet(reps: 10, percent: 72.5),
    PlannedSet(reps: 10, percent: 72.5),
    PlannedSet(reps: 10, percent: 72.5),
  ];
  static const week3 = [
    PlannedSet(reps: 10, percent: 75),
    PlannedSet(reps: 10, percent: 75),
    PlannedSet(reps: 10, percent: 75),
    PlannedSet(reps: 10, percent: 75),
    PlannedSet(reps: 10, percent: 75, amrap: true),
  ];
  static const deload = [
    PlannedSet(reps: 10, percent: 55),
    PlannedSet(reps: 10, percent: 55),
  ];

  /// One week: Push A, Pull A, Legs A, Push B, Pull B, Legs B, a main lift
  /// with a training max first in each.
  static List<RoutineTemplate> days(String week, List<PlannedSet> sets, {bool deload = false}) {
    ItemTemplate main(String id) => ItemTemplate(id, sets.length, sets.first.reps,
        plan: sets, rest: 150, rule: ProgressionRule.none, warmups: deload ? 0 : mainWarmups);
    ItemTemplate acc(String id, int reps, int repsMax, int rest) => ItemTemplate(id, deload ? 2 : 3, reps,
        repsMax: repsMax, rest: rest, rule: deload ? ProgressionRule.none : null);
    return [
      RoutineTemplate(tr('PPL {0} Push A', [week]), [
        main('seed-bench-press'),
        acc('fedb-Incline_Dumbbell_Press', 8, 12, 120),
        acc('fedb-Butterfly', 10, 15, 60),
        acc('fedb-Side_Lateral_Raise', 12, 15, 60),
        acc('fedb-Triceps_Pushdown_-_Rope_Attachment', 10, 15, 60),
      ]),
      RoutineTemplate(tr('PPL {0} Pull A', [week]), [
        main('fedb-Bent_Over_Barbell_Row'),
        acc('fedb-Pullups', 6, 10, 120),
        acc('seed-seated-cable-row', 10, 12, 90),
        acc('fedb-Face_Pull', 12, 15, 60),
        acc('fedb-Barbell_Curl', 8, 12, 60),
      ]),
      RoutineTemplate(tr('PPL {0} Legs A', [week]), [
        main('seed-back-squat'),
        acc('seed-leg-press', 10, 15, 120),
        acc('fedb-Lying_Leg_Curls', 10, 15, 60),
        acc('fedb-Leg_Extensions', 12, 15, 60),
        acc('fedb-Standing_Calf_Raises', 10, 15, 60),
      ]),
      RoutineTemplate(tr('PPL {0} Push B', [week]), [
        main('seed-overhead-press'),
        acc('fedb-Incline_Dumbbell_Press', 8, 12, 120),
        acc('fedb-Dumbbell_Flyes', 10, 15, 60),
        acc('fedb-Side_Lateral_Raise', 12, 15, 60),
        acc('fedb-Standing_Dumbbell_Triceps_Extension', 10, 15, 60),
      ]),
      RoutineTemplate(tr('PPL {0} Pull B', [week]), [
        main('seed-lat-pulldown'),
        acc('fedb-One-Arm_Dumbbell_Row', 8, 12, 90),
        acc('fedb-Face_Pull', 12, 15, 60),
        acc('fedb-Hammer_Curls', 10, 15, 60),
        acc('fedb-Incline_Dumbbell_Curl', 10, 15, 60),
      ]),
      RoutineTemplate(tr('PPL {0} Legs B', [week]), [
        main('fedb-Romanian_Deadlift'),
        acc('fedb-Barbell_Hip_Thrust', 8, 12, 120),
        acc('fedb-Split_Squat_with_Dumbbells', 8, 12, 120),
        acc('fedb-Seated_Leg_Curl', 10, 15, 60),
        acc('fedb-Seated_Calf_Raise', 10, 15, 60),
      ]),
    ];
  }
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

  /// **5/3/1** (Wendler; P8's free fixed template): four weeks of four
  /// days, each a main lift's 5/3/1 sets from its training max and one
  /// assistance lift. The lifter gives the four training maxes on starting
  /// it; raising them each cycle is up to the lifter (an automatic raise is
  /// Pro's periodized blocks).
  static final fiveThreeOne = ProgramTemplate(
    id: 'fixed_531',
    code: 'F1',
    name: '5/3/1',
    blurb: tr('Wendler\'s classic: four main lifts, three sets each from your training max, the last one as many reps as you can. Three weeks building, one deload.'),
    // One raise in the lifter's unit: TrainingMaxRaise.progressIn.
    howItProgresses: tr('Each week the percentages climb; beat your reps on the "+" set. After the deload, raise your training maxes (about {0} upper, {1} lower) and go again.'),
    level: ExperienceLevel.intermediate,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.none,
    restSeconds: 120,
    days: [
      ..._Wendler.days(tr('W1'), _Wendler.week1),
      ..._Wendler.days(tr('W2'), _Wendler.week2),
      ..._Wendler.days(tr('W3'), _Wendler.week3),
      ..._Wendler.days(tr('Deload'), _Wendler.deload, warmups: 0),
    ],
  );

  /// **GZCLP** (P8's free fixed template): four days rotating two heavy
  /// lifts (T1, 5 × 3+), two volume lifts (T2, 3 × 10) and back work (T3,
  /// 3 × 15+).
  static final gzclp = ProgramTemplate(
    id: 'fixed_gzclp',
    code: 'F2',
    name: 'GZCLP',
    blurb: tr('Heavy triples on one lift, volume tens on another and high-rep back work, four days rotating.'),
    howItProgresses: tr('Add weight to T1 and T2 when you hit every set; the "+" sets show how much is left in the tank.'),
    level: ExperienceLevel.intermediate,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.none,
    restSeconds: 120,
    days: [
      RoutineTemplate(tr('GZCLP Day 1'), [
        _Gzcl.tier('seed-back-squat', _Gzcl.t1, 180),
        _Gzcl.tier('seed-bench-press', _Gzcl.t2, 120),
        _Gzcl.tier('seed-lat-pulldown', _Gzcl.t3, 60),
      ]),
      RoutineTemplate(tr('GZCLP Day 2'), [
        _Gzcl.tier('seed-overhead-press', _Gzcl.t1, 180),
        _Gzcl.tier('fedb-Barbell_Deadlift', _Gzcl.t2, 120),
        _Gzcl.tier('fedb-One-Arm_Dumbbell_Row', _Gzcl.t3, 60),
      ]),
      RoutineTemplate(tr('GZCLP Day 3'), [
        _Gzcl.tier('seed-bench-press', _Gzcl.t1, 180),
        _Gzcl.tier('seed-back-squat', _Gzcl.t2, 120),
        _Gzcl.tier('seed-lat-pulldown', _Gzcl.t3, 60),
      ]),
      RoutineTemplate(tr('GZCLP Day 4'), [
        _Gzcl.tier('fedb-Barbell_Deadlift', _Gzcl.t1, 180),
        _Gzcl.tier('seed-overhead-press', _Gzcl.t2, 120),
        _Gzcl.tier('fedb-One-Arm_Dumbbell_Row', _Gzcl.t3, 60),
      ]),
    ],
  );

  /// **A2 Strength Wave** (Pro's periodized blocks): four weeks of four
  /// days, each main lift a top set and back-off sets from its training
  /// max, the volume climbing for three weeks, then a deload. After the
  /// deload, Routines offers the next cycle's training maxes (Pro).
  static final strengthWave = ProgramTemplate(
    id: 'pro_strength_wave',
    code: 'A2',
    name: 'Strength Wave',
    blurb: tr('A four-week strength block: a heavy top set on each main lift, then back-off sets that add up week by week, and a deload to finish.'),
    howItProgresses: tr('The top set gets heavier each week and the back-off sets more. After the deload, your training maxes go up and the next block starts.'),
    level: ExperienceLevel.advanced,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.none,
    restSeconds: 120,
    days: [
      ..._Wave.days(tr('W1'), _Wave.week1, accessorySets: 3),
      ..._Wave.days(tr('W2'), _Wave.week2, accessorySets: 4),
      ..._Wave.days(tr('W3'), _Wave.week3, accessorySets: 4),
      ..._Wave.days(tr('Deload'), _Wave.deload, accessorySets: 2, warmups: 0),
    ],
  );

  /// **A3 Hypertrophy PPL** (Pro's periodized blocks): a four-week
  /// hypertrophy block on six push, pull and legs days ([_Ppl]): each main
  /// lift a set more each week from its training max, the rest up their rep
  /// range, then a deload. After it, Routines offers the next block's
  /// training maxes (Pro).
  static final pplHypertrophy = ProgramTemplate(
    id: 'pro_ppl_hypertrophy',
    code: 'A3',
    name: 'Hypertrophy PPL',
    blurb: tr('A four-week muscle-building block: push, pull and legs twice a week, a set more on each main lift every week, and a deload to finish.'),
    howItProgresses: tr('Each main lift adds a set a week as its weight climbs; the rest add reps up the range, then weight. After the deload, your training maxes go up and the next block starts.'),
    level: ExperienceLevel.advanced,
    equipment: EquipmentAccess.gym,
    rule: ProgressionRule.doubleProgression,
    days: [
      ..._Ppl.days(tr('W1'), _Ppl.week1),
      ..._Ppl.days(tr('W2'), _Ppl.week2),
      ..._Ppl.days(tr('W3'), _Ppl.week3),
      ..._Ppl.days(tr('Deload'), _Ppl.deload, deload: true),
    ],
  );

  /// Programs that are Pro from the start ([ProPrograms]): listed in the
  /// picker once Pro is on sale, never in [all] or a recommendation.
  static final proOnly = [strengthWave, pplHypertrophy];

  /// Every starter program, by level, the order "All plans" lists them;
  /// the fixed templates (5/3/1, GZCLP) last.
  static final all = [
    starterFullBody,
    dumbbellBasics,
    noEquipment,
    barbellBasics,
    upperLower,
    pushPullLegs,
    dumbbellUpperLower,
    phul,
    fiveThreeOne,
    gzclp,
  ];

  /// The program installed as [id] (`programs.template_id`); null for an id
  /// this build doesn't ship.
  static ProgramTemplate? byId(String? id) {
    for (final t in [...all, ...proOnly]) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// The Pro program ([EarlyAccess.advancedPrograms], [ProPrograms]) that
  /// [items] are a day of as it installs: the same exercises, each with the
  /// day's rule and a set plan where the day has one. Null for anything else;
  /// a routine made in the builder starts on Auto (no rule), and the
  /// installer always writes one. So a day still reads as the program's once
  /// it is filed out of an ended program or duplicated, and shares as a note
  /// too (decisions.md, "Share a program: free"); changed, it is the
  /// lifter's own.
  static ProgramTemplate? proProgramOfDay(List<RoutineExercise> items) {
    if (items.isEmpty) return null;
    final byId = {for (final i in items) i.exerciseId: i};
    if (byId.length != items.length) return null;
    for (final t in [...all, ...proOnly]) {
      if (!EarlyAccess.advancedPrograms.contains(t.id) && !ProPrograms.ids.contains(t.id)) continue;
      for (final d in t.days) {
        if (d.items.length == items.length &&
            d.items.every((i) => switch (byId[i.exerciseId]) {
                  final item? => item.progression == t.ruleOf(i) && (item.setPlan == null) == (i.plan == null),
                  null => false,
                })) {
          return t;
        }
      }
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
  /// Without [withPro] (Pro is on sale and the lifter doesn't have it), the
  /// Pro programs ([EarlyAccess.advancedPrograms]) are left out.
  static List<ProgramTemplate> recommend(
      ExperienceLevel level, int daysPerWeek, EquipmentAccess equipment, {bool withPro = true}) {
    final all = _recommend(level, daysPerWeek, equipment);
    if (withPro) return all;
    return [
      for (final t in all)
        if (!EarlyAccess.advancedPrograms.contains(t.id)) t,
    ];
  }

  static List<ProgramTemplate> _recommend(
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
