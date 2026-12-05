import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/experience_level.dart';
import '../services/nudge_queue.dart';
import '../services/prefill_policy.dart';
import '../services/rest_sounds.dart';
import '../theme/app_palette.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';
import '../utils/week_start.dart';
import 'builder_draft_store.dart';
import 'program_draft_store.dart';
import 'rest_store.dart';
import 'session_layout_store.dart';
import 'tips.dart';
import 'training_profile.dart';
import 'nutrition_profile.dart';
import 'up_next_pick.dart';
import 'plan_card.dart';
import 'lift_chart_store.dart';
import 'progress_segment_store.dart';
import 'coach_program_seen.dart';
import 'coach_send_memory.dart';
import '../l10n/l10n.dart';

/// Local app preferences: theme preset, light or dark, backdrop, weight
/// unit, rest alerts, the day weeks start on, the lifter's name, whether
/// the screen stays on in a workout, and how workouts pre-fill, rate and
/// draw sets. Rest times and the effort scale's storage belong to
/// `TrainingProfile`; [effortScale] reads it from there.
class SettingsController extends ChangeNotifier {
  /// [defaultWeekStart] applies until the lifter picks a day; `main` passes
  /// [WeekStart.deviceDefault].
  ///
  /// [training] gives the level's effort scale until the lifter picks one
  /// ([effortScale]). `main` and the test harness pass the app's profile, so
  /// a level change reaches this controller's listeners; without one (unit
  /// tests) it reads the level from the same preferences but hears of no
  /// change.
  SettingsController(this._prefs,
      {int defaultWeekStart = WeekStart.fallback, TrainingProfile? training})
      : _defaultWeekStart =
            WeekStart.isValid(defaultWeekStart) ? defaultWeekStart : WeekStart.fallback,
        _training = training ?? TrainingProfile(_prefs) {
    _read();
    _training.addListener(_onTrainingChanged);
  }

  /// Fills every field from the stored preferences.
  void _read() {
    _palette = AppPalettes.byId(_prefs.getString(_kTheme));
    _themeMode = ThemeMode.values.firstWhere(
      (m) => m.name == _prefs.getString(themeModeKey),
      orElse: () => ThemeMode.dark,
    );
    _unit = WeightUnit.values.firstWhere(
      (u) => u.name == _prefs.getString(_kUnit),
      orElse: () => WeightUnit.kg,
    );
    _bodyWeightUnit = _readWeightUnit(_prefs.getString(_kBodyWeightUnit));
    _heightUnit = _readLengthUnit(_prefs.getString(_kHeightUnit));
    _tapeUnit = _readLengthUnit(_prefs.getString(_kTapeUnit));
    _backdrop = BackdropStyle.byName(_prefs.getString(_kBackdrop));
    _displayName = _prefs.getString(displayNameKey) ?? '';
    _restAlerts = _prefs.getBool(_kRestAlerts) ?? true;
    _restTimersEnabled = _prefs.getBool(_kRestTimersEnabled) ?? true;
    _restLockScreen = _prefs.getBool(_kRestLockScreen) ?? true;
    _keepScreenAwake = _prefs.getBool(_kKeepScreenAwake) ?? true;
    _compactRestBar = _prefs.getBool(_kCompactRestBar) ?? false;
    _workoutView = WorkoutView.byName(_prefs.getString(workoutViewKey));
    _restSound = RestSound.byId(_prefs.getString(RestAlertSound.soundKey));
    _restVibrate = _prefs.getBool(RestAlertSound.vibrateKey) ?? true;
    _restOnSilent = _prefs.getBool(RestAlertSound.onSilentKey) ?? true;
    final week = _prefs.getInt(_kWeekStart);
    _weekStart = WeekStart.isValid(week) ? week! : _defaultWeekStart;
    _prefillFrom = PrefillFrom.fromName(_prefs.getString(_kPrefillFrom));
    _language = AppLanguage.fromName(_prefs.getString(languageKey));
    L10n.apply(_language);
    _effortScale = _training.effortScale;
    _effortPicked = _training.effortScalePicked;
    _gymUnit = _training.gymUnit;
    _platesExpanded = _prefs.getBool(_kPlatesExpanded) ?? false;
    _compactDock = _prefs.getBool(compactDockKey) ?? false;
    _bodyweightInVolume = _prefs.getBool(bodyweightInVolumeKey) ?? true;
  }

  /// Reads the preferences again, e.g. after "Erase all data" cleared them.
  void reload() {
    _read();
    nutrition.reload();
    notifyListeners();
  }

