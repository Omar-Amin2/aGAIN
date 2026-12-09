import '../l10n/l10n.dart';

/// Camera angle detected by the AI reviewer for an exercise clip.
enum FormCameraAngle {
  side,
  front,
  angle45,
  back,
  obstructed;

  static FormCameraAngle? fromName(String? name) => switch (name) {
        'side' => FormCameraAngle.side,
        'front' => FormCameraAngle.front,
        'angle45' => FormCameraAngle.angle45,
        'back' => FormCameraAngle.back,
        'obstructed' => FormCameraAngle.obstructed,
        _ => null,
      };

  String get label => switch (this) {
        FormCameraAngle.side => tr('Side view'),
        FormCameraAngle.front => tr('Front view'),
        FormCameraAngle.angle45 => tr('45° angle'),
        FormCameraAngle.back => tr('Back view'),
        FormCameraAngle.obstructed => tr('View obstructed'),
      };
}

/// Evaluation state for a single biomechanical checkpoint.
enum CheckpointStatus {
  good,
  needsWork,
  unclear;

  static CheckpointStatus? fromName(String? name) => switch (name) {
        'good' => CheckpointStatus.good,
        'needsWork' => CheckpointStatus.needsWork,
        'unclear' => CheckpointStatus.unclear,
        _ => null,
      };

  String get label => switch (this) {
        CheckpointStatus.good => tr('Good'),
        CheckpointStatus.needsWork => tr('Needs work'),
        CheckpointStatus.unclear => tr('Unclear'),
      };
}

/// One timestamped observation in a form critique.
class FormCheckpoint {
  const FormCheckpoint({
    required this.name,
    required this.status,
    required this.timestampSec,
    required this.note,
  });

  final String name;
  final CheckpointStatus status;
  final double timestampSec;
  final String note;

  Map<String, Object?> toJson() => {
        'name': name,
        'status': status.name,
        'timestampSec': timestampSec,
        'note': note,
      };

  factory FormCheckpoint.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Checkpoint must be an object.');
    final name = raw['name'];
    final status = CheckpointStatus.fromName(raw['status'] as String?);
    final ts = raw['timestampSec'];
    final note = raw['note'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Checkpoint missing name.');
    }
    if (status == null) throw const FormatException('Checkpoint invalid status.');
    if (ts is! num || !ts.isFinite) {
      throw const FormatException('Checkpoint invalid timestamp.');
    }
    return FormCheckpoint(
      name: name,
      status: status,
      timestampSec: ts.toDouble(),
      note: note is String ? note : '',
    );
  }
}

/// Structured form critique returned by `/api/form/check`.
class FormCritique {
  const FormCritique({
    required this.cameraAngle,
    required this.angleNote,
    required this.score,
    required this.summary,
    required this.topFix,
    required this.checkpoints,
    this.remainingToday,
    this.remainingMonth,
  });

  final FormCameraAngle cameraAngle;
  final String angleNote;
  final int score;
  final String summary;
  final String topFix;
  final List<FormCheckpoint> checkpoints;

  /// Optional quota fields populated in Slice 2 when `/api/form/check` returns `usage`.
  final int? remainingToday;
  final int? remainingMonth;

  Map<String, Object?> toJson() => {
        'cameraAngle': cameraAngle.name,
        'angleNote': angleNote,
        'score': score,
        'summary': summary,
        'topFix': topFix,
        'checkpoints': [for (final c in checkpoints) c.toJson()],
      };

  factory FormCritique.fromJson(Object? raw, {Object? usage}) {
    if (raw is! Map) throw const FormatException('Critique must be an object.');
    final angle = FormCameraAngle.fromName(raw['cameraAngle'] as String?);
    final angleNote = raw['angleNote'];
    final score = raw['score'];
    final summary = raw['summary'];
    final topFix = raw['topFix'];
    final checkpoints = raw['checkpoints'];
    if (angle == null) throw const FormatException('Invalid cameraAngle.');
    if (score is! num || !score.isFinite) throw const FormatException('Invalid score.');
    if (summary is! String || summary.trim().isEmpty) {
      throw const FormatException('Critique missing summary.');
    }
    if (checkpoints is! List) throw const FormatException('Critique missing checkpoints.');

    int? remDay;
    int? remMonth;
    if (usage is Map) {
      final d = usage['remainingToday'];
      final m = usage['remainingMonth'];
      if (d is int) remDay = d;
      if (m is int) remMonth = m;
    }

    return FormCritique(
      cameraAngle: angle,
      angleNote: angleNote is String ? angleNote : '',
      score: score.round().clamp(0, 10),
      summary: summary,
      topFix: topFix is String ? topFix : '',
      checkpoints: [for (final c in checkpoints) FormCheckpoint.fromJson(c)],
      remainingToday: remDay,
      remainingMonth: remMonth,
    );
  }
}
