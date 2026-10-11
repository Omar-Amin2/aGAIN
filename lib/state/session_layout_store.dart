import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/routine_change_set.dart';

/// Each open workout's tables (H10, H11): its exercises in their order,
/// with each one's rows and rest, in prefs under `session.order.<id>`. The
/// sets are in the database already; this is what they can't tell. So a
/// minimised workout, or one the app was closed on, comes back as it was
/// left: reordered, with exercises added or removed, and rows added,
/// removed or retyped. Cleared when the workout is finished or discarded.
///
/// No migration: v4 has no column for a workout's exercise order
/// (hevy-reference H10), and this is device-local, like P4's session plan.
class SessionLayoutStore {
  SessionLayoutStore(this._prefs);

  final SharedPreferences _prefs;

  static const _prefix = 'session.order.';

  static String keyFor(String sessionId) => '$_prefix$sessionId';

  /// The tables saved for [sessionId]; null when there are none, or they
  /// can't be read (they are then ignored, and the workout comes back as
  /// its routine and its sets have it).
  SessionPlan? load(String sessionId) {
    final raw = _prefs.getString(keyFor(sessionId));
    if (raw == null) return null;
    try {
      return SessionPlan.fromJson(jsonDecode(raw));
    } on FormatException catch (e) {
      debugPrint('Ignoring the saved tables of $sessionId: $e');
      return null;
    }
  }

  /// The workouts whose saved tables list an exercise: one put together
  /// (a routine's, exercises added), whether or not a set is logged yet.
  /// Launch keeps those open with nothing logged (`main`'s prune and
  /// `HistoryStore`'s `withExercises`), so the workout-in-progress bar
  /// still has a minimised workout after the app was closed on it (owner
  /// feedback, UX round 2: minimising never ends a workout).
  Set<String> withExercises() => {
        for (final key in _prefs.getKeys())
          if (key.startsWith(_prefix) && (load(key.substring(_prefix.length))?.exercises.isNotEmpty ?? false))
            key.substring(_prefix.length),
      };

  Future<void> save(String sessionId, SessionPlan plan) =>
      _prefs.setString(keyFor(sessionId), jsonEncode(plan.toJson()));

  Future<void> clear(String sessionId) => _prefs.remove(keyFor(sessionId));
}
