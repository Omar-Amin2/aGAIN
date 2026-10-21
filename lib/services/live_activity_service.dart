import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../theme/app_palette.dart';
import 'rest_action_bridge.dart';

/// The iOS lock-screen card of a workout in progress (roadmap P8, pulled
/// forward on 11 Oct; hevy-reference §2.12 "Lock screen" and S26): a Live
/// Activity with its Dynamic Island, drawn by the RestTimerLive widget
/// extension (`ios/RestTimerLive/`). It shows the exercise of the set that
/// is next, which set it is and its reps and weight in the lifter's unit,
/// and either the rest counting down or, between rests, the workout's own
/// clock counting up. Both clocks are the system's (`Text(timerInterval:)`),
/// so they tick while the app is suspended; at the end of a rest the card
/// goes stale (`staleDate`) and says "Rest over" with [restOver].
///
/// Android has no card: its ongoing notification (`RestAlerts.setOngoing`)
/// is the lock screen there, for the whole workout and worded from this
/// card (`ongoingWorkoutFor`, `RestOngoing.between`).
///
/// Everything here is what the card says, in words, so the card, the
/// Android notification and the app read alike; the extension only lays it
/// out.
///
/// From iOS 17 the card has the lock screen's rest buttons, as Android's
/// countdown and iOS's rest-over alert do ([buttonsAt]): Complete set, −15,
/// +15 and Skip (Hevy's lock screen has ±15), acting on [target] as the
/// notifications' buttons act on theirs.
@immutable
class WorkoutCard {
  const WorkoutCard({
    required this.sessionId,
    required this.workout,
    required this.headline,
    this.detail,
    this.group,
    this.restOver,
    this.restStart,
    this.restEnd,
    this.restPausedLeft,
    required this.clockStart,
    this.clockPausedAt,
    this.done = false,
    this.target,
    this.skipTarget,
    this.canComplete = false,
    this.savedHeadline,
    this.savedDetail,
    this.colors,
    this.words,
    this.rtl = false,
    this.afterSeconds,
    this.afterAlert,
  });

  /// The theme's colours for the card; null draws the plate yellow.
  final WorkoutCardColors? colors;

  /// The card's own words (its status line, the clock's caption, the
  /// buttons), in the app's language; null leaves the extension's English.
  final WorkoutCardWords? words;

  /// The app is in Arabic: the card is laid out right to left (only the
  /// direction: the system's timers keep Western digits).
  final bool rtl;

  /// The rest a Complete set the card follows by itself starts, from the
  /// tap (`RestAfter`, worked out by the app); null for none: the card then
  /// only says the set is kept.
  final int? afterSeconds;

  /// That rest's rest-over alert, which the card's fallback posts since the
  /// app isn't there to: its `title`, `body` and `sound` (a bundled file,
  /// `default` for the phone's, empty for none). Null with Settings' alert
  /// switch off.
  final Map<String, String>? afterAlert;

  /// The workout this card is for: one card per workout.
  final String sessionId;

  /// The workout's name ("Push Day"), the card's caption between rests. It
  /// is fixed once the card is up (an ActivityKit attribute).
  final String workout;

  /// The set that is next: its exercise ("Bench Press"); "All sets done";
  /// or, with no exercise in the workout yet, the workout's name.
  final String headline;

  /// "Set 3 of 4 · 8 × 60 kg"; what to do when all sets are done; null
  /// with nothing to say.
  final String? detail;

  /// The exercise's superset ("Superset A1", "Circuit B3"; P7 part 3).
  final String? group;

  /// What the card says in place of [detail] once the rest has run out:
  /// "Time for set 3 · 8 × 60 kg".
  final String? restOver;

  /// The rest counting down, from [restStart] to [restEnd]; both null
  /// between rests. [restEnd] in the past is a rest that has run out.
  final DateTime? restStart;
  final DateTime? restEnd;

  /// The workout was paused mid-rest: the time left, standing still.
  final Duration? restPausedLeft;

