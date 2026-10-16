import 'dart:convert';

import '../config/training_limits.dart';
import '../utils/units.dart';
import '../l10n/ar_exercises.dart';
import '../l10n/ar_instructions.dart';
import '../l10n/l10n.dart';
import 'exercise_tracking.dart';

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

  String get label => this == Side.left ? tr('Left') : tr('Right');

  /// "left side", as copy names a row's side: whole words, so Arabic can
  /// say "الجانب الأيسر" rather than a noun after "side".
  String get sideName => this == Side.left ? tr('left side') : tr('right side');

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
    this.tracking = ExerciseTracking.weightReps,
    this.bodyweightFactor = 0,
    this.loadCount = 1,
    this.primaryMuscles = const [],
    this.secondaryMuscles = const [],
    this.unitOverride,
  });

  final String id;
  final String name;
  final String muscleGroup;
  final String equipmentType;

  /// [name] as the app shows it: in Arabic when the app is ([arExerciseNames]
  /// has the library's common ones); a custom exercise as the lifter wrote
  /// it. Stored, exported and matched by [name] alone.
  String get displayName => !L10n.isArabic || isCustom ? name : arExerciseNames[id] ?? name;

  /// [muscleGroup] and [equipmentType] in the app's language.
  String get displayMuscle => trMuscle(muscleGroup);
  String get displayEquipment => tr(equipmentType);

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

  /// [instructions] as the app shows them: in Arabic when the app is and
  /// [arInstructions] has them; otherwise as stored. A custom exercise's
  /// steps stay as the lifter wrote them.
  List<String> get displayInstructions =>
      !L10n.isArabic || isCustom ? instructions : arInstructions[id] ?? instructions;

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

  /// How its sets are logged: weight × reps, bodyweight reps, a hold, a
  /// run... Library exercises take it from the dataset (`LibrarySeed`).
  final ExerciseTracking tracking;

  /// The share of the lifter's body weight one rep moves, 0 to 1: 1 for a
  /// pull-up, 0.65 for a push-up, 0 when the body isn't the load
  /// (logging.md §17.2). Only [ExerciseTracking.usesBodyweight] reads it.
  final double bodyweightFactor;

  /// 2 when the logged weight is per dumbbell and volume counts it twice
  /// (logging.md §17.3); PRs stay per dumbbell. The lifter's toggle: the
  /// library never changes it.
  final int loadCount;

  /// The muscles it trains most, then the ones it also works, as
  /// free-exercise-db names (`chest`, `lower back`...); empty for custom
  /// exercises until the lifter picks them.
  final List<String> primaryMuscles;
  final List<String> secondaryMuscles;

  /// The unit its weights are entered in when it isn't the app's (a cable
  /// stack in pounds in a kilogram gym, roadmap U24); null follows
  /// Settings. Stored weights stay kilograms either way.
  final WeightUnit? unitOverride;

  /// The values [level] can take: the column's CHECK vocabulary. This is
  /// the dataset's scale, not `ExperienceLevel`.
  static const levels = ['beginner', 'intermediate', 'expert'];

  /// The values [mechanic] can take: the column's CHECK vocabulary.
  static const mechanics = ['compound', 'isolation'];

  /// The values [loadCount] can take: the column's CHECK vocabulary.
  static const loadCounts = [1, 2];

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
    ExerciseTracking? tracking,
    double? bodyweightFactor,
    int? loadCount,
    List<String>? primaryMuscles,
    List<String>? secondaryMuscles,
    WeightUnit? Function()? unitOverride,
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
        tracking: tracking ?? this.tracking,
        bodyweightFactor: bodyweightFactor ?? this.bodyweightFactor,
        loadCount: loadCount ?? this.loadCount,
        primaryMuscles: primaryMuscles ?? this.primaryMuscles,
        secondaryMuscles: secondaryMuscles ?? this.secondaryMuscles,
        unitOverride: unitOverride != null ? unitOverride() : this.unitOverride,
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
        'tracking': tracking.dbName,
        'bodyweight_factor': bodyweightFactor,
        'load_count': loadCount,
        'primary_muscles': primaryMuscles.isEmpty ? null : jsonEncode(primaryMuscles),
        'secondary_muscles': secondaryMuscles.isEmpty ? null : jsonEncode(secondaryMuscles),
        'unit_override': unitOverride?.name,
      };

  /// Reads a row. Rows from before v6 (and maps without the keys) get the
  /// columns' defaults: weight × reps, no body weight, one load, no
  /// muscles, the app's unit.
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
        tracking: ExerciseTracking.fromDbName(m['tracking']) ?? ExerciseTracking.weightReps,
        bodyweightFactor: ((m['bodyweight_factor'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0),
        loadCount: m['load_count'] == 2 ? 2 : 1,
        primaryMuscles: _names(m['primary_muscles']),
        secondaryMuscles: _names(m['secondary_muscles']),
        unitOverride: switch (m['unit_override']) {
          'kg' => WeightUnit.kg,
          'lb' => WeightUnit.lb,
          _ => null,
        },
      );

  static List<String> _list(Object? json) => json == null
      ? const []
      : List<String>.from(jsonDecode(json as String) as List);

  /// A JSON list of muscle names. Anything unreadable is no muscles: the
  /// column has no JSON CHECK, and one bad row must not stop the library
  /// from loading.
  static List<String> _names(Object? json) {
    if (json is! String || json.isEmpty) return const [];
    try {
      final list = jsonDecode(json);
      return list is List ? List.unmodifiable(list.whereType<String>()) : const [];
    } on FormatException {
      return const [];
    }
  }

  static DateTime? _date(Object? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);
}
