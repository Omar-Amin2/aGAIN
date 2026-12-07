import 'dart:async';

import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/checkin.dart';
import '../../models/coach_link.dart';
import '../../models/coach_program.dart';
import 'backup_phone.dart' show coachDevice;
import 'checkin_requests.dart';
import 'coach_api.dart';
import 'coach_programs.dart';
import 'fake_sync_remote.dart';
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

  /// Who ended each ended link (the server's `endedBy`), by link id.
  final endedBy = <String, String>{};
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

  /// While set, [coachOf] emits nothing until it completes (a slow first
  /// answer). Read when the stream is made.
  Completer<void>? holdCoachOf;

  @override
  Stream<CoachLink?> coachOf(String clientUid) {
    final watch = _watch(() {
      for (final l in _links.values) {
        if (l.active && l.clientUid == clientUid) return l;
      }
      return null;
    });
    final hold = holdCoachOf;
    if (hold == null) return watch;
    return () async* {
      await hold.future;
      yield* watch;
    }();
  }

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
    endedBy[linkId] = l.clientUid;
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
    this.programs,
    this.templates,
    this.remote,
    this.checkins,
  });

  /// Where sends and templates are kept, for the screens that read them.
  final FakeCoachPrograms? programs;
  final FakeCoachTemplates? templates;

  /// Where check-in requests are kept, for the screens that read them.
  final FakeCheckinRequests? checkins;

  /// The clients' synced accounts: accept writes the program there as the
  /// device `coach` (functions/src/coach/programs.ts), so the client's own
  /// sync engine pulls it. Without it, accept only changes the send.
  final FakeSyncRemote? remote;

  /// Clients whose Back up & sync is off, besides what [remote] says.
  final backupOff = <String>{};

  /// What the test's calls did.
  final sent = <({String clientUid, CoachProgramPayload program})>[];
  final accepted = <String>[];
  final notify = <(String linkId, bool? workouts, bool? prs)>[];
  final savedTemplates = <CoachProgramPayload>[];

  /// The requests the coach's calls made (client, parts, now, repeat, stop).
  final checkinCalls = <({String clientUid, Set<CheckinPart> parts, bool now, bool stop})>[];

  static const maxDays = 28;
  static const maxTemplates = 100;
  final _results = <String, AcceptedProgram>{};

  final FakeCoachLinks links;
  final FakePublicProfiles profiles;
  final String? Function() uid;

  /// The stored photo of [uid] at [version], which the server inlines into a
  /// preview as `avatarJpeg`; none by default.
  final Uint8List? Function(String uid, int version)? avatarOf;

  /// Whether the server lets the caller coach. It lets any account (20 Nov);
  /// false only to test how the app takes a 403 notAllowed.
  bool isCoach;
  final int maxClients;

  /// Every call fails with [CoachApiError.offline].
  bool offline = false;

  /// What [importPlan] reads from any PDF; none answers `importOff`, which
  /// the app shows as [CoachApiError.server].
  CoachProgramPayload? importAnswer;

  /// This month's imports so far, of [importAllowance]: one that works
  /// counts, as on the server.
  int importsUsed = 0;
  static const importAllowance = 100;

  /// How many times [importPlan] was called, failures too.
  int imports = 0;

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

  /// [_caller], who must be a coach (server.ts `requireCoach`).
  String _coach() {
    final me = _caller();
    if (!isCoach) throw const CoachApiException(CoachApiError.notAllowed);
    return me;
  }

  @override
  Future<CoachInvite> createInvite() async {
    final me = _coach();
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
    links.endedBy[linkId] = me;
    links.put(l.copyWith(active: false, endedAt: clock.now()));
  }

  @override
  Future<({bool workouts, bool prs})> setNotify(String linkId, {bool? workouts, bool? prs}) async {
    final me = _coach();
    notify.add((linkId, workouts, prs));
    if (workouts == null && prs == null) throw const CoachApiException(CoachApiError.server);
    final l = links[linkId];
    if (l == null) throw const CoachApiException(CoachApiError.notYourLink);
    if (l.coachUid != me) throw const CoachApiException(CoachApiError.notYourLink);
    if (!l.active) throw const CoachApiException(CoachApiError.notLinked);
    final out = l.copyWith(notifyWorkouts: workouts, notifyPRs: prs);
    links.put(out);
    return (workouts: out.notifyWorkouts, prs: out.notifyPRs);
  }

  // ---- check-ins ------------------------------------------------------------

  static const maxCheckinsPerDay = 5;

  @override
  Future<({String? id, CheckinRepeatInfo? repeat})> requestCheckin(
    String clientUid, {
    Set<CheckinPart> parts = const {},
    bool now = false,
    ({int weekday, int minute, String tz})? repeat,
    bool stopRepeat = false,
  }) async {
    final asks = now || repeat != null;
    if (stopRepeat ? asks : !asks) throw ArgumentError('Exactly one kind of call.');
    if (asks && parts.isEmpty) throw ArgumentError.value(parts, 'parts', 'A check-in needs a part.');
    final me = _coach();
    final linkId = '${me}_$clientUid';
    final link = links[linkId];
    if (link == null || !link.active) throw const CoachApiException(CoachApiError.notLinked);
    final at = clock.now();
    final store = checkins;
    if (now && store != null) {
      final dayStart = DateTime.utc(at.toUtc().year, at.toUtc().month, at.toUtc().day);
      final today = store.of(clientUid).where((r) => r.linkId == linkId && !r.createdAt.toUtc().isBefore(dayStart));
      if (today.length >= maxCheckinsPerDay) throw const CoachApiException(CoachApiError.tooManyCheckins);
    }
    checkinCalls.add((clientUid: clientUid, parts: parts, now: now, stop: stopRepeat));
    if (stopRepeat) {
      links.put(link.copyWith(clearCheckinRepeat: true));
      return (id: null, repeat: null);
    }
    String? id;
    if (now) {
      id = 'checkin-${++_n}';
      if (store != null) {
        for (final r in store.of(clientUid).where((r) => r.linkId == linkId && r.isOpen)) {
          store.put(clientUid, r.copyWith(status: 'replaced'));
        }
        store.put(
          clientUid,
          PendingCheckin(
            id: id,
            linkId: linkId,
            coachName: profiles[me]?.name ?? '',
            parts: parts,
            createdAt: at,
            dueAt: at,
          ),
        );
      }
    }
    if (repeat == null) return (id: id, repeat: null);
    // The profile's zone wins over the body's, as on the server. The next
    // due time is read in UTC here: the fake has no zone database.
    final zone = profiles[clientUid]?.tz ?? repeat.tz;
    var next = DateTime.utc(at.toUtc().year, at.toUtc().month, at.toUtc().day).add(Duration(minutes: repeat.minute));
    while (next.weekday != repeat.weekday || !next.isAfter(at)) {
      next = next.add(const Duration(days: 1));
    }
    final stored = CheckinRepeatInfo(
      parts: parts,
      weekday: repeat.weekday,
      minute: repeat.minute,
      tz: zone,
      nextAt: next,
    );
    links.put(link.copyWith(checkinRepeat: stored));
    return (id: id, repeat: stored);
  }

  // ---- programs and templates --------------------------------------------

  /// Mirrors parseProgram: 1 to 28 days, each with an exercise.
  void _checkProgram(CoachProgramPayload p) {
    if (p.name.trim().isEmpty ||
        p.days.isEmpty ||
        p.days.length > maxDays ||
        p.days.any((d) => d.exercises.isEmpty)) {
      throw const CoachApiException(CoachApiError.invalidProgram);
    }
  }

  bool _backedUp(String clientUid) {
    if (backupOff.contains(clientUid)) return false;
    final r = remote;
    if (r == null) return true;
    final consent = r.headData(clientUid)?['consent'];
    return consent is Map && consent['cloudAt'] is int && consent['version'] is int;
  }

  @override
  Future<String> sendProgram(String clientUid, CoachProgramPayload p) async {
    final me = _coach();
    _checkProgram(p);
    final linkId = '${me}_$clientUid';
    final link = links[linkId];
    if (link == null || !link.active) throw const CoachApiException(CoachApiError.notLinked);
    if (!_backedUp(clientUid)) throw const CoachApiException(CoachApiError.backupOff);
    final id = 'send-${++_n}';
    final store = programs;
    if (store != null) {
      var update = false;
      for (final s in store.of(clientUid).where((s) => s.linkId == linkId)) {
        if (s.status == PendingStatus.accepted && !s.sentAt.isBefore(link.createdAt)) update = true;
        if (s.status == PendingStatus.pending) store.put(clientUid, s.copyWith(status: PendingStatus.replaced));
      }
      store.put(
        clientUid,
        PendingProgram(
          id: id,
          linkId: linkId,
          coachUid: me,
          coachName: profiles[me]?.name ?? '',
          program: p,
          status: PendingStatus.pending,
          update: update,
          sentAt: clock.now(),
        ),
      );
    }
    sent.add((clientUid: clientUid, program: p));
    return id;
  }

  /// As functions/src/coach/import.ts: a coach's PDF, checked, read into
  /// [importAnswer] and counted.
  @override
  Future<ImportedPlan> importPlan(Uint8List pdf) async {
    imports++;
    _coach();
    final answer = importAnswer;
    if (answer == null) throw const CoachApiException(CoachApiError.server);
    if (pdf.length < 5 || String.fromCharCodes(pdf.sublist(0, 5)) != '%PDF-') {
      throw const CoachApiException(CoachApiError.notAPdf);
    }
    if (pdf.length > CoachApi.maxImportBytes) throw const CoachApiException(CoachApiError.pdfTooLarge);
    if (importsUsed >= importAllowance) throw const CoachApiException(CoachApiError.importsUsedUp);
    importsUsed++;
    return ImportedPlan(
      name: answer.name,
      daysPerWeek: answer.daysPerWeek,
      days: answer.days,
      used: importsUsed,
      allowance: importAllowance,
    );
  }

  @override
  Future<AcceptedProgram> acceptProgram(String id, {required String folder}) async {
    final me = _caller();
    final store = programs;
    final send = store?[id];
    if (store == null || send == null || store.clientOf(id) != me) {
      throw const CoachApiException(CoachApiError.programGone);
    }
    final done = _results[id];
    if (send.status == PendingStatus.accepted && done != null) return done;
    if (send.status == PendingStatus.replaced) throw const CoachApiException(CoachApiError.programReplaced);
    final link = links[send.linkId];
    if (link == null || !link.active || link.clientUid != me || send.sentAt.isBefore(link.createdAt)) {
      throw const CoachApiException(CoachApiError.programGone);
    }
    if (!_backedUp(me)) throw const CoachApiException(CoachApiError.backupOffSelf);

    final result = _write(me, send, link, folder.trim().isEmpty ? null : folder.trim());
    store.put(me, send.copyWith(status: PendingStatus.accepted, acceptedAt: clock.now()));
    _results[id] = result;
    accepted.add(id);
    return result;
  }

  /// accept's documents, written into [remote] as the device `coach`: new
  /// ids, stamped past what they replace, the earlier versions' routines
  /// tombstoned, the head moved last.
  AcceptedProgram _write(String uid, PendingProgram send, CoachLink link, String? folder) {
    final r = remote;
    final days = send.program.days;
    final programId = const Uuid().v4();
    if (r == null) return AcceptedProgram(programId: programId, added: [for (final d in days) d.name]);

    // Ruling P7: only sends of the link's current generation are replaced.
    final generation = {
      for (final s in programs!.of(uid))
        if (s.linkId == link.id && s.status == PendingStatus.accepted && !s.sentAt.isBefore(link.createdAt)) s.id,
    };
    final nowMs = clock.now().millisecondsSinceEpoch;
    void put(String collection, String id, Map<String, Object?> data) =>
        seedCoachDoc(r, uid, collection, id, data, nowMs: nowMs);

    final customs = <String, String>{
      for (final e in r.docs(uid, 'exercises').entries)
        if (e.value['isCustom'] == true && e.value['deleted'] != true) (e.value['name'] as String).toLowerCase(): e.key,
    };
    final dayItems = <List<Map<String, Object?>>>[];
    for (final d in days) {
      final items = <Map<String, Object?>>[];
      for (final (i, e) in d.exercises.indexed) {
        var exerciseId = e.exerciseId;
        if (exerciseId == null || !_isLibraryId(exerciseId)) {
          exerciseId = customs[e.name.toLowerCase()];
          if (exerciseId == null) {
            exerciseId = const Uuid().v4();
            customs[e.name.toLowerCase()] = exerciseId;
            put('exercises', exerciseId, {
              'name': e.name,
              'muscleGroup': e.muscleGroup,
              'equipmentType': e.equipment,
              'isCustom': true,
              'tracking': e.tracking.dbName,
            });
          }
        }
        items.add({
          'id': const Uuid().v4(),
          'exerciseId': exerciseId,
          'exerciseName': e.name,
          'muscleGroup': e.muscleGroup,
          'equipmentType': e.equipment,
          'targetSets': e.sets,
          'targetReps': e.reps,
          'targetRepsMax': e.repsMax,
          'targetWeightKg': e.weightKg ?? 0,
          'order': i,
          'restSeconds': e.restSeconds,
          'warmupSets': e.warmupSets,
          'targetRpe': e.rpe,
          'supersetGroup': e.supersetGroup,
          'targetDurationSeconds': e.durationSeconds,
          'targetDistanceM': e.distanceM,
        });
      }
      dayItems.add(items);
    }
    // After every program the client has, whatever their clock said (as the
    // server's accept): the newest start runs.
    var startedAt = nowMs;
    for (final d in r.docs(uid, 'programs').values) {
      if (d['deleted'] != true && d['startedAt'] is int && (d['startedAt'] as int) >= startedAt) {
        startedAt = (d['startedAt'] as int) + 1;
      }
    }
    put('programs', programId, {
      'templateId': send.program.daysPerWeek == null ? 'custom' : 'custom:${send.program.daysPerWeek}',
      'name': send.program.name,
      'startedAt': startedAt,
      'archivedAt': null,
      'coachLinkId': link.id,
      'coachProgramId': send.id,
    });
    for (final (i, d) in days.indexed) {
      put('routines', const Uuid().v4(), {
        'name': d.name,
        'createdAt': nowMs,
        'position': i,
        'folder': folder,
        'programId': programId,
        'programDay': i,
        'items': dayItems[i],
        'coachLinkId': link.id,
        'coachProgramId': send.id,
      });
    }
    final oldRoutines = replaceEarlierCoachVersions(r, uid,
        linkId: link.id, generation: generation, newProgramId: programId, nowMs: nowMs, endAt: startedAt);
    final oldNames = {for (final d in oldRoutines.values) (d['name'] as String).toLowerCase()};
    return AcceptedProgram(
      programId: programId,
      updated: [for (final d in days) if (oldNames.contains(d.name.toLowerCase())) d.name],
      added: [for (final d in days) if (!oldNames.contains(d.name.toLowerCase())) d.name],
    );
  }

  static bool _isLibraryId(String id) => id.startsWith('seed-') || id.startsWith('fedb-') || id.startsWith('again-');

  @override
  Future<String> saveTemplate(CoachProgramPayload p, {String? id}) async {
    final me = _coach();
    _checkProgram(p);
    final store = templates;
    if (store != null && (id == null || store[id] == null) && store.count(me) >= maxTemplates) {
      throw const CoachApiException(CoachApiError.tooManyTemplates);
    }
    final saved = id ?? 'template-${++_n}';
    store?.put(me, CoachTemplate(id: saved, program: p, updatedAt: clock.now()));
    savedTemplates.add(p);
    return saved;
  }

  @override
  Future<void> deleteTemplate(String id) async {
    // The server deletes coaches/{caller}/templates/{id}: only the caller's.
    final me = _coach();
    templates?.remove(id, coachUid: me);
  }
}

