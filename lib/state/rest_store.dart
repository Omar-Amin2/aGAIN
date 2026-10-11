import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../config/rest_limits.dart';
import '../models/rest_plan.dart';
import '../services/rest_action_bridge.dart';
import '../services/rest_sounds.dart';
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
  /// routine twice), any other by its card: `exercise:<id>#<occurrence>`
  /// (the same exercise can be added twice, P7).
  static String keyFor({String? itemId, required String exerciseId, int occurrence = 0}) =>
      itemId != null ? 'item:$itemId' : 'exercise:$exerciseId#$occurrence';

  /// The plan kept for a card: [keyFor]'s, or for a first card the key a
  /// build before P7 part 3 wrote (`exercise:<id>`), so a workout left open
  /// across the update keeps its rest edits.
  RestPlan? planFor({String? itemId, required String exerciseId, int occurrence = 0}) =>
      plans[keyFor(itemId: itemId, exerciseId: exerciseId, occurrence: occurrence)] ??
      (itemId == null && occurrence == 0 ? plans['exercise:$exerciseId'] : null);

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
/// (`rest.active`) and its generation (`rest.generation`), each open
/// workout's own rest edits (`rest.sessionPlan.<id>`), the lock screen's
/// taps kept for later (`rest.actionQueue`), and the permission flow's
/// flags.
class RestStore implements RestSnapshotStore {
  RestStore(this._prefs);

  final SharedPreferences _prefs;

  static const activeKey = 'rest.active';
  static const sessionPlanPrefix = 'rest.sessionPlan.';
  static const permissionAskedKey = 'rest.permissionAsked';
  static const exactAskedKey = 'rest.exactAsked';
  static const lateAlertSeenKey = 'rest.lateAlertSeen';
  static const permissionDeclinedKey = 'rest.permissionDeclined';
  static const generationKey = 'rest.generation';
  static const actionQueueKey = 'rest.actionQueue';

  /// At most this many lock-screen taps wait for the app; older ones go.
  static const maxQueuedActions = 20;

  /// Settings' rest switches. `SettingsController` owns them; they are
  /// named here so the background isolate, which has only the preferences,
  /// reads the same keys ([alertsOn], [lockScreenOn]).
  static const timersEnabledKey = 'settings.restTimersEnabled';
  static const alertsKey = 'settings.restAlerts';
  static const lockScreenKey = 'settings.restLockScreen';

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

  /// [saveSnapshot] for the background isolate, which must see the write
  /// land before the plugin ends it.
  Future<void> writeSnapshot(RestSnapshot snapshot) async {
    await _prefs.setString(activeKey, jsonEncode(snapshot.toJson()));
  }

  @override
  int get restGeneration => _prefs.getInt(generationKey) ?? 0;

  @override
  void saveRestGeneration(int generation) => _write(_prefs.setInt(generationKey, generation));

  /// Whether Settings wants the end-of-rest alert (the timer and the alert
  /// switches on), as the timer's `alertsEnabled` does.
  bool get alertsOn => (_prefs.getBool(timersEnabledKey) ?? true) && (_prefs.getBool(alertsKey) ?? true);

  /// Whether Settings wants the lock-screen countdown.
  bool get lockScreenOn => (_prefs.getBool(timersEnabledKey) ?? true) && (_prefs.getBool(lockScreenKey) ?? true);

  /// The end alert's sound and vibration, as Settings has them
  /// ([RestAlertSound.read]): for the background isolate, which has only
  /// the preferences.
  RestAlertSound get alertSound => RestAlertSound.read(_prefs);

  /// Reads the preferences again from the phone, for the background isolate
  /// ([restNotificationBackgroundHandler]), whose copy can be from an
  /// earlier tap. Never in the main isolate: a reload replaces this
  /// isolate's whole copy with what the phone has, so a write this isolate
  /// makes while it is on its way would be lost from the copy. The main
  /// isolate reads only the queue past its copy ([loadQueuedActions]).
  Future<void> reloadForActions() => _prefs.reload();

  /// The prefix `SharedPreferences` stores its keys under on the phone
  /// (the app never sets another).
  static const _platformPrefix = 'flutter.';

