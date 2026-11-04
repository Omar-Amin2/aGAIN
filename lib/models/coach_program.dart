import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../services/routine_share.dart';
import '../utils/units.dart';
import 'exercise.dart';
import 'routine.dart';
import 'routine_exercise.dart';

/// A program as the coach routes carry it (functions/src/coach/programs.ts):
/// a name, the days a week it is meant for, and its days as routine-share
/// routines (weights included), day `i` carrying `program {name, day: i}`.
@immutable
class CoachProgramPayload {
  const CoachProgramPayload({required this.name, this.daysPerWeek, required this.days});

  /// The most days a program sends (functions/src/coach/programs.ts'
  /// parseProgram refuses more as `invalidProgram`).
  static const maxDays = 28;

  final String name;
  final int? daysPerWeek;
  final List<SharedRoutine> days;

  /// [days] are routines with their items, in order; items whose exercise is
  /// not in [library] are left out, as sharing does.
  factory CoachProgramPayload.fromRoutines({
    required String name,
    int? daysPerWeek,
    required List<(Routine, List<RoutineExercise>)> days,
    required Map<String, Exercise> library,
  }) => CoachProgramPayload(
    name: name,
    daysPerWeek: daysPerWeek,
    days: [
      for (var i = 0; i < days.length; i++)
        SharedRoutine.of(
          days[i].$1,
          days[i].$2,
          library,
          includeWeights: true,
          program: SharedProgramDay(name: name, day: i, daysPerWeek: daysPerWeek),
        ),
    ],
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'daysPerWeek': daysPerWeek,
    'days': [for (final d in days) d.toJson()],
  };

  /// Throws [FormatException] on anything [SharedRoutine.fromJson] refuses.
  factory CoachProgramPayload.fromJson(Map<String, Object?> json) {
    final name = json['name'], perWeek = json['daysPerWeek'], days = json['days'];
    if (name is! String || name.trim().isEmpty) throw const FormatException('A program needs a name.');
    if (perWeek != null && perWeek is! int) throw const FormatException('daysPerWeek is not a number.');
    if (days is! List || days.isEmpty) throw const FormatException('A program needs days.');
    try {
      return CoachProgramPayload(
        name: name,
        daysPerWeek: perWeek as int?,
        days: [for (final d in days) SharedRoutine.fromJson(d)],
      );
    } on RoutineShareException catch (e) {
      throw FormatException(e.message);
    }
  }
}

enum PendingStatus { pending, accepted, replaced }

/// `users/{client}/coachPrograms/{id}`: a program a coach sent, waiting for
/// the client to start it.
@immutable
class PendingProgram {
  const PendingProgram({
    required this.id,
    required this.linkId,
    required this.coachUid,
    required this.coachName,
    required this.program,
    required this.status,
    required this.update,
    required this.sentAt,
    this.acceptedAt,
  });

  final String id;
  final String linkId;
  final String coachUid;
  final String coachName;
  final CoachProgramPayload program;
  final PendingStatus status;

  /// Whether it replaces a version the client already started.
  final bool update;
  final DateTime sentAt;
  final DateTime? acceptedAt;

  PendingProgram copyWith({PendingStatus? status, DateTime? acceptedAt}) => PendingProgram(
    id: id,
    linkId: linkId,
    coachUid: coachUid,
    coachName: coachName,
    program: program,
    status: status ?? this.status,
    update: update,
    sentAt: sentAt,
    acceptedAt: acceptedAt ?? this.acceptedAt,
  );

  /// [json] as the Firestore layer hands it over; timestamps are [DateTime]s
  /// or epoch milliseconds. A missing [sentAt] is a server timestamp not yet
  /// resolved in a local snapshot, so it is now. Throws [FormatException].
  factory PendingProgram.fromJson(String id, Map<String, Object?> json) {
    final link = json['linkId'], coach = json['coachUid'], name = json['coachName'];
    if (link is! String || link.isEmpty || coach is! String || coach.isEmpty) {
      throw FormatException('Not a coach program: $id');
    }
    final status = PendingStatus.values.where((s) => s.name == json['status']).firstOrNull;
    if (status == null) throw FormatException('Not a coach program: $id');
    return PendingProgram(
      id: id,
      linkId: link,
      coachUid: coach,
      coachName: name is String ? name : '',
      program: CoachProgramPayload.fromJson(json),
      status: status,
      update: json['update'] == true,
      sentAt: _time(json['sentAt']) ?? clock.now(),
      acceptedAt: _time(json['acceptedAt']),
    );
  }

  static DateTime? _time(Object? v) => switch (v) {
    final DateTime d => d,
    final num n => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
    _ => null,
  };
}

/// What accepting a program did: the new program's id and which days
/// replaced a day of the version before and which are new.
@immutable
class AcceptedProgram {
  const AcceptedProgram({required this.programId, this.updated = const [], this.added = const []});
  final String programId;
  final List<String> updated;
  final List<String> added;
}

/// `coaches/{coach}/templates/{id}`: a program the coach keeps to send again.
@immutable
class CoachTemplate {
  const CoachTemplate({required this.id, required this.program, required this.updatedAt});
  final String id;
  final CoachProgramPayload program;
  final DateTime updatedAt;
}

/// Where a program is going: one of the coach's clients.
@immutable
class SendTarget {
  const SendTarget({
    required this.linkId,
    required this.clientUid,
    required this.clientName,
    required this.unit,
  });
  final String linkId;
  final String clientUid;
  final String clientName;
  final WeightUnit unit;
}