class _Invite {
  _Invite(this.coachUid, this.expiresAt);
  final String coachUid;
  final DateTime expiresAt;
  String? usedBy;
}

/// Writes [data] into [remote] as the device `coach` the way the server's
/// accept does (programs.ts `put`): over [before]'s fields when given,
/// stamped past [before], live.
void seedCoachDoc(FakeSyncRemote remote, String uid, String collection, String id, Map<String, Object?> data,
    {required int nowMs, Map<String, Object?>? before}) {
  remote.seed(uid, collection, id, {
    if (before != null) ...{...before}..remove('serverUpdatedAt'),
    ...data,
    'updatedAt': _stampPast(nowMs, before),
    'deviceId': coachDevice,
    'deleted': false,
  });
}

int _stampPast(int nowMs, Map<String, Object?>? before) {
  final was = (before?['updatedAt'] as int?) ?? 0;
  return nowMs > was ? nowMs : was + 1;
}

/// The second half of the server's accept (functions/src/coach/programs.ts),
/// run after the new program [newProgramId] and its days are in [remote]:
/// every live routine and program of link [linkId] whose `coachProgramId`
/// is in [generation] (the link's accepted sends of its current generation,
/// Ruling P7: an earlier generation's are the lifter's own) gets a
/// bookkeeping-only tombstone stamped past it as `coach`; anything already
/// deleted is left as it is; any other running program but the new one is
/// archived; the head moves last. Returns the tombstoned routines as they
/// were.
Map<String, Map<String, Object?>> replaceEarlierCoachVersions(
  FakeSyncRemote remote,
  String uid, {
  required String linkId,
  required Set<String> generation,
  required String newProgramId,
  required int nowMs,
  int? endAt,
}) {
  bool earlier(Map<String, Object?> d) =>
      d['deleted'] != true && d['coachLinkId'] == linkId && generation.contains(d['coachProgramId']);
  final oldRoutines = {for (final e in remote.docs(uid, 'routines').entries) if (earlier(e.value)) e.key: e.value};
  final programs = remote.docs(uid, 'programs');
  final oldPrograms = {for (final e in programs.entries) if (earlier(e.value)) e.key: e.value};
  void tombstone(String collection, String id, Map<String, Object?> before) => remote.seed(
      uid, collection, id, {'updatedAt': _stampPast(nowMs, before), 'deviceId': coachDevice, 'deleted': true});
  oldRoutines.forEach((id, d) => tombstone('routines', id, d));
  oldPrograms.forEach((id, d) => tombstone('programs', id, d));
  for (final MapEntry(key: id, value: d) in programs.entries) {
    if (id != newProgramId && !oldPrograms.containsKey(id) && d['deleted'] != true && d['archivedAt'] == null) {
      seedCoachDoc(remote, uid, 'programs', id, {'archivedAt': endAt ?? nowMs}, nowMs: nowMs, before: d);
    }
  }
  remote.seedHead(uid, {...?remote.headData(uid), 'lastWriteAt': remote.nowMicros, 'lastWriteDevice': coachDevice});
  return oldRoutines;
}
