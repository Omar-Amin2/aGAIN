import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import '../../models/body_measurement.dart';
import '../../models/exercise.dart';
import '../../models/program.dart';
import '../../models/routine.dart';
import '../../models/workout_session.dart';
import '../cloud/client_data.dart';
import '../stats_service.dart';

/// A client's week so far: finished workouts against what their program asks.
@immutable
class ClientWeek {
  const ClientWeek({required this.done, this.planned, this.lastWorkout});

  /// Finished workouts this week.
  final int done;

  /// Days a week the running program asks for; null with no running program.
  final int? planned;

  /// When the newest finished workout was, in any week; null with none.
  final DateTime? lastWorkout;
}

/// The program a client is running, with its days in order.
@immutable
class ClientProgramView {
  const ClientProgramView({
    required this.program,
    required this.days,
    required this.fromCoach,
  });

  final Program program;
  final List<Routine> days;

  /// This coach sent it (Ruling P7).
  final bool fromCoach;
}

/// What the coach's screens work out of a [ClientSnapshot]. A workout counts
/// once it is finished: one still in progress is neither a week's tally nor a
/// record.
abstract final class ClientStats {
  static List<WorkoutSession> _finished(ClientSnapshot s) => [
    for (final w in s.sessions)
      if (w.isFinished && !w.isDeleted) w,
  ];

  static ClientWeek week(
    ClientSnapshot s,
    DateTime now, {
    required int firstWeekday,
  }) {
    final finished = _finished(s);
    final running = currentProgram(s);
    final program = running?.program;
    final days = running?.days.length ?? 0;
    return ClientWeek(
      done: StatsService.sessionsInWeekOf(
        finished,
        now,
        firstWeekday: firstWeekday,
      ),
      planned: program == null
          ? null
          : program.daysPerWeek ??
                (days == 0 ? null : days.clamp(1, Program.maxDaysPerWeek)),
      lastWorkout: finished.isEmpty
          ? null
          : finished.map((w) => w.date).reduce((a, b) => a.isAfter(b) ? a : b),
    );
  }

  /// The newest program still running, or null.
  static ClientProgramView? currentProgram(ClientSnapshot s) {
    for (final p in s.programs) {
      if (!p.isActive) continue;
      final days = [
        for (final r in s.routines)
          if (r.programId == p.id) r,
      ]..sort((a, b) => (a.programDay ?? 0).compareTo(b.programDay ?? 0));
      return ClientProgramView(
        program: p,
        days: days,
        fromCoach: s.fromCoach.contains(p.id),
      );
    }
    return null;
  }

  static PrSummary records(ClientSnapshot s) => StatsService.personalRecords(
    sessions: _finished(s),
    setsBySession: s.setsBySession,
  );

  static List<OneRepMaxPoint> liftSeries(ClientSnapshot s, String exerciseId) =>
      StatsService.oneRepMaxProgression(
        exerciseId: exerciseId,
        sessions: _finished(s),
        setsBySession: s.setsBySession,
      );

  /// Each kind's measurements, oldest first; none with body data hidden.
  static Map<MeasurementKind, List<BodyMeasurement>> body(ClientSnapshot s) {
    final out = <MeasurementKind, List<BodyMeasurement>>{};
    for (final m in s.measurements) {
      out.putIfAbsent(m.kind, () => []).add(m);
    }
    for (final list in out.values) {
      list.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
    }
    return out;
  }

  /// Their own exercise's name, else the library's, else the name copied into
  /// their sets and routines, else a plain "Exercise".
  static String exerciseName(
    ClientSnapshot s,
    String id,
    Exercise? Function(String id) library,
  ) =>
      s.exercises[id]?.name ??
      library(id)?.name ??
      s.exerciseNames[id] ??
      tr('Exercise');
}
