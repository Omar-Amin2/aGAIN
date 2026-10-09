class Routine {
  const Routine({
    required this.id,
    required this.name,
    required this.createdAt,
    this.position = 0,
    this.programId,
    this.programDay,
    this.folder,
  });

  final String id;
  final String name;
  final DateTime createdAt;

  /// Place in the lifter's routine list, from 0. `RoutineRepository` puts a
  /// new routine first (newest first, as the list has always been) and
  /// otherwise changes it only in `reorder`.
  final int position;

  /// The program this routine is a day of; null for the lifter's own
  /// routines (and once that program is deleted).
  final String? programId;

  /// 0-based day within [programId]'s program. Ignored without a program.
  final int? programDay;

  /// The folder the lifter filed it in (hevy-reference H15, `routines.folder`):
  /// a name shared by the routines in it; null is "My routines". A program
  /// day shows with its program whatever this says.
  final String? folder;

  Routine copyWith({
    String? name,
    DateTime? createdAt,
    int? position,
    String? Function()? programId,
    int? Function()? programDay,
    String? Function()? folder,
  }) =>
      Routine(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
        position: position ?? this.position,
        programId: programId != null ? programId() : this.programId,
        programDay: programDay != null ? programDay() : this.programDay,
        folder: folder != null ? folder() : this.folder,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'created_at': createdAt.millisecondsSinceEpoch,
        'position': position,
        'program_id': programId,
        'program_day': programDay,
        'folder': folder,
      };

  factory Routine.fromMap(Map<String, Object?> m) => Routine(
        id: m['id'] as String,
        name: m['name'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int),
        position: m['position'] as int? ?? 0,
        programId: m['program_id'] as String?,
        programDay: m['program_day'] as int?,
        folder: _folderName(m['folder']),
      );

  /// A stored folder name, trimmed; null for none (or a blank one, which the
  /// column's CHECK refuses anyway).
  static String? _folderName(Object? raw) {
    if (raw is! String) return null;
    final name = raw.trim();
    return name.isEmpty ? null : name;
  }
}
