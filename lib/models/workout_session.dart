class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.date,
    required this.durationSeconds,
    this.routineId,
    this.finishedAt,
    this.name,
    this.pausedAt,
    this.pausedSeconds = 0,
    this.lastActiveAt,
    this.deletedAt,
    this.notes,
    this.importSource,
    this.importKey,
    this.importBatch,
    this.deviceId,
  });

  final String id;

  /// When the session started.
  final DateTime date;
  final int durationSeconds;

  /// Null for freeform sessions (or if the routine was later deleted).
  final String? routineId;

  /// Null while the workout is in progress (or was interrupted).
  final DateTime? finishedAt;

  /// The title it was done under (the routine's name at the time), so it
  /// survives the routine being renamed or deleted. Null for freeform.
  final String? name;

  /// Set while the workout is paused.
  final DateTime? pausedAt;

  /// Paused time already excluded from the workout's duration.
  final int pausedSeconds;

  /// The last time anything happened in the workout (a set logged, the app
  /// left), for the "away" gap on resume.
  final DateTime? lastActiveAt;

  /// When it was moved to Recently deleted.
  final DateTime? deletedAt;

  /// The lifter's notes on this one workout (an import also puts the other
  /// app's exercise notes here).
  final String? notes;

  /// The app it was imported from (`ImportSource.dbName`); null for
  /// workouts logged here.
  final String? importSource;

  /// Its identity in [importSource], unique per source, so importing the
  /// same file twice adds nothing.
  final String? importKey;

  /// The import run that added it (`import_batches.id`); Undo removes the
  /// whole batch.
  final String? importBatch;

  /// The install that writes it while it is in progress (`device_id`, v7):
  /// set when the workout starts and by "Continue here". Null for workouts
  /// from before v7 and those written by an import or a seeder, which count
  /// as this phone's (`SyncSchema.isWrittenHere`). Never in a backup.
  final String? deviceId;

  bool get isFinished => finishedAt != null;
  bool get isPaused => pausedAt != null;
  bool get isDeleted => deletedAt != null;
  bool get isImported => importSource != null;

  /// A copy with the given fields replaced. Nullable fields take a function,
  /// so they can be set to null: `copyWith(pausedAt: () => null)`.
  WorkoutSession copyWith({
    DateTime? date,
    int? durationSeconds,
    String? Function()? routineId,
    DateTime? Function()? finishedAt,
    String? Function()? name,
    DateTime? Function()? pausedAt,
    int? pausedSeconds,
    DateTime? Function()? lastActiveAt,
    DateTime? Function()? deletedAt,
    String? Function()? notes,
  }) =>
      WorkoutSession(
        id: id,
        date: date ?? this.date,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        routineId: routineId != null ? routineId() : this.routineId,
        finishedAt: finishedAt != null ? finishedAt() : this.finishedAt,
        name: name != null ? name() : this.name,
        pausedAt: pausedAt != null ? pausedAt() : this.pausedAt,
        pausedSeconds: pausedSeconds ?? this.pausedSeconds,
        lastActiveAt: lastActiveAt != null ? lastActiveAt() : this.lastActiveAt,
        deletedAt: deletedAt != null ? deletedAt() : this.deletedAt,
        notes: notes != null ? notes() : this.notes,
        importSource: importSource,
        importKey: importKey,
        importBatch: importBatch,
        deviceId: deviceId,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'date': date.millisecondsSinceEpoch,
        'duration_seconds': durationSeconds,
        'routine_id': routineId,
        'finished_at': finishedAt?.millisecondsSinceEpoch,
        'name': name,
        'paused_at': pausedAt?.millisecondsSinceEpoch,
        'paused_seconds': pausedSeconds,
        'last_active_at': lastActiveAt?.millisecondsSinceEpoch,
        'deleted_at': deletedAt?.millisecondsSinceEpoch,
        'import_source': importSource,
        'import_key': importKey,
        'import_batch': importBatch,
        'notes': notes,
        'device_id': deviceId,
      };

  factory WorkoutSession.fromMap(Map<String, Object?> m) => WorkoutSession(
        id: m['id'] as String,
        date: DateTime.fromMillisecondsSinceEpoch(m['date'] as int),
        durationSeconds: m['duration_seconds'] as int,
        routineId: m['routine_id'] as String?,
        finishedAt: _date(m['finished_at']),
        name: m['name'] as String?,
        pausedAt: _date(m['paused_at']),
        pausedSeconds: m['paused_seconds'] as int? ?? 0,
        lastActiveAt: _date(m['last_active_at']),
        deletedAt: _date(m['deleted_at']),
        notes: m['notes'] as String?,
        importSource: m['import_source'] as String?,
        importKey: m['import_key'] as String?,
        importBatch: m['import_batch'] as String?,
        deviceId: m['device_id'] as String?,
      );

  static DateTime? _date(Object? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);
}
