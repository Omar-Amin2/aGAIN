import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart';

/// Stands in for ActivityKit (`LiveActivityChannel.swift`): records every
/// start, update and end, and keeps the cards "on the phone" by id, so tests
/// see what the lock screen shows. Like the platform, a start for a workout
/// whose card is up updates that card; a card the lifter swiped away
/// ([dismiss]) answers updates with false.
///
/// Its buttons (iOS 17+, `WorkoutCardButtons.swift`) are [press]ed as the
/// lifter taps them: handed to the app while it listens, and otherwise kept
/// ([kept], the App Group's queue) and followed on the card by itself, as
/// the Swift fallback does ([follow]).
class FakeLiveActivities implements LiveActivityGateway {
  FakeLiveActivities({this.allowed = true});

  /// Every call in order: `start <session>`, `update <id>`, `end <id>`.
  final calls = <String>[];

  /// The cards up now, by id.
  final cards = <String, WorkoutCard>{};

  /// Whether the phone shows Live Activities for the app; null for a phone
  /// that has none (before iOS 16.1).
  bool? allowed;

  /// When set, a start waits for it (a platform call on its way).
  Completer<void>? startGate;

  /// When set, every call throws this.
  Object? failWith;

  /// The workout a tap on a card launched the app on ([takeLink]).
  String? launchLink;

  int settingsOpened = 0;
  int _ids = 0;
  final _links = StreamController<String>.broadcast();

  int get starts => calls.where((c) => c.startsWith('start')).length;
  int get updates => calls.where((c) => c.startsWith('update')).length;
  int get ends => calls.where((c) => c.startsWith('end')).length;

  /// The one card up, or null; fails with more than one.
  WorkoutCard? get card {
    if (cards.length > 1) throw StateError('${cards.length} cards are up: ${cards.values}');
    return cards.values.firstOrNull;
  }

  /// A card an earlier run left up for workout [sessionId].
  String leave(WorkoutCard card) {
    final id = 'left-${++_ids}';
    cards[id] = card;
    return id;
  }

  /// The lifter swipes card [id] away on the lock screen (or iOS ends it).
  void dismiss(String id) => cards.remove(id);

  /// The lifter taps the card of workout [sessionId] (its `widgetURL`).
  void tap(String sessionId) => _links.add(sessionId);

  void _maybeFail() {
    final e = failWith;
    if (e != null) throw e;
  }

  @override
  Future<bool?> enabled() async {
    _maybeFail();
    return allowed;
  }

  @override
  Future<String?> start(WorkoutCard card) async {
    calls.add('start ${card.sessionId}');
    await startGate?.future;
    _maybeFail();
    if (allowed != true) return null;
    for (final e in cards.entries) {
      if (e.value.sessionId == card.sessionId) {
        cards[e.key] = card;
        return e.key;
      }
    }
    final id = 'card-${++_ids}';
    cards[id] = card;
    return id;
  }

  @override
  Future<bool> update(String id, WorkoutCard card) async {
    calls.add('update $id');
    _maybeFail();
    if (!cards.containsKey(id)) return false;
    cards[id] = card;
    return true;
  }

  @override
  Future<void> end(String id) async {
    calls.add('end $id');
    _maybeFail();
    cards.remove(id);
  }

  @override
  Future<List<RunningCard>> running() async {
    _maybeFail();
    return [for (final e in cards.entries) (id: e.key, sessionId: e.value.sessionId)];
  }

  @override
  Future<String?> takeLink() async {
    final link = launchLink;
    launchLink = null;
    return link;
  }

