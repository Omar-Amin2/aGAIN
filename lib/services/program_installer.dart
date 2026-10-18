import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../config/pro_features.dart';
import '../config/rest_limits.dart';
import '../config/training_limits.dart';
import '../data/starter_programs.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_plan.dart';
import '../services/prefill_policy.dart';
import '../state/routine_store.dart';
import '../utils/units.dart';
import '../l10n/l10n.dart';

/// One exercise of a planned day: an [ItemTemplate] with its exercise
/// found, its weight in what the lifter can load and its rest in range.
class PlannedItem {
  const PlannedItem({
    required this.exercise,
    required this.sets,
    required this.reps,
    this.repsMax,
    required this.weightKg,
    required this.restSeconds,
    required this.rule,
    this.targetRpe,
    this.setPlan,
    this.trainingMaxKg,
    this.warmups = 0,
  });

  final Exercise exercise;
  final int sets;
  final int reps;
  final int? repsMax;

  /// Kilograms; 0 for none (bodyweight, or weights from history).
  final double weightKg;
  final int restSeconds;
  final ProgressionRule rule;
  final double? targetRpe;

  /// Its sets one by one (5/3/1, GZCLP); null for one target for every set.
  final SetPlan? setPlan;

  /// What [setPlan]'s percentages are of, in kg; null without them, or
  /// before the lifter gave it.
  final double? trainingMaxKg;

  /// Warm-up sets before the working ones ([ItemTemplate.warmups]).
  final int warmups;

  /// "3 × 8–12", "3 × 5", or a plan's "5 · 5 · 5+".
  String get targetLabel =>
      targetLabelOf(sets: sets, reps: repsMax == null ? '$reps' : '$reps–$repsMax', setPlan: setPlan);

  /// What the lifter starts at, in [unit]: the weight, "Bodyweight" for
  /// work in reps mode, or "Your working weight" when the program leaves
  /// it to the lifter's history (the Intermediate and Advanced programs).
  String weightLabel(WeightUnit unit) {
    final plan = setPlan;
    if (plan != null && plan.usesTrainingMax) return trainingMaxTopLabel(plan, trainingMaxKg, unit);
    if (weightKg > 0) return unit.format(weightKg);
    if (TrainingLimits.stepFor(exercise, unit) == null) return tr('Bodyweight');
    return tr('Your working weight');
  }
}

/// A target as the plan sheets write it, planned or installed: "3 × 8–12"
/// ([sets] × [reps]), or a set plan's own sets, "5 · 3 · 1+" (its "1+"
/// left to right in Arabic, F257).
String targetLabelOf({required int sets, required String reps, SetPlan? setPlan}) =>
    setPlan?.shownRepsSummary ?? '$sets × $reps';

/// A training-max plan's heaviest set in [unit]: "Up to 85 kg" from
/// [trainingMaxKg], or "Up to 95% of your training max" before the lifter
/// gave one: of the training max, not the lifter's max (F257).
/// It is what tells a 5/3/1 week from the next.
String trainingMaxTopLabel(SetPlan plan, double? trainingMaxKg, WeightUnit unit) {
  final top = plan.sets.fold(0.0, (m, s) => (s.percent ?? 0) > m ? s.percent! : m);
  final tm = trainingMaxKg;
  return tm == null
      ? tr('Up to {0}% of your training max', [formatNumber(top)])
      : tr('Up to {0}', [unit.format(PrefillPolicy.snap(tm * top / 100, unit))]);
}

/// An installed [item]'s target, as the preview showed it before the plan
/// started (Program details): "3 × 8–12", or a set plan's "5 · 3 · 1+" and,
/// from a training max, its heaviest set ("· Up to 95 kg").
String routineItemTargetLabel(RoutineExercise item, WeightUnit unit) {
  final plan = item.setPlan;
  final target = targetLabelOf(sets: item.targetSets, reps: item.targetRepsLabel, setPlan: plan);
  if (plan == null || !plan.usesTrainingMax) return target;
  return '$target · ${trainingMaxTopLabel(plan, item.trainingMaxKg, unit)}';
}

