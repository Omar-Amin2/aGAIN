import 'dart:async';

import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/coach_link.dart';
import 'coach_api.dart';
import 'public_profiles.dart';

/// The live view of `coachLinks` (spec §4). Creating, accepting and the
/// coach's ending go through [CoachApi]; the client's own two writes are
/// direct, as firestore.rules allows them.
abstract interface class CoachLinks {
  /// The active link where [clientUid] is the client, as it changes; null when
  /// there is none.
  Stream<CoachLink?> coachOf(String clientUid);

  /// The active links where [coachUid] is the coach.
  Stream<List<CoachLink>> clientsOf(String coachUid);

  Future<void> setShareBody(String linkId, bool on);

  /// The client ends the link (the coach ends through `CoachApi.end`).
  Future<void> endAsClient(String linkId);
}

/// The real one. Firebase is touched only once [CloudBootstrap] is ready;
/// until then (or without it) a watch is empty and a write fails.
class FirestoreCoachLinks implements CoachLinks {
  FirestoreCoachLinks(this._cloud);

  final CloudBootstrap _cloud;

  Future<DocumentReference<Map<String, dynamic>>> _doc(String id) async {
    if (!await _cloud.ready) throw StateError('The cloud is unavailable.');
    return FirebaseFirestore.instance.doc('coachLinks/$id');
  }

  // Both lists filter on the caller's own uid, which is what the rules need to
  // prove a list readable.
  Stream<List<CoachLink>> _query(String field, String uid, {int? limit}) async* {
    if (!await _cloud.ready) {
      yield const [];
      return;
    }
    var q = FirebaseFirestore.instance
        .collection('coachLinks')
        .where(field, isEqualTo: uid)
        .where('status', isEqualTo: 'active');
    if (limit != null) q = q.limit(limit);
    yield* q.snapshots().map((s) => parseLinks(s.docs.map((d) => (d.id, d.data()))));
  }

  @override
  Stream<CoachLink?> coachOf(String clientUid) =>
      _query('clientUid', clientUid, limit: 1).map((l) => l.isEmpty ? null : l.first);

  @override
  Stream<List<CoachLink>> clientsOf(String coachUid) => _query('coachUid', coachUid);

  @override
  Future<void> setShareBody(String linkId, bool on) async =>
      (await _doc(linkId)).update({'scopes': {'body': on}});

  @override
  Future<void> endAsClient(String linkId) async =>
      (await _doc(linkId)).update({'status': 'ended', 'endedAt': FieldValue.serverTimestamp()});

  /// The documents that are links, skipping (and logging) any that aren't:
  /// one odd document shouldn't take the list down.
  @visibleForTesting
  static List<CoachLink> parseLinks(Iterable<(String, Map<String, Object?>)> docs) {
    final out = <CoachLink>[];
    for (final (id, data) in docs) {
      try {
        out.add(CoachLink.fromJson(id, {
          for (final e in data.entries) e.key: e.value is Timestamp ? (e.value as Timestamp).toDate() : e.value,
        }));
      } on FormatException catch (e) {
        debugPrint('Skipping a coach link: $e');
      }
    }
    return out;
  }
}

/// In memory, with what firestore.rules allows.
class FakeCoachLinks implements CoachLinks {
  final _links = <String, CoachLink>{};
  final _changes = StreamController<void>.broadcast(sync: true);
  final _errors = StreamController<(Object, bool)>.broadcast(sync: true);

  /// Open `coachOf` and `clientsOf` listeners, so a test can tell whether a
  /// stream was still listening when something happened.
  int listeners = 0;

  /// As Firestore offline: a write applies here at once and its future
  /// completes only when the server answers ([reconnect]).
  bool offline = false;

  /// Every write fails at once, as the rules refusing it would.
  bool failWrites = false;

  final _unacked = <(Completer<void>, void Function())>[];

