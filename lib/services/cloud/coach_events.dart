import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';

/// What this phone tells the coach about its own workouts (coach-3): one
/// document per finished workout in `users/{uid}/coachEvents/{sessionId}`,
/// which a server trigger turns into the coach's push. No set, weight or
/// note is in it: only that a workout finished and how many records it set.
abstract interface class CoachEvents {
  /// Writes the event of [sessionId] ([finishedAtMs] in epoch milliseconds,
  /// [prs] the records it set). Completes when the write is done, or was
  /// already: a workout's event is written once. Throws when it couldn't be.
  Future<void> workoutFinished(String uid, String sessionId, {required int finishedAtMs, required int prs});

  /// Tells the coach that [photoIds] (1 to 20, each at most 128 characters)
  /// were shared with them, in `users/{uid}/coachEvents/{eventId}`. No image
  /// or note is in it. Throws when it couldn't be written within
  /// [FirestoreCoachEvents.timeout]; an [eventId] already written counts as
  /// done.
  Future<void> photosShared(String uid, String eventId, List<String> photoIds);
}

/// The real one: exactly the fields `validCoachEvent` in firestore.rules
/// allows (`kind`, `finishedAt` int milliseconds, `prs` 0..100, `at` the
/// server's time of the write). Fails within [timeout] offline.
///
/// The rules allow `create` only, so a document that exists makes the write
/// an update and it is denied: `permission-denied` is how "already written"
/// answers, and counts as done.
class FirestoreCoachEvents implements CoachEvents {
  FirestoreCoachEvents(this._cloud);

  final CloudBootstrap _cloud;

  static const timeout = Duration(seconds: 15);

  @override
  Future<void> workoutFinished(String uid, String sessionId, {required int finishedAtMs, required int prs}) async {
    if (!await _cloud.ready) throw StateError('The cloud is unavailable.');
    try {
      await FirebaseFirestore.instance.doc('users/$uid/coachEvents/$sessionId').set({
        'kind': 'workoutFinished',
        'finishedAt': finishedAtMs,
        'prs': prs,
        'at': FieldValue.serverTimestamp(),
      }).timeout(timeout);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      // Also what a real denial looks like (rules not deployed, a shape the
      // rules refuse): counted as done, so leave a trace.
      debugPrint('coachEvents/$sessionId: permission-denied, counted as already written');
    }
  }

  @override
  Future<void> photosShared(String uid, String eventId, List<String> photoIds) async {
    if (!await _cloud.ready) throw StateError('The cloud is unavailable.');
    try {
      await FirebaseFirestore.instance.doc('users/$uid/coachEvents/$eventId').set({
        'kind': 'photosShared',
        'photoIds': photoIds,
        'at': FieldValue.serverTimestamp(),
      }).timeout(timeout);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      debugPrint('coachEvents/$eventId: permission-denied, counted as already written');
    }
  }
}

/// In memory, for tests. Refuses a second write of an id, as the rules do
/// (the real one reports that as done; a test sees it as a failure).
class FakeCoachEvents implements CoachEvents {
  final List<({String uid, String sessionId, int finishedAtMs, int prs})> written = [];

  /// The next this many writes fail, as offline.
  int failNext = 0;

  /// Calls made, failed ones included.
  int calls = 0;

  @override
  Future<void> workoutFinished(String uid, String sessionId, {required int finishedAtMs, required int prs}) async {
    calls++;
    if (failNext > 0) {
      failNext--;
      throw StateError('offline');
    }
    if (prs < 0 || prs > 100) throw StateError('permission-denied');
    if (written.any((w) => w.uid == uid && w.sessionId == sessionId)) {
      throw StateError('permission-denied');
    }
    written.add((uid: uid, sessionId: sessionId, finishedAtMs: finishedAtMs, prs: prs));
  }

  /// The photo shares written, in order.
  final List<({String uid, String eventId, List<String> photoIds})> photoEvents = [];

  @override
  Future<void> photosShared(String uid, String eventId, List<String> photoIds) async {
    calls++;
    if (failNext > 0) {
      failNext--;
      throw StateError('offline');
    }
    if (photoIds.isEmpty || photoIds.length > 20 || photoIds.any((id) => id.length > 128)) {
      throw StateError('permission-denied');
    }
    if (photoEvents.any((w) => w.uid == uid && w.eventId == eventId)) throw StateError('permission-denied');
    photoEvents.add((uid: uid, eventId: eventId, photoIds: List.unmodifiable(photoIds)));
  }
}
