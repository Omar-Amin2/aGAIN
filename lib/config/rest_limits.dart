/// Every rest-time bound in one place. 0 means Off; otherwise rest runs from
/// [min] to [max] in [step]s. [max] matches the database CHECK on
/// `routine_exercises.rest_seconds` (0..900), so nothing the UI allows can be
/// rejected on save.
class RestLimits {
  RestLimits._();

  static const off = 0;
  static const min = 15;
  static const max = 900;
  static const step = 15;

  /// Rest for an exercise when nothing else sets one.
  static const fallback = 90;

  /// Rest after a warm-up set.
  static const warmup = 60;

  /// Quick picks offered next to the rest stepper.
  static const presets = [60, 90, 120, 180, 300];

  /// [seconds] brought into range: 0 or less is [off]; anything else is held
  /// between [min] and [max].
  static int clamp(int seconds) => seconds <= off ? off : seconds.clamp(min, max);
}