  /// The workout's own clock (`SessionClock`: paused time and time away
  /// left out) reads zero at [clockStart] and counts up from there...
  final DateTime clockStart;

  /// ...unless the workout is paused: then it stands where it was at this
  /// time.
  final DateTime? clockPausedAt;

  /// Every planned set is logged: the workout is there to be finished.
  final bool done;

  /// The rest the buttons act on, as the notifications' buttons carry it
  /// (the workout, the rest's generation, its end while it counts down, and
  /// the set Complete set logs); null shows no buttons (the workout paused,
  /// or nothing to complete and no rest).
  final RestActionTarget? target;

  /// What the buttons act on once the card has followed a Skip by itself
  /// (the app wasn't there): the generation the app's Skip moves to, so a
  /// Complete set tapped after it isn't stale. Null with no rest to skip.
  final RestActionTarget? skipTarget;

  /// The set that is next can be logged as it shows: the card offers
  /// Complete set (`ActiveSessionController.nextUpLoggable`).
  final bool canComplete;

  /// What the card says once it has followed a Complete set by itself (the
  /// app wasn't there to log it): "Set saved", "It's logged when you open
  /// …" (`RestOngoing.setSaved`, as Android's countdown says it).
  final String? savedHeadline;
  final String? savedDetail;

  /// A rest under way that isn't paused (or has run out).
  bool get resting => restEnd != null && restPausedLeft == null;

  /// The buttons the card shows when drawn at [now] (iOS 17+), as
  /// `WorkoutActivityAttributes.ContentState.buttons(at:)` in
  /// `ios/RestTimerLive/WorkoutActivityAttributes.swift` lists them:
  /// Complete set while [canComplete]; −15 and +15 while the rest counts
  /// down; Skip while there is a rest, which reads Done once it is over.
  /// None without a [target], or while anything is paused.
  List<RestActionKind> buttonsAt(DateTime now) {
    if (target == null || restPausedLeft != null || clockPausedAt != null) return const [];
    final end = restEnd;
    final counting = end != null && end.isAfter(now);
    return [
      if (canComplete) RestActionKind.complete,
      if (counting) ...[RestActionKind.minus15, RestActionKind.plus15],
      if (end != null) RestActionKind.skip,
    ];
  }

  /// The card's state, as `WorkoutActivityAttributes.ContentState` reads it
  /// (`LiveActivityChannel.swift`): times in milliseconds since the epoch,
  /// the paused rest's time left in seconds.
  Map<String, Object?> stateMap() => {
        'headline': headline,
        'detail': detail,
        'group': group,
        'restOver': restOver,
        'restStart': restStart?.millisecondsSinceEpoch,
        'restEnd': restEnd?.millisecondsSinceEpoch,
        'restPausedLeft': restPausedLeft == null ? null : restPausedLeft!.inMilliseconds / 1000,
        'clockStart': clockStart.millisecondsSinceEpoch,
        'clockPausedAt': clockPausedAt?.millisecondsSinceEpoch,
        'done': done,
        'target': target?.encode(),
        'skipTarget': skipTarget?.encode(),
        'canComplete': canComplete,
        'savedHeadline': savedHeadline,
        'savedDetail': savedDetail,
        ...?colors?.toMap(),
        'words': words?.byKey,
        'rtl': rtl,
        'afterSeconds': afterSeconds,
        'afterAlert': afterAlert,
      };

  @override
  bool operator ==(Object other) =>
      other is WorkoutCard &&
      other.sessionId == sessionId &&
      other.workout == workout &&
      other.headline == headline &&
      other.detail == detail &&
      other.group == group &&
      other.restOver == restOver &&
      other.restStart == restStart &&
      other.restEnd == restEnd &&
      other.restPausedLeft == restPausedLeft &&
      other.clockStart == clockStart &&
      other.clockPausedAt == clockPausedAt &&
      other.done == done &&
      other.target == target &&
      other.skipTarget == skipTarget &&
      other.canComplete == canComplete &&
      other.savedHeadline == savedHeadline &&
      other.savedDetail == savedDetail &&
      other.colors == colors &&
      other.words == words &&
      other.rtl == rtl &&
      other.afterSeconds == afterSeconds &&
      mapEquals(other.afterAlert, afterAlert);

