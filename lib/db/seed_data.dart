import '../models/exercise.dart';

/// Inserted once when the database is created so the library isn't empty.
/// IDs are stable so they can be referenced safely across installs.
const seedExercises = <Exercise>[
  Exercise(id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Barbell'),
  Exercise(id: 'seed-chest-press-machine', name: 'Chest Press Machine', muscleGroup: MuscleGroups.chest, equipmentType: 'Machine'),
  Exercise(id: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: MuscleGroups.back, equipmentType: 'Machine'),
  Exercise(id: 'seed-seated-cable-row', name: 'Seated Cable Row', muscleGroup: MuscleGroups.back, equipmentType: 'Cable'),
  Exercise(id: 'seed-back-squat', name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell'),
  Exercise(id: 'seed-leg-press', name: 'Leg Press', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine'),
  Exercise(id: 'seed-overhead-press', name: 'Overhead Press', muscleGroup: MuscleGroups.shoulders, equipmentType: 'Barbell'),
  Exercise(id: 'seed-bicep-curl', name: 'Dumbbell Bicep Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'Dumbbell'),
  Exercise(id: 'seed-tricep-pushdown', name: 'Tricep Pushdown', muscleGroup: MuscleGroups.arms, equipmentType: 'Cable'),
  Exercise(id: 'seed-cable-crunch', name: 'Cable Crunch', muscleGroup: MuscleGroups.core, equipmentType: 'Cable'),
];
