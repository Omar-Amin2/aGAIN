import 'dart:convert';

import '../config/training_limits.dart';

/// Muscle groups used for library filtering and trend breakdowns.
class MuscleGroups {
  MuscleGroups._();
  static const chest = 'Chest';
  static const back = 'Back';
  static const legs = 'Legs';
  static const shoulders = 'Shoulders';
  static const arms = 'Arms';
  static const core = 'Core';
  static const all = [chest, back, legs, shoulders, arms, core];
}

class EquipmentTypes {
  EquipmentTypes._();
  static const all = [
    'Barbell',
    'Dumbbell',
    'Machine',
    'Cable',
    'Bodyweight',
    'Kettlebell',
    'EZ bar',
    'Band',
    'Medicine ball',
    'Exercise ball',
    'Foam roller',
    'Other',
  ];
}

/// Which side a single-side (unilateral) exercise should start on.
enum Side {
  left,
  right;

  String get label => this == Side.left ? 'Left' : 'Right';

  static Side? fromName(String? name) =>
      name == null ? null : Side.values.firstWhere((s) => s.name == name);
}

class Exercise {
  const Exercise({
    required this.id,
    required this.name,
    required this.muscleGroup,
    required this.equipmentType,
    this.machinePhotoUrl,
    this.notes,
    this.isUnilateral = false,
    this.weakerSide,
    this.instructions = const [],
    this.demoImages = const [],
    this.level,
    this.mechanic,
    this.category,
    this.isCustom = false,
    this.archivedAt,
    this.weightStepKg,
  });

  final String id;
  final String name;
  final String muscleGroup;
  final String equipmentType;

  /// Path of the machine photo *relative to the app documents directory*
  /// (absolute paths break on iOS when the app container moves on update).
  /// Resolve it with `PhotoService.resolve`. Becomes a Storage URL in Phase 4.
  final String? machinePhotoUrl;

  /// The lifter's own cues for this exercise ("slow, controlled reps"...).
  final String? notes;

  /// Trained one side at a time (single-arm row, split squat...).
  final bool isUnilateral;

  /// For unilateral exercises: start with this (weaker) side.
  final Side? weakerSide;

  /// Step-by-step how-to (library exercises).
  final List<String> instructions;

  /// Demo frames (start and end position), as paths in the exercise
  /// dataset; downloaded once and kept on the device by `DemoService`.
  final List<String> demoImages;

  /// free-exercise-db difficulty, one of [levels]. Null for custom
  /// exercises.
  final String? level;

  /// free-exercise-db mechanic, one of [mechanics], when known.
  final String? mechanic;

  /// free-exercise-db category (`strength`, `stretching`, `cardio`...).
  final String? category;

  /// Created by the lifter, not part of the bundled library.
  final bool isCustom;

  /// When the lifter hid the exercise from the library; history keeps it.
  final DateTime? archivedAt;

  /// The smallest weight change for this exercise, when it differs from the
  /// equipment's usual step.
  final double? weightStepKg;

  /// The values [level] can take: the column's CHECK vocabulary. This is
  /// the dataset's scale, not `ExperienceLevel`.
  static const levels = ['beginner', 'intermediate', 'expert'];

  /// The values [mechanic] can take: the column's CHECK vocabulary.
  static const mechanics = ['compound', 'isolation'];

  bool get hasDemo => demoImages.isNotEmpty || instructions.isNotEmpty;

  bool get hasNotes => (notes?.trim().isNotEmpty ?? false) || isUnilateral;

  /// Works several joints. Without metadata, barbell lifts are assumed to.
  bool get isCompound => mechanic == null ? equipmentType == 'Barbell' : mechanic == 'compound';

  /// The [category] values of lifts trained for load.
  static const liftingCategories = {
    'strength',
    'powerlifting',
    'olympic weightlifting',
    'strongman',
  };

  /// A compound lift trained for load (squats, presses, rows): what the
  /// "Big lifts" rest is for. The dataset also tags crunches, stretches,
  /// jumps and sprints as compound; those rest like any other exercise.
  /// Custom exercises have no category and go by [isCompound].
  bool get isBigLift =>
      isCompound &&
      muscleGroup != MuscleGroups.core &&
      (category == null || liftingCategories.contains(category));

  /// Trains the legs: filed under Legs, or a hip hinge. Deadlifts, rack
  /// pulls and good mornings count even though the library files them
  /// under Back: they load like a squat, so their barbell step is the lower
  /// body's 5 kg (`TrainingLimits.stepFor`).
  bool get isLowerBody {
    if (muscleGroup == MuscleGroups.legs) return true;
    final n = name.toLowerCase();
    return _hipHinges.any(n.contains);
  }

