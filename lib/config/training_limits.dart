/// Library exercises filed under equipment whose weight step doesn't fit
/// how they are done, keyed by exercise id: the equipment whose step they
/// use instead. An exercise's step is its own `weightStepKg`, else the step
/// of the equipment here, else that of its own equipment
/// (`Exercise.stepEquipment`).
///
/// The free-exercise-db tags that only change the name (an EZ bar curl
/// filed under Barbell) are left out: both bars move in the same step for
/// the upper body.
const kStepOverrides = <String, String>{
  // Filed under Kettlebell, but usually done holding one dumbbell; a 4 kg
  // kettlebell jump from the 8 kg start is half as much again.
  'fedb-Goblet_Squat': 'Dumbbell',
};
