import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/coach_link.dart';
import '../models/exercise_tracking.dart';
import '../models/workout_session.dart';
import '../services/cloud/coach_events.dart';
import '../services/cloud/coach_links.dart';
import '../services/workout_summary.dart';
import 'account_controller.dart';
import 'coach_gate.dart';
import 'history_store.dart';
import 'library_store.dart';
import 'sync_controller.dart';
import 'workout_hooks.dart';

/// Tells the coach about this phone's finished workouts (coach-3): once a
/// workout has synced, `users/{uid}/coachEvents/{sessionId}` is written with
/// its PR count, and the server pushes the coach if they asked for it.
///
/// A finished workout is remembered ([finished], while Coach is on and an
/// account is signed in) under that account's own key
/// (`coach.events.pending.<uid>`, Ruling Q7) and written at the first sync
/// that is idle, has nothing waiting to go up and began no earlier than the
/// finish: the coach never hears of a workout their own view can't show.
/// Only the signed-in account's entries are looked at, so one account's
/// workout is never written under another. An entry is dropped after
/// [maxAge], when the link is gone, or when it is written; a failure keeps it
/// for the next sync. At most [maxPending] are kept per account.
class CoachWorkoutEvents {
  CoachWorkoutEvents({
    required SharedPreferences prefs,
    required AccountController account,
    required CoachGate gate,
    required SyncController sync,
    required HistoryStore history,
    required LibraryStore library,
    required CoachLinks links,
    required CoachEvents events,
  })  : _prefs = prefs,
        _account = account,
        _gate = gate,
        _sync = sync,
        _history = history,
        _library = library,
        _links = links,
        _events = events {
    _sync.addListener(_kick);
    _gate.addListener(_kick);
    _account.addListener(_kick);
    _kick();
  }

  /// The prefs key prefix; the account's uid follows.
  static const keyPrefix = 'coach.events.pending.';
  static const maxPending = 20;
  static const maxAge = Duration(hours: 12);
  static const linkTimeout = Duration(seconds: 15);

  final SharedPreferences _prefs;
  final AccountController _account;
  final CoachGate _gate;
  final SyncController _sync;
  final HistoryStore _history;
  final LibraryStore _library;
  final CoachLinks _links;
  final CoachEvents _events;

  bool _disposed = false;
  bool _running = false;
  bool _again = false;
  Future<void> _run = Future.value();

  /// The account whose workouts are looked at: signed in, with a uid.
  String? get _uid => _account.status == AccountStatus.signedIn ? _account.user?.uid : null;

  /// Completes when no run is going (tests).
  Future<void> get idle async {
    while (_running) {
      await _run;
    }
  }

  /// Remembers that [sessionId] has just finished, if its account has a
  /// reason to tell a coach.
  Future<void> finished(String sessionId) async {
    final uid = _uid;
    if (uid == null || !_gate.enabled || _disposed) return;
    final entries = _read(uid).where((e) => e.id != sessionId).toList()
      ..add(_Entry(sessionId, clock.now().millisecondsSinceEpoch));
    await _write(uid, entries.length > maxPending ? entries.sublist(entries.length - maxPending) : entries);
  }

  // One run at a time; a notice that arrives during one makes another follow.
  void _kick() {
    if (_disposed) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _run = _loop();
  }

  Future<void> _loop() async {
    try {
      do {
        _again = false;
        try {
          await _once();
        } catch (e) {
          debugPrint('Coach workout events: $e');
        }
      } while (_again && !_disposed);
    } finally {
      _running = false;
    }
  }

  Future<void> _once() async {
    await _dropExpired();
    final uid = _uid;
    if (uid == null || !_gate.enabled || _disposed) return;
    final entries = _read(uid);
    if (entries.isEmpty || _sync.isSyncing || _sync.pending != 0) return;
    final synced = _sync.lastSyncedAt;
    if (synced == null) return;
    for (final e in entries) {
      if (_disposed || _uid != uid || !_gate.enabled) return;
      if (synced.millisecondsSinceEpoch < e.finishedAtMs) continue;
      try {
        final link = await _firstLink(uid);
        // The account may have changed while waiting: nothing is written.
        if (_disposed || _uid != uid) return;
        if (link != null && link.active) {
          final prs = await _recordCount(e.id);
          if (_disposed || _uid != uid) return;
          if (prs != null) {
            await _events
                .workoutFinished(uid, e.id, finishedAtMs: e.finishedAtMs, prs: prs.clamp(0, 100))
                .timeout(linkTimeout);
          }
        }
        // Written, or nobody to tell, or no workout left to count.
        await _remove(uid, e.id);
      } catch (err) {
        debugPrint('Coach workout event kept for the next sync: $err');
      }
    }
  }

