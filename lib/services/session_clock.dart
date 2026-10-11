import 'dart:math' as math;

import '../models/workout_session.dart';

/// Honest workout time (roadmap P3 item 6): how long the lifter has been
/// working out, without the time the workout was paused or the phone was
/// put away.
///
/// active = now − start − paused seconds − any open pause
///
/// The pause is the lifter's; the away gap is automatic. When the app comes
/// back after more than [awayLimit] since anything happened ([lastActiveAt]:
/// a set logged, the app left), that whole gap is added to the paused time:
/// a workout left open overnight finishes at its real length, not 20 hours.
///
/// Pure state: the controller persists it (`workout_sessions.paused_at`,
/// `paused_seconds`, `last_active_at`) after each change. Every method takes
/// the time, so tests need no clock.
class SessionClock {
  SessionClock({required this.start, this.pausedSeconds = 0, this.pausedAt, DateTime? lastActiveAt})
      : lastActiveAt = lastActiveAt == null || lastActiveAt.isBefore(start) ? start : lastActiveAt;

  /// The clock of a workout as stored.
  factory SessionClock.of(WorkoutSession s) => SessionClock(
        start: s.date,
        pausedSeconds: s.pausedSeconds,
        pausedAt: s.pausedAt,
        lastActiveAt: s.lastActiveAt,
      );

  /// A gap longer than this since the last activity is time away.
  static const awayLimit = Duration(minutes: 30);

  /// When the workout started.
  DateTime start;

  /// Paused time already excluded, the open pause not included.
  int pausedSeconds;

  /// When the open pause began; null while the workout runs.
  DateTime? pausedAt;

  /// The last time anything happened in the workout.
  DateTime lastActiveAt;

  bool get isPaused => pausedAt != null;

  /// Seconds the open pause has lasted at [now] (0 when not paused, or if
  /// the clock moved back).
  int openPauseSeconds(DateTime now) {
    final at = pausedAt;
    return at == null ? 0 : math.max(0, now.difference(at).inSeconds);
  }

  /// Paused time at [now], the open pause included.
  int pausedSecondsAt(DateTime now) => pausedSeconds + openPauseSeconds(now);

  /// Working-out time at [now]; never negative, even if the clock moved
  /// back. While paused it is the time when the pause began: counted to
  /// that moment, not as two whole-second differences taken at [now], so a
  /// stopped clock never reads a second less as the seconds turn.
  int activeSeconds(DateTime now) {
    final at = pausedAt;
    final to = at != null && now.isAfter(at) ? at : now;
    return math.max(0, to.difference(start).inSeconds - pausedSeconds);
  }

  /// Pauses at [now]. False when already paused.
  bool pause(DateTime now) {
    if (isPaused) return false;
    pausedAt = now;
    return true;
  }

  /// Ends the open pause at [now], adding it to [pausedSeconds]; resuming is
  /// activity. False when not paused.
  bool resume(DateTime now) {
    if (!isPaused) return false;
    pausedSeconds = pausedSecondsAt(now);
    pausedAt = null;
    touch(now);
    return true;
  }

  /// Something happened at [now] (a set logged, the app left). Never moves
  /// back.
  void touch(DateTime now) {
    if (now.isAfter(lastActiveAt)) lastActiveAt = now;
  }

  /// The gap since the last activity, if it is longer than [awayLimit]:
  /// zero otherwise. While paused there is none, since the pause already
  /// excludes the time.
  Duration awayGap(DateTime now) {
    if (isPaused) return Duration.zero;
    final gap = now.difference(lastActiveAt);
    return gap > awayLimit ? gap : Duration.zero;
  }

  /// Excludes the [awayGap] at [now], if any, and returns it: the app came
  /// back after the phone was put away. The gap counts as paused time.
  Duration excludeAway(DateTime now) {
    final gap = awayGap(now);
    if (gap == Duration.zero) return gap;
    pausedSeconds += gap.inSeconds;
    lastActiveAt = now;
    return gap;
  }

  /// Moves the start to [to] (the timer was started early or late). Moving
  /// it later leaves out the time before [to], so paused time is taken to
  /// have fallen there first: the lifter who opened the workout, paused
  /// while waiting, then set the start to when they began isn't left with
  /// a clock that reads 0 until the pause is used up. Moving it earlier
  /// keeps every pause.
  void moveStart(DateTime to) {
    final later = to.difference(start).inSeconds;
    if (later > 0) pausedSeconds = math.max(0, pausedSeconds - later);
    start = to;
    touch(to);
  }

  /// The time to save when the workout finishes at [now]: an open pause is
  /// closed first, so it stays excluded.
  int finish(DateTime now) {
    resume(now);
    return activeSeconds(now);
  }
}
