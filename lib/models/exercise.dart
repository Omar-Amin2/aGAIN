import 'dart:convert';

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

  bool get hasDemo => demoImages.isNotEmpty || instructions.isNotEmpty;

  bool get hasNotes => (notes?.trim().isNotEmpty ?? false) || isUnilateral;

  Exercise withPhoto(String? path) => _copy(machinePhotoUrl: () => path);

  Exercise withDetails({String? notes, required bool isUnilateral, Side? weakerSide}) =>
      _copy(
        notes: () => notes,
        isUnilateral: isUnilateral,
        weakerSide: () => isUnilateral ? weakerSide : null,
      );

  Exercise _copy({
    String? Function()? machinePhotoUrl,
    String? Function()? notes,
    bool? isUnilateral,
    Side? Function()? weakerSide,
  }) =>
      Exercise(
        id: id,
        name: name,
        muscleGroup: muscleGroup,
        equipmentType: equipmentType,
        machinePhotoUrl: machinePhotoUrl != null ? machinePhotoUrl() : this.machinePhotoUrl,
        notes: notes != null ? notes() : this.notes,
        isUnilateral: isUnilateral ?? this.isUnilateral,
        weakerSide: weakerSide != null ? weakerSide() : this.weakerSide,
        instructions: instructions,
        demoImages: demoImages,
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
      );

  static List<String> _list(Object? json) => json == null
      ? const []
      : List<String>.from(jsonDecode(json as String) as List);
}
