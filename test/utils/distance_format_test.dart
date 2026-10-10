// `formatDistance` (the merge of main into p5b, review fixes): a distance
// in the unit that goes with the lifter's weight unit, as CSV export has it
// (logging.md §14.5), for the summary's replace of a run by its distance.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  test('km with kg, miles with lb, one decimal at most', () {
    expect(formatDistance(5000, WeightUnit.kg), '5 km');
    expect(formatDistance(2500, WeightUnit.kg), '2.5 km');
    expect(formatDistance(5000, WeightUnit.lb), '3.1 mi');
    expect(formatDistance(1609.344, WeightUnit.lb), '1 mi');
  });

  test('the same unit as CSV export', () {
    for (final unit in WeightUnit.values) {
      expect(formatDistance(10000, unit), startsWith(formatNumber(WorkoutCsv.strongDistance(10000, unit))));
    }
  });
}
