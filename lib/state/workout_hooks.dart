import '../models/workout_session.dart';

/// What a workout tells the rest of the app while it runs, without knowing
/// who listens: the seam sync uses (`SyncWorkoutHooks` in
/// `sync_controller.dart`), so the workout's own code holds one line per
/// moment and nothing about accounts or the network.
///
/// - [started]: the workout's row is written. Sync makes this phone its
///   writer (`device_id`, money.md §3.6).
/// - [setSaved]: a set is stored. Sync uploads it a moment later, so every
///   set is backed up as it happens.
/// - [finished]: the workout is saved. Sync numbers its sets again when
///   two phones logged it (`finishNumbers`), then syncs at once.
/// - [isWrittenHere] and [continueHere]: a workout in progress whose writer
///   is another phone shows "In progress on another phone" until the lifter
///   continues it here.
///
/// None of them throws, and logging never waits on the network: [started]
/// and [finished] write to the database only.
abstract class WorkoutHooks {
  const WorkoutHooks();

  /// Does nothing: tests without sync, and a phone where it never starts.
  static const WorkoutHooks none = _NoHooks();

  Future<void> started(String sessionId);

  void setSaved(String sessionId);

  Future<void> finished(String sessionId);

  /// Whether [session] is this phone's to write (it started it, continued
  /// it here, or nobody claimed it yet).
  bool isWrittenHere(WorkoutSession session);

  /// "Continue here": this phone becomes the writer of [sessionId]; the
  /// other phone closes it at its next sync.
  Future<void> continueHere(String sessionId);
}

class _NoHooks extends WorkoutHooks {
  const _NoHooks();

  @override
  Future<void> started(String sessionId) async {}

  @override
  void setSaved(String sessionId) {}

  @override
  Future<void> finished(String sessionId) async {}

  @override
  bool isWrittenHere(WorkoutSession session) => true;

  @override
  Future<void> continueHere(String sessionId) async {}
}