  @override
  int get hashCode => Object.hashAll([sessionId, workout, headline, detail, group, restOver, restStart, restEnd,
      restPausedLeft, clockStart, clockPausedAt, done, target, skipTarget, canComplete, savedHeadline, savedDetail, colors,
      words, rtl, afterSeconds, afterAlert?.length]);

  @override
  String toString() => 'WorkoutCard($headline · ${detail ?? '-'}${resting ? ' · resting to $restEnd' : ''})';
}

/// Whether the phone shows the app's Live Activities.
enum LiveActivityAvailability {
  on,

  /// Turned off for the app in the phone's Settings: no card shows.
  off,

  /// The phone has none (before iOS 16.1).
  unsupported,

  /// It couldn't say.
  unknown,
}

/// A card up on the phone: ActivityKit's id for it and its workout.
typedef RunningCard = ({String id, String sessionId});

/// The platform's side of the card, behind an interface so tests stand in
/// for it (and run on the host). The real one is
/// [MethodChannelLiveActivityGateway]; none of these calls asks for a
/// permission.
abstract class LiveActivityGateway {
  /// Whether this phone shows Live Activities for the app: false when the
  /// lifter turned them off (Settings › the app › Live Activities), null
  /// when it has none (before iOS 16.1).
  Future<bool?> enabled();

  /// Starts the card for [card]'s workout; its id, or null when it can't
  /// (turned off, the app not in front, the system refused). The platform
  /// updates and returns the workout's card if one is already up.
  Future<String?> start(WorkoutCard card);

  /// Updates card [id]; false when it is gone (swiped away, or ended by
  /// iOS).
  Future<bool> update(String id, WorkoutCard card);

  /// Takes card [id] down at once.
  Future<void> end(String id);

  /// The cards up now (any run's).
  Future<List<RunningCard>> running();

  /// The workout a tap on a card opened the app on, once.
  Future<String?> takeLink();

  /// The workouts later taps on a card open.
  Stream<String> get links;

  /// Opens the app's page in the phone's Settings, where Live Activities
  /// are turned on. Whether it opened.
  Future<bool> openSettings();

  /// The card's buttons (iOS 17+) reach [handler] from now on, while the app
  /// runs; it answers whether it took each tap. With none (null), or one
  /// that doesn't take a tap, the platform keeps the tap ([pendingTaps]) and
  /// follows it on the lock screen by itself.
  void listenForTaps(Future<bool> Function(RestAction tap)? handler);

  /// The buttons' taps the app wasn't there to take, oldest first, each with
  /// its id ([RestAction.id]); kept until [removeTaps].
  Future<List<RestAction>> pendingTaps();

  /// Forgets the kept taps [ids]: the app has them.
  Future<void> removeTaps(List<String> ids);
}