/// One day of a program as it will be installed.
class PlannedDay {
  const PlannedDay(this.name, this.items, {this.templateDay});

  /// The routine's name, " (2)" added when the lifter has one called that.
  final String name;
  final List<PlannedItem> items;

  /// Its index in the template's days ([ProgramTemplate.days]).
  final int? templateDay;

  /// How long the day takes, roughly: 40 s a set and the rest between them
  /// (none after the last set). The plan page shows it as "about 45 min".
  Duration get estimate {
    var seconds = 0;
    var sets = 0;
    for (final i in items) {
      sets += i.sets;
      seconds += i.sets * (40 + i.restSeconds);
    }
    if (sets > 0) seconds -= items.last.restSeconds;
    return Duration(seconds: seconds);
  }
}

/// A program the installer enrolled in (or found running): the program and
/// its days, day 0 first.
class InstalledProgram {
  const InstalledProgram({required this.program, required this.days, required this.reused});

  final Program program;
  final List<Routine> days;

  /// The program was already running ([ProgramInstaller.install] found the
  /// same template active), so nothing was written.
  final bool reused;

  /// The day to start with.
  Routine get first => days.first;
}

/// Turns a [ProgramTemplate] into a program and its routines (roadmap
/// §4.6's install rules):
///
/// - an exercise the library doesn't have is skipped (`debugPrint`), and a
///   day left empty isn't created;
/// - no exercise appears twice in a day: a starter template plans each
///   lift once a day, so a second copy is a template's mistake. Kept
///   strict on purpose although a workout can hold the same exercise twice
///   since P7 (each copy its own card): the lifter's own routines can;
/// - main lifts first: a barbell compound never comes after accessory work
///   (anything that isn't `Exercise.isBigLift`); it moves up just before
///   the first accessory, everything else keeps the template's order;
/// - a name the lifter already uses gets " (2)" (then " (3)"…);
/// - rest is brought into [RestLimits];
/// - every item gets its rule written out (`progression`), so a later level
///   change doesn't change how a program progresses;
/// - start weights are in the lifter's unit: rounded down to what a pound
///   gym loads ([TrainingLimits.programStartKg]) when it is lb.
///
/// A running program from the same template is reused instead (an app
/// killed between installing and finishing onboarding). Either way the
/// demo frames of its exercises are fetched in the background.
class ProgramInstaller {
  ProgramInstaller({
    required RoutineStore routines,
    required Exercise? Function(String id) findExercise,
    Future<void> Function(Iterable<Exercise> exercises)? prefetch,
    Uuid uuid = const Uuid(),
  })  : _routines = routines,
        _find = findExercise,
        _prefetch = prefetch,
        _uuid = uuid;

  final RoutineStore _routines;
  final Exercise? Function(String id) _find;
  final Future<void> Function(Iterable<Exercise>)? _prefetch;
  final Uuid _uuid;

