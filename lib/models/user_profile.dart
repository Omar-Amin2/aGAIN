/// Static body profile, set once in Settings (single row, id = 1).
class UserProfile {
  const UserProfile({this.heightCm, this.weightKg});

  static const singletonId = 1;

  final double? heightCm;
  final double? weightKg;

  Map<String, Object?> toMap() => {
        'id': singletonId,
        'height_cm': heightCm,
        'weight_kg': weightKg,
      };

  factory UserProfile.fromMap(Map<String, Object?> m) => UserProfile(
        heightCm: (m['height_cm'] as num?)?.toDouble(),
        weightKg: (m['weight_kg'] as num?)?.toDouble(),
      );
}
