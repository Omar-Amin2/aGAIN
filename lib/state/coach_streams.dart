import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/coach_link.dart';
import '../models/public_profile.dart';
import '../services/cloud/coach_links.dart';
import '../services/cloud/public_profiles.dart';
import 'account_controller.dart';
import 'coach_gate.dart';

/// The signed-in lifter's coach, for Settings › Coach.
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
  CoachLink? latest;

  void stop() {
    unawaited(_cancelAll([linkSub, profileSub]));
    linkSub = profileSub = null;
    profileOf = null;
    profile = null;
    latest = null;
  }

  void onLink(CoachLink? link) {
    if (link == null) {
      unawaited(_cancelAll([profileSub]));
      profileSub = null;
      profileOf = null;
      profile = null;
      out.add(const NoCoach());
      return;
    }
    if (profileOf != link.coachUid) {
      unawaited(_cancelAll([profileSub]));
      profileOf = link.coachUid;
      profile = null;
      profileSub = profiles.watch(link.coachUid).listen(
        (p) {
          profile = p;
          // The link this profile belongs to is the latest one seen.
          if (profileOf == link.coachUid && !out.isClosed) out.add(HasCoach(latest ?? link, p));
        },
        onError: (Object e) => debugPrint("Couldn't read the coach's profile: $e"),
        cancelOnError: false,
      );
    }
    latest = link;
    out.add(HasCoach(link, profile));
  }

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
        linkSub = links.coachOf(uid).listen(
          onLink,
          onError: (Object e) => out.add(MyCoachError(e)),
          cancelOnError: false,
        );
      });
    },
    onCancel: () {
      unfollow?.call();
      stop();
    },
  );
  return out.stream;
}

/// The coach's active clients with their profiles, newest link first. Empty at
/// once on sign-out or the gate going off, before the listener is cancelled.
Stream<List<ClientSummary>> myClientsStream({
  required AccountController account,
  required CoachGate gate,
  required CoachLinks links,
  required PublicProfiles profiles,
}) {
  late final StreamController<List<ClientSummary>> out;
  VoidCallback? unfollow;
  StreamSubscription<List<CoachLink>>? linkSub;
  var current = const <CoachLink>[];
  final profileSubs = <String, StreamSubscription<PublicProfile?>>{};
  final known = <String, PublicProfile?>{};

  void emit() {
    final sorted = [...current]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    out.add([for (final l in sorted) ClientSummary(l, known[l.clientUid])]);
  }

  void stop() {
    unawaited(_cancelAll([linkSub, ...profileSubs.values]));
    linkSub = null;
    profileSubs.clear();
    known.clear();
    current = const [];
  }

  void onLinks(List<CoachLink> list) {
    current = list;
    final want = {for (final l in list) l.clientUid};
    for (final uid in profileSubs.keys.where((u) => !want.contains(u)).toList()) {
      unawaited(profileSubs.remove(uid)!.cancel());
      known.remove(uid);
    }
    for (final uid in want.where((u) => !profileSubs.containsKey(u))) {
      profileSubs[uid] = profiles.watch(uid).listen(
        (p) {
          known[uid] = p;
          if (current.any((l) => l.clientUid == uid)) emit();
        },
        onError: (Object e) => debugPrint("Couldn't read a client's profile: $e"),
        cancelOnError: false,
      );
    }
    emit();
  }

  out = StreamController<List<ClientSummary>>(
    sync: true,
    onListen: () {
      unfollow = _follow(account, gate, (uid) {
        if (uid == null) {
          out.add(const []);
          stop();
          return;
        }
        stop();
        linkSub = links.clientsOf(uid).listen(
          onLinks,
          // The last list stays; the next snapshot replaces it.
          onError: (Object e) => debugPrint("Couldn't read the client list: $e"),
          cancelOnError: false,
        );
      });
    },
    onCancel: () {
      unfollow?.call();
      stop();
    },
  );
  return out.stream;
}