  static const _kTheme = 'settings.theme';
  static const _kUnit = 'settings.unit';
  static const _kBodyWeightUnit = 'settings.bodyWeightUnit';
  static const _kHeightUnit = 'settings.heightUnit';
  static const _kTapeUnit = 'settings.tapeUnit';
  static const _kBackdrop = 'settings.backdrop';
  static const _kRestAlerts = RestStore.alertsKey;
  static const _kRestTimersEnabled = RestStore.timersEnabledKey;
  static const _kRestLockScreen = RestStore.lockScreenKey;
  static const _kKeepScreenAwake = 'settings.keepScreenAwake';
  static const _kCompactRestBar = 'settings.compactRestBar';

  /// The workout screen's view ([workoutView]).
  static const workoutViewKey = 'workout.view';
  static const _kWeekStart = 'settings.weekStart';
  static const _kPrefillFrom = 'settings.prefillFrom';
  static const _kRecentClearedAt = 'settings.recentExercisesClearedAt';
  static const languageKey = RestStore.languageKey;

  /// Whether bodyweight work counts the lifter's body weight in volume
  /// (logging.md §17.1, §20.3). Under `settings.`, so a backup carries it.
  static const bodyweightInVolumeKey = 'settings.bodyweightInVolume';

  /// The plates drawing's last state. Under `session.`, not `settings.`, so
  /// a backup file leaves it out: it is how the workout screen was last
  /// left, not a setting ([PreferencePolicy]).
  static const _kPlatesExpanded = 'session.platesExpanded';

  /// Whether the set dock is folded to its Log row ([compactDock]). Under
  /// `session.`, like the plates: how the workout screen was last left.
  static const compactDockKey = 'session.compactDock';

  /// `system`, `light` or `dark` (the default, and the only look before P2).
  static const themeModeKey = 'settings.themeMode';

  /// The lifter's name, shown in Home's greeting. Builds before P1 kept it
  /// on the local account; `LegacyAuthMigration` copies it here.
  static const displayNameKey = 'profile.displayName';

  /// The account [displayName] came from or was saved to; absent when it
  /// was typed as a guest (`AccountName`).
  static const displayNameOwnerKey = 'profile.displayNameOwner';

  final SharedPreferences _prefs;
  final int _defaultWeekStart;
  final TrainingProfile _training;
  late AppPalette _palette;
  late ThemeMode _themeMode;
  late WeightUnit _unit;
  WeightUnit? _bodyWeightUnit;
  LengthUnit? _heightUnit;
  LengthUnit? _tapeUnit;
  late BackdropStyle _backdrop;
  late String _displayName;
  late bool _restAlerts;
  late bool _restTimersEnabled;
  late bool _restLockScreen;
  late bool _keepScreenAwake;
  late bool _compactRestBar;
  late WorkoutView _workoutView;
  late RestSound _restSound;
  late bool _restVibrate;
  late bool _restOnSilent;
  late int _weekStart;
  late PrefillFrom _prefillFrom;
  late AppLanguage _language;

  /// [effortScale] and [effortScalePicked] when last read, so a change in
  /// the profile that moves either (a pick, a level change, a reset)
  /// notifies once, and one that moves neither doesn't.
  late EffortScale _effortScale;
  late bool _effortPicked;
  WeightUnit? _gymUnit;
  late bool _platesExpanded;
  late bool _compactDock;
  late bool _bodyweightInVolume;

  /// Whether a pull-up, a dip or a push-up adds the share of the body
  /// weight it lifts to volume (`VolumeRules.countBodyweight`, logging.md
  /// §17.1). On by default; Settings' Body profile switches it. Off, only
  /// added weight counts, as before v6.
  bool get bodyweightInVolume => _bodyweightInVolume;

  Future<void> setBodyweightInVolume(bool on) async {
    if (on == _bodyweightInVolume) return;
    _bodyweightInVolume = on;
    notifyListeners();
    await _prefs.setBool(bodyweightInVolumeKey, on);
  }

  /// The [DateTime.weekday] weeks start on: one of [WeekStart.options].
  int get weekStart => _weekStart;

  Future<void> setWeekStart(int weekday) async {
    if (!WeekStart.isValid(weekday)) {
      throw ArgumentError.value(weekday, 'weekday', 'not one of WeekStart.options');
    }
    _weekStart = weekday;
    notifyListeners();
    await _prefs.setInt(_kWeekStart, weekday);
  }

