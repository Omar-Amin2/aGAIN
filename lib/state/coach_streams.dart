import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../models/checkin.dart';
import '../models/coach_link.dart';
import '../models/coach_program.dart';
import '../models/public_profile.dart';
import '../services/cloud/checkin_requests.dart';
import '../services/cloud/coach_links.dart';
import '../services/cloud/coach_programs.dart';
import '../services/cloud/public_profiles.dart';
import 'account_controller.dart';
import 'backoff.dart';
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

/// Effective coaching roles for [profile]: explicit role flags plus any active
/// links (so existing linked accounts keep their role before saving flags).
({bool isCoach, bool isClient}) effectiveCoachingRoles({
  PublicProfile? profile,
  MyCoach? myCoach,
  List<ClientSummary>? clients,
}) => (
  isCoach: (profile?.isCoach ?? false) || (clients?.isNotEmpty ?? false),
  isClient: (profile?.isClient ?? false) || myCoach is HasCoach,
);

/// The uid a stream follows: the signed-in account while Coach is on,
/// otherwise none. A client's streams need the fleet switch; a coach's
/// ([asCoach]) follows [CoachGate.canCoach], which is the same switch today.
String? _followedUid(AccountController account, CoachGate gate, {bool asCoach = false}) =>
    (asCoach ? gate.canCoach : gate.enabled) && account.status == AccountStatus.signedIn ? account.user?.uid : null;

/// Runs [onUid] now and each time the followed uid changes. The returned
/// function stops it.
VoidCallback followCoachAccount(AccountController account, CoachGate gate, void Function(String? uid) onUid,
    {bool asCoach = false}) {
  var started = false;
  String? current;
  void check() {
    final next = _followedUid(account, gate, asCoach: asCoach);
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
  final backoff = Backoff();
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
    backoff.reset();
  }

  late void Function(String uid) subscribe;

  // One pending retry at a time, whichever stream asked; it listens to
  // everything again for the same account.
  void retryLater(String uid) {
    if (timer != null) return;
    timer = Timer(backoff.next(since), () {
      timer = null;
      subscribe(uid);
    });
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
      unfollow = followCoachAccount(account, gate, (uid) {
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
  final backoff = Backoff();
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
    backoff.reset();
  }

  late void Function(String uid) subscribe;

  void retryLater(String uid) {
    if (timer != null) return;
    timer = Timer(backoff.next(since), () {
      timer = null;
      subscribe(uid);
    });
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
      unfollow = followCoachAccount(account, gate, (uid) {
        if (uid == null) {
          out.add(const []);
          stop();
          return;
        }
        stop();
        // A direct switch of account must not leave the last one's clients.
        out.add(null);
        subscribe(uid);
      }, asCoach: true);
    },
    onCancel: () {
      unfollow?.call();
      stop();
    },
  );
  return out.stream;
}

/// The programs coaches sent to the signed-in client that wait to be started,
/// newest first. Empty at once on sign-out or the gate going off, before the
/// listener is cancelled; resubscribes with [Backoff] after an error, keeping
/// the last list meanwhile.
///
/// Only sends of the active link made since it began are kept (Ruling P8): no
/// card from a coach the client has left, nor from before a re-link. Without
/// an active link the list is empty.
Stream<List<PendingProgram>> pendingProgramsStream({
  required AccountController account,
  required CoachGate gate,
  required CoachPrograms programs,
  required CoachLinks links,
}) => _ofActiveLink<PendingProgram>(
  account: account,
  gate: gate,
  links: links,
  what: 'pending programs',
  source: programs.pendingFor,
  keep: (p, l) => p.linkId == l.id && !p.sentAt.isBefore(l.createdAt),
  newestFirst: (a, b) => b.sentAt.compareTo(a.sentAt),
).map((sends) => sends ?? const []);

/// The check-ins coaches ask the signed-in client for that are still open,
/// newest first. As [pendingProgramsStream]: only requests of the active link
/// made since it began (no card from a coach the client has left, nor from
/// before a re-link); empty without Coach, without an active link, at once on
/// sign-out and on the gate going off. Null while an account's first answer
/// is awaited, so the Check-in screen can tell "not here yet" from "not open".
Stream<List<PendingCheckin>?> openCheckinsStream({
  required AccountController account,
  required CoachGate gate,
  required CheckinRequests requests,
  required CoachLinks links,
}) => _ofActiveLink<PendingCheckin>(
  account: account,
  gate: gate,
  links: links,
  what: 'check-in requests',
  source: requests.openFor,
  keep: (r, l) => r.isOpen && r.linkId == l.id && !r.createdAt.isBefore(l.createdAt),
  newestFirst: (a, b) => b.createdAt.compareTo(a.createdAt),
);

/// What a client's own account holds for a coach ([source], read by uid),
/// narrowed to the active link's [keep] and sorted, once both the items and
/// the link are known (null before, for each account followed). Resubscribes
/// with [Backoff] after an error, keeping the last list meanwhile.
Stream<List<T>?> _ofActiveLink<T>({
  required AccountController account,
  required CoachGate gate,
  required CoachLinks links,
  required String what,
  required Stream<List<T>> Function(String uid) source,
  required bool Function(T item, CoachLink link) keep,
  required int Function(T a, T b) newestFirst,
}) {
  late final StreamController<List<T>?> out;
  VoidCallback? unfollow;
  StreamSubscription<List<T>>? programSub;
  StreamSubscription<CoachLink?>? linkSub;
  var sends = <T>[];
  CoachLink? link;
  var linkKnown = false;
  var programsKnown = false;
  Timer? timer;
  final backoff = Backoff();
  DateTime? since;

  void emit() {
    if (!programsKnown || !linkKnown) return;
    final l = link;
    out.add([
      for (final p in sends)
        if (l != null && keep(p, l)) p,
    ]..sort(newestFirst));
  }

  void cancelSubs() {
    unawaited(_cancelAll([programSub, linkSub]));
    programSub = linkSub = null;
  }

  void stop() {
    cancelSubs();
    sends = <T>[];
    link = null;
    linkKnown = false;
    programsKnown = false;
    timer?.cancel();
    timer = null;
    backoff.reset();
  }

  late void Function(String uid) subscribe;

  void retryLater(String uid) {
    if (timer != null) return;
    timer = Timer(backoff.next(since), () {
      timer = null;
      subscribe(uid);
    });
  }

  subscribe = (uid) {
    cancelSubs();
    since = clock.now();
    // The last list stays until the retry's first snapshot replaces it.
    programSub = source(uid).listen(
      (l) {
        sends = l;
        programsKnown = true;
        emit();
      },
      onError: (Object e) {
        debugPrint("Couldn't read the $what: $e");
        retryLater(uid);
      },
      onDone: () => retryLater(uid),
      cancelOnError: false,
    );
    linkSub = links.coachOf(uid).listen(
      (l) {
        link = l;
        linkKnown = true;
        emit();
      },
      onError: (Object e) {
        debugPrint("Couldn't read the coach link: $e");
        retryLater(uid);
      },
      onDone: () => retryLater(uid),
      cancelOnError: false,
    );
  };

  out = StreamController<List<T>?>(
    sync: true,
    onListen: () {
      unfollow = followCoachAccount(account, gate, (uid) {
        if (uid == null) {
          out.add(<T>[]);
          stop();
          return;
        }
        stop();
        // A direct switch of account must not leave the last one's sends.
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
