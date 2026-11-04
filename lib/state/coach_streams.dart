import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../models/coach_link.dart';
import '../models/public_profile.dart';
import '../services/cloud/coach_links.dart';
import '../services/cloud/public_profiles.dart';
import 'account_controller.dart';
import 'coach_gate.dart';

/// The signed-in lifter's coach, for Settings › Account › Coach.
sealed class MyCoach {
  const MyCoach();
}

class MyCoachLoading extends MyCoach {
  const MyCoachLoading();
}

class NoCoach extends MyCoach {
  const NoCoach();
}

class HasCoach extends MyCoach {
  const HasCoach(this.link, this.coach);
  final CoachLink link;

  /// Null until the coach's profile arrives, or when they have none.
  final PublicProfile? coach;
}

class MyCoachError extends MyCoach {
  const MyCoachError(this.error);
  final Object error;
}

class ClientSummary {
  const ClientSummary(this.link, this.profile);
  final CoachLink link;
  final PublicProfile? profile;
}

/// The uid both streams follow: the signed-in account while Coach is on
/// (fleet switch and allow-list, Ruling 7), otherwise none.
String? _followedUid(AccountController account, CoachGate gate) =>
    gate.enabled && account.status == AccountStatus.signedIn ? account.user?.uid : null;

/// Runs [onUid] now and each time the followed uid changes. The returned
/// function stops it.
VoidCallback _follow(AccountController account, CoachGate gate, void Function(String? uid) onUid) {
  var started = false;
  String? current;
  void check() {
    final next = _followedUid(account, gate);
    if (started && next == current) return;
    started = true;
    current = next;
    onUid(next);
  }

  account.addListener(check);
  gate.addListener(check);
  check();
  return () {
    account.removeListener(check);
    gate.removeListener(check);
  };
}

/// Cancels what a stream of one uid held.
Future<void> _cancelAll(Iterable<StreamSubscription<Object?>?> subs) =>
    Future.wait([for (final s in subs) ?s?.cancel()]);

/// How long to wait before listening again after a stream ended or failed:
/// FlutterFire's `snapshots()` delivers its error and then closes, so without
/// this a failed listener stays dead until the account or gate changes.
const _retryFirst = Duration(seconds: 2);
const _retryCap = Duration(minutes: 5);

/// A subscription that lived this long was healthy: the next failure starts
/// the backoff over. (A link event alone proves nothing: its profile watch
/// may be what keeps failing.)
const _healthyFor = Duration(minutes: 1);

/// The coach of the signed-in lifter and their profile. Sign-out and the gate
/// going off emit [NoCoach] first and cancel the Firestore listener after
/// (the controller is synchronous), so the screen never sees a permission
/// error from a listener that has lost its account.
Stream<MyCoach> myCoachStream({
  required AccountController account,
  required CoachGate gate,
  required CoachLinks links,
  required PublicProfiles profiles,
}) {
  late final StreamController<MyCoach> out;
  VoidCallback? unfollow;
  StreamSubscription<CoachLink?>? linkSub;
  StreamSubscription<PublicProfile?>? profileSub;
  String? profileOf;
  PublicProfile? profile;

  // Whose [profile] is: it survives a retry for the same coach, so the name
  // doesn't vanish for a moment.
  String? profileFor;
  CoachLink? latest;
  Timer? timer;
  var delay = _retryFirst;
  DateTime? since;

  void cancelSubs() {
    unawaited(_cancelAll([linkSub, profileSub]));
    linkSub = profileSub = null;
    profileOf = null;
    latest = null;
  }

  void stop() {
    cancelSubs();
    profile = null;
    profileFor = null;
    timer?.cancel();
    timer = null;
    delay = _retryFirst;
  }

  late void Function(String uid) subscribe;

  // One pending retry at a time, whichever stream asked; it listens to
  // everything again for the same account.
  void retryLater(String uid) {
    if (timer != null) return;
    final at = since;
    if (at != null && clock.now().difference(at) >= _healthyFor) delay = _retryFirst;
    timer = Timer(delay, () {
      timer = null;
      subscribe(uid);
    });
    delay = Duration(milliseconds: math.min(delay.inMilliseconds * 2, _retryCap.inMilliseconds));
  }

  void onLink(String uid, CoachLink? link) {
    if (link == null) {
      unawaited(_cancelAll([profileSub]));
      profileSub = null;
      profileOf = null;
      profile = null;
      profileFor = null;
      latest = null;
      out.add(const NoCoach());
      return;
    }
    latest = link;
    if (profileOf != link.coachUid) {
      unawaited(_cancelAll([profileSub]));
      profileOf = link.coachUid;
      if (profileFor != link.coachUid) profile = null;
      profileFor = link.coachUid;
      profileSub = profiles.watch(link.coachUid).listen(
        (p) {
          profile = p;
          final l = latest;
          if (profileOf == link.coachUid && l != null) out.add(HasCoach(l, p));
        },
        onError: (Object e) {
          debugPrint("Couldn't read the coach's profile: $e");
          retryLater(uid);
        },
        onDone: () => retryLater(uid),
        cancelOnError: false,
      );
    }
    out.add(HasCoach(link, profile));
  }

  subscribe = (uid) {
    cancelSubs();
    since = clock.now();
    linkSub = links.coachOf(uid).listen(
      (l) => onLink(uid, l),
      onError: (Object e) {
        out.add(MyCoachError(e));
        retryLater(uid);
      },
      onDone: () => retryLater(uid),
      cancelOnError: false,
    );
  };

  out = StreamController<MyCoach>(
    sync: true,
    onListen: () {
      unfollow = _follow(account, gate, (uid) {
        if (uid == null) {
          // First, so a listener that is about to lose its permission is
          // already unseen when it does.
          out.add(const NoCoach());
          stop();
          return;
        }
        stop();
        out.add(const MyCoachLoading());
        subscribe(uid);
      });
    },
    onCancel: () {
      unfollow?.call();
      stop();
    },
  );
  return out.stream;
}