/// [LiveActivityGateway] on `LiveActivityChannel.swift`.
class MethodChannelLiveActivityGateway implements LiveActivityGateway {
  MethodChannelLiveActivityGateway() {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case openLinkMethod:
          if (call.arguments is String) _links.add(call.arguments as String);
          return null;
        case tapMethod:
          final handler = _onTap;
          final tap = RestAction.fromJson(call.arguments);
          // Not taken: the platform keeps it.
          if (handler == null || tap == null || tap.id == null) return false;
          return handler(tap);
      }
      return null;
    });
  }

  static const channel = MethodChannel('workout_tracker/live_activity');

  /// The platform sends each later tap's workout with this.
  static const openLinkMethod = 'openLink';

  /// The platform hands each tap on the card's buttons over with this
  /// (`RestAction.toJson`'s shape, with its id) while [listenForTaps] has a
  /// handler, and waits for the answer: true when the app took it.
  static const tapMethod = 'tap';

  final _links = StreamController<String>.broadcast();
  Future<bool> Function(RestAction tap)? _onTap;

  @override
  Stream<String> get links => _links.stream;

  @override
  Future<bool?> enabled() async {
    // Before iOS 16.1 there is nothing to turn on.
    if (!await _supported()) return null;
    return await channel.invokeMethod<bool>('enabled') ?? false;
  }

  Future<bool> _supported() async => await channel.invokeMethod<bool>('supported') ?? false;

  @override
  Future<String?> start(WorkoutCard card) => channel.invokeMethod<String>('start', {
        'session': card.sessionId,
        'workout': card.workout,
        'state': card.stateMap(),
      });

  @override
  Future<bool> update(String id, WorkoutCard card) async =>
      await channel.invokeMethod<bool>('update', {'id': id, 'state': card.stateMap()}) ?? false;

  @override
  Future<void> end(String id) => channel.invokeMethod<void>('end', {'id': id});

  @override
  Future<List<RunningCard>> running() async {
    final list = await channel.invokeListMethod<Object?>('running') ?? const [];
    return [
      for (final item in list)
        if (item is Map && item['id'] is String && item['session'] is String)
          (id: item['id'] as String, sessionId: item['session'] as String),
    ];
  }

  @override
  Future<String?> takeLink() => channel.invokeMethod<String>('takeLink');

  @override
  Future<bool> openSettings() async => await channel.invokeMethod<bool>('openSettings') ?? false;

  @override
  void listenForTaps(Future<bool> Function(RestAction tap)? handler) {
    _onTap = handler;
    // The platform hands taps over only while the app says it listens.
    channel.invokeMethod<void>('listenTaps', {'on': handler != null}).catchError(
        (Object e) => debugPrint('Couldn\'t tell the Live Activity the app listens: $e'));
  }

  @override
  Future<List<RestAction>> pendingTaps() async {
    final list = await channel.invokeListMethod<Object?>('pendingTaps') ?? const [];
    return [
      for (final item in list)
        if (RestAction.fromJson(item) case final tap? when tap.id != null) tap,
    ];
  }

  @override
  Future<void> removeTaps(List<String> ids) => channel.invokeMethod<void>('removeTaps', {'ids': ids});
}

/// One card the platform has: its id and what it shows.
class _Shown {
  _Shown(this.id, this.card);

  final String id;
  WorkoutCard card;

  /// The platform changed it by itself since ([LiveActivityService.shownChanged]):
  /// [card] is what it was last told, not what it shows.
  bool changed = false;
}

/// The workout's lock-screen card on iOS (see [WorkoutCard]), kept in step
/// with what the app wants, the way `RestAlertService` keeps the rest's
/// notifications: the workout says what its card should show after every
/// change ([show]; `WorkoutLiveActivity` does), and one loop ([_kick])
/// applies the latest wish one platform call at a time, so a finish that
/// lands while a start is still on its way ends the card it started.
///
/// - **One card per workout.** Another workout's card goes before this
///   one's starts; a card an earlier run left for a workout still open is
///   taken over ([cleanUp]), not doubled.
/// - **Started only with the app in front** ([isForeground]): ActivityKit
///   refuses one from the background. So a rest begun from the lock screen
///   (the rest-over alert's Complete set) updates the card that is up and
///   never starts one; with none up, the card starts when the app is next
///   in front ([onForeground]).
/// - **Live Activities off** (the phone's Settings): nothing shows and
///   nothing is said; a start that failed is tried again only when the app
///   is next in front.
/// - **Swiped away** (or ended by iOS): not started again for that workout
///   in this run, unless Settings' switch is turned off and on
///   ([forgetDismissed]).
/// - **Ended** when nothing is wanted: the workout finished, was discarded
///   or minimised out of memory, or Settings' switch is off ([endAdopted]
///   takes an earlier run's cards down with it).
/// - **Its buttons** (iOS 17+) reach the app while it runs ([handleTaps]);
///   the taps it wasn't there to take are kept by the platform, and handed
///   over once each ([drainTaps]).
///
/// None of its calls throws.
class LiveActivityService {
  LiveActivityService(this._gateway, {bool Function()? isForeground})
      : _isForeground = isForeground ?? _appInFront;

