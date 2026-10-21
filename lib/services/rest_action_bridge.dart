import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/rest_limits.dart';
import '../state/rest_store.dart';
import '../state/rest_timer_controller.dart' show RestSnapshot;
import 'rest_alert_service.dart';
import '../l10n/l10n.dart';

/// The lock screen's rest buttons (hevy-reference §2.12; roadmap P7): on the
/// Android workout notification (1115) Complete set, +15 and Skip during a
/// rest and Complete set between rests, and on iOS's
/// rest-over alert Complete set. The iOS card (the Live Activity, iOS 17+,
/// P8) has −15 as well, as Hevy's lock screen does (±15); only its taps
/// carry [minus15], and they reach the app through `LiveActivityService`.
///
/// A button's tap reaches the app through `flutter_local_notifications`'
/// `ActionBroadcastReceiver` (Android) or its headless engine (iOS), which
/// run [restNotificationBackgroundHandler] in an isolate of their own, even
/// while the app is alive. That isolate never touches the database
/// (sqflite belongs to the main isolate, and a locked phone may not open
/// it). It hands the action to the main isolate's [RestActionPort] when
/// that answers, and otherwise keeps it in `rest.actionQueue`
/// ([RestStore.queueAction]) for `LiveWorkout` to replay once the workout
/// is in memory again.
enum RestActionKind {
  complete('complete', 'Complete set'),
  plus15('plus15', '+15'),
  skip('skip', 'Skip'),

  /// The iOS card's only (an Android notification shows at most three
  /// actions, and the rest-over alert fires once the rest is over).
  minus15('minus15', '−15');

  const RestActionKind(this.id, this.label);

  /// The notification action's id.
  final String id;

  /// Its words in English, the key [shown] looks up (and what the iOS
  /// card's buttons fall back to).
  final String label;

  /// Its words in the app's language, as the buttons show them.
  String get shown => tr(label);

  static RestActionKind? byId(String? id) => values.where((k) => k.id == id).firstOrNull;
}

/// What a lock-screen button acts on, carried in the notification's
/// payload: the workout, the rest's generation
/// (`RestTimerController.generation`, new with every rest started or
/// skipped and with every set logged), the end time it showed, and the set
/// it named. An action whose generation isn't the current one is stale (the
/// set was logged in the app meanwhile, another rest started), and is
/// dropped. A Complete set whose [next] is no longer what the workout would
/// log is dropped too (`LiveWorkout`); +15 counts each tap once by when it
/// was tapped ([RestAction.at], [RestSnapshot.taps]).
@immutable
class RestActionTarget {
  const RestActionTarget({required this.sessionId, required this.generation, this.endsAt, this.next});

  static const version = 1;

  final String sessionId;
  final int generation;

  /// When the rest ends, while it counts down; null in overtime.
  final DateTime? endsAt;

  /// The set the notification named ("Bench Press · Set 3 · 8 × 60 kg"),
  /// the one its Complete set logs; null when it named none.
  final String? next;

  String encode() => jsonEncode({
        'v': version,
        's': sessionId,
        'g': generation,
        if (endsAt != null) 'e': endsAt!.millisecondsSinceEpoch,
        if (next != null) 'n': next,
      });

