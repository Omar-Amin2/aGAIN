import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/training_limits.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';

void main() {
  test('every step override is a bundled exercise moved to other known equipment', () {
    final library = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
    final byId = {for (final e in [...seedExercises, ...library.exercises]) e.id: e};
    expect(kStepOverrides, isNotEmpty);
    for (final MapEntry(key: id, value: equipment) in kStepOverrides.entries) {
      final exercise = byId[id];
      expect(exercise, isNotNull, reason: '$id is in the bundled library');
      expect(EquipmentTypes.all, contains(equipment), reason: id);
      expect(equipment, isNot(exercise!.equipmentType), reason: '$id: the override changes nothing');
      expect(exercise.stepEquipment, equipment);
    }
    // The roadmap's example: filed under Kettlebell, done with a dumbbell.
    expect(byId['fedb-Goblet_Squat']!.equipmentType, 'Kettlebell');
    expect(kStepOverrides['fedb-Goblet_Squat'], 'Dumbbell');
  });
}
