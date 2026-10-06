import 'exercise.dart';
import 'experience_level.dart';
import 'set_type.dart';

class SetEntry {
  const SetEntry({
    required this.id,
    required this.sessionId,
    required this.exerciseId,
    required this.actualReps,
    required this.actualWeight,
    required this.setNumber,
    this.rpe,
    this.side,
    this.setType = SetType.normal,
    this.effort,
    this.loggedAt,
    this.occurrence = 0,
    this.supersetGroup,
  }) : assert(effort == null || rpe == null, 'A set is rated with RPE or effort, not both');

  final String id;
  final String sessionId;
  final String exerciseId;
  final int actualReps;

  /// Kilograms.
  final double actualWeight;

  /// Rate of perceived exertion, 1–10. Optional.
  final double? rpe;
  final int setNumber;

  /// Left/right for single-side exercises; both sides share a set number.
  final Side? side;

  final SetType setType;

  /// A simple rating (Easy/Good/Hard), used instead of [rpe].
  final Effort? effort;

  /// When the set was logged. `SessionRepository.insertSet` fills it in
  /// when missing; sets from before v4 have their session's start.
  final DateTime? loggedAt;

  /// Which card of this exercise in the session: 0 for the first. Always 0
  /// until an exercise can appear twice in one workout.
  final int occurrence;

  /// The superset it was logged in (0, 1, 2… within its workout); null
  /// for a straight set.
  final int? supersetGroup;

  /// Reps × weight, whatever the set's type.
  double get volume => actualReps * actualWeight;

  /// What this set adds to training volume: [volume], or 0 for a warm-up
  /// ([SetType.countsForVolume]).
  double get countedVolume => setType.countsForVolume ? volume : 0;

  /// A copy with the given fields replaced. Nullable fields take a function,
  /// so they can be set to null: `copyWith(rpe: () => null)`.
  SetEntry copyWith({
    int? setNumber,
    int? actualReps,
    double? actualWeight,
    double? Function()? rpe,
    Side? Function()? side,
    SetType? setType,
    Effort? Function()? effort,
    DateTime? Function()? loggedAt,
    int? occurrence,
    int? Function()? supersetGroup,
  }) =>
      SetEntry(
        id: id,
        sessionId: sessionId,
        exerciseId: exerciseId,
        actualReps: actualReps ?? this.actualReps,
        actualWeight: actualWeight ?? this.actualWeight,
        rpe: rpe != null ? rpe() : this.rpe,
        setNumber: setNumber ?? this.setNumber,
        side: side != null ? side() : this.side,
        setType: setType ?? this.setType,
        effort: effort != null ? effort() : this.effort,
        loggedAt: loggedAt != null ? loggedAt() : this.loggedAt,
        occurrence: occurrence ?? this.occurrence,
        supersetGroup: supersetGroup != null ? supersetGroup() : this.supersetGroup,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'session_id': sessionId,
        'exercise_id': exerciseId,
        'actual_reps': actualReps,
        'actual_weight': actualWeight,
        'rpe': rpe,
        'set_number': setNumber,
        'side': side?.name,
        'set_type': setType.dbName,
        'effort': effort?.name,
        'logged_at': loggedAt?.millisecondsSinceEpoch,
        'occurrence': occurrence,
        'superset_group': supersetGroup,
      };

  /// Reads a row. A row holding both an RPE and an effort (only possible by
  /// writing SQL by hand) keeps the RPE.
  factory SetEntry.fromMap(Map<String, Object?> m) {
    final rpe = (m['rpe'] as num?)?.toDouble();
    return SetEntry(
      id: m['id'] as String,
      sessionId: m['session_id'] as String,
      exerciseId: m['exercise_id'] as String,
      actualReps: m['actual_reps'] as int,
      actualWeight: (m['actual_weight'] as num).toDouble(),
      rpe: rpe,
      setNumber: m['set_number'] as int,
      side: Side.fromName(m['side'] as String?),
      setType: SetType.fromDbName(m['set_type']),
      effort: rpe == null ? Effort.fromName(m['effort']) : null,
      loggedAt: m['logged_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['logged_at'] as int),
      occurrence: m['occurrence'] as int? ?? 0,
      supersetGroup: m['superset_group'] as int?,
    );
  }
}
