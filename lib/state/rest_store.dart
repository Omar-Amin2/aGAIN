import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/rest_limits.dart';
import '../models/rest_plan.dart';
import 'rest_timer_controller.dart';

/// A workout's own rest edits (roadmap §3.9's session plan): each
/// exercise's plan as this workout changed it, and the warm-up rest "Keep"
/// set. Kept in prefs while the workout is open, so it survives the app
/// being killed; cleared when it is finished or discarded.
@immutable
class SessionRestPlan {
  const SessionRestPlan({this.warmupSeconds, this.plans = const {}});

  static const version = 1;

  /// The workout's warm-up rest; null follows Settings.
  final int? warmupSeconds;

  /// Each edited exercise's plan, by [keyFor].
  final Map<String, RestPlan> plans;

  /// A routine exercise goes by its item (the same exercise can be in a
  /// routine twice), any other by its exercise.
  static String keyFor({String? itemId, required String exerciseId}) =>
      itemId != null ? 'item:$itemId' : 'exercise:$exerciseId';

  bool get isEmpty => warmupSeconds == null && plans.isEmpty;

  Map<String, Object?> toJson() => {
        'v': version,
        'warmup': warmupSeconds,
        'plans': {for (final e in plans.entries) e.key: e.value.toJson()},
      };

  /// Null when [json] isn't one; plans that can't be read are left out.
  static SessionRestPlan? fromJson(Object? json) {
    if (json is! Map || json['v'] != version) return null;
    final warmup = json['warmup'];
    final raw = json['plans'];
    final plans = <String, RestPlan>{};
    if (raw is Map) {
      for (final e in raw.entries) {
        final plan = RestPlan.fromJson(e.value);
        if (e.key is String && plan != null) plans[e.key as String] = plan;
      }
    }
    return SessionRestPlan(
      warmupSeconds: warmup is int && warmup >= RestLimits.off && warmup <= RestLimits.max ? warmup : null,
      plans: plans,
    );
  }
}

/// Everything rest keeps in prefs (roadmap §3.4): the running rest
/// (`rest.active`), each open workout's own rest edits
/// (`rest.sessionPlan.<id>`), and the permission flow's flags.
class RestStore implements RestSnapshotStore {
  RestStore(this._prefs);

  final SharedPreferences _prefs;

  static const activeKey = 'rest.active';
  static const sessionPlanPrefix = 'rest.sessionPlan.';
  static const permissionAskedKey = 'rest.permissionAsked';
  static const exactAskedKey = 'rest.exactAsked';
  static const lateAlertSeenKey = 'rest.lateAlertSeen';
  static const permissionDeclinedKey = 'rest.permissionDeclined';

  static String sessionPlanKey(String sessionId) => '$sessionPlanPrefix$sessionId';

  /// "Erase all data"'s step for rest ([stopRest]), added by `main` and the
  /// test harness.
  static const eraseStep = 'rest alert';