  /// [template]'s days as [install] would write them, for a lifter on
  /// [unit] whose routines are already called [takenNames]. Pure.
  ///
  /// [trainingMaxes] are the lifter's training maxes in kg, by exercise id,
  /// for a template that plans loads from them
  /// ([ProgramTemplate.trainingMaxLifts]); a lift without one does its plan's
  /// reps at its own weight.
  ///
  /// [from] and [to] plan only those of the template's days (a block's week).
  static List<PlannedDay> plan(
    ProgramTemplate template, {
    required WeightUnit unit,
    required Exercise? Function(String id) findExercise,
    Iterable<String> takenNames = const [],
    Map<String, double> trainingMaxes = const {},
    int from = 0,
    int? to,
  }) {
    final taken = {for (final n in takenNames) _nameKey(n)};
    final days = <PlannedDay>[];
    for (var index = from; index < (to ?? template.days.length); index++) {
      final day = template.days[index];
      final items = <PlannedItem>[];
      final seen = <String>{};
      for (final t in day.items) {
        final exercise = findExercise(t.exerciseId);
        if (exercise == null) {
          debugPrint('${template.id} ${day.name}: ${t.exerciseId} is not in the library; skipped');
          continue;
        }
        if (!seen.add(exercise.id)) {
          debugPrint('${template.id} ${day.name}: ${t.exerciseId} twice; the second skipped');
          continue;
        }
        final setPlan = t.plan == null ? null : SetPlan(t.plan!);
        final tm = t.usesTrainingMax ? trainingMaxes[t.exerciseId] : null;
        _placeMainLiftFirst(
          items,
          PlannedItem(
            exercise: exercise,
            sets: setPlan?.length ?? t.sets,
            reps: setPlan?.sets.first.reps ?? t.reps,
            repsMax: t.repsMax != null && t.repsMax! > t.reps ? t.repsMax : null,
            weightKg: TrainingLimits.programStartKg(t.startKg ?? 0, exercise, unit),
            restSeconds: RestLimits.clamp(template.restOf(t)),
            rule: template.ruleOf(t),
            targetRpe: t.targetRpe,
            setPlan: setPlan,
            trainingMaxKg: tm != null && tm > 0 ? tm : null,
            warmups: t.warmups,
          ),
        );
      }
      if (items.isEmpty) {
        debugPrint('${template.id} ${day.name}: no exercise left; the day is not created');
        continue;
      }
      final name = _freeName(tr(day.name), taken);
      taken.add(_nameKey(name));
      days.add(PlannedDay(name, items, templateDay: index));
    }
    return days;
  }

  /// A Pro block's days in a week ([ProPrograms.weeks]); null for any other
  /// template, which installs whole.
  static int? blockDaysPerWeek(ProgramTemplate template) =>
      ProPrograms.ids.contains(template.id) ? template.days.length ~/ ProPrograms.weeks : null;

  /// The id of a block's day [templateDay] in [programId], and of its
  /// [item]-th exercise: the same on every phone, so a week two phones both
  /// write (offline, then synced) is one week, not two.
  static String blockDayId(String programId, int templateDay) =>
      const Uuid().v5(Namespace.url.value, 'again:block-day:$programId:$templateDay');
  static String blockItemId(String programId, int templateDay, int item) =>
      const Uuid().v5(Namespace.url.value, 'again:block-item:$programId:$templateDay:$item');

  /// Whether [e] is a main lift: a barbell compound trained for load.
  static bool isMainLift(Exercise e) => e.equipmentType == 'Barbell' && e.isBigLift;

  /// Adds [item] to [items], ahead of the first accessory exercise when it
  /// is a main lift.
  static void _placeMainLiftFirst(List<PlannedItem> items, PlannedItem item) {
    if (isMainLift(item.exercise)) {
      final accessory = items.indexWhere((i) => !i.exercise.isBigLift);
      if (accessory >= 0) {
        items.insert(accessory, item);
        return;
      }
    }
    items.add(item);
  }

  static String _nameKey(String name) => name.trim().toLowerCase();

  /// [name], or "[name] (2)", "(3)"… when [taken] has it.
  static String _freeName(String name, Set<String> taken) {
    if (!taken.contains(_nameKey(name))) return name;
    for (var n = 2;; n++) {
      final candidate = '$name ($n)';
      if (!taken.contains(_nameKey(candidate))) return candidate;
    }
  }

