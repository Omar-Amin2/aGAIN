import 'exercise.dart';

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
  });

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

  double get volume => actualReps * actualWeight;

  SetEntry copyWith({
    int? setNumber,
    int? actualReps,
    double? actualWeight,
    double? Function()? rpe,
  }) =>
      SetEntry(
        id: id,
        sessionId: sessionId,
        exerciseId: exerciseId,
        actualReps: actualReps ?? this.actualReps,
        actualWeight: actualWeight ?? this.actualWeight,
        rpe: rpe != null ? rpe() : this.rpe,
        setNumber: setNumber ?? this.setNumber,
        side: side,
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
      };

  factory SetEntry.fromMap(Map<String, Object?> m) => SetEntry(
        id: m['id'] as String,
        sessionId: m['session_id'] as String,
        exerciseId: m['exercise_id'] as String,
        actualReps: m['actual_reps'] as int,
        actualWeight: (m['actual_weight'] as num).toDouble(),
        rpe: (m['rpe'] as num?)?.toDouble(),
        setNumber: m['set_number'] as int,
        side: Side.fromName(m['side'] as String?),
      );
}