  /// The app is in front (or hasn't said yet, early in a launch the lifter
  /// made).
  static bool _appInFront() {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  final LiveActivityGateway _gateway;
  final bool Function() _isForeground;

  WorkoutCard? _want;
  _Shown? _shown;

  /// Cards an earlier run left for workouts still open, by workout, until
  /// that workout's card is wanted ([cleanUp]).
  final _adopted = <String, String>{};

  /// Cards to take down that aren't [_shown] (an adopted card whose
  /// workout closed, [retain]).
  final _ending = <String>[];

  /// Workouts whose card was swiped away (or ended by iOS) in this run.
  final _gone = <String>{};

  /// A start failed (Live Activities off, the app not in front after all):
  /// no new try until the app is next in front.
  bool _blocked = false;

  bool _draining = false;
  Completer<void>? _drained;

  /// The ids of the buttons' taps this run has taken, newest last (at most
  /// [_takenMost]): one that reached the app live and was kept by the
  /// platform as well (its answer came late) is taken once.
  final _taken = <String>{};
  static const _takenMost = 200;

  /// The handler [handleTaps] gave the platform last.
  Future<bool> Function(RestAction tap)? _tapHandler;

  /// The drains of kept taps, one after another ([drainTaps]).
  Future<void> _tapsDrained = Future<void>.value();

  /// How long the platform waits for the app to take a tap before it keeps
  /// it and follows it on the lock screen by itself (`tapAnswerWithin` in
  /// `LiveActivityChannel.swift`, 4 s): the app answers within this, done
  /// or not.
  static const tapAnswerWithin = Duration(seconds: 3);

  /// What the card shows now, as the platform was last told; null with no
  /// card up (for tests).
  @visibleForTesting
  WorkoutCard? get shown => _shown?.card;

  /// The card the workout wants now; null for none.
  void show(WorkoutCard? card) {
    if (card == _want) return;
    _want = card;
    _kick();
  }

  /// The app came to the front: a card that couldn't start meanwhile (from
  /// the background, or with Live Activities off) is tried again.
  void onForeground() {
    _blocked = false;
    _kick();
  }

  /// Settings' switch was turned off: forget the workouts whose card was
  /// swiped away, so turning it on again brings the card back.
  void forgetDismissed() => _gone.clear();

  /// Settings' switch was turned off: the cards an earlier run left for
  /// workouts still open ([cleanUp]) go too, at once, not only the one the
  /// app shows. (Nothing is wanted while the switch is off, so none of them
  /// would ever be taken over, and their buttons would still act.)
  void endAdopted() {
    if (_adopted.isEmpty) return;
    _ending.addAll(_adopted.values);
    _adopted.clear();
    _kick();
  }

  /// The platform changed the card that is up by itself (it followed a
  /// button's tap the app wasn't there to take): it is put back where the
  /// app wants it, even if that wish hasn't changed.
  void shownChanged() {
    final shown = _shown;
    if (shown == null) return;
    shown.changed = true;
    _kick();
  }

  /// Launch: the cards an earlier run left. A card of a workout in [keep]
  /// (still open) stays, and is the one that workout's card updates when it
  /// opens again; every other card goes (its workout finished, was
  /// discarded or pruned, or Settings' switch is off), and so does a second
  /// card for one workout.
  Future<void> cleanUp(Set<String> keep) async {
    List<RunningCard> cards;
    try {
      cards = await _gateway.running();
    } catch (e) {
      debugPrint('Couldn\'t read the Live Activities: $e');
      return;
    }
    for (final card in cards) {
      if (keep.contains(card.sessionId) && !_adopted.containsKey(card.sessionId)) {
        _adopted[card.sessionId] = card.id;
      } else {
        await _end(card.id);
      }
    }
  }

  /// The open workouts now ([open]): an earlier run's card whose workout
  /// isn't one any more (discarded from Home, or erased) goes.
  void retain(Set<String> open) {
    final stale = [
      for (final e in _adopted.entries)
        if (!open.contains(e.key)) e,
    ];
    if (stale.isEmpty) return;
    for (final e in stale) {
      _adopted.remove(e.key);
      _ending.add(e.value);
    }
    _kick();
  }

  /// Whether the phone shows the app's Live Activities (Settings' row).
  Future<LiveActivityAvailability> availability() async {
    try {
      return switch (await _gateway.enabled()) {
        true => LiveActivityAvailability.on,
        false => LiveActivityAvailability.off,
        null => LiveActivityAvailability.unsupported,
      };
    } catch (e) {
      debugPrint('Couldn\'t read whether Live Activities are on: $e');
      return LiveActivityAvailability.unknown;
    }
  }

  /// Opens the app's page in the phone's Settings (Live Activities).
  Future<bool> openSettings() async {
    try {
      return await _gateway.openSettings();
    } catch (e) {
      debugPrint('Couldn\'t open the app\'s settings: $e');
      return false;
    }
  }

  /// The workout a tap on a card opened the app on, once.
  Future<String?> takeLink() async {
    try {
      return await _gateway.takeLink();
    } catch (e) {
      debugPrint('Couldn\'t read the Live Activity\'s link: $e');
      return null;
    }
  }

  /// The workouts later taps on a card open.
  Stream<String> get links => _gateway.links;

  /// Completes once every wish so far has reached the platform.
  Future<void> get settled => _draining ? (_drained ??= Completer<void>()).future : Future<void>.value();

  /// Taps on the card's buttons (iOS 17+) go to [take] while the app runs.
  /// It answers at once: null for a tap it doesn't take (its workout isn't
  /// the one in memory), which the platform then keeps and follows on the
  /// lock screen by itself; or the work of taking it, which the platform
  /// waits for, at most [tapAnswerWithin], since iOS may suspend the app as
  /// soon as it has the answer. A tap taken is noted, so its kept copy is
  /// never handed over again ([drainTaps]). Returns how to stop (this
  /// handler only: a newer one stays).
  VoidCallback handleTaps(Future<void>? Function(RestAction tap) take) {
    Future<bool> handler(RestAction tap) async {
      final id = tap.id;
      if (id != null && _taken.contains(id)) return true;
      final taking = take(tap);
      if (taking == null) return false;
      if (id != null) _noteTaken(id);
      try {
        await taking.timeout(tapAnswerWithin);
      } catch (e) {
        debugPrint('The Live Activity\'s button took long: $e');
      }
      return true;
    }

    _tapHandler = handler;
    _listen(handler);
    return () {
      if (!identical(_tapHandler, handler)) return;
      _tapHandler = null;
      _listen(null);
    };
  }

  void _listen(Future<bool> Function(RestAction tap)? handler) {
    try {
      _gateway.listenForTaps(handler);
    } catch (e) {
      debugPrint('Couldn\'t listen to the Live Activity\'s buttons: $e');
    }
  }

  void _noteTaken(String id) {
    _taken
      ..remove(id)
      ..add(id);
    while (_taken.length > _takenMost) {
      _taken.remove(_taken.first);
    }
  }

  /// Hands the buttons' taps the platform kept (the app wasn't there to
  /// take them) to [keep], oldest first, each once: a tap this run already
  /// took is skipped. Then the platform forgets them all. Should [keep]
  /// fail, nothing is forgotten, and the next drain hands them over again.
  /// Drains run one after another, so two at once never hand a tap over
  /// twice. Never throws.
  Future<void> drainTaps(Future<void> Function(List<RestAction> taps) keep) {
    final run = _tapsDrained.then((_) => _drainTaps(keep));
    _tapsDrained = run;
    return run;
  }

  Future<void> _drainTaps(Future<void> Function(List<RestAction> taps) keep) async {
    List<RestAction> kept;
    try {
      kept = await _gateway.pendingTaps();
    } catch (e) {
      debugPrint('Couldn\'t read the Live Activity\'s kept taps: $e');
      return;
    }
    if (kept.isEmpty) return;
    final fresh = [
      for (final tap in kept)
        if (!_taken.contains(tap.id)) tap,
    ];
    if (fresh.isNotEmpty) {
      try {
        await keep(fresh);
      } catch (e) {
        debugPrint('Couldn\'t keep the Live Activity\'s taps: $e');
        return;
      }
      for (final tap in fresh) {
        if (tap.id case final id?) _noteTaken(id);
      }
    }
    try {
      await _gateway.removeTaps([for (final tap in kept) ?tap.id]);
    } catch (e) {
      debugPrint('Couldn\'t clear the Live Activity\'s kept taps: $e');
    }
  }

  void _kick() {
    if (_draining) return;
    _draining = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (await _step()) {}
    } finally {
      _draining = false;
      final drained = _drained;
      _drained = null;
      drained?.complete();
    }
  }

