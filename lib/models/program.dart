/// A starter program the lifter enrolled in. Its days are ordinary routines
/// (`routines.program_id`, `program_day`), so they can be edited like any
/// other; deleting the program keeps them as the lifter's own.
class Program {
  const Program({
    required this.id,
    required this.templateId,
    required this.name,
    required this.startedAt,
    this.archivedAt,
  });

  final String id;

  /// The template it was installed from (`starter_programs.dart`).
  final String templateId;
  final String name;
  final DateTime startedAt;

  /// When the lifter ended it; null while it runs.
  final DateTime? archivedAt;

  bool get isActive => archivedAt == null;

  /// A copy with the given fields replaced; `archivedAt: () => null`
  /// reactivates it.
  Program copyWith({
    String? templateId,
    String? name,
    DateTime? startedAt,
    DateTime? Function()? archivedAt,
  }) =>
      Program(
        id: id,
        templateId: templateId ?? this.templateId,
        name: name ?? this.name,
        startedAt: startedAt ?? this.startedAt,
        archivedAt: archivedAt != null ? archivedAt() : this.archivedAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'template_id': templateId,
        'name': name,
        'started_at': startedAt.millisecondsSinceEpoch,
        'archived_at': archivedAt?.millisecondsSinceEpoch,
      };

  factory Program.fromMap(Map<String, Object?> m) => Program(
        id: m['id'] as String,
        templateId: m['template_id'] as String,
        name: m['name'] as String,
        startedAt: DateTime.fromMillisecondsSinceEpoch(m['started_at'] as int),
        archivedAt: m['archived_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['archived_at'] as int),
      );
}
