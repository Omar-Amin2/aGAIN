// The body weight bodyweight volume uses on a day (logging.md §16.1, §16.5):
// the latest weigh-in on or before it, else the earliest after it, else the
// profile's weight, else none.

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/bodyweight_timeline.dart';

BodyMeasurement _weigh(String id, double kg, DateTime at, {MeasurementKind? kind}) =>
    BodyMeasurement(id: id, kind: kind ?? MeasurementKind.weight, value: kg, measuredAt: at);

void main() {
  // Given newest first, as a list on screen has them: the timeline sorts.
  final timeline = BodyweightTimeline([
    _weigh('c', 80.5, DateTime(2026, 9, 29, 7)),
    _weigh('b', 81.6, DateTime(2026, 9, 15, 7)),
    _weigh('waist', 84, DateTime(2026, 9, 10), kind: MeasurementKind.waist),
    _weigh('a', 82.0, DateTime(2026, 9, 1, 7)),
  ], profileWeightKg: 90);

  test('before the first weigh-in: the earliest after it', () {
    expect(timeline.at(DateTime(2026, 8, 20, 18)), 82.0);
  });

  test('between weigh-ins: the latest on or before the day', () {
    expect(timeline.at(DateTime(2026, 9, 1, 18)), 82.0);
    expect(timeline.at(DateTime(2026, 9, 10, 18)), 82.0, reason: 'not the waist');
    expect(timeline.at(DateTime(2026, 9, 28, 23, 59)), 81.6);
  });

  test('a weigh-in later the same day counts: a day, not a moment', () {
    expect(timeline.at(DateTime(2026, 9, 15, 6, 30)), 81.6);
    expect(timeline.at(DateTime(2026, 9, 15)), 81.6, reason: 'midnight is that day too');
  });

  test('after the last weigh-in: the last', () {
    expect(timeline.at(DateTime(2026, 9, 29, 6)), 80.5);
    expect(timeline.at(DateTime(2027, 1, 1)), 80.5);
  });

  test("the profile's weight only without any weigh-in, else none", () {
    final profileOnly = BodyweightTimeline(
        [_weigh('waist', 84, DateTime(2026, 9, 10), kind: MeasurementKind.waist)],
        profileWeightKg: 90);
    expect((profileOnly.at(DateTime(2026, 9, 10)), profileOnly.isEmpty), (90, false));
    final none = BodyweightTimeline(const []);
    expect((none.at(DateTime(2026, 9, 10)), none.isEmpty), (null, true));
    expect(timeline.at(DateTime(2020)), isNot(90), reason: 'a weigh-in beats the profile');
  });

  test('two weigh-ins on one day: the later; at one moment: the later in the list', () {
    final day = BodyweightTimeline([
      _weigh('pm', 82.6, DateTime(2026, 9, 1, 20)),
      _weigh('am', 81.9, DateTime(2026, 9, 1, 7)),
      _weigh('first', 70, DateTime(2026, 9, 2, 7)),
      _weigh('second', 71, DateTime(2026, 9, 2, 7)),
    ]);
    expect(day.at(DateTime(2026, 9, 1, 6)), 82.6);
    expect(day.at(DateTime(2026, 9, 2, 6)), 71);
  });
}