  /// The coach link's first answer, within [linkTimeout]. Listened to by
  /// hand: `Stream.first` waits for the source's cancel, which a stream built
  /// with `async*` may not finish.
  Future<CoachLink?> _firstLink(String uid) {
    final answer = Completer<CoachLink?>();
    StreamSubscription<CoachLink?>? sub;
    sub = _links.coachOf(uid).listen(
      (link) {
        if (!answer.isCompleted) answer.complete(link);
        unawaited(sub?.cancel());
      },
      onError: (Object e, StackTrace st) {
        if (!answer.isCompleted) answer.completeError(e, st);
        unawaited(sub?.cancel());
      },
      onDone: () {
        if (!answer.isCompleted) answer.completeError(StateError('The coach link stream ended.'));
      },
    );
    return answer.future.timeout(linkTimeout, onTimeout: () {
      unawaited(sub?.cancel());
      throw TimeoutException('The coach link took too long.', linkTimeout);
    });
  }

  /// How many records workout [id] set, as its summary counts them; null
  /// when it isn't a finished workout any more.
  Future<int?> _recordCount(String id) async {
    var session = _history.sessionById(id);
    if (session == null || !session.isFinished) {
      await _history.applyFinished(id);
      session = _history.sessionById(id);
    }
    if (session == null || !session.isFinished || session.isDeleted) return null;
    final subject = session;
    final before = [
      for (final s in _history.sessions)
        if (s.isFinished && !s.isDeleted && s.id != subject.id && !s.date.isAfter(subject.date)) s,
    ];
    return WorkoutSummary.recordsOf(
      subject,
      _history.setsFor(id),
      before,
      _history.setsBySession,
      // As the summary passes it: assisted reps by reps alone.
      isAssisted: (exerciseId) => _library.find(exerciseId)?.tracking == ExerciseTracking.assisted,
    ).length;
  }

  List<_Entry> _read(String uid) {
    final raw = _prefs.getString('$keyPrefix$uid');
    if (raw == null) return const [];
    try {
      return [
        for (final j in jsonDecode(raw) as List)
          _Entry(
            (j as Map)['id'] as String,
            (j['at'] as num).toInt(),
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _write(String uid, List<_Entry> entries) async {
    final key = '$keyPrefix$uid';
    if (entries.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, jsonEncode([for (final e in entries) {'id': e.id, 'at': e.finishedAtMs}]));
    }
  }

  Future<void> _remove(String uid, String id) async =>
      _write(uid, _read(uid).where((e) => e.id != id).toList());

  /// Entries past [maxAge], of every account that has any.
  Future<void> _dropExpired() async {
    final cutoff = clock.now().subtract(maxAge).millisecondsSinceEpoch;
    for (final key in _prefs.getKeys().where((k) => k.startsWith(keyPrefix)).toList()) {
      final uid = key.substring(keyPrefix.length);
      final all = _read(uid);
      final kept = all.where((e) => e.finishedAtMs >= cutoff).toList();
      if (kept.length != all.length) await _write(uid, kept);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sync.removeListener(_kick);
    _gate.removeListener(_kick);
    _account.removeListener(_kick);
  }
}

class _Entry {
  const _Entry(this.id, this.finishedAtMs);
  final String id;
  final int finishedAtMs;
}

/// [inner], and the coach hearing of each finished workout.
class CoachEventHooks implements WorkoutHooks {
  CoachEventHooks(this._inner, this._events);

  final WorkoutHooks _inner;
  final CoachWorkoutEvents _events;

  @override
  Future<void> started(String sessionId) => _inner.started(sessionId);

  @override
  void setSaved(String sessionId) => _inner.setSaved(sessionId);

  @override
  Future<void> finished(String sessionId) async {
    await _inner.finished(sessionId);
    try {
      await _events.finished(sessionId);
    } catch (e) {
      // Logging never fails because the coach couldn't be told.
      debugPrint('Coach workout event not kept: $e');
    }
  }

  @override
  bool isWrittenHere(WorkoutSession session) => _inner.isWrittenHere(session);

  @override
  Future<void> continueHere(String sessionId) => _inner.continueHere(sessionId);
}
