/// A program the lifter runs: a starter program they enrolled in, or one
/// of their own (the program editor, [isCustom]). Its days are ordinary
/// routines (`routines.program_id`, `program_day`), so they can be edited
/// like any other; deleting the program keeps them as the lifter's own
/// unless the lifter deletes them too.
class Program {
  const Program({
    required this.id,
    required this.templateId,
    required this.name,
    required this.startedAt,
    this.archivedAt,
  });

  final String id;

  /// The template it was installed from (`starter_programs.dart`), or for
  /// the lifter's own program [customTemplateId], with the days a week they
  /// chose after a colon (`custom:3`; [customTemplate]). `programs` has no
  /// column for that and P8's schema is frozen, so it rides on this one: a
  /// starter template's id never starts with `custom`, and a build that
  /// doesn't know the form reads it as a template it doesn't ship (no blurb,
  /// nothing else changes).
  final String templateId;
  final String name;
  final DateTime startedAt;

  /// When the lifter ended it; null while it runs.
  final DateTime? archivedAt;

  bool get isActive => archivedAt == null;

  /// Never ran: it ended the moment it began. So start the programs the
  /// lifter's routines were filed in when Routines went (owner, 4 Dec;
  /// `ProgramRepository.fileLoose`), until the lifter starts one. Not
  /// running, but not over either: it doesn't say "Ended".
  bool get neverRan => archivedAt != null && !archivedAt!.isAfter(startedAt);

  /// [templateId] of a program the lifter made themselves.
  static const customTemplateId = 'custom';

  /// The most days a week a program can say.
  static const maxDaysPerWeek = 7;

  /// [templateId] for the lifter's own program, with [daysPerWeek] (1 to
  /// [maxDaysPerWeek]) when they chose one.
  static String customTemplate({int? daysPerWeek}) {
    assert(daysPerWeek == null || (daysPerWeek >= 1 && daysPerWeek <= maxDaysPerWeek));
    return daysPerWeek == null ? customTemplateId : '$customTemplateId:$daysPerWeek';
  }

  /// Whether the lifter made it (the program editor), not a starter
  /// program.
  bool get isCustom =>
      templateId == customTemplateId || templateId.startsWith('$customTemplateId:');

  /// The days a week the lifter said their own program is for; null when
  /// they didn't say (and for a starter program, whose days are the
  /// lifter's training answer).
  int? get daysPerWeek {
    if (!templateId.startsWith('$customTemplateId:')) return null;
    final n = int.tryParse(templateId.substring(customTemplateId.length + 1));
    return n != null && n >= 1 && n <= maxDaysPerWeek ? n : null;
  }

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