  /// Notify when rest ends while the phone is locked / app in background.
  /// Read at each rest, and on a change the running rest follows at once.
  bool get restAlerts => _restAlerts;

  Future<void> setRestAlerts(bool on) async {
    _restAlerts = on;
    notifyListeners();
    await _prefs.setBool(_kRestAlerts, on);
  }

  /// The global rest switch (roadmap §3.4): off, logging a set starts no
  /// rest; the header's ⏱ still starts one by hand.
  bool get restTimersEnabled => _restTimersEnabled;

  Future<void> setRestTimersEnabled(bool on) async {
    _restTimersEnabled = on;
    notifyListeners();
    await _prefs.setBool(_kRestTimersEnabled, on);
  }

  /// The Android lock-screen countdown while resting with the app away.
  bool get restLockScreen => _restLockScreen;

  /// When the exercise library's Recent was last cleared: it lists only
  /// exercises done since (the history itself is untouched). Null if never.
  DateTime? get recentExercisesClearedAt {
    final ms = _prefs.getInt(_kRecentClearedAt);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Empties the library's Recent until the next exercise is done.
  Future<void> clearRecentExercises() async {
    // Whole seconds: a workout's date is stored to the second.
    final now = clock.now().millisecondsSinceEpoch;
    await _prefs.setInt(_kRecentClearedAt, now - now % 1000);
    notifyListeners();
  }

  /// Undo of [clearRecentExercises]: Recent as it was, cleared at [before]
  /// ([recentExercisesClearedAt] then) or never.
  Future<void> restoreRecentExercisesCleared(DateTime? before) async {
    if (before == null) {
      await _prefs.remove(_kRecentClearedAt);
    } else {
      await _prefs.setInt(_kRecentClearedAt, before.millisecondsSinceEpoch);
    }
    notifyListeners();
  }

  Future<void> setRestLockScreen(bool on) async {
    _restLockScreen = on;
    notifyListeners();
    await _prefs.setBool(_kRestLockScreen, on);
  }

  /// Whether the screen stays on while the workout screen is open (H22,
  /// Hevy's "Keep awake during workout"). On by default; Settings › Workout
  /// and the Workout settings sheet switch it.
  bool get keepScreenAwake => _keepScreenAwake;

  Future<void> setKeepScreenAwake(bool on) async {
    _keepScreenAwake = on;
    notifyListeners();
    await _prefs.setBool(_kKeepScreenAwake, on);
  }

  /// Whether a workout's rest panel is always Hevy's one line (`−15 ·
  /// 02:11 · +15 · Skip`, hevy-reference H7's "Compact rest bar"), not only
  /// while a text keyboard is up. Off by default; the Workout settings
  /// sheet and Settings › Rest timer switch it.
  bool get compactRestBar => _compactRestBar;

  Future<void> setCompactRestBar(bool on) async {
    _compactRestBar = on;
    notifyListeners();
    await _prefs.setBool(_kCompactRestBar, on);
  }

  /// How the workout screen shows its exercises (tester feedback, 17 Nov):
  /// one at a time ([WorkoutView.focus], the default) or all of them
  /// ([WorkoutView.list]). The header's button switches, and the choice
  /// stays for the next workout.
  WorkoutView get workoutView => _workoutView;

  Future<void> setWorkoutView(WorkoutView view) async {
    if (view == _workoutView) return;
    _workoutView = view;
    notifyListeners();
    await _prefs.setString(workoutViewKey, view.name);
  }

  /// The sound at the end of a rest (`settings.restSound`, Settings › Rest
  /// timer › Sound): the phone's own by default, as before there was a
  /// choice. It plays through the alert's notification only (H22).
  RestSound get restSound => _restSound;

  Future<void> setRestSound(RestSound sound) async {
    if (sound == _restSound) return;
    _restSound = sound;
    notifyListeners();
    await _prefs.setString(RestAlertSound.soundKey, sound.id);
  }

  /// Whether the end of a rest vibrates (`settings.restVibrate`, on by
  /// default): the timer's pulses in the app, the alert's channel on
  /// Android. iOS vibrates its alerts as its own settings say.
  bool get restVibrate => _restVibrate;

  Future<void> setRestVibrate(bool on) async {
    _restVibrate = on;
    notifyListeners();
    await _prefs.setBool(RestAlertSound.vibrateKey, on);
  }

  /// Whether the end of a rest sounds with the phone on silent
  /// (`settings.restOnSilent`, on by default; [RestAlertSound.onSilent]).
  bool get restOnSilent => _restOnSilent;

  Future<void> setRestOnSilent(bool on) async {
    _restOnSilent = on;
    notifyListeners();
    await _prefs.setBool(RestAlertSound.onSilentKey, on);
  }

  /// [restSound], [restVibrate] and [restOnSilent] together, as the alerts
  /// take them.
  RestAlertSound get restAlertSound =>
      RestAlertSound(_restSound, vibrate: _restVibrate, onSilent: _restOnSilent);

  /// Rest's own prefs: the running rest, each open workout's rest edits,
  /// the permission flow's flags. It reads prefs on each call, so it holds
  /// nothing for [reload] to refresh.
  late final RestStore rest = RestStore(_prefs);

  /// Whether the notification prompt for rest alerts has been offered
  /// ([RestStore.permissionAsked]).
  bool get restPermissionAsked => rest.permissionAsked;

  /// What a workout's sets are pre-filled from: last time (the default) or
  /// the routine's targets. Read when a workout starts.
  PrefillFrom get prefillFrom => _prefillFrom;

  /// Settings › Language (P8 l10n): the phone's, English or Arabic.
  AppLanguage get language => _language;

  Future<void> setLanguage(AppLanguage language) async {
    if (language == _language) return;
    _language = language;
    L10n.apply(language);
    notifyListeners();
    await _prefs.setString(languageKey, language.name);
  }

  Future<void> setPrefillFrom(PrefillFrom from) async {
    _prefillFrom = from;
    notifyListeners();
    await _prefs.setString(_kPrefillFrom, from.name);
  }

  /// How sets are rated in a workout (RPE, RIR, Easy/Good/Hard, or not at
  /// all): `TrainingProfile.effortScale` (roadmap §4.2 keeps it as
  /// `training.effortScale`). Until the lifter picks one, their level's:
  /// Easy/Good/Hard for Beginners, RPE otherwise, as before levels. A pick
  /// is kept whatever the level does later, even one that matches the
  /// level's.
  EffortScale get effortScale => _training.effortScale;

  Future<void> setEffortScale(EffortScale scale) => _training.setEffortScale(scale);

  /// Whether the lifter picked [effortScale] (Settings or Training
  /// settings), rather than following their level's. Training settings
  /// counts it among their custom settings.
  bool get effortScalePicked => _training.effortScalePicked;

  /// Training settings' "Reset to level defaults": [effortScale] follows the
  /// level again.
  Future<void> clearEffortScale() => _training.clearEffortScale();

  /// The profile changed: a pick, a reset, a level change, or a gym unit change
  /// notifies this controller's listeners too.
  void _onTrainingChanged() {
    final scale = _training.effortScale;
    final picked = _training.effortScalePicked;
    final gymUnit = _training.gymUnit;
    if (scale == _effortScale && picked == _effortPicked && gymUnit == _gymUnit) return;
    _effortScale = scale;
    _effortPicked = picked;
    _gymUnit = gymUnit;
    notifyListeners();
  }

  @override
  void dispose() {
    _training.removeListener(_onTrainingChanged);
    super.dispose();
  }

  /// Whether barbell cards draw the plates on the bar, or show them as one
  /// line ("20 + 2×25"). The lifter's last choice; one line at first.
  bool get platesExpanded => _platesExpanded;

  Future<void> setPlatesExpanded(bool expanded) async {
    _platesExpanded = expanded;
    notifyListeners();
    await _prefs.setBool(_kPlatesExpanded, expanded);
  }

  /// Whether the workout's set dock shows only its Log row (Undo, Log and
  /// the ⌃ that opens it again), with the effort row and the steppers
  /// folded away (owner, 12 Oct: ✓ in the table logs too, so they are not
  /// for everyone). The lifter's last choice, from the dock's ⌄ / ⌃ or the
  /// Workout settings sheet; open at first.
  bool get compactDock => _compactDock;

  Future<void> setCompactDock(bool compact) async {
    _compactDock = compact;
    notifyListeners();
    await _prefs.setBool(compactDockKey, compact);
  }

  /// Where open workouts keep their tables (order, rows, rest) between
  /// being minimised or closed and reopened. It reads prefs on each call,
  /// so it holds nothing for [reload] to refresh.
  late final SessionLayoutStore sessionLayouts = SessionLayoutStore(_prefs);

  /// The routine builder's unsaved work, kept when the app goes to the
  /// background (F69). It reads prefs on each call too.
  late final BuilderDraftStore builderDraft = BuilderDraftStore(_prefs);

  /// The program editor's, likewise (F69).
  late final ProgramDraftStore programDraft = ProgramDraftStore(_prefs);

  /// The no-nagging caps every unasked-for card goes through (roadmap P3
  /// item 10), and the cards waiting for a screen that may show them. It
  /// reads prefs on each call too.
  late final NudgeQueue nudges = NudgeQueue(_prefs, clock: () => clock.now());

  /// The first-time tips and Settings' "Show tips" (owner, 11 Oct).
  late final Tips tips = Tips(_prefs);

  /// The routine picked with Home's "Change", kept until the rotation
  /// moves on. It reads prefs on each call.
  late final UpNextPickStore upNextPick = UpNextPickStore(_prefs);

  /// Whether Home's compact plan card was hidden. It reads prefs on each
  /// call.
  late final PlanCardStore planCard = PlanCardStore(_prefs);

  /// The lift the charts follow, and how Insights+'s custom chart was
  /// left. It reads prefs on each call.
  late final LiftChartStore liftCharts = LiftChartStore(_prefs);

  /// The Progress tab's page last shown. It reads prefs on each call.
  late final ProgressSegmentStore progressSegment = ProgressSegmentStore(_prefs);

  /// What the coach last sent each client (the program editor's send
  /// mode). It reads prefs on each call.
  late final CoachSendMemory coachSent = CoachSendMemory(_prefs);

  /// The coach's sends whose Home card was put off with Not now. It reads
  /// prefs on each call and tells its listeners of a change.
  late final CoachProgramSeen coachProgramSeen = CoachProgramSeen(_prefs);

  /// What the nutrition targets ask beyond the body profile (owner,
  /// 13 Oct). It reads prefs on each call; [reload] tells its listeners.
  late final NutritionProfile nutrition = NutritionProfile(_prefs);

  /// The preset, as its dark variant; the app shows it through
  /// `AppPalettes.resolve` in the brightness [themeMode] picks.
  AppPalette get palette => _palette;

  /// Dark by default: it is the brand, and installs from before the light
  /// palette keep their look.
  ThemeMode get themeMode => _themeMode;

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) return;
    _themeMode = mode;
    notifyListeners();
    await _prefs.setString(themeModeKey, mode.name);
  }

  WeightUnit get unit => _unit;

  /// Unit for body weight in Measures and Nutrition; falls back to [unit].
  WeightUnit get bodyWeightUnit => _bodyWeightUnit ?? _unit;

  /// Unit for height; falls back to [unit] (cm with kg, ft/in with lb).
  LengthUnit get heightUnit =>
      _heightUnit ?? (_unit == WeightUnit.lb ? LengthUnit.inch : LengthUnit.cm);

  /// Unit for tape measurements; falls back to [unit] (cm with kg, in with lb).
  LengthUnit get tapeUnit =>
      _tapeUnit ?? (_unit == WeightUnit.lb ? LengthUnit.inch : LengthUnit.cm);

  UnitPreset get unitPreset {
    final l = _unit == WeightUnit.lb ? LengthUnit.inch : LengthUnit.cm;
    if (bodyWeightUnit == _unit && heightUnit == l && tapeUnit == l) {
      return _unit == WeightUnit.kg ? UnitPreset.metric : UnitPreset.imperial;
    }
    return UnitPreset.custom;
  }

  static WeightUnit? _readWeightUnit(String? name) {
    for (final u in WeightUnit.values) {
      if (u.name == name) return u;
    }
    return null;
  }

  static LengthUnit? _readLengthUnit(String? name) {
    for (final u in LengthUnit.values) {
      if (u.name == name) return u;
    }
    return null;
  }

  /// Effective weight unit for workouts, plate math, progression and gym steps:
  /// the active gym's override when set, otherwise the app-native [unit].
  WeightUnit get workoutUnit => _gymUnit ?? _unit;

  /// Whether a unit was ever chosen on this install (Settings, the plan
  /// page, a restored backup). Until then [unit] is kg and onboarding
  /// offers the phone's default (`UnitDefault`).
  bool get unitChosen => WeightUnit.values.any((u) => u.name == _prefs.getString(_kUnit));

  BackdropStyle get backdrop => _backdrop;

  /// The lifter's name, trimmed; empty when they haven't given one.
  String get displayName => _displayName;

  /// Saves [name] trimmed. An empty name removes it.
  /// The account the name belongs to ([displayNameOwnerKey]).
  String? get displayNameOwner => _prefs.getString(displayNameOwnerKey);

  Future<void> setDisplayNameOwner(String? uid) =>
      uid == null ? _prefs.remove(displayNameOwnerKey) : _prefs.setString(displayNameOwnerKey, uid);

  Future<void> setDisplayName(String name) async {
    final trimmed = name.trim();
    if (trimmed == _displayName) return;
    _displayName = trimmed;
    notifyListeners();
    if (trimmed.isEmpty) {
      await _prefs.remove(displayNameKey);
    } else {
      await _prefs.setString(displayNameKey, trimmed);
    }
  }

  Future<void> setBackdrop(BackdropStyle s) async {
    _backdrop = s;
    notifyListeners();
    await _prefs.setString(_kBackdrop, s.name);
  }

  Future<void> setPalette(AppPalette p) async {
    _palette = p;
    notifyListeners();
    await _prefs.setString(_kTheme, p.id);
  }

  /// A Pro look tried on without Pro (owner, 19 Oct: "a preview before
  /// the paywall"): shown by the app in place of the chosen one, never
  /// saved, gone with [endPreview] or when the Appearance page closes.
  AppPalette? get previewPalette => _previewPalette;
  AppPalette? _previewPalette;

  /// The background tried on, as [previewPalette].
  BackdropStyle? get previewBackdrop => _previewBackdrop;
  BackdropStyle? _previewBackdrop;

  bool get previewing => _previewPalette != null || _previewBackdrop != null;

  /// Tries on [palette] or [backdrop] (one at a time: the other preview
  /// goes).
  void preview({AppPalette? palette, BackdropStyle? backdrop}) {
    _previewPalette = palette;
    _previewBackdrop = backdrop;
    notifyListeners();
  }

  /// Keeps what is being tried on, once it may be kept (Pro bought).
  Future<void> keepPreview() async {
    final palette = _previewPalette, backdrop = _previewBackdrop;
    _previewPalette = null;
    _previewBackdrop = null;
    if (palette != null) await setPalette(palette);
    if (backdrop != null) await setBackdrop(backdrop);
    if (palette == null && backdrop == null) notifyListeners();
  }

  void endPreview() {
    if (!previewing) return;
    _previewPalette = null;
    _previewBackdrop = null;
    notifyListeners();
  }

  Future<void> setUnit(WeightUnit u) async {
    _unit = u;
    notifyListeners();
    await _prefs.setString(_kUnit, u.name);
  }

  /// Changes only the workout weight unit in Settings › Units without
  /// dragging un-overridden body/height/tape defaults along with it.
  Future<void> setWorkoutWeightUnit(WeightUnit u) async {
    _bodyWeightUnit ??= bodyWeightUnit;
    _heightUnit ??= heightUnit;
    _tapeUnit ??= tapeUnit;
    _unit = u;
    notifyListeners();
    await _prefs.setString(_kUnit, u.name);
    await _prefs.setString(_kBodyWeightUnit, _bodyWeightUnit!.name);
    await _prefs.setString(_kHeightUnit, _heightUnit!.name);
    await _prefs.setString(_kTapeUnit, _tapeUnit!.name);
  }

  Future<void> applyUnitPreset(WeightUnit preset) async {
    _unit = preset;
    _bodyWeightUnit = null;
    _heightUnit = null;
    _tapeUnit = null;
    notifyListeners();
    await _prefs.setString(_kUnit, preset.name);
    await _prefs.remove(_kBodyWeightUnit);
    await _prefs.remove(_kHeightUnit);
    await _prefs.remove(_kTapeUnit);
  }

  Future<void> setBodyWeightUnit(WeightUnit u) async {
    _bodyWeightUnit = u;
    notifyListeners();
    await _prefs.setString(_kBodyWeightUnit, u.name);
  }

  Future<void> setHeightUnit(LengthUnit u) async {
    _heightUnit = u;
    notifyListeners();
    await _prefs.setString(_kHeightUnit, u.name);
  }

  Future<void> setTapeUnit(LengthUnit u) async {
    _tapeUnit = u;
    notifyListeners();
    await _prefs.setString(_kTapeUnit, u.name);
  }
}

/// The workout screen's two views ([SettingsController.workoutView]).
enum WorkoutView {
  /// One exercise, or one superset, at a time, with a strip to step
  /// between them.
  focus,

  /// Every exercise as one compact row; a tap opens it in [focus].
  list;

  /// What a fresh install starts with. Tests that predate the focus view
  /// set [list] in `test/flutter_test_config.dart`.
  static WorkoutView fallback = focus;

  static WorkoutView byName(String? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => fallback);
}
