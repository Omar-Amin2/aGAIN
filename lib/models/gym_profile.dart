import 'dart:convert';

import '../config/training_limits.dart';
import '../utils/units.dart';
import 'experience_level.dart';

/// One gym's equipment (Pro's gym profiles, roadmap §5.1): what the lifter
/// trains with there, optional workout weight unit override, and the steps
/// its dumbbells and stacks move in. The free app keeps one gym's equipment
/// in `TrainingProfile`; Pro keeps several and switches between them in one tap.
class GymProfile {
  const GymProfile({
    required this.id,
    required this.name,
    this.equipment = EquipmentAccess.gym,
    this.dumbbellKg = StepPrefs.defaultDumbbellKg,
    this.machineKg = StepPrefs.defaultMachineKg,
    this.unit,
  });

  final String id;
  final String name;
  final EquipmentAccess equipment;
  final double dumbbellKg;
  final double machineKg;

  /// Optional gym-specific workout weight unit; null follows the app unit.
  final WeightUnit? unit;

  /// The most gyms one lifter keeps.
  static const max = 10;

  /// The longest a gym's name may be.
  static const maxName = 30;

  static const _keep = Object();

  GymProfile copyWith({
    String? name,
    EquipmentAccess? equipment,
    double? dumbbellKg,
    double? machineKg,
    Object? unit = _keep,
  }) =>
      GymProfile(
        id: id,
        name: name ?? this.name,
        equipment: equipment ?? this.equipment,
        dumbbellKg: dumbbellKg ?? this.dumbbellKg,
        machineKg: machineKg ?? this.machineKg,
        unit: identical(unit, _keep) ? this.unit : unit as WeightUnit?,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'equipment': equipment.name,
        'dumbbellKg': dumbbellKg,
        'machineKg': machineKg,
        if (unit != null) 'unit': unit!.name,
      };

  /// [json] when it is a gym this build can use, else null. A step this
  /// build doesn't offer falls back to the default.
  static GymProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) return null;
    double step(Object? v, List<double> options) =>
        v is num && options.contains(v.toDouble()) ? v.toDouble() : options.first;
    final unitName = json['unit'];
    WeightUnit? parsedUnit;
    if (unitName is String) {
      for (final u in WeightUnit.values) {
        if (u.name == unitName) {
          parsedUnit = u;
          break;
        }
      }
    }
    return GymProfile(
      id: id,
      name: name.trim(),
      equipment: EquipmentAccess.fromName(json['equipment'] as String?) ?? EquipmentAccess.gym,
      dumbbellKg: step(json['dumbbellKg'], StepPrefs.dumbbellOptions),
      machineKg: step(json['machineKg'], StepPrefs.machineOptions),
      unit: parsedUnit,
    );
  }

  /// The gyms stored as [raw] (a JSON list), skipping any that don't read.
  static List<GymProfile> listFrom(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final g in list) ?GymProfile.fromJson(g)];
    } on FormatException {
      return const [];
    }
  }

  static String encodeList(List<GymProfile> gyms) => jsonEncode([for (final g in gyms) g.toJson()]);

  @override
  bool operator ==(Object other) =>
      other is GymProfile &&
      other.id == id &&
      other.name == name &&
      other.equipment == equipment &&
      other.dumbbellKg == dumbbellKg &&
      other.machineKg == machineKg &&
      other.unit == unit;

  @override
  int get hashCode => Object.hash(id, name, equipment, dumbbellKg, machineKg, unit);
}
