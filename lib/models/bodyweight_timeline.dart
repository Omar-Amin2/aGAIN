import 'body_measurement.dart';

/// The lifter's body weight on any day, as bodyweight volume reads it
/// (logging.md §16.1, §17.1: `bwKg = weightTimeline.at(session.date)`).
///
/// [at] is, in order: the latest weigh-in on or before that day; else the
/// earliest after it (the first weigh-in stands for the time before it);
/// else the profile's body weight; else null (bodyweight sets then add no
/// body weight). Days, not moments: a 07:00 weigh-in is the weight of a
/// 06:30 workout the same day.
///
/// Pure: built from the weigh-ins (`BodyMeasurementRepository.weightTimeline`
/// reads them) and the profile's weight, so the stats can use it on any
/// isolate and the tests need no database.
class BodyweightTimeline {
  /// [measurements] of other kinds are ignored; their order breaks ties
  /// (of two weigh-ins at one moment, the later in the list counts).
  BodyweightTimeline(Iterable<BodyMeasurement> measurements, {this.profileWeightKg})
      : _weights = _sorted([
          for (final m in measurements)
            if (m.kind == MeasurementKind.weight) m,
        ]);

  /// Settings' body weight (`user_profile.weight_kg`), in kg.
  final double? profileWeightKg;

  /// Oldest first; ties in the order given.
  final List<BodyMeasurement> _weights;

  static List<BodyMeasurement> _sorted(List<BodyMeasurement> weights) {
    final indexed = [for (final (i, m) in weights.indexed) (i, m)]
      ..sort((a, b) {
        final byTime = a.$2.measuredAt.compareTo(b.$2.measuredAt);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    return List.unmodifiable([for (final (_, m) in indexed) m]);
  }

  /// No weigh-in and no profile weight.
  bool get isEmpty => _weights.isEmpty && profileWeightKg == null;

  /// The body weight in kg on [date]'s day (local time).
  double? at(DateTime date) {
    if (_weights.isEmpty) return profileWeightKg;
    final nextDay = DateTime(date.year, date.month, date.day + 1);
    // The first weigh-in on or after the next day: the one before it is
    // the latest of [date]'s day or earlier.
    var lo = 0, hi = _weights.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_weights[mid].measuredAt.isBefore(nextDay)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo > 0 ? _weights[lo - 1].value : _weights.first.value;
  }
}
