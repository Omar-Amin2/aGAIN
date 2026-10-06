import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';

/// How the lifter trains: their experience level, whether they are past
/// Welcome, and the rest defaults for new routine exercises and freeform
/// workouts.
///
/// Device-wide, in SharedPreferences under `training.<name>` ([_k]). No
/// table has a user id, so a profile per user would contradict the data it
/// sits over; scoping it later is a change to [_k] alone. Every getter reads
/// the stored value, so writes made before the profile was built (the
/// legacy migration, the demo seeder) show at once.
class TrainingProfile extends ChangeNotifier {
  TrainingProfile(this._prefs);

  /// The single rest default of builds before P1, owned by
  /// `SettingsController`. [migrateLegacy] copies it and removes it.
  static const legacyRestKey = 'settings.defaultRestSeconds';

  static String _k(String name) => 'training.$name';

  static final _kLevel = _k('level');
  static final _kLevelSetAt = _k('levelSetAt');
  static final _kOnboardedAt = _k('onboardedAt');
  static final _kOnboardingStarted = _k('onboardingStarted');
  static final _kLegacyChecked = _k('legacyChecked');
  static final _kLegacyIntro = _k('legacyIntro');
  static final _kRestCompound = _k('restCompoundSeconds');
  static final _kRestOther = _k('restOtherSeconds');
  static final _kWarmupRest = _k('warmupRestSeconds');
  static final _kRestBeforeNext = _k('restBeforeNextSeconds');

  final SharedPreferences _prefs;

  /// The level the lifter chose; null until they choose one. Unknown stored
  /// values read as null.
  ExperienceLevel? get level => ExperienceLevel.fromName(_prefs.getString(_kLevel));

  /// [level], or Intermediate (today's app) when none is chosen.
  ExperienceLevel get effectiveLevel => level ?? ExperienceLevel.intermediate;

  /// When the lifter got past Welcome; null on a fresh install.
  DateTime? get onboardedAt => _time(_kOnboardedAt);

  bool get isOnboarded => onboardedAt != null;

  /// Whether [migrateLegacy] has run on this install.
  bool get legacyChecked => _prefs.getBool(_kLegacyChecked) ?? false;

  /// Rest after each set of a big lift ([Exercise.isBigLift]), for new
  /// routine exercises and freeform workouts.
  int get restCompoundSeconds => _rest(_kRestCompound) ?? _restPreset(effectiveLevel).compound;

  /// Rest after each set of every other exercise.
  int get restOtherSeconds => _rest(_kRestOther) ?? _restPreset(effectiveLevel).other;

  /// Rest after a warm-up set.
  int get warmupRestSeconds => _rest(_kWarmupRest) ?? RestLimits.warmup;

  /// Rest after an exercise's last set, before the next one; null means the
  /// same as between its sets, and 0 means none.
  int? get restBeforeNextSeconds => _rest(_kRestBeforeNext);

  /// The default rest for [exercise]: [restCompoundSeconds] for a big lift
  /// ([Exercise.isBigLift]), otherwise (or with no exercise)
  /// [restOtherSeconds].
  int restFor(Exercise? exercise) =>
      exercise != null && exercise.isBigLift ? restCompoundSeconds : restOtherSeconds;

  /// Rest defaults by level until P5's presets: B 90/90, I 120/90, A 180/120.
  static ({int compound, int other}) _restPreset(ExperienceLevel level) => switch (level) {
        ExperienceLevel.beginner => (compound: 90, other: 90),
        ExperienceLevel.intermediate => (compound: 120, other: 90),
        ExperienceLevel.advanced => (compound: 180, other: 120),
      };

  /// Stores the rest for compound lifts and/or other exercises, brought into
  /// [RestLimits].
  Future<void> setRest({int? compound, int? other}) async {
    if (compound != null) await _prefs.setInt(_kRestCompound, RestLimits.clamp(compound));
    if (other != null) await _prefs.setInt(_kRestOther, RestLimits.clamp(other));
    notifyListeners();
  }

  Future<void> setWarmupRestSeconds(int seconds) async {
    await _prefs.setInt(_kWarmupRest, RestLimits.clamp(seconds));
    notifyListeners();
  }

  /// Null goes back to "the same as between sets".
  Future<void> setRestBeforeNextSeconds(int? seconds) async {
    if (seconds == null) {
      await _prefs.remove(_kRestBeforeNext);
    } else {
      await _prefs.setInt(_kRestBeforeNext, RestLimits.clamp(seconds));
    }
    notifyListeners();
  }

  /// Takes the lifter past Welcome, at [level] when one is given (otherwise
  /// none is chosen and Intermediate applies). Welcome's "Start training"
  /// calls it with no level; P5's questions pass the answer.
  Future<void> completeOnboarding({ExperienceLevel? level}) async {
    final now = clock.now().millisecondsSinceEpoch;
    if (level != null) {
      await _prefs.setString(_kLevel, level.name);
      await _prefs.setInt(_kLevelSetAt, now);
    }
    await _prefs.setInt(_kOnboardedAt, now);
    notifyListeners();
  }

  /// Carries an install from before P1 over, keeping how it worked.
  ///
  /// Once per install ([_kLegacyChecked]): an install that [hasData]
  /// (routines or workouts) and has never been through onboarding skips
  /// Welcome at Intermediate, the level that is today's app, and rests
  /// [legacyRestSeconds] (or the old 90 s default) after every exercise,
  /// compound or not. An install without data goes through Welcome.
  ///
  /// Whenever [legacyRestSeconds] is given, that explicit choice becomes both
  /// rest defaults, and the old key ([legacyRestKey]) is removed.
  Future<void> migrateLegacy({required bool hasData, int? legacyRestSeconds}) async {
    final firstRun = !legacyChecked;
    final neverOnboarded = _prefs.getString(_kLevel) == null &&
        !_prefs.containsKey(_kOnboardedAt) &&
        !(_prefs.getBool(_kOnboardingStarted) ?? false);
    if (firstRun && hasData && neverOnboarded) {
      final now = clock.now().millisecondsSinceEpoch;
      await _prefs.setString(_kLevel, ExperienceLevel.intermediate.name);
      await _prefs.setInt(_kLevelSetAt, now);
      await _prefs.setInt(_kOnboardedAt, now);
      // P5's one-time "Pick your level" card on Home.
      await _prefs.setBool(_kLegacyIntro, true);
      final rest = legacyRestSeconds ?? RestLimits.fallback;
      await setRest(compound: rest, other: rest);
    } else if (legacyRestSeconds != null) {
      await setRest(compound: legacyRestSeconds, other: legacyRestSeconds);
    }
    await _prefs.remove(legacyRestKey);
    await _prefs.setBool(_kLegacyChecked, true);
    notifyListeners();
  }

  /// Tells listeners to read again, e.g. after "Erase all data" cleared the
  /// preferences. Every getter reads the stored value, so nothing is cached.
  void reload() => notifyListeners();

  int? _rest(String key) {
    final v = _prefs.get(key);
    return v is int ? RestLimits.clamp(v) : null;
  }

  DateTime? _time(String key) {
    final v = _prefs.get(key);
    return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  }
}
