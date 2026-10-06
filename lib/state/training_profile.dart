import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/level_presets.dart';
import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';

/// How the lifter trains: their experience level, the features it shows
/// ([isOn]), whether they are past Welcome, and the rest defaults for new
/// routine exercises and freeform workouts.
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

  /// Where a [Feature]'s override is kept: `training.flag.<name>`.
  static final _flagPrefix = _k('flag.');
  static String _flagKey(Feature f) => '$_flagPrefix${f.name}';

  final SharedPreferences _prefs;

  /// The level the lifter chose; null until they choose one. Unknown stored
  /// values read as null.
  ExperienceLevel? get level => ExperienceLevel.fromName(_prefs.getString(_kLevel));

  /// [level], or Intermediate (today's app) when none is chosen.
  ExperienceLevel get effectiveLevel => level ?? ExperienceLevel.intermediate;

  /// Whether the app shows [feature]: the lifter's override when there is
  /// one, otherwise [effectiveLevel]'s preset ([LevelPresets.flags]).
  /// Widgets read it through `context.feature` / `context.featureNow`
  /// (`widgets/feature_gate.dart`).
  bool isOn(Feature feature) => _override(feature) ?? LevelPresets.isOn(effectiveLevel, feature);

  /// The flags the lifter set by hand, by feature. One can match the
  /// current preset after a level change: overrides outlive it ([setLevel])
  /// and apply again if the level changes back. Stored values of a feature
  /// this build doesn't know, or of the wrong type, are left out.
  Map<Feature, bool> get overrides => {for (final f in Feature.values) f: ?_override(f)};

  /// Shows or hides [feature] whatever the level. Setting it to what
  /// [effectiveLevel]'s preset says removes the override, so the flag
  /// follows the level again.
  Future<void> setFlag(Feature feature, bool on) async {
    if (on == LevelPresets.isOn(effectiveLevel, feature)) {
      await _prefs.remove(_flagKey(feature));
    } else {
      await _prefs.setBool(_flagKey(feature), on);
    }
    notifyListeners();
  }

  /// Training settings' "Reset to level defaults": every flag follows the
  /// level again. Overrides of features this build doesn't know go too.
  Future<void> resetOverrides() async {
    for (final key in _prefs.getKeys().where((k) => k.startsWith(_flagPrefix)).toList()) {
      await _prefs.remove(key);
    }
    notifyListeners();
  }

  /// Switches to [level] and stamps `levelSetAt`. Overrides stay
  /// ([overrides]), and nothing in the database changes (roadmap §4.1).
  /// Choosing the level already chosen changes nothing, so the time at the
  /// level keeps counting.
  Future<void> setLevel(ExperienceLevel level) async {
    if (level == this.level) return;
    await _writeLevel(level, clock.now().millisecondsSinceEpoch);
    notifyListeners();
  }

  /// The effort scale for sets until the lifter picks one, by
  /// [effectiveLevel]: Easy/Good/Hard for Beginners, RPE otherwise.
  /// `SettingsController.effortScale` falls back to it.
  EffortScale get defaultEffortScale => _defaults.effortScale;

  LevelDefaults get _defaults => LevelPresets.defaultsFor(effectiveLevel);

  /// When the lifter got past Welcome; null on a fresh install.
  DateTime? get onboardedAt => _time(_kOnboardedAt);

  bool get isOnboarded => onboardedAt != null;

  /// Whether [migrateLegacy] has run on this install.
  bool get legacyChecked => _prefs.getBool(_kLegacyChecked) ?? false;

  /// Rest after each set of a big lift ([Exercise.isBigLift]), for new
  /// routine exercises and freeform workouts; until set, [effectiveLevel]'s
  /// ([LevelDefaults.restCompoundSeconds]).
  int get restCompoundSeconds => _rest(_kRestCompound) ?? _defaults.restCompoundSeconds;

  /// Rest after each set of every other exercise; until set,
  /// [effectiveLevel]'s ([LevelDefaults.restOtherSeconds]).
  int get restOtherSeconds => _rest(_kRestOther) ?? _defaults.restOtherSeconds;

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
    if (level != null) await _writeLevel(level, now);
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
      await _writeLevel(ExperienceLevel.intermediate, now);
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

  Future<void> _writeLevel(ExperienceLevel level, int at) async {
    await _prefs.setString(_kLevel, level.name);
    await _prefs.setInt(_kLevelSetAt, at);
  }

  bool? _override(Feature f) {
    final v = _prefs.get(_flagKey(f));
    return v is bool ? v : null;
  }

  int? _rest(String key) {
    final v = _prefs.get(key);
    return v is int ? RestLimits.clamp(v) : null;
  }

  DateTime? _time(String key) {
    final v = _prefs.get(key);
    return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  }
}