  /// Enrolls the lifter in [template] for [unit] (in one transaction: an
  /// error rolls it all back and is rethrown) and returns it. The program
  /// running now ends, unless it is from [template]: then it is returned
  /// as it is ([InstalledProgram.reused]).
  ///
  /// Throws [StateError] when none of the template's exercises is in the
  /// library, leaving nothing to install.
  ///
  /// [trainingMaxes] go to [plan] (5/3/1's four lifts).
  Future<InstalledProgram> install(ProgramTemplate template, WeightUnit unit,
      {DateTime? now, Map<String, double> trainingMaxes = const {}}) async {
    final active = _routines.activeProgram;
    if (active != null && active.templateId == template.id) {
      final days = _routines.routinesIn(active.id);
      if (days.isNotEmpty) {
        _fetchDemos(template);
        return InstalledProgram(program: active, days: days, reused: true);
      }
    }
    // A Pro block: its first week now, the next ones a week at a time while
    // Pro is on ([writeWeek], `BlockWeeks`).
    final perWeek = blockDaysPerWeek(template);
    final planned = plan(
      template,
      unit: unit,
      findExercise: _find,
      takenNames: _routines.routines.map((r) => r.name),
      trainingMaxes: trainingMaxes,
      to: perWeek,
    );
    if (planned.isEmpty) throw StateError('${template.id}: no exercise of it is in the library');
    final startedAt = now ?? clock.now();
    final program = Program(
      id: _uuid.v4(),
      templateId: template.id,
      name: tr(template.name),
      startedAt: startedAt,
    );
    await _routines.enroll(program, _programDays(program, planned, startedAt, block: perWeek != null));
    _fetchDemos(template);
    final enrolled = _routines.findProgram(program.id) ?? program;
    return InstalledProgram(program: enrolled, days: _routines.routinesIn(program.id), reused: false);
  }

  /// Writes week [week] (0 first) of Pro block [program] from [template]
  /// after its days, on [trainingMaxes] (the block's current ones). Days
  /// already there are left as they are ([ProgramRepository.addDays]).
  Future<void> writeWeek(Program program, ProgramTemplate template, int week, WeightUnit unit,
      {Map<String, double> trainingMaxes = const {}, DateTime? now}) async {
    final perWeek = blockDaysPerWeek(template);
    if (perWeek == null || week < 0 || week >= ProPrograms.weeks) return;
    final planned = plan(
      template,
      unit: unit,
      findExercise: _find,
      takenNames: _routines.routines.map((r) => r.name),
      trainingMaxes: trainingMaxes,
      from: week * perWeek,
      to: (week + 1) * perWeek,
    );
    if (planned.isEmpty) return;
    await _routines.addProgramDays(program.id, _programDays(program, planned, now ?? clock.now(), block: true), at: now);
  }

  /// [planned] as routines of [program]: a block's with ids from its day
  /// ([blockDayId]), any other's new.
  List<(Routine, List<RoutineExercise>)> _programDays(Program program, List<PlannedDay> planned, DateTime createdAt,
      {required bool block}) {
    final days = <(Routine, List<RoutineExercise>)>[];
    for (final day in planned) {
      final d = day.templateDay;
      final routine = Routine(
        id: block && d != null ? blockDayId(program.id, d) : _uuid.v4(),
        name: day.name,
        createdAt: createdAt,
      );
      days.add((
        routine,
        [
          for (var i = 0; i < day.items.length; i++)
            RoutineExercise(
              id: block && d != null ? blockItemId(program.id, d, i) : _uuid.v4(),
              routineId: routine.id,
              exerciseId: day.items[i].exercise.id,
              targetSets: day.items[i].sets,
              targetReps: day.items[i].reps,
              targetRepsMax: day.items[i].repsMax,
              targetWeight: day.items[i].weightKg,
              targetRpe: day.items[i].targetRpe,
              progression: day.items[i].rule,
              restSeconds: day.items[i].restSeconds,
              orderInRoutine: i,
              setPlan: day.items[i].setPlan,
              trainingMaxKg: day.items[i].trainingMaxKg,
              warmupSets: day.items[i].warmups,
            ),
        ],
      ));
    }
    return days;
  }

  /// The how-to pictures of [template]'s exercises, in the background:
  /// bundled ones need nothing, the rest download for a gym with no signal.
  void _fetchDemos(ProgramTemplate template) {
    final prefetch = _prefetch;
    if (prefetch == null) return;
    final exercises = [for (final id in template.exerciseIds) ?_find(id)];
    unawaited(prefetch(exercises).catchError((Object e) {
      debugPrint('Demo prefetch for ${template.id}: $e');
    }));
  }
}
