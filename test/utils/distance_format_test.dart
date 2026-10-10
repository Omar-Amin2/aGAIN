// `formatDistance` (the merge of main into p5b, review fixes): a distance
// in the unit that goes with the lifter's weight unit, as CSV export has it
// (logging.md §14.5), for the summary's replace of a run by its distance.
// The merge of main into p8ui joined it with P8's copy (the exercise page's
// records): one function, two decimals at most, meters under 1 km.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  test('km with kg, miles with lb, two decimals at most', () {
    expect(formatDistance(5000, WeightUnit.kg), '5 km');
    expect(formatDistance(2500, WeightUnit.kg), '2.5 km');
    expect(formatDistance(5250, WeightUnit.kg), '5.25 km');
    expect(formatDistance(800, WeightUnit.kg), '800 m');
    expect(formatDistance(5000, WeightUnit.lb), '3.11 mi');
    expect(formatDistance(1609.344, WeightUnit.lb), '1 mi');
  });

  test('rounded before the 1 km line: just under 1 km reads "1 km", never "1000 m"', () {
    expect(formatDistance(999.6, WeightUnit.kg), '1 km');
    expect(formatDistance(999.5, WeightUnit.kg), '1 km');
    expect(formatDistance(999.4, WeightUnit.kg), '999 m');
    expect(formatDistance(1000, WeightUnit.kg), '1 km');
  });

  test('the same unit as CSV export', () {
    for (final unit in WeightUnit.values) {
      expect(formatDistance(10000, unit), startsWith(formatNumber(WorkoutCsv.strongDistance(10000, unit))));
    }
  });
}