  @override
  Stream<String> get links => _links.stream;

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return true;
  }

  /// Who takes the buttons' taps now (the app, while it listens).
  Future<bool> Function(RestAction tap)? tapHandler;
  bool get listening => tapHandler != null;

  /// The taps kept for the app (the App Group's queue), oldest first.
  final kept = <RestAction>[];

  /// How many times the app read [kept].
  int drains = 0;
  int _taps = 0;

  @override
  void listenForTaps(Future<bool> Function(RestAction tap)? handler) => tapHandler = handler;

  @override
  Future<List<RestAction>> pendingTaps() async {
    drains++;
    _maybeFail();
    return [...kept];
  }

  @override
  Future<void> removeTaps(List<String> ids) async {
    _maybeFail();
    kept.removeWhere((t) => ids.contains(t.id));
  }

  /// The lifter taps button [kind] on the card of [sessionId] (the one up
  /// by default) at [at] (now): a fresh id unless [id] is given. Fails when
  /// that card doesn't offer it ([WorkoutCard.buttonsAt]). Handed to the
  /// app while it listens; not taken (or nobody listening), it is [keep]t.
  /// Whether the app took it.
  Future<bool> press(RestActionKind kind, {String? sessionId, DateTime? at, String? id}) async {
    final now = at ?? clock.now();
    final shown = sessionId == null ? card : cards.values.where((c) => c.sessionId == sessionId).firstOrNull;
    if (shown == null) throw StateError('No card is up');
    if (!shown.buttonsAt(now).contains(kind)) throw StateError('The card offers no ${kind.id}: $shown');
    final tap = RestAction(kind: kind, target: shown.target!, at: now, id: id ?? 'tap-${++_taps}');
    final handler = tapHandler;
    final taken = handler != null && await handler(tap);
    if (!taken) keep(tap);
    return taken;
  }

  /// What the platform does with a tap nobody took: keeps it for the app
  /// and follows it on the card ([follow]).
  void keep(RestAction tap) {
    kept.add(tap);
    follow(tap);
  }

  /// The card following a tap by itself, as `WorkoutCardFallback` does,
  /// worked out at the tap's time and only while the card still shows that
  /// rest: ±15 moves the countdown (up to [RestLimits.max] left; −15 down to
  /// zero is a Skip), Skip puts it between rests, Complete set says the set
  /// is kept and counts down the next rest the app worked out. (The Swift
  /// side also moves, takes down or posts the rest-over alert; that is the
  /// phone's, outside these tests.)
  void follow(RestAction tap) {
    final now = tap.at;
    for (final e in cards.entries.toList()) {
      final c = e.value;
      final shown = c.target;
      if (shown == null || shown.sessionId != tap.sessionId || shown.generation != tap.generation) continue;
      final end = c.restEnd;
      switch (tap.kind) {
        case RestActionKind.plus15 || RestActionKind.minus15:
          if (end == null || !end.isAfter(now) || shown.endsAt != tap.target.endsAt) continue;
          final delta = tap.kind == RestActionKind.plus15 ? 15000 : -15000;
          final left = math.min(end.difference(now).inMilliseconds + delta, RestLimits.max * 1000);
          if (left <= 0) {
            cards[e.key] = _copy(c, rest: false, target: c.skipTarget);
            continue;
          }
          final later = now.add(Duration(milliseconds: left));
          cards[e.key] = _copy(c,
              restEnd: later,
              target: RestActionTarget(
                  sessionId: shown.sessionId, generation: shown.generation, endsAt: later, next: shown.next));
        case RestActionKind.skip:
          if (end == null) continue;
          cards[e.key] = _copy(c, rest: false, target: c.skipTarget);
        case RestActionKind.complete:
          if (!c.canComplete || c.savedHeadline == null) continue;
          // The next rest the app worked out, from the tap, with no buttons.
          final after = c.afterSeconds;
          cards[e.key] = WorkoutCard(
            sessionId: c.sessionId,
            workout: c.workout,
            headline: c.savedHeadline!,
            detail: c.savedDetail,
            restStart: after == null ? null : now,
            restEnd: after == null ? null : now.add(Duration(seconds: after)),
            clockStart: c.clockStart,
            clockPausedAt: c.clockPausedAt,
          );
      }
    }
  }

  static WorkoutCard _copy(WorkoutCard c, {DateTime? restEnd, bool rest = true, RestActionTarget? target}) =>
      WorkoutCard(
        sessionId: c.sessionId,
        workout: c.workout,
        headline: c.headline,
        detail: c.detail,
        group: c.group,
        restOver: c.restOver,
        restStart: rest ? c.restStart : null,
        restEnd: rest ? restEnd ?? c.restEnd : null,
        restPausedLeft: rest ? c.restPausedLeft : null,
        clockStart: c.clockStart,
        clockPausedAt: c.clockPausedAt,
        done: c.done,
        target: target,
        skipTarget: rest ? c.skipTarget : null,
        canComplete: c.canComplete,
        savedHeadline: c.savedHeadline,
        savedDetail: c.savedDetail,
      );
}