  /// One platform call towards what is wanted; false once nothing is left
  /// to do (or to try before something changes).
  Future<bool> _step() async {
    if (_ending.isNotEmpty) {
      await _end(_ending.removeAt(0));
      return true;
    }
    final want = _want;
    final shown = _shown;
    // Another workout's card, or none wanted: it goes first.
    if (shown != null && shown.card.sessionId != want?.sessionId) {
      _shown = null;
      await _end(shown.id);
      return true;
    }
    if (want == null) return false;
    // An earlier run's card of another open workout goes before this one's
    // shows: one card at a time, and its buttons would act on a workout
    // the lifter isn't in.
    final others = [
      for (final e in _adopted.entries)
        if (e.key != want.sessionId) e.key,
    ];
    if (others.isNotEmpty) {
      for (final session in others) {
        _ending.add(_adopted.remove(session)!);
      }
      return true;
    }
    if (shown == null) {
      final adopted = _adopted.remove(want.sessionId);
      if (adopted != null) {
        switch (await _update(adopted, want)) {
          case _Updated.yes:
            _shown = _Shown(adopted, want);
          case _Updated.gone:
            // Swiped away since the launch.
            _gone.add(want.sessionId);
          case _Updated.failed:
            // Taken over all the same: the next change tries again.
            _shown = _Shown(adopted, want);
            return false;
        }
        return true;
      }
      if (_gone.contains(want.sessionId) || _blocked || !_isForeground()) return false;
      final id = await _start(want);
      if (id == null) {
        _blocked = true;
        return true;
      }
      _shown = _Shown(id, want);
      return true;
    }
    if (shown.card == want && !shown.changed) return false;
    switch (await _update(shown.id, want)) {
      case _Updated.yes:
        shown
          ..card = want
          ..changed = false;
        return true;
      case _Updated.gone:
        if (identical(_shown, shown)) _shown = null;
        _gone.add(shown.card.sessionId);
        return true;
      case _Updated.failed:
        // Tried again with the next change.
        return false;
    }
  }