  /// Names of the lifts [isLowerBody] counts whatever their muscle group.
  static const _hipHinges = ['deadlift', 'rack pull', 'good morning'];

  bool get isBodyweight => equipmentType == 'Bodyweight';

  /// The equipment whose weight step this exercise moves in: its own, unless
  /// [kStepOverrides] says the library files it under the wrong one.
  /// [weightStepKg], when set, wins over both.
  String get stepEquipment => kStepOverrides[id] ?? equipmentType;

  bool get isArchived => archivedAt != null;

  Exercise withPhoto(String? path) => copyWith(machinePhotoUrl: () => path);

  Exercise withDetails({String? notes, required bool isUnilateral, Side? weakerSide}) =>
      copyWith(
        notes: () => notes,
        isUnilateral: isUnilateral,
        weakerSide: () => isUnilateral ? weakerSide : null,
      );

  /// A copy with the given fields replaced. Nullable fields take a function,
  /// so they can be set to null: `copyWith(notes: () => null)`.
  Exercise copyWith({
    String? id,
    String? name,
    String? muscleGroup,
    String? equipmentType,
    String? Function()? machinePhotoUrl,
    String? Function()? notes,
    bool? isUnilateral,
    Side? Function()? weakerSide,
    List<String>? instructions,
    List<String>? demoImages,
    String? Function()? level,
    String? Function()? mechanic,
    String? Function()? category,
    bool? isCustom,
    DateTime? Function()? archivedAt,
    double? Function()? weightStepKg,
  }) =>
      Exercise(
        id: id ?? this.id,
        name: name ?? this.name,
        muscleGroup: muscleGroup ?? this.muscleGroup,
        equipmentType: equipmentType ?? this.equipmentType,
        machinePhotoUrl: machinePhotoUrl != null ? machinePhotoUrl() : this.machinePhotoUrl,
        notes: notes != null ? notes() : this.notes,
        isUnilateral: isUnilateral ?? this.isUnilateral,
        weakerSide: weakerSide != null ? weakerSide() : this.weakerSide,
        instructions: instructions ?? this.instructions,
        demoImages: demoImages ?? this.demoImages,
        level: level != null ? level() : this.level,
        mechanic: mechanic != null ? mechanic() : this.mechanic,
        category: category != null ? category() : this.category,
        isCustom: isCustom ?? this.isCustom,
        archivedAt: archivedAt != null ? archivedAt() : this.archivedAt,
        weightStepKg: weightStepKg != null ? weightStepKg() : this.weightStepKg,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'muscle_group': muscleGroup,
        'equipment_type': equipmentType,
        'machine_photo_url': machinePhotoUrl,
        'notes': notes,
        'is_unilateral': isUnilateral ? 1 : 0,
        'weaker_side': weakerSide?.name,
        'instructions': instructions.isEmpty ? null : jsonEncode(instructions),
        'demo_images': demoImages.isEmpty ? null : jsonEncode(demoImages),
        'level': level,
        'mechanic': mechanic,
        'category': category,
        'is_custom': isCustom ? 1 : 0,
        'archived_at': archivedAt?.millisecondsSinceEpoch,
        'weight_step_kg': weightStepKg,
      };

  factory Exercise.fromMap(Map<String, Object?> m) => Exercise(
        id: m['id'] as String,
        name: m['name'] as String,
        muscleGroup: m['muscle_group'] as String,
        equipmentType: m['equipment_type'] as String,
        machinePhotoUrl: m['machine_photo_url'] as String?,
        notes: m['notes'] as String?,
        isUnilateral: (m['is_unilateral'] as int? ?? 0) == 1,
        weakerSide: Side.fromName(m['weaker_side'] as String?),
        instructions: _list(m['instructions']),
        demoImages: _list(m['demo_images']),
        level: m['level'] as String?,
        mechanic: m['mechanic'] as String?,
        category: m['category'] as String?,
        isCustom: (m['is_custom'] as int? ?? 0) == 1,
        archivedAt: _date(m['archived_at']),
        weightStepKg: (m['weight_step_kg'] as num?)?.toDouble(),
      );

  static List<String> _list(Object? json) => json == null
      ? const []
      : List<String>.from(jsonDecode(json as String) as List);

  static DateTime? _date(Object? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);
}