  /// Null for a payload that isn't one (another notification's, or none).
  static RestActionTarget? decode(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final json = jsonDecode(payload);
      if (json is! Map || json['v'] != version) return null;
      final s = json['s'];
      final g = json['g'];
      final e = json['e'];
      final n = json['n'];
      if (s is! String || g is! int) return null;
      return RestActionTarget(
        sessionId: s,
        generation: g,
        endsAt: e is int ? DateTime.fromMillisecondsSinceEpoch(e) : null,
        next: n is String ? n : null,
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is RestActionTarget &&
      other.sessionId == sessionId &&
      other.generation == generation &&
      other.endsAt?.millisecondsSinceEpoch == endsAt?.millisecondsSinceEpoch &&
      other.next == next;

  @override
  int get hashCode => Object.hash(sessionId, generation, endsAt?.millisecondsSinceEpoch, next);
}

/// One tap on a lock-screen button: what, on which rest, and when.
@immutable
class RestAction {
  const RestAction({required this.kind, required this.target, required this.at, this.id});

  final RestActionKind kind;
  final RestActionTarget target;

  /// When it was tapped: a set completed from the lock screen is logged at
  /// this time, however late it is replayed.
  final DateTime at;

  /// A tap on the iOS card's buttons (the Live Activity, iOS 17+) has an id
  /// of its own, made where it was tapped: the same tap can reach the app
  /// twice (handed over live, and kept in the App Group when the answer came
  /// late), and is taken once (`LiveActivityService.drainTaps`). Null for
  /// the notifications' buttons.
  final String? id;

  String get sessionId => target.sessionId;
  int get generation => target.generation;

  /// Null for a response that isn't a rest button's (a tap on the
  /// notification itself, another notification).
  static RestAction? fromResponse(NotificationResponse response, {required DateTime at}) {
    if (response.notificationResponseType != NotificationResponseType.selectedNotificationAction) return null;
    final kind = RestActionKind.byId(response.actionId);
    final target = RestActionTarget.decode(response.payload);
    if (kind == null || target == null) return null;
    return RestAction(kind: kind, target: target, at: at);
  }

  /// Also the shape the iOS card's taps come in (`WorkoutCardTap.map` in
  /// `ios/RestTimerLive/WorkoutCardButtons.swift`), with their [id] as `i`.
  Map<String, Object?> toJson() => {
        'a': kind.id,
        'p': target.encode(),
        't': at.millisecondsSinceEpoch,
        if (id != null) 'i': id,
      };

  static RestAction? fromJson(Object? json) {
    if (json is! Map) return null;
    final a = json['a'];
    final p = json['p'];
    final kind = RestActionKind.byId(a is String ? a : null);
    final target = RestActionTarget.decode(p is String ? p : null);
    final t = json['t'];
    final i = json['i'];
    if (kind == null || target == null || t is! int) return null;
    return RestAction(
      kind: kind,
      target: target,
      at: DateTime.fromMillisecondsSinceEpoch(t),
      id: i is String && i.isNotEmpty ? i : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RestAction &&
      other.kind == kind &&
      other.target == target &&
      other.at.millisecondsSinceEpoch == at.millisecondsSinceEpoch &&
      other.id == id;

  @override
  int get hashCode => Object.hash(kind, target, at.millisecondsSinceEpoch, id);

  @override
  String toString() => 'RestAction(${kind.id}, ${target.sessionId}#${target.generation}${id == null ? '' : ', $id'})';
}

/// How [deliverRestAction] got an action to the app.
enum RestDelivery {
  /// The main isolate took it (to act on it, or to keep it for its
  /// workout).
  live,

  /// Nobody answered: kept in `rest.actionQueue` for the next launch, resume
  /// or opening of the workout.
  queued,
}

/// The name the main isolate's [RestActionPort] is registered under
/// (`IsolateNameServer`).
const restActionPortName = 'workout_tracker.rest_actions';

/// How long the background isolate waits for the main one to answer. A
/// mapping can outlive its isolate (the engine went with its activity), so
/// a port that is found isn't proof anybody listens.
const restActionAckTimeout = Duration(seconds: 2);

/// The background isolate's entry point for the rest buttons, passed to
/// the plugin's `initialize` (`onDidReceiveBackgroundNotificationResponse`).
/// It runs in an isolate the plugin starts, so it is kept from tree-shaking
/// and reaches the app only through [deliverRestAction].
@pragma('vm:entry-point')
Future<void> restNotificationBackgroundHandler(NotificationResponse response) async {
  final action = RestAction.fromResponse(response, at: DateTime.now());
  if (action == null) return;
  // This isolate's own plugins (shared_preferences, the notifications).
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await deliverRestAction(
      action,
      lookup: IsolateNameServer.lookupPortByName,
      enqueue: (a) async {
        final store = RestStore(await SharedPreferences.getInstance());
        await store.reloadForActions();
        // A new isolate is in English: the lock screen it posts, and the
        // channels it names, are in Settings' language as the app's are.
        L10n.apply(store.language);
        await store.queueAction(a);
        // Nothing in the app will act on it before the lifter opens it, so
        // the lock screen follows the tap now.
        await restActionFallback(a, store: store);
      },
    );
  } catch (e) {
    debugPrint('Couldn\'t hand over the rest action: $e');
  }
}

/// Hands [action] to the main isolate: through the port found by [lookup],
/// when the main isolate answers within [ackTimeout]; otherwise to
/// [enqueue].
Future<RestDelivery> deliverRestAction(
  RestAction action, {
  required SendPort? Function(String name) lookup,
  required Future<void> Function(RestAction action) enqueue,
  Duration ackTimeout = restActionAckTimeout,
}) async {
  final port = lookup(restActionPortName);
  if (port != null) {
    final reply = ReceivePort();
    try {
      port.send([action.toJson(), reply.sendPort]);
      final answer = await reply.first.timeout(ackTimeout, onTimeout: () => false);
      if (answer == true) return RestDelivery.live;
    } catch (e) {
      debugPrint('The app didn\'t take the rest action: $e');
    } finally {
      reply.close();
    }
  }
  await enqueue(action);
  return RestDelivery.queued;
}

/// What the lock screen does by itself for an action kept for later, so the
/// phone is right even if the app is never opened. Only for a tap on the
/// rest under way (`rest.active` is its workout's and `rest.generation` its
/// generation), or between rests on the newest generation with no rest
/// kept (a Complete set from the workout's notification: "Set saved"): a
/// tap on an older rest's notification (iOS keeps a delivered alert,
/// Complete set and all) is dropped by the replay too.
///
/// - Skip takes the alarm down (the plugin already took the countdown).
/// - +15 moves the alarm, the countdown and the stored rest 15 s on, as the
///   timer's `plus15FromLockScreen` would ([RestStore.followPlus15]: up to
///   [RestLimits.max] left; nothing once the rest is over), the alarm only
///   while Settings' alert switch is on. Each tap counts, even a second one
///   on a countdown not posted again yet; the stored rest notes the tap
///   ([RestSnapshot.taps]), so the replay, finding it taken, doesn't add it
///   again.
/// - Complete set takes the alarm of the rest it ends down and says the
///   set is kept. The next rest is the one the app worked out ahead and
///   kept with the rest ([RestSnapshot.after]: the workout is only the
///   app's to read): it counts down from the tap in the countdown's place,
///   with no buttons, and its alarm is set ("Time for your next set."), each
///   as Settings' switches say. With none to start (a superset's next
///   member, a drop set next, or an older build's rest) the countdown's
///   place says the set is kept; after the workout's last set, "All sets
///   done". Nothing for a rest whose next set can't be logged yet
///   ([RestSnapshot.completable]): the replay would log nothing. The replay
///   then logs the set at the tap and starts the real rest from it, which
///   replaces both.
///
/// Skip and Complete set leave the stored rest as it is: the replay ends
/// it.
///
/// Android only: iOS has no countdown, and its one button (Complete set)
/// is on an alert already delivered, so there is nothing on its lock
/// screen to follow, and the plugin isn't started a second time in its
/// headless engine.
///
/// [alerts] is a fresh [RestAlertService] by default, on this isolate's
/// plugin (it opens no port: the main isolate's is the only one).
Future<void> restActionFallback(
  RestAction action, {
  required RestStore store,
  RestAlertService? alerts,
}) async {
  if (defaultTargetPlatform == TargetPlatform.iOS) return;
  if (store.restGeneration != action.generation) return;
  final snapshot = store.loadSnapshot();
  if (snapshot == null) {
    // Between rests the workout's notification offers Complete set alone:
    // the replay logs the set (and starts its rest) once the app opens.
    if (action.kind != RestActionKind.complete || action.target.endsAt != null) return;
    final service = alerts ?? RestAlertService(PluginNotificationsGateway());
    await service.init(sound: store.alertSound);
    service.setOngoing(store.lockScreenOn ? RestOngoing.setSaved() : null);
    await service.settled;
    return;
  }
  if (snapshot.sessionId != action.sessionId) return;
  final service = alerts ?? RestAlertService(PluginNotificationsGateway());
  await service.init(sound: store.alertSound);
  switch (action.kind) {
    case RestActionKind.skip:
      service
        ..setEnd(null)
        ..setOngoing(null);
    case RestActionKind.plus15:
      // Only while it counts down, and once per tap.
      final moved = await store.followPlus15(action);
      final later = moved?.endsAt;
      if (moved == null || later == null) break;
      final target = RestActionTarget(
        sessionId: action.sessionId,
        generation: action.generation,
        endsAt: later,
        next: moved.next,
      );
      // As Settings has the switches now, as the timer would post them.
      if (store.alertsOn) {
        service.setEnd(RestEndAlert(
          endsAt: later,
          exercise: moved.title,
          next: moved.next,
          inApp: false,
          target: target,
          canComplete: moved.next != null && moved.completable,
        ));
      }
      if (store.lockScreenOn) {
        service.setOngoing(RestOngoing.resting(
            endsAt: later,
            exercise: moved.title,
            next: moved.next,
            completable: moved.completable,
            target: target));
      }
    case RestActionKind.minus15:
      // The iOS card's only: Android's countdown offers none.
      break;
    case RestActionKind.complete:
      // A rest whose next set can't be logged yet offers no Complete set;
      // a tap on an older posting must not say "Set saved" for a set the
      // replay won't log.
      if (!snapshot.completable) break;
      // "Rest over" for a rest the set ended would only mislead.
      service.setEnd(null);
      final after = snapshot.after;
      final seconds = after?.seconds;
      final ends = seconds == null || seconds <= 0 ? null : action.at.add(Duration(seconds: seconds));
      if (after != null && after.workoutDone) {
        service.setOngoing(store.lockScreenOn ? RestOngoing.workoutDone() : null);
      } else if (ends != null && ends.isAfter(clock.now())) {
        // The next set isn't known here: the alert names none.
        if (store.alertsOn) service.setEnd(RestEndAlert(endsAt: ends, inApp: false));
        service.setOngoing(store.lockScreenOn ? RestOngoing.savedResting(ends) : null);
      } else {
        service.setOngoing(RestOngoing.setSaved());
      }
  }
  await service.settled;
}

/// The main isolate's end of the bridge: registered under
/// [restActionPortName] while the app runs, it answers the background
/// isolate (so that one doesn't queue the action too) and passes each
/// action on ([RestAlertService.actions] holds it until `LiveWorkout`
/// listens, early in launch).
class RestActionPort {
  RestActionPort({required this.onAction});

  final void Function(RestAction action) onAction;
  ReceivePort? _port;

  bool get isOpen => _port != null;

  /// Registers the port, replacing a mapping an earlier engine left.
  void open() {
    if (_port != null) return;
    final port = ReceivePort(tr('rest actions'));
    port.listen(_receive);
    IsolateNameServer.removePortNameMapping(restActionPortName);
    if (!IsolateNameServer.registerPortWithName(port.sendPort, restActionPortName)) {
      debugPrint('Couldn\'t register the rest action port');
    }
    _port = port;
  }

  void _receive(Object? message) {
    if (message is! List || message.length != 2) return;
    final reply = message[1];
    final action = RestAction.fromJson(message[0]);
    if (reply is SendPort) reply.send(action != null);
    if (action != null) onAction(action);
  }

  void close() {
    final port = _port;
    if (port == null) return;
    // Only ours: another engine may have registered since.
    if (IsolateNameServer.lookupPortByName(restActionPortName) == port.sendPort) {
      IsolateNameServer.removePortNameMapping(restActionPortName);
    }
    port.close();
    _port = null;
  }
}