  /// The server answers every write made [offline]: as accepted, or with
  /// [rejectWith] as a refusal, which also puts each link back as it was (as
  /// the local cache does when the server undoes a queued write). The links
  /// come back before the error is delivered, or after it with
  /// [restoreFirst] false.
  void reconnect({Object? rejectWith, bool restoreFirst = true}) {
    offline = false;
    final pending = [..._unacked];
    _unacked.clear();
    for (final (c, undo) in pending.reversed) {
      if (rejectWith == null) {
        c.complete();
      } else if (restoreFirst) {
        undo();
        c.completeError(rejectWith);
      } else {
        c.completeError(rejectWith);
        Future(undo);
      }
    }
  }

  Future<void> _ack(CoachLink before) {
    if (!offline) return Future.value();
    final c = Completer<void>();
    _unacked.add((c, () => put(before)));
    return c.future;
  }

  CoachLink? operator [](String id) => _links[id];

  Iterable<CoachLink> get all => _links.values;

  /// Adds or replaces a link, as the server would.
  void put(CoachLink link) {
    _links[link.id] = link;
    _changes.add(null);
  }

  /// Every open watch errors once. It keeps listening, unless [terminal]:
  /// then it closes after the error, as FlutterFire's `snapshots()` does.
  void failWatchers(Object error, {bool terminal = false}) => _errors.add((error, terminal));

  Stream<T> _watch<T>(T Function() read) {
    late StreamController<T> c;
    var ended = false;
    StreamSubscription<void>? changes;
    StreamSubscription<(Object, bool)>? errors;
    c = StreamController<T>(
      onListen: () {
        listeners++;
        c.add(read());
        changes = _changes.stream.listen((_) => c.add(read()));
        errors = _errors.stream.listen((e) {
          c.addError(e.$1);
          if (e.$2) {
            c.close();
            changes?.cancel();
            errors?.cancel();
            listeners--;
            ended = true;
          }
        });
      },
      onCancel: () {
        if (!ended) listeners--;
        changes?.cancel();
        errors?.cancel();
      },
    );
    return c.stream;
  }

  @override
  Stream<CoachLink?> coachOf(String clientUid) => _watch(() {
    for (final l in _links.values) {
      if (l.active && l.clientUid == clientUid) return l;
    }
    return null;
  });

  @override
  Stream<List<CoachLink>> clientsOf(String coachUid) =>
      _watch(() => [for (final l in _links.values) if (l.active && l.coachUid == coachUid) l]);

  @override
  Future<void> setShareBody(String linkId, bool on) async {
    if (failWrites) throw StateError('permission-denied');
    final l = _links[linkId];
    if (l == null || !l.active) throw StateError('permission-denied: not an active link');
    put(l.copyWith(shareBody: on));
    await _ack(l);
  }

  @override
  Future<void> endAsClient(String linkId) async {
    if (failWrites) throw StateError('permission-denied');
    final l = _links[linkId];
    if (l == null || !l.active) throw StateError('permission-denied: not an active link');
    put(l.copyWith(active: false, endedAt: clock.now()));
    await _ack(l);
  }
}

/// [CoachApi] against a [FakeCoachLinks] and [FakePublicProfiles], with the
/// server's checks in the server's order (functions/src/coach), for widget
/// and flow tests. [uid] is who is calling; null is signed out.
class FakeCoachApi implements CoachApi {
  FakeCoachApi({
    required this.links,
    required this.profiles,
    required this.uid,
    this.isCoach = true,
    this.maxClients = 50,
    this.avatarOf,
  });

  final FakeCoachLinks links;
  final FakePublicProfiles profiles;
  final String? Function() uid;

  /// The stored photo of [uid] at [version], which the server inlines into a
  /// preview as `avatarJpeg`; none by default.
  final Uint8List? Function(String uid, int version)? avatarOf;

  /// Whether the caller is on `coach_access`; only creating an invite needs it.
  bool isCoach;
  final int maxClients;

  /// Every call fails with [CoachApiError.offline].
  bool offline = false;

  static const _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  static const maxUnusedInvites = 20;
  final _invites = <String, _Invite>{};
  var _n = 0;

  @override
  String get origin => 'https://fake.invalid';

