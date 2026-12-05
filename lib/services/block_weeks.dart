import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/pro_features.dart';
import '../data/starter_programs.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../models/workout_session.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../utils/units.dart';
import 'program_installer.dart';

/// Pro's periodized blocks ([ProPrograms]), written a week at a time
/// (owner, 18 Oct). The installer writes a block's first week; each next
/// week is written when the lifter finishes the last one written, and only
/// while Pro is on (or before Pro is on sale, [ProController.salesOpen]).
///
/// Written all at once, a month of Pro bought the whole block for good.
/// Now, when Pro ends, the weeks already written (those done and the one
/// under way) stay the lifter's ordinary routines, as everything they
/// logged does; nothing is deleted or locked. The weeks after them, and
/// the training-max raise after the deload (`openTrainingMaxRaise`), are
/// what Pro adds. Come back to Pro and the block carries on from there.
abstract final class BlockWeeks {
  /// The week (0 first) of block [program] to write now, or null: the week
  /// after the last one written, once the lifter has finished it (its last
  /// day, or every one of its days) since the block started.
  ///
  /// A week is written when any of its days is in [routines] by its id
  /// ([ProgramInstaller.blockDayId]), in the program or filed out of it.
  static int? weekToWrite({
    required Program program,
    required int perWeek,
    required List<Routine> routines,
    required List<WorkoutSession> sessions,
  }) {
    final ids = {for (final r in routines) r.id};
    String id(int day) => ProgramInstaller.blockDayId(program.id, day);
    int? last;
    for (var week = 0; week < ProPrograms.weeks; week++) {
      if (Iterable.generate(perWeek, (d) => id(week * perWeek + d)).any(ids.contains)) last = week;
    }
    if (last == null || last + 1 >= ProPrograms.weeks) return null;
    final days = [for (var d = 0; d < perWeek; d++) id(last * perWeek + d)].where(ids.contains).toList();
    final done = {
      for (final s in sessions)
        if (s.isFinished && !s.isDeleted && !s.date.isBefore(program.startedAt)) ?s.routineId,
    };
    return done.contains(days.last) || days.every(done.contains) ? last + 1 : null;
  }

  /// The block's training maxes now, by exercise: the highest of its days'.
  static Map<String, double> currentMaxes(RoutineStore store, Program program) {
    final maxes = <String, double>{};
    for (final r in store.routinesIn(program.id)) {
      for (final i in store.itemsFor(r.id)) {
        final tm = i.trainingMaxKg;
        if ((i.setPlan?.usesTrainingMax ?? false) && tm != null && tm > (maxes[i.exerciseId] ?? 0)) {
          maxes[i.exerciseId] = tm;
        }
      }
    }
    return maxes;
  }

  /// Whether blocks go on to their next week: with Pro, or before Pro is
  /// on sale (early access).
  static bool proOn(ProController pro) => pro.isPro || !pro.salesOpen;

  /// Writes the running block's next week when it is due ([weekToWrite])
  /// and [proOn]. Returns whether it wrote one.
  static Future<bool> writeDue({
    required RoutineStore routines,
    required List<WorkoutSession> sessions,
    required bool proOn,
    required ProgramInstaller installer,
    required WeightUnit unit,
  }) async {
    if (!proOn) return false;
    final program = routines.activeProgram;
    if (program == null) return false;
    final template = StarterPrograms.byId(program.templateId);
    final perWeek = template == null ? null : ProgramInstaller.blockDaysPerWeek(template);
    if (perWeek == null) return false;
    final week = weekToWrite(program: program, perWeek: perWeek, routines: routines.routines, sessions: sessions);
    if (week == null) return false;
    await installer.writeWeek(program, template!, week, unit, trainingMaxes: currentMaxes(routines, program));
    return true;
  }
}

/// Keeps [BlockWeeks] up to date: looks again whenever a workout is
/// finished, the routines change or Pro does. Returns how to stop.
VoidCallback linkBlockWeeks({
  required RoutineStore routines,
  required HistoryStore history,
  required ProController pro,
  required LibraryStore library,
  required SettingsController settings,
}) {
  final installer = ProgramInstaller(routines: routines, findExercise: library.find);
  var busy = false;
  var again = false;
  var stopped = false;
  Future<void> run() async {
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    try {
      do {
        again = false;
        if (stopped) return;
        await BlockWeeks.writeDue(
          routines: routines,
          sessions: history.sessions,
          proOn: BlockWeeks.proOn(pro),
          installer: installer,
          unit: settings.workoutUnit,
        );
      } while (again);
    } catch (e) {
      debugPrint('Block week not written: $e');
    } finally {
      busy = false;
    }
  }

  // After the frame that changed it: the stores may notify during a build.
  void look() => scheduleMicrotask(() => unawaited(run()));
  final watched = Listenable.merge([routines, history, pro]);
  watched.addListener(look);
  look();
  return () {
    stopped = true;
    watched.removeListener(look);
  };
}
