class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.date,
    required this.durationSeconds,
    this.routineId,
    this.finishedAt,
  });

  final String id;

  /// When the session started.
  final DateTime date;
  final int durationSeconds;

  /// Null for freeform sessions (or if the routine was later deleted).
  final String? routineId;

  /// Null while the workout is in progress (or was interrupted).
  final DateTime? finishedAt;

  bool get isFinished => finishedAt != null;

  WorkoutSession copyWith({int? durationSeconds, DateTime? finishedAt}) =>
      WorkoutSession(
        id: id,
        date: date,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        routineId: routineId,
        finishedAt: finishedAt ?? this.finishedAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'date': date.millisecondsSinceEpoch,
        'duration_seconds': durationSeconds,
        'routine_id': routineId,
        'finished_at': finishedAt?.millisecondsSinceEpoch,
      };

  factory WorkoutSession.fromMap(Map<String, Object?> m) => WorkoutSession(
        id: m['id'] as String,
        date: DateTime.fromMillisecondsSinceEpoch(m['date'] as int),
        durationSeconds: m['duration_seconds'] as int,
        routineId: m['routine_id'] as String?,
        finishedAt: m['finished_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['finished_at'] as int),
      );
}