  String _caller() {
    if (offline) throw const CoachApiException(CoachApiError.offline);
    return uid() ?? (throw const CoachApiException(CoachApiError.signedOut));
  }

  @override
  Future<CoachInvite> createInvite() async {
    final me = _caller();
    if (!isCoach) throw const CoachApiException(CoachApiError.notAllowed);
    final now = clock.now();
    final unused = _invites.values.where((i) => i.coachUid == me && i.usedBy == null && i.expiresAt.isAfter(now));
    if (unused.length >= maxUnusedInvites) throw const CoachApiException(CoachApiError.tooManyInvites);
    // Eight characters of the pairing alphabet, different every time.
    var k = ++_n * 7919 + 104729;
    final raw = String.fromCharCodes([
      for (var i = 0; i < 8; i++) _alphabet.codeUnitAt((k = (k * 31 + i * 17 + 11) % 1000003) % _alphabet.length),
    ]);
    final expires = now.add(const Duration(days: 7));
    _invites[raw] = _Invite(me, expires);
    return CoachInvite(
      code: '${raw.substring(0, 4)}-${raw.substring(4)}',
      link: Uri.parse('https://againgym.web.app/c/$raw'),
      expiresAt: expires,
    );
  }

  /// The invite for [code], or the error the server gives, in its order.
  _Invite _checked(String code) {
    final raw = CoachApi.codeFrom(code);
    final invite = raw == null ? null : _invites[raw];
    if (invite == null) throw const CoachApiException(CoachApiError.invalidCode);
    if (!invite.expiresAt.isAfter(clock.now())) throw const CoachApiException(CoachApiError.expired);
    if (invite.usedBy != null) throw const CoachApiException(CoachApiError.used);
    return invite;
  }

  @override
  Future<CoachPreview> preview(String code) async {
    _caller();
    final invite = _checked(code);
    final p = profiles[invite.coachUid];
    return CoachPreview(
      uid: invite.coachUid,
      name: p?.name ?? '',
      bio: (p?.bio ?? '').isEmpty ? null : p!.bio,
      gym: (p?.gym ?? '').isEmpty ? null : p!.gym,
      avatarJpeg: p?.photoVersion == null ? null : avatarOf?.call(invite.coachUid, p!.photoVersion!),
    );
  }

  @override
  Future<String> accept(String code, {required bool body}) async {
    final me = _caller();
    final invite = _checked(code);
    final coach = invite.coachUid;
    if (coach == me) throw const CoachApiException(CoachApiError.ownCode);
    final id = '${coach}_$me';
    bool mineActive(CoachLink l) => l.active && l.clientUid == me;
    final all = [for (final l in links.all) l];
    if (all.any((l) => mineActive(l) && l.coachUid != coach)) {
      throw const CoachApiException(CoachApiError.alreadyCoached);
    }
    final existing = links[id];
    final isActive = existing != null && existing.active;
    if (!isActive && all.where((l) => l.active && l.coachUid == coach).length >= maxClients) {
      throw const CoachApiException(CoachApiError.coachFull);
    }
    invite.usedBy = me;
    if (isActive) {
      links.put(existing.copyWith(shareBody: body));
    } else {
      // New, or an ended link coming back: the server writes the whole
      // document again, so it is as new as the first time (createdAt included).
      links.put(CoachLink(
        id: id,
        coachUid: coach,
        clientUid: me,
        active: true,
        shareBody: body,
        createdAt: clock.now(),
      ));
    }
    return id;
  }

  @override
  Future<void> end(String linkId) async {
    final me = _caller();
    final l = links[linkId];
    // Unknown and not-yours are the same to the caller (Ruling 6).
    if (l == null || (l.coachUid != me && l.clientUid != me)) {
      throw const CoachApiException(CoachApiError.notYourLink);
    }
    if (!l.active) return;
    links.put(l.copyWith(active: false, endedAt: clock.now()));
  }
}

class _Invite {
  _Invite(this.coachUid, this.expiresAt);
  final String coachUid;
  final DateTime expiresAt;
  String? usedBy;
}
