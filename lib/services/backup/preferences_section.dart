import 'package:shared_preferences/shared_preferences.dart';

import 'backup_format.dart';
import 'backup_section.dart';

/// Which preferences travel in a backup, and which stay with the phone.
///
/// Allow-listed by prefix: a key no group claims is never written to a
/// backup and never overwritten by one. So whatever later work keeps here
/// (the cloud merge's `account.*` and `consent.*`, an install id) stays on
/// its phone unless it is added on purpose.
class PreferencePolicy {
  const PreferencePolicy({
    this.portablePrefixes = defaultPrefixes,
    this.deviceLocalKeys = const {},
  });

  /// The lifter's choices, which a new phone should have too:
  /// - `settings.*`: theme, light or dark, backdrop, unit, rest alerts,
  ///   rest timers on or off, the lock-screen countdown, keeping the screen
  ///   awake in a workout (`settings.keepScreenAwake`), the one-line rest
  ///   bar (`settings.compactRestBar`), the rest-over sound and vibration
  ///   (`settings.restSound`, `settings.restVibrate`), week start, what
  ///   sets pre-fill from, the rating scale and whether body weight counts
  ///   in volume (`settings.bodyweightInVolume`) (`SettingsController`);
  /// - `training.*`: level, onboarding, rest defaults, the feature flags
  ///   the lifter set by hand (`training.flag.<Feature.name>`), onboarding's
  ///   answers (`daysPerWeek`, `equipment`), the gym's weight steps
  ///   (`dumbbellStepKg`, `machineStepKg`), the rating scale picked
  ///   (`effortScale`; older builds kept it as `settings.effortScale`,
  ///   which travels too until a launch moves it), `suggestOwnRoutines`
  ///   with whether it was asked (`suggestOwnRoutinesAsked`), and the
  ///   level-up prompt's state (`levelUp.*`, the last switch down too:
  ///   shown at most twice per level for the lifter, not per phone)
  ///   (`TrainingProfile`);
  /// - `profile.*`: the lifter's name, and what the nutrition targets
  ///   asked (`profile.nutrition.*`: sex, birth year, activity, goal, the
  ///   calories and protein set by hand) (`NutritionProfile`).
  ///
  /// Left out on purpose:
  /// - `rest.*` (`RestStore`): whether this phone showed its notification
  ///   prompt (`rest.permissionAsked`), offered "Exact timing"
  ///   (`rest.exactAsked`), found an alert running late
  ///   (`rest.lateAlertSeen`) and had its permission card put away
  ///   (`rest.permissionDeclined`), all four also forgotten by
  ///   `InstallMarker`; the lock screen's taps waiting for the app
  ///   (`rest.actionQueue`, forgotten by it too) and the rest generation
  ///   they are checked against (`rest.generation`); the rest under way
  ///   (`rest.active`), whose alarm is this phone's; and an open workout's
  ///   rest edits (`rest.sessionPlan.<id>`), which come back as the
  ///   routine has them, like `session.order.<id>`;
  /// - `library.assetVersion`: which bundled library this phone's database
  ///   has (a restore keeps the phone's library rows);
  /// - `auth.*`: the pre-guest-first login;
  /// - `data.*`: this phone's backup bookkeeping (`BackupService`);
  /// - `session.*`: how this phone's workout screen was left: the plates
  ///   drawing (`session.platesExpanded`), the set dock folded or open
  ///   (`session.compactDock`) and an open workout's tables
  ///   (`session.order.<id>`, `SessionLayoutStore`). A restored unfinished
  ///   workout comes back as its routine and sets have it;
  /// - `home.*`: the routine picked for Up next on this phone
  ///   (`home.upNextPick`, `UpNextPickStore`) and whether its plan card
  ///   was hidden (`home.planCardHidden`, `PlanCardStore`);
  /// - `charts.*`: the lift this phone's charts follow and how Insights+'s
  ///   custom chart was left (`LiftChartStore`);
  /// - `progress.*`: the Progress tab's page this phone showed last
  ///   (`progress.segment`, `ProgressSegmentStore`);
  /// - `nudge.*`: which nudge this phone showed today, the ones waiting
  ///   for a screen, and whether the workout bar's first-time line has shown
  ///   (`NudgeQueue`);
  /// - `builder.*`: a routine left unsaved in the builder when the app
  ///   went to the background (`builder.draft`, `BuilderDraftStore`), or
  ///   a program in its editor (`builder.programDraft`, `ProgramDraftStore`), and
  ///   `routines.deleted`: the routines deleted in the last 30 days
  ///   (`RoutineStore.recentlyDeleted`). Both are this phone's, about rows a
  ///   restore replaces.
  /// - `coach.*`: what a coach last sent each client from this phone
  ///   (`coach.sent.<linkId>`, `CoachSendMemory`), naming this phone's
  ///   routines, a PDF import being checked (`coach.import.<linkId>` and
  ///   `coach.import.pending.<linkId>`, the same class), and the sends whose Home card a client put off on this
  ///   phone (`coach.programSeen.<id>`, `CoachProgramSeen`), and a check-in
  ///   being filled in (`coach.checkin.draft.<uid>`, `CheckinDraftStore`),
  ///   naming this phone's photos and scans.
  static const defaultPrefixes = ['settings.', 'training.', 'profile.'];