  Future<String?> _start(WorkoutCard card) async {
    try {
      return await _gateway.start(card);
    } catch (e) {
      debugPrint('Couldn\'t start the Live Activity: $e');
      return null;
    }
  }

  Future<_Updated> _update(String id, WorkoutCard card) async {
    try {
      return await _gateway.update(id, card) ? _Updated.yes : _Updated.gone;
    } catch (e) {
      debugPrint('Couldn\'t update the Live Activity: $e');
      return _Updated.failed;
    }
  }

  Future<void> _end(String id) async {
    try {
      await _gateway.end(id);
    } catch (e) {
      debugPrint('Couldn\'t end the Live Activity: $e');
    }
  }
}

enum _Updated { yes, gone, failed }

/// The card's accent in the theme the lifter chose (Settings › Theme): the
/// theme's plate colour (Competition red, Blue plate blue, Garage yellow…),
/// for a dark lock screen and the Dynamic Island, and a shade of it for a
/// light lock screen. Each reads at 4.5:1 or more as text on its ground
/// (the card's status line is in it), and [onDark] / [onLight] is the text
/// on a button filled with it.
@immutable
class WorkoutCardColors {
  const WorkoutCardColors({required this.dark, required this.onDark, required this.light, required this.onLight});

  /// The colours for palette [id] (`AppPalette.id`).
  factory WorkoutCardColors.of(String id) {
    final dark = readable(AppPalettes.resolve(id, Brightness.dark).primary, const Color(0xFF000000));
    final light = readable(AppPalettes.resolve(id, Brightness.light).primary, const Color(0xFFFFFFFF));
    return WorkoutCardColors(dark: dark, onDark: textOn(dark), light: light, onLight: textOn(light));
  }