/// The coach's active clients with their profiles, newest link first. Null
/// while the first snapshot of an account is awaited (so the screen shows
/// progress, not "Invite your first client"); empty at once on sign-out or the
/// gate going off, before the listener is cancelled.
Stream<List<ClientSummary>?> myClientsStream({
  required AccountController account,
  required CoachGate gate,
  required CoachLinks links,
  required PublicProfiles profiles,
}) {
  late final StreamController<List<ClientSummary>?> out;
  VoidCallback? unfollow;
  StreamSubscription<List<CoachLink>>? linkSub;
  var current = const <CoachLink>[];
  final profileSubs = <String, StreamSubscription<PublicProfile?>>{};
  final known = <String, PublicProfile?>{};
  Timer? timer;
  var delay = _retryFirst;
  DateTime? since;

  void emit() {
    final sorted = [...current]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    out.add([for (final l in sorted) ClientSummary(l, known[l.clientUid])]);
  }

  // A retry keeps the list and the profiles already known until the new
  // snapshot replaces them.
  void cancelSubs() {
    unawaited(_cancelAll([linkSub, ...profileSubs.values]));
    linkSub = null;
    profileSubs.clear();
  }

  void stop() {
    cancelSubs();
    known.clear();
    current = const [];
    timer?.cancel();
    timer = null;
    delay = _retryFirst;
  }

  late void Function(String uid) subscribe;

  void retryLater(String uid) {
    if (timer != null) return;
    final at = since;
    if (at != null && clock.now().difference(at) >= _healthyFor) delay = _retryFirst;
    timer = Timer(delay, () {
      timer = null;
      subscribe(uid);
    });
    delay = Duration(milliseconds: math.min(delay.inMilliseconds * 2, _retryCap.inMilliseconds));
  }

  void onLinks(String uid, List<CoachLink> list) {
    current = list;
    final want = {for (final l in list) l.clientUid};
    for (final c in profileSubs.keys.where((u) => !want.contains(u)).toList()) {
      unawaited(profileSubs.remove(c)!.cancel());
    }
    known.removeWhere((c, _) => !want.contains(c));
    for (final c in want.where((u) => !profileSubs.containsKey(u))) {
      profileSubs[c] = profiles.watch(c).listen(
        (p) {
          known[c] = p;
          if (current.any((l) => l.clientUid == c)) emit();
        },
        onError: (Object e) {
          debugPrint("Couldn't read a client's profile: $e");
          retryLater(uid);
        },
        onDone: () => retryLater(uid),
        cancelOnError: false,
      );
    }
    emit();
  }

  subscribe = (uid) {
    cancelSubs();
    since = clock.now();
    linkSub = links.clientsOf(uid).listen(
      (l) => onLinks(uid, l),
      // The last list stays until the retry's first snapshot replaces it.
      onError: (Object e) {
        debugPrint("Couldn't read the client list: $e");
        retryLater(uid);
      },
      onDone: () => retryLater(uid),
      cancelOnError: false,
    );
  };

  out = StreamController<List<ClientSummary>?>(
    sync: true,
    onListen: () {
      unfollow = _follow(account, gate, (uid) {
        if (uid == null) {
          out.add(const []);
          stop();
          return;
        }
        stop();
        // A direct switch of account must not leave the last one's clients.
        out.add(null);
        subscribe(uid);
      });
    },
    onCancel: () {
      unfollow?.call();
      stop();
    },
  );
  return out.stream;
}