  final List<String> portablePrefixes;

  /// Keys under a portable prefix that still belong to the phone.
  final Set<String> deviceLocalKeys;

  bool isPortable(String key) =>
      !deviceLocalKeys.contains(key) && portablePrefixes.any(key.startsWith);
}

/// The portable preferences ([PreferencePolicy]), with their types.
///
/// `preferences.json`: `{"entries": [{"key": "settings.unit", "type":
/// "string", "value": "lb"}, ...]}`. A restore removes the phone's portable
/// keys and writes the backup's; a merge only adds the keys the phone has
/// never set. Keys the policy doesn't claim are left alone on both sides.
class PreferencesBackupSection implements BackupSection {
  PreferencesBackupSection(this._prefs, {this.policy = const PreferencePolicy()});

  final SharedPreferences _prefs;
  final PreferencePolicy policy;

  static const entry = 'preferences.json';

  @override
  String get id => 'preferences';
  @override
  String get label => 'Settings';
  @override
  int get version => 1;
  @override
  bool get isRequired => false;

  List<String> _portableKeys() =>
      [for (final k in _prefs.getKeys()) if (policy.isPortable(k)) k]..sort();

  @override
  Future<List<BackupCount>> export(BackupWriter out) async {
    final entries = <Map<String, Object?>>[];
    for (final key in _portableKeys()) {
      final value = _prefs.get(key);
      final type = switch (value) {
        bool() => 'bool',
        int() => 'int',
        double() => 'double',
        String() => 'string',
        List() => 'stringList',
        _ => null,
      };
      if (type != null) entries.add({'key': key, 'type': type, 'value': value});
    }
    out.addJson(entry, {'entries': entries});
    return [BackupCount('settings', 'Settings', entries.length, shown: false)];
  }

  @override
  Future<List<BackupCount>> currentCounts() async =>
      [BackupCount('settings', 'Settings', _portableKeys().length, shown: false)];

  @override
  Future<PreparedSection> prepare(BackupReader backup, {required int version}) async {
    final json = backup.json(entry);
    final list = json is Map<String, Object?> ? json['entries'] : null;
    if (list is! List) throw const BackupDamagedException('preferences: no entries');
    final values = <String, Object>{};
    for (final e in list) {
      if (e is! Map<String, Object?> || e['key'] is! String) {
        throw const BackupDamagedException('preferences: bad entry');
      }
      final key = e['key'] as String;
      final value = e['value'];
      final typed = switch ((e['type'], value)) {
        ('bool', final bool v) => v,
        ('int', final int v) => v,
        ('double', final num v) => v.toDouble(),
        ('string', final String v) => v,
        ('stringList', final List v) when v.every((s) => s is String) => List<String>.from(v),
        _ => throw BackupDamagedException('preferences: $key has a bad value'),
      };
      // A key this build doesn't carry (a newer build's, or one that became
      // device-local) is skipped.
      if (policy.isPortable(key)) values[key] = typed;
    }
    // A merge keeps every setting this phone has and only adds the ones it
    // has never set (a default it follows).
    Future<List<BackupCount>> merge() async {
      final missing = {
        for (final MapEntry(:key, :value) in values.entries)
          if (!_prefs.containsKey(key)) key: value,
      };
      await _write(missing);
      return [BackupCount('settings', 'Settings', missing.length, shown: false)];
    }

    // A count of preference keys means nothing to a lifter: not a row of
    // the preview, whose notes say what happens to settings.
    return PreparedSection([BackupCount('settings', 'Settings', values.length, shown: false)],
        merge: merge, () async {
      for (final key in _portableKeys()) {
        if (!values.containsKey(key)) await _prefs.remove(key);
      }
      await _write(values);
    });
  }

  Future<void> _write(Map<String, Object> values) async {
    for (final MapEntry(:key, :value) in values.entries) {
      switch (value) {
        case final bool v:
          await _prefs.setBool(key, v);
        case final int v:
          await _prefs.setInt(key, v);
        case final double v:
          await _prefs.setDouble(key, v);
        case final String v:
          await _prefs.setString(key, v);
        case final List<String> v:
          await _prefs.setStringList(key, v);
      }
    }
  }
}