  final Color dark, onDark, light, onLight;

  /// The contrast ratio of two colours (WCAG).
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  /// [c], lightened or darkened in steps until it reads at 4.5:1 on [ground].
  static Color readable(Color c, Color ground) {
    var hsl = HSLColor.fromColor(c);
    final lighter = ground.computeLuminance() < 0.5;
    while (contrast(hsl.toColor(), ground) < 4.5) {
      final l = hsl.lightness + (lighter ? 0.02 : -0.02);
      if (l < 0 || l > 1) break;
      hsl = hsl.withLightness(l);
    }
    return hsl.toColor();
  }

  /// Black or white, whichever reads better on [fill].
  static Color textOn(Color fill) =>
      contrast(fill, const Color(0xFF000000)) >= contrast(fill, const Color(0xFFFFFFFF))
          ? const Color(0xFF000000)
          : const Color(0xFFFFFFFF);

  /// As `ContentState` reads them: 0xAARRGGBB.
  Map<String, Object?> toMap() => {
        'accentDark': dark.toARGB32(),
        'onAccentDark': onDark.toARGB32(),
        'accentLight': light.toARGB32(),
        'onAccentLight': onLight.toARGB32(),
      };

  @override
  bool operator ==(Object other) =>
      other is WorkoutCardColors &&
      other.dark == dark &&
      other.onDark == onDark &&
      other.light == light &&
      other.onLight == onLight;

  @override
  int get hashCode => Object.hash(dark, onDark, light, onLight);
}

/// The words the card's extension draws itself (the status line, the
/// clock's caption, the buttons and what VoiceOver says for them), by the
/// keys `ContentState.word` reads in `ios/RestTimerLive/`, so that every
/// word on the card comes from Dart, in the app's language, as the Android
/// notification's do. The extension keeps the English ([english]) for a
/// card without them.
@immutable
class WorkoutCardWords {
  const WorkoutCardWords(this.byKey);

  /// In the app's language now ([tr]).
  factory WorkoutCardWords.now() => WorkoutCardWords({for (final e in english.entries) e.key: tr(e.value)});

  /// The English, by key: the extension's own fallbacks. The buttons' are
  /// [RestActionKind]'s labels.
  static const english = {
    'resting': 'Resting',
    'restOver': 'Rest over',
    'restPaused': 'Rest paused',
    'workoutPaused': 'Workout paused',
    'workout': 'Workout',
    'complete': 'Complete set',
    'skip': 'Skip',
    'done': 'Done',
    'minus15Spoken': 'Take 15 seconds off the rest',
    'plus15Spoken': 'Add 15 seconds to the rest',
    'skipSpoken': 'Skip the rest',
    'doneSpoken': 'End the rest',
  };

  final Map<String, String> byKey;

  @override
  bool operator ==(Object other) => other is WorkoutCardWords && mapEquals(other.byKey, byKey);

  @override
  int get hashCode => Object.hashAllUnordered([for (final e in byKey.entries) Object.hash(e.key, e.value)]);
}