  /// The queue as the phone has it now, read past this isolate's copy of
  /// the preferences. Each isolate has its own copy, read once: the main
  /// isolate's never sees a tap the background isolate kept after launch
  /// read it (one made while the app was starting, before its port was up,
  /// or one the app didn't answer in time). So every read of the queue,
  /// before acting on it or writing it back, comes from the phone.
  Future<List<String>> _storedQueue() async {
    const key = '$_platformPrefix$actionQueueKey';
    final stored = await SharedPreferencesStorePlatform.instance.getAllWithParameters(
      GetAllParameters(filter: PreferencesFilter(prefix: _platformPrefix, allowList: {key})),
    );
    final raw = stored[key];
    return raw is List ? [for (final e in raw) if (e is String) e] : const [];
  }

  /// The lock-screen taps waiting for the app, oldest first, as the phone
  /// has them now ([_storedQueue]).
  Future<List<RestAction>> loadQueuedActions() async => [
        for (final raw in await _storedQueue()) ?_decodeAction(raw),
      ];

  static RestAction? _decodeAction(String raw) {
    try {
      return RestAction.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  /// Keeps [action] for the app to replay, after any already waiting.
  Future<void> queueAction(RestAction action) async {
    final queue = [...await loadQueuedActions(), action];
    final kept = queue.length > maxQueuedActions ? queue.sublist(queue.length - maxQueuedActions) : queue;
    await _keepActions(kept);
  }

  /// Takes the waiting taps for [sessionId] out of the queue; the others
  /// stay for their own workouts.
  Future<List<RestAction>> takeQueuedActions(String sessionId) async {
    final all = await loadQueuedActions();
    final mine = [for (final a in all) if (a.sessionId == sessionId) a];
    if (mine.isEmpty) return mine;
    await _keepActions([for (final a in all) if (a.sessionId != sessionId) a]);
    return mine;
  }

  /// The workout a waiting Complete set will log a set in: one tapped on
  /// the rest under way (`rest.active` is its workout's, `rest.generation`
  /// its generation) while its next set could be logged
  /// ([RestSnapshot.completable]), so the replay logs it once the workout
  /// opens (`LiveWorkout`) and Android's lock screen said "Set saved"
  /// (`restActionFallback`). Launch keeps that workout open even with no
  /// set stored yet (`SessionRepository.pruneEmptySessions`,
  /// `HistoryStore`): a rest started by hand before its first set, or a
  /// set deleted while its rest ran. Empty when there is none.
  Future<Set<String>> workoutsAwaitingSet() async {
    final snapshot = loadSnapshot();
    if (snapshot == null || !snapshot.completable) return const {};
    final generation = restGeneration;
    final waiting = (await loadQueuedActions()).any((a) =>
        a.kind == RestActionKind.complete && a.sessionId == snapshot.sessionId && a.generation == generation);
    return waiting ? {snapshot.sessionId} : const {};
  }

  /// Drops waiting taps of workouts not in [open].
  Future<void> dropQueuedActionsExcept(Set<String> open) async {
    final stored = await _storedQueue();
    final kept = [
      for (final raw in stored)
        if (_decodeAction(raw) case final a? when open.contains(a.sessionId)) a,
    ];
    // Unreadable entries go too.
    if (kept.length != stored.length) await _keepActions(kept);
  }

  /// Writes the queue (through this isolate's copy, which then has it
  /// too). Each caller has just read it from the phone; a tap the other
  /// isolate keeps between that read and this write is the one overlap left
  /// (a few milliseconds, and only while the app starts or doesn't answer).
  Future<void> _keepActions(List<RestAction> actions) => actions.isEmpty
      ? _prefs.remove(actionQueueKey)
      : _prefs.setStringList(actionQueueKey, [for (final a in actions) jsonEncode(a.toJson())]);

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
/// open are dropped, and so are lock-screen taps kept for them. A rest whose
/// workout is still open keeps its alarm: it fires on time, and reopening
/// the workout restores the rest (and replays its taps, `LiveWorkout`).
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
  try {
    await store.dropQueuedActionsExcept(openSessions);
  } catch (e) {
    debugPrint('Couldn\'t clear old lock-screen taps: $e');
  }
}