  @override
  RestSnapshot? loadSnapshot() {
    final raw = _prefs.getString(activeKey);
    if (raw == null) return null;
    try {
      return RestSnapshot.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  @override
  void saveSnapshot(String sessionId, RestSnapshot? snapshot) {
    if (snapshot == null) {
      // Only this workout's: another's (being opened) stays.
      final stored = _prefs.getString(activeKey);
      if (stored == null) return;
      final current = loadSnapshot();
      if (current != null && current.sessionId != sessionId) return;
      _write(_prefs.remove(activeKey));
      return;
    }
    final raw = jsonEncode(snapshot.toJson());
    // Every sync saves; the platform only hears of a change.
    if (_prefs.getString(activeKey) == raw) return;
    _write(_prefs.setString(activeKey, raw));
  }

  void _write(Future<bool> write) {
    write.catchError((Object e) {
      debugPrint('Couldn\'t keep the rest: $e');
      return false;
    });
  }

  /// [sessionId]'s rest edits; null when it has none, or they can't be
  /// read (the routine's plan applies then).
  SessionRestPlan? loadSessionPlan(String sessionId) {
    final raw = _prefs.getString(sessionPlanKey(sessionId));
    if (raw == null) return null;
    try {
      return SessionRestPlan.fromJson(jsonDecode(raw));
    } on FormatException catch (e) {
      debugPrint('Ignoring the rest edits of $sessionId: $e');
      return null;
    }
  }

  /// Keeps [plan] for [sessionId]; an empty one removes it.
  Future<void> saveSessionPlan(String sessionId, SessionRestPlan plan) => plan.isEmpty
      ? _prefs.remove(sessionPlanKey(sessionId))
      : _prefs.setString(sessionPlanKey(sessionId), jsonEncode(plan.toJson()));

  Future<void> clearSessionPlan(String sessionId) => _prefs.remove(sessionPlanKey(sessionId));

  /// Drops the rest edits of every workout not in [open].
  Future<void> clearSessionPlansExcept(Set<String> open) async {
    for (final key in _prefs.getKeys().where((k) => k.startsWith(sessionPlanPrefix)).toList()) {
      if (!open.contains(key.substring(sessionPlanPrefix.length))) await _prefs.remove(key);
    }
  }

  /// Whether the OS notification prompt for rest alerts has been shown: at
  /// most once, whatever the answer. Only a shown prompt sets it, so a
  /// phone where it is false and alerts are off was never asked (and
  /// Settings can still offer the prompt).
  bool get permissionAsked => _prefs.getBool(permissionAskedKey) ?? false;
  Future<void> markPermissionAsked() => _prefs.setBool(permissionAskedKey, true);

  /// Whether the workout's permission card was put away with [Not now]
  /// before any prompt: the card doesn't come back, but nothing was asked.
  bool get permissionDeclined => _prefs.getBool(permissionDeclinedKey) ?? false;
  Future<void> markPermissionDeclined() => _prefs.setBool(permissionDeclinedKey, true);

  /// Whether "Exact timing" (Android 12+) has been offered.
  bool get exactAsked => _prefs.getBool(exactAskedKey) ?? false;
  Future<void> markExactAsked() => _prefs.setBool(exactAskedKey, true);

  /// Whether a rest alert was found running late on this phone.
  bool get lateAlertSeen => _prefs.getBool(lateAlertSeenKey) ?? false;
  Future<void> markLateAlertSeen() => _prefs.setBool(lateAlertSeenKey, true);
}

/// Stops whatever rest is on this phone, for "Erase all data" and a
/// replacing restore: the end alert and the lock-screen countdown go, and
/// the snapshot with them, whichever workout they were for. The minimised
/// workout is ended first (`LiveWorkout.end`), and its timer's `dispose`
/// takes its own rest down; this also reaches a rest left by an earlier
/// run, whose alarm [restColdStart] kept because its workout was still
/// open, and which no timer holds until that workout is opened again. The
/// backup screen calls it only once a replacing restore went through, so a
/// failed one leaves the rest as it was. The workouts' rest edits stay: the
/// erase clears every preference anyway, and after a restore the next cold
/// start drops those of workouts that are no longer open.
Future<void> stopRest({required RestAlerts alerts, required RestStore store}) async {
  alerts
    ..setEnd(null)
    ..setOngoing(null);
  try {
    await store._prefs.remove(RestStore.activeKey);
  } catch (e) {
    debugPrint('Couldn\'t clear the rest: $e');
  }
}

/// Settings' rest switches for a rest no timer holds: one an earlier run
/// left mid-rest, whose workout is still open but not opened since
/// ([restColdStart] kept its alarm). Settings is opened from the tabs, so
/// no workout screen is up to follow them, and a minimised workout's rest
/// follows them through `LiveWorkout`; the caller checks it keeps none.
///
/// - **Rest timer off** ends that rest, as it ends one under way (roadmap
///   §3.15): the alert, the countdown and the snapshot go ([stopRest]).
/// - **Alerts off** takes its alarm down. The snapshot stays, so opening
///   the workout brings the rest back, with its alert again if alerts are
///   on by then (the timer's first sync posts it).
///
/// Nothing to do without a snapshot.
Future<void> applyRestSwitchesToLeftRest({
  required RestAlerts alerts,
  required RestStore store,
  required bool timersEnabled,
  required bool alertsEnabled,
}) async {
  if (store._prefs.getString(RestStore.activeKey) == null) return;
  if (!timersEnabled) return stopRest(alerts: alerts, store: store);
  if (!alertsEnabled) alerts.setEnd(null);
}

/// What launch does about a rest left by an earlier run (roadmap §3.13),
/// once the alerts are up and the open workouts are known. The lock-screen
/// countdown always goes: nothing is counting it now. If the rest's
/// workout is no longer open (finished or discarded elsewhere, pruned), its
/// alert goes too, with the snapshot. Rest edits of workouts no longer
/// open are dropped. A rest whose workout is still open keeps its alarm:
/// it fires on time, and reopening the workout restores the rest.
Future<void> restColdStart({
  required RestAlerts alerts,
  required RestStore store,
  required Set<String> openSessions,
}) async {
  alerts.setOngoing(null);
  final snapshot = store.loadSnapshot();
  final stale = store._prefs.getString(RestStore.activeKey) != null &&
      (snapshot == null || !openSessions.contains(snapshot.sessionId));
  if (stale) {
    alerts.setEnd(null);
    try {
      await store._prefs.remove(RestStore.activeKey);
    } catch (e) {
      debugPrint('Couldn\'t clear the old rest: $e');
    }
  }
  try {
    await store.clearSessionPlansExcept(openSessions);
  } catch (e) {
    debugPrint('Couldn\'t clear old rest edits: $e');
  }
}
