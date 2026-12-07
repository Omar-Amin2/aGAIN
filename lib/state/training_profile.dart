import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/level_presets.dart';
import '../config/rest_limits.dart';
import '../config/training_limits.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/gym_profile.dart';
import '../models/muscle.dart';
import '../utils/units.dart';

/// How the lifter trains: their experience level, the features it shows
/// ([isOn]), whether they are past Welcome, the rest defaults for new
/// routine exercises and freeform workouts, and what onboarding asked
/// (days a week, equipment) with the weight steps of their gym.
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

  /// Where `SettingsController` kept the effort scale until P5 moved it
  /// here (roadmap §4.2). [migrateLegacy] moves it on the next launch, and
  /// until then (a backup from an older build just restored) it is read
  /// as the pick ([chosenEffortScale]).
  static const legacyEffortScaleKey = 'settings.effortScale';

  static String _k(String name) => 'training.$name';

  static final _kLevel = _k('level');
  static final _kLevelSetAt = _k('levelSetAt');
  static final _kOnboardedAt = _k('onboardedAt');
  static final _kPlanChosenAt = _k('planChosenAt');
  static final _kOnboardingStarted = _k('onboardingStarted');
  static final _kLegacyChecked = _k('legacyChecked');
  static final _kLegacyIntro = _k('legacyIntro');
  static final _kRestCompound = _k('restCompoundSeconds');
  static final _kRestOther = _k('restOtherSeconds');
  static final _kWarmupRest = _k('warmupRestSeconds');
  static final _kRestBeforeNext = _k('restBeforeNextSeconds');
  static final _kDaysPerWeek = _k('daysPerWeek');
  static final _kEquipment = _k('equipment');
  static final _kDumbbellStep = _k('dumbbellStepKg');
  static final _kMachineStep = _k('machineStepKg');
  static final _kGymUnit = _k('gymUnit');
  static final _kSuggestOwnRoutines = _k('suggestOwnRoutines');
  static final _kSuggestOwnRoutinesAsked = _k('suggestOwnRoutinesAsked');
  static final _kSuggestionsUsedRun = _k('suggestionsUsedRun');
  static final _kAutoSuggestionsOffered = _k('autoSuggestionsOffered');
  static final _kEffortScale = _k('effortScale');
  static final _kGyms = _k('gyms');
  static final _kActiveGym = _k('activeGym');
  static final _kSetTargets = _k('setTargets');
  static String _kMaxRaised(String programId) => _k('maxRaised.$programId');

  /// The level-up prompt's state (roadmap §4.10): `training.levelUp.*`.
  static final _levelUpPrefix = _k('levelUp.');
  static final _kLevelUpLastShown = '${_levelUpPrefix}lastShownAt';
  static final _kLevelUpSnoozed = '${_levelUpPrefix}snoozedUntil';
  static final _kLevelDown = '${_levelUpPrefix}switchedDownAt';
  static String _levelUpCountKey(ExperienceLevel from) => '${_levelUpPrefix}count.${from.name}';

  /// Training days a week onboarding asks for, and Training settings' slider.
  static const minDaysPerWeek = 2;
  static const maxDaysPerWeek = 6;

  /// Days a week until the lifter answers.
  static const defaultDaysPerWeek = 3;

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
  ///
  /// A switch down from a level the lifter had chosen stamps
  /// [levelSwitchedDownAt] (no level-up card for 8 weeks, §4.10); a switch
  /// up clears it.
  Future<void> setLevel(ExperienceLevel level) async {
    final from = this.level;
    if (level == from) return;
    final now = clock.now().millisecondsSinceEpoch;
    await _writeLevel(level, now);
    if (from != null && level.index < from.index) {
      await _prefs.setInt(_kLevelDown, now);
    } else if (from != null) {
      await _prefs.remove(_kLevelDown);
    }
    // Chosen: Home's "Pick your level" card has nothing left to ask.
    await _prefs.remove(_kLegacyIntro);
    notifyListeners();
  }

  /// The effort scale for sets until the lifter picks one, by
  /// [effectiveLevel]: Easy/Good/Hard for Beginners, RPE otherwise.
  EffortScale get defaultEffortScale => _defaults.effortScale;

  /// How sets are rated in a workout (RPE, RIR, Easy/Good/Hard, or not at
  /// all): the lifter's pick ([chosenEffortScale]), else the level's
  /// ([defaultEffortScale]). A pick is kept whatever the level does later,
  /// even one that matches the level's. `SettingsController.effortScale`
  /// reads it, so the workout and Settings' existing callers are unchanged.
  EffortScale get effortScale => chosenEffortScale ?? defaultEffortScale;

  /// The scale the lifter picked (Settings, Training settings, the workout's
  /// settings sheet); null while it follows the level. Stored as
  /// `training.effortScale`; a pick still under [legacyEffortScaleKey] reads
  /// the same. A value this build doesn't know reads as null.
  EffortScale? get chosenEffortScale =>
      EffortScale.fromName(_prefs.get(_kEffortScale)) ??
      EffortScale.fromName(_prefs.get(legacyEffortScaleKey));

  /// Whether the lifter picked [effortScale]. Training settings counts it
  /// among their custom settings.
  bool get effortScalePicked => chosenEffortScale != null;

  Future<void> setEffortScale(EffortScale scale) async {
    await _prefs.setString(_kEffortScale, scale.name);
    await _prefs.remove(legacyEffortScaleKey);
    notifyListeners();
  }

  /// Training settings' "Reset to level defaults": [effortScale] follows the
  /// level again. Nothing to clear notifies no one.
  Future<void> clearEffortScale() async {
    if (!_prefs.containsKey(_kEffortScale) && !_prefs.containsKey(legacyEffortScaleKey)) return;
    await _prefs.remove(_kEffortScale);
    await _prefs.remove(legacyEffortScaleKey);
    notifyListeners();
  }

  /// Moves a pick stored under [legacyEffortScaleKey] to
  /// `training.effortScale` and removes the old key; a pick already under
  /// the new key wins. Run by [migrateLegacy].
  Future<void> _adoptLegacyEffortScale() async {
    final legacy = _prefs.get(legacyEffortScaleKey);
    if (legacy == null) return;
    if (!_prefs.containsKey(_kEffortScale) && EffortScale.fromName(legacy) != null) {
      await _prefs.setString(_kEffortScale, legacy as String);
    }
    await _prefs.remove(legacyEffortScaleKey);
  }

  LevelDefaults get _defaults => LevelPresets.defaultsFor(effectiveLevel);

  /// When the lifter got past Welcome; null on a fresh install.
  DateTime? get onboardedAt => _time(_kOnboardedAt);

  bool get isOnboarded => onboardedAt != null;

  /// When onboarding's plan page finished with a plan or the lifter's own
  /// way ([completeOnboarding] with `planChosen`): not Skip, a restore, an
  /// account's workouts or a carry-over from before onboarding. Home's
  /// one-time "Your plan is ready." follows it (`ProWelcomeOffer`).
  DateTime? get planChosenAt => _time(_kPlanChosenAt);

  /// Whether the onboarding questions were started on this install, done
  /// or not. It keeps [migrateLegacy] from taking a lifter who quit halfway
  /// (and has data by then) for a legacy install (roadmap §4.11).
  bool get onboardingStarted => _bool(_kOnboardingStarted) ?? false;

  /// Whether AppGate looked, this run, for a launch mid-onboarding (§4.11).
  /// Only the first one does: a language switch builds the app again under
  /// this profile (a new AppGate), and that isn't a launch, so question 1
  /// doesn't open by itself over Welcome (F225). Not saved: each launch
  /// looks again.
  bool resumeChecked = false;

  /// Welcome's "Get started", as the first question opens.
  Future<void> markOnboardingStarted() async {
    if (onboardingStarted) return;
    await _prefs.setBool(_kOnboardingStarted, true);
    notifyListeners();
  }

  /// When the lifter's level was last set ([setLevel],
  /// [completeOnboarding], [migrateLegacy]); null while none is chosen. The
  /// level-up rule counts weeks at the level from it.
  DateTime? get levelSetAt => _time(_kLevelSetAt);

  /// Training days a week, [minDaysPerWeek] to [maxDaysPerWeek]: onboarding's
  /// second question, the weekly goal it adds, and the program it picks.
  /// [defaultDaysPerWeek] until answered; a stored value out of range reads
  /// in range.
  int get daysPerWeek {
    final v = _prefs.get(_kDaysPerWeek);
    return v is int ? v.clamp(minDaysPerWeek, maxDaysPerWeek) : defaultDaysPerWeek;
  }

  /// Stores [days], brought into range.
  Future<void> setDaysPerWeek(int days) async {
    await _prefs.setInt(_kDaysPerWeek, days.clamp(minDaysPerWeek, maxDaysPerWeek));
    notifyListeners();
  }

  /// What the lifter trains with (onboarding's third question): a gym until
  /// answered, or when the stored value is one this build doesn't know.
  EquipmentAccess get equipment =>
      EquipmentAccess.fromName(_prefs.getString(_kEquipment)) ?? EquipmentAccess.gym;

  Future<void> setEquipment(EquipmentAccess equipment) async {
    await _prefs.setString(_kEquipment, equipment.name);
    notifyListeners();
  }

  /// The step between the lifter's dumbbells in kg: one of
  /// [StepPrefs.dumbbellOptions], 2.5 until set.
  double get dumbbellStepKg =>
      _oneOf(_kDumbbellStep, StepPrefs.dumbbellOptions) ?? StepPrefs.defaultDumbbellKg;

  /// The step of the lifter's weight stacks in kg: one of
  /// [StepPrefs.machineOptions], 5 until set.
  double get machineStepKg =>
      _oneOf(_kMachineStep, StepPrefs.machineOptions) ?? StepPrefs.defaultMachineKg;

  /// [dumbbellStepKg] and [machineStepKg], for `TrainingLimits.stepFor`.
  StepPrefs get steps => StepPrefs(dumbbellKg: dumbbellStepKg, machineKg: machineStepKg);

  /// Optional weight unit override for the active gym; null follows app default.
  WeightUnit? get gymUnit {
    final name = _prefs.getString(_kGymUnit);
    if (name == null) return null;
    for (final u in WeightUnit.values) {
      if (u.name == name) return u;
    }
    return null;
  }

  Future<void> setGymUnit(WeightUnit? unit) async {
    if (unit == gymUnit) return;
    if (unit == null) {
      await _prefs.remove(_kGymUnit);
    } else {
      await _prefs.setString(_kGymUnit, unit.name);
    }
    notifyListeners();
  }

  /// Throws [ArgumentError] for a value not in [StepPrefs.dumbbellOptions].
  Future<void> setDumbbellStepKg(double kg) => _setStep(_kDumbbellStep, kg, StepPrefs.dumbbellOptions);

  /// Throws [ArgumentError] for a value not in [StepPrefs.machineOptions].
  Future<void> setMachineStepKg(double kg) => _setStep(_kMachineStep, kg, StepPrefs.machineOptions);

  // ---- gym profiles (Pro) -------------------------------------------------------

  String? _gymsRaw;
  List<GymProfile>? _gymsCache;

  /// The lifter's gyms (Pro's gym profiles): empty until a second one is
  /// added, while the one gym is simply this profile's equipment and steps.
  /// The active gym's entry is refreshed from them on every switch, so what
  /// was changed in Settings is what the gym keeps.
  ///
  /// Memoized against the underlying preference string so external writes
  /// (migrations, backup restore, tests) invalidate automatically without
  /// re-decoding JSON on every build.
  List<GymProfile> get gyms {
    final raw = _prefs.getString(_kGyms);
    final cached = _gymsCache;
    if (cached != null && raw == _gymsRaw) return cached;
    _gymsRaw = raw;
    return _gymsCache = List.unmodifiable(GymProfile.listFrom(raw));
  }

  /// The gym in use; null while there is only the one.
  String? get activeGymId {
    final id = _prefs.getString(_kActiveGym);
    return gyms.any((g) => g.id == id) ? id : null;
  }

  /// This profile's equipment, steps and unit override, as gym [id] named [name].
  GymProfile _current(String id, String name) => GymProfile(
        id: id,
        name: name,
        equipment: equipment,
        dumbbellKg: dumbbellStepKg,
        machineKg: machineStepKg,
        unit: gymUnit,
      );

  /// Keeps another gym named [name] (Pro), with a gym's defaults, and
  /// switches to it. The first time, today's equipment becomes a gym named
  /// [firstName]. Returns the new gym's id; throws [StateError] at
  /// [GymProfile.max].
  Future<String> addGym(String name, {required String firstName}) async {
    const uuid = Uuid();
    final id = uuid.v4();
    var list = gyms;
    if (list.isEmpty) list = [_current(uuid.v4(), firstName)];
    if (list.length >= GymProfile.max) throw StateError('at most ${GymProfile.max} gyms');
    list = [...list, GymProfile(id: id, name: name.trim())];
    await _prefs.setString(_kGyms, GymProfile.encodeList(list));
    await switchGym(id, keepFrom: activeGymId ?? list.first.id);
    return id;
  }

  /// Makes gym [id] the one in use: today's equipment, steps and unit are kept
  /// with the gym in use ([keepFrom], else [activeGymId]), and [id]'s are
  /// applied.
  Future<void> switchGym(String id, {String? keepFrom}) async {
    final list = gyms;
    final target = list.where((g) => g.id == id).firstOrNull;
    if (target == null) return;
    final from = keepFrom ?? activeGymId ?? list.first.id;
    final kept = [
      for (final g in list)
        g.id == from
            ? g.copyWith(
                equipment: equipment,
                dumbbellKg: dumbbellStepKg,
                machineKg: machineStepKg,
                unit: gymUnit,
              )
            : g,
    ];
    await _prefs.setString(_kGyms, GymProfile.encodeList(kept));
    await _prefs.setString(_kActiveGym, id);
    await _prefs.setString(_kEquipment, target.equipment.name);
    await _prefs.setDouble(_kDumbbellStep, target.dumbbellKg);
    await _prefs.setDouble(_kMachineStep, target.machineKg);
    if (target.unit == null) {
      await _prefs.remove(_kGymUnit);
    } else {
      await _prefs.setString(_kGymUnit, target.unit!.name);
    }
    notifyListeners();
  }

  /// Renames gym [id].
  Future<void> renameGym(String id, String name) async {
    await _prefs.setString(_kGyms,
        GymProfile.encodeList([for (final g in gyms) g.id == id ? g.copyWith(name: name.trim()) : g]));
    notifyListeners();
  }

  /// Forgets gym [id], never the one in use. With one gym left, the list
  /// goes and that gym is simply this profile's equipment again.
  Future<void> removeGym(String id) async {
    if (id == activeGymId) return;
    final left = [for (final g in gyms) if (g.id != id) g];
    if (left.length <= 1) {
      await _prefs.remove(_kGyms);
      await _prefs.remove(_kActiveGym);
    } else {
      await _prefs.setString(_kGyms, GymProfile.encodeList(left));
    }
    notifyListeners();
  }

  /// Puts the gyms back as [list] was, in its order, with [activeId] in use:
  /// [removeGym]'s Undo (down to one gym, it drops the list and the gym in
  /// use's name with it). Today's equipment and steps stay: they are the
  /// gym in use's.
  Future<void> restoreGyms(List<GymProfile> list, String? activeId) async {
    if (list.isEmpty) {
      await _prefs.remove(_kGyms);
      await _prefs.remove(_kActiveGym);
    } else {
      await _prefs.setString(_kGyms, GymProfile.encodeList(list));
      if (activeId != null) await _prefs.setString(_kActiveGym, activeId);
    }
    notifyListeners();
  }

  // ---- weekly set targets (Pro's Insights+) ---------------------------------------

  /// The most hard sets a week a target can ask of one muscle.
  static const maxSetTarget = 40;

  /// The lifter's own hard sets a week per muscle (Insights+); empty until
  /// one is set. A stored muscle this build doesn't know is skipped.
  Map<MuscleBucket, int> get setTargets {
    try {
      final raw = jsonDecode(_prefs.getString(_kSetTargets) ?? '{}');
      if (raw is! Map) return const {};
      return {
        for (final b in MuscleBucket.muscles)
          if (raw[b.name] case final int n when n > 0 && n <= maxSetTarget) b: n,
      };
    } on FormatException {
      return const {};
    }
  }

  /// Sets [bucket]'s target to [sets] a week; null or 0 removes it. Throws
  /// [RangeError] past [maxSetTarget].
  Future<void> setSetTarget(MuscleBucket bucket, int? sets) async {
    if (sets != null) RangeError.checkValueInInterval(sets, 0, maxSetTarget, 'sets');
    final next = {
      for (final MapEntry(:key, :value) in setTargets.entries)
        if (key != bucket) key.name: value,
      if (sets != null && sets > 0) bucket.name: sets,
    };
    if (next.isEmpty) {
      await _prefs.remove(_kSetTargets);
    } else {
      await _prefs.setString(_kSetTargets, jsonEncode(next));
    }
    notifyListeners();
  }

  // ---- training max raises (Pro's periodized blocks) ------------------------------

  /// When program [programId]'s training maxes were last raised for a new
  /// cycle; null if never.
  DateTime? trainingMaxRaisedAt(String programId) => _time(_kMaxRaised(programId));

  Future<void> markTrainingMaxRaised(String programId, {DateTime? at}) async {
    await _prefs.setInt(_kMaxRaised(programId), (at ?? clock.now()).millisecondsSinceEpoch);
    notifyListeners();
  }

  Future<void> _setStep(String key, double kg, List<double> options) async {
    if (!options.contains(kg)) throw ArgumentError.value(kg, 'kg', 'not one of $options');
    await _prefs.setDouble(key, kg);
    notifyListeners();
  }

  /// The answer to "Want weight suggestions on your own routines?", asked
  /// once on an Intermediate or Advanced lifter's first summary of a
  /// routine it applies to (roadmap §4.7); null until answered. Training
  /// settings changes it later. Read by progression
  /// (`ProgressionSettings.suggestOwnRoutines`).
  bool? get suggestOwnRoutines => _bool(_kSuggestOwnRoutines);

  Future<void> setSuggestOwnRoutines(bool on) async {
    await _prefs.setBool(_kSuggestOwnRoutines, on);
    notifyListeners();
  }

  /// Whether the summary has asked [suggestOwnRoutines]' question: it asks
  /// once, answered or not ([markSuggestOwnRoutinesAsked]). An answer
  /// counts as asked.
  bool get suggestOwnRoutinesAsked =>
      (_bool(_kSuggestOwnRoutinesAsked) ?? false) || suggestOwnRoutines != null;

  /// The summary showed the question. Nothing changes the second time.
  Future<void> markSuggestOwnRoutinesAsked() async {
    if (_bool(_kSuggestOwnRoutinesAsked) ?? false) return;
    await _prefs.setBool(_kSuggestOwnRoutinesAsked, true);
    notifyListeners();
  }

  /// How many workouts in a row, to the newest, used every suggestion they
  /// offered with the chip's Use (F234): what the summary's offer to use
  /// them automatically waits for ([noteSuggestionsUsed]).
  int get suggestionsUsedRun {
    final v = _prefs.get(_kSuggestionsUsedRun);
    return v is int && v > 0 ? v : 0;
  }

  /// A finished workout's suggestions: [all] used, or one left. The run
  /// goes on or starts again; a workout that offered none leaves it.
  Future<void> noteSuggestionsUsed({required bool all}) async {
    await _prefs.setInt(_kSuggestionsUsedRun, all ? suggestionsUsedRun + 1 : 0);
    notifyListeners();
  }

  /// Whether the summary has offered to use suggestions automatically
  /// (F234): once, answered or not ([markAutoSuggestionsOffered]).
  bool get autoSuggestionsOffered => _bool(_kAutoSuggestionsOffered) ?? false;

  Future<void> markAutoSuggestionsOffered() async {
    if (autoSuggestionsOffered) return;
    await _prefs.setBool(_kAutoSuggestionsOffered, true);
    notifyListeners();
  }

  /// When the level-up card last showed; null if it never has (roadmap
  /// §4.10, P5b's `LevelAdvisor`).
  DateTime? get levelUpLastShownAt => _time(_kLevelUpLastShown);

  /// Until when "Not now" put the level-up card off; null if it didn't.
  DateTime? get levelUpSnoozedUntil => _time(_kLevelUpSnoozed);

  /// How many times the card offered to move up from [from].
  int levelUpCount(ExperienceLevel from) {
    final v = _prefs.get(_levelUpCountKey(from));
    return v is int && v > 0 ? v : 0;
  }

  /// The level-up card showed at [at], offering to move up from [from].
  Future<void> recordLevelUpShown(ExperienceLevel from, DateTime at) async {
    await _prefs.setInt(_kLevelUpLastShown, at.millisecondsSinceEpoch);
    await _prefs.setInt(_levelUpCountKey(from), levelUpCount(from) + 1);
    notifyListeners();
  }

  /// "Not now": no level-up card before [until].
  Future<void> snoozeLevelUp(DateTime until) async {
    await _prefs.setInt(_kLevelUpSnoozed, until.millisecondsSinceEpoch);
    notifyListeners();
  }

  /// When the lifter last switched down a level ([setLevel]); null if they
  /// haven't, or switched up since. No level-up card for 8 weeks after it.
  DateTime? get levelSwitchedDownAt => _time(_kLevelDown);

  /// Whether [migrateLegacy] has run on this install.
  bool get legacyChecked => _bool(_kLegacyChecked) ?? false;

  /// Whether Home's one-time "Pick your level" card is still to be seen to:
  /// [migrateLegacy] put an install from before levels on Intermediate
  /// without asking. It goes once the lifter answers it
  /// ([dismissLegacyIntro]) or picks a level anywhere ([setLevel]).
  bool get legacyIntroPending => _bool(_kLegacyIntro) ?? false;

  /// The "Pick your level" card was answered: it doesn't come back.
  Future<void> dismissLegacyIntro() async {
    if (!_prefs.containsKey(_kLegacyIntro)) return;
    await _prefs.remove(_kLegacyIntro);
    notifyListeners();
  }

  /// Rest after each set of a big lift ([Exercise.isBigLift]), for new
  /// routine exercises and freeform workouts; until set, [effectiveLevel]'s
  /// ([LevelDefaults.restCompoundSeconds]).
  int get restCompoundSeconds => _rest(_kRestCompound) ?? _defaults.restCompoundSeconds;

  /// Rest after each set of every other exercise; until set,
  /// [effectiveLevel]'s ([LevelDefaults.restOtherSeconds]).
  int get restOtherSeconds => _rest(_kRestOther) ?? _defaults.restOtherSeconds;

  /// The rest defaults the lifter set themselves ([setRest], or the single
  /// rest an install from before P1 carried over); null where they follow
  /// the level. A level change leaves them as they are.
  ({int? compound, int? other}) get ownRest =>
      (compound: _rest(_kRestCompound), other: _rest(_kRestOther));

  /// [effectiveLevel]'s rest defaults, after big lifts and after the rest:
  /// what [restCompoundSeconds] and [restOtherSeconds] are until set.
  ({int compound, int other}) get levelRest =>
      (compound: _defaults.restCompoundSeconds, other: _defaults.restOtherSeconds);

  /// Back to [levelRest]: both rest defaults follow the level again
  /// (Settings' "Use {level} rest"). Training's reset never does this: rest
  /// is Settings › Rest timer's (design/levels.md).
  Future<void> clearRest() async {
    await _prefs.remove(_kRestCompound);
    await _prefs.remove(_kRestOther);
    notifyListeners();
  }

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
  /// none is chosen and Intermediate applies). Welcome's "Get started"
  /// calls it with no level; P5's questions pass the answer.
  Future<void> completeOnboarding({ExperienceLevel? level, bool planChosen = false}) async {
    final now = clock.now().millisecondsSinceEpoch;
    if (level != null) await _writeLevel(level, now);
    if (planChosen) await _prefs.setInt(_kPlanChosenAt, now);
    await _prefs.setInt(_kOnboardedAt, now);
    notifyListeners();
  }

  /// Takes the lifter past Welcome after signing in to an account that
  /// brought their workouts down (Welcome's "Restore from a backup" › From
  /// your account). Preferences don't sync, so unless a level was answered
  /// here, Home's "Pick your level" card asks ([legacyIntroPending]) rather
  /// than a beginner silently getting Intermediate.
  Future<void> completeOnboardingFromAccount() async {
    final now = clock.now().millisecondsSinceEpoch;
    if (_prefs.getString(_kLevel) == null) await _prefs.setBool(_kLegacyIntro, true);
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
  /// rest defaults, and the old key ([legacyRestKey]) is removed. On every
  /// run, an effort scale still under [legacyEffortScaleKey] moves to
  /// `training.effortScale`.
  Future<void> migrateLegacy({required bool hasData, int? legacyRestSeconds}) async {
    final firstRun = !legacyChecked;
    final neverOnboarded = _prefs.getString(_kLevel) == null &&
        !_prefs.containsKey(_kOnboardedAt) &&
        !onboardingStarted;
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
    await _adoptLegacyEffortScale();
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

  bool? _override(Feature f) => _bool(_flagKey(f));

  /// The stored bool at [key]; null when there is none, or a value of
  /// another type (a newer build's, a damaged backup's).
  bool? _bool(String key) {
    final v = _prefs.get(key);
    return v is bool ? v : null;
  }

  /// The stored double at [key] when it is one of [options].
  double? _oneOf(String key, List<double> options) {
    final v = _prefs.get(key);
    if (v is! num) return null;
    final d = v.toDouble();
    return options.contains(d) ? d : null;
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
