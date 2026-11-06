// The Dart mirror of the coach push triggers (functions/src/coach/triggers.ts
// and push.ts), for flow tests with two phones: who is told, which kind, in
// English. It reads the same in-memory server the phones share (links,
// sends, events, profiles, tokens) and, when the test calls [deliver], hands
// each push to the recipient phone's FakePushMessaging as FCM would.
//
// Mirrored: a link going active (the coach hears), a link going ended (the
// other side hears, by `endedBy`), a pending send on a live link (the client
// hears), a phone-written workout event (the coach hears of a PR if they
// asked for PRs, else of the workout if they asked for workouts), with the
// 12 h window, one push per workout and the daily cap per link. Coach-4: an
// open check-in request of a live link due within 12 h (the client hears,
// once a request), a synced check-in that answers an open request of the
// live link (the request becomes answered; the coach hears, once a request,
// within 12 h of `submittedAt`), a request still open 2 days past its due
// time (the client's reminder, once, as the scheduler sends it), and a phone-written
// photos event (the coach hears how many of its photos are shared with the
// live link, at most 10 such pushes a link a day, a count of their own).
// Not mirrored: the claim documents (a change is seen once, here, by
// diffing), Arabic copy, the check that the session exists in the synced
// copy, the scheduler's weekly repeats.
//
// A push goes only to an account with a token document. It arrives as
// `receive` (the app is open) or, for a uid in [background], as `tap` (the
// lifter tapped it from the tray). A phone that is not running misses it, so
// a test brings the recipient's app up before calling [deliver]; nothing is
// lost meanwhile, because the changes are found by comparing.
import 'package:clock/clock.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';
import 'package:workout_tracker/models/coach_program.dart' show PendingStatus;

class FakePushServer {
  FakePushServer({
    required this.links,
    required this.programs,
    required this.events,
    required this.profiles,
    required this.tokens,
    required this.phones,
    this.requests,
    this.remote,
  });

  final FakeCoachLinks links;
  final FakeCoachPrograms programs;
  final FakeCoachEvents events;
  final FakePublicProfiles profiles;
  final FakePushTokens tokens;

  /// Coach-4: the check-in requests the server wrote, and the synced
  /// accounts whose `checkins` and `photos` records the triggers read.
  /// Without them, no check-in or photos push is sent.
  final FakeCheckinRequests? requests;
  final FakeSyncRemote? remote;

  /// The phone of each account, by uid. A test adds a phone when its account exists.
  final Map<String, FakePushMessaging> phones;

  /// The accounts whose app is in the background: their pushes are tapped.
  final background = <String>{};

  /// Every push handed to a phone, in order.
  final sent = <({String uid, PushPayload push})>[];

  /// functions/src/coach/triggers.ts `eventWindowMs` and `maxWorkoutPushesPerDay`.
  static const eventWindow = Duration(hours: 12);
  static const futureSlack = Duration(hours: 24);
  static const maxWorkoutPushesPerDay = 10;

  /// triggers.ts `maxPhotoPushesPerDay`, and the reminder's two days
  /// (checkins.ts `reminderAfterMs`, from the request's due time).
  static const maxPhotoPushesPerDay = 10;
  static const remindAfter = Duration(days: 2);

  final _links = <String, ({bool active, DateTime createdAt})>{};
  final _programs = <String>{};
  var _eventsSeen = 0;
  final _perDay = <String, int>{};
  final _requestsSeen = <String>{};
  final _checkinsSeen = <String>{};
  final _answered = <String>{};
  final _reminded = <String>{};
  var _photoEventsSeen = 0;
  final _photosPerDay = <String, int>{};

  static const kinds = [
    'inviteAccepted',
    'programSent',
    'programUpdated',
    'workoutFinished',
    'newRecord',
    'linkEndedByCoach',
    'linkEndedByClient',
    'checkinRequested',
    'checkinReminder',
    'checkinSubmitted',
    'photosShared',
  ];

  /// push.ts `partNames.en`.
  static const _partNames = {
    CheckinPart.inbody: 'InBody',
    CheckinPart.photos: 'photos',
    CheckinPart.weight: 'weight',
    CheckinPart.note: 'a note',
  };

  /// push.ts `partList('en', parts)`: "A", "A and B", "A, B and C", in the
  /// request's order (the server's `checkinParts` order, which is the enum's).
  static String partList(Set<CheckinPart> parts) {
    final words = [
      for (final p in CheckinPart.values)
        if (parts.contains(p)) _partNames[p]!,
    ];
    if (words.length <= 1) return words.join();
    return '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';
  }

  /// `pushCopy(kind, 'en', args)` of functions/src/coach/push.ts.
  static ({String title, String body}) copy(
    String kind, {
    String? client,
    String? coach,
    String program = '',
    Set<CheckinPart> parts = const {},
    int count = 0,
  }) {
    final c = (client == null || client.isEmpty) ? null : client;
    final k = (coach == null || coach.isEmpty) ? null : coach;
    final clientName = c ?? 'Your client';
    final coachName = k == null ? 'Your coach' : 'Coach $k';
    return switch (kind) {
      'inviteAccepted' => (title: '$clientName accepted your invite', body: 'See their training in Clients.'),
      'programSent' => (title: '$coachName sent you $program', body: 'Open it to see the days and start it.'),
      'programUpdated' => (title: '$coachName sent a new version of $program', body: 'Nothing changes until you use it.'),
      'workoutFinished' => (title: '$clientName finished a workout', body: 'Tap to see the sets.'),
      'newRecord' => (title: '$clientName set a personal record', body: 'Tap to see the workout.'),
      'linkEndedByCoach' => (title: '$coachName ended coaching', body: 'Your routines and workouts stay yours.'),
      'linkEndedByClient' => (
        title: '${c == null ? 'A client' : clientName} ended coaching',
        body: "They're no longer in your Clients.",
      ),
      'checkinRequested' => (title: '$coachName wants your check-in: ${partList(parts)}', body: 'Open it to send it.'),
      'checkinReminder' => (title: '$coachName is waiting for your check-in', body: 'It takes a minute: ${partList(parts)}.'),
      'checkinSubmitted' => (title: '$clientName sent their check-in', body: 'Tap to see it beside the last one.'),
      'photosShared' => (
        title: '$clientName shared ${count == 1 ? 'a photo' : '$count photos'}',
        body: 'Tap to see them.',
      ),
      _ => throw ArgumentError('Not a push kind: $kind'),
    };
  }

  /// Finds what changed on the server since the last call and pushes it.
  Future<void> deliver() async {
    final queue = <_Push>[];

    for (final l in links.all) {
      final before = _links[l.id];
      if (l.active && (before == null || !before.active || before.createdAt != l.createdAt)) {
        queue.add(_Push(l.coachUid, 'inviteAccepted', l.id, client: _name(l.clientUid)));
      } else if (!l.active && before != null && before.active) {
        if (links.endedBy[l.id] == l.coachUid) {
          queue.add(_Push(l.clientUid, 'linkEndedByCoach', l.id, coach: _name(l.coachUid)));
        } else {
          queue.add(_Push(l.coachUid, 'linkEndedByClient', l.id, client: _name(l.clientUid)));
        }
      }
      _links[l.id] = (active: l.active, createdAt: l.createdAt);
    }

    for (final uid in phones.keys) {
      for (final p in programs.of(uid)) {
        if (!_programs.add(p.id) || p.status != PendingStatus.pending) continue;
        final link = links[p.linkId];
        if (link == null || !link.active || link.clientUid != uid) continue;
        queue.add(_Push(uid, p.update ? 'programUpdated' : 'programSent', p.linkId,
            target: p.id, coach: p.coachName, program: p.program.name));
      }
    }

    final now = clock.now();
    for (; _eventsSeen < events.written.length; _eventsSeen++) {
      final e = events.written[_eventsSeen];
      final finished = DateTime.fromMillisecondsSinceEpoch(e.finishedAtMs);
      if (now.difference(finished) > eventWindow || finished.difference(now) > futureSlack) continue;
      // A client has one active link at a time in these flows; the real
      // trigger takes the first it finds, this takes the last. Same answer.
      CoachLink? link;
      for (final l in links.all) {
        if (l.active && l.clientUid == e.uid) link = l;
      }
      if (link == null) continue;
      final kind = e.prs > 0 && link.notifyPRs ? 'newRecord' : (link.notifyWorkouts ? 'workoutFinished' : null);
      if (kind == null) continue;
      final day = '${link.id}|${now.toUtc().toIso8601String().substring(0, 10)}';
      final count = _perDay[day] ?? 0;
      _perDay[day] = count + 1;
      if (count >= maxWorkoutPushesPerDay) continue;
      queue.add(_Push(link.coachUid, kind, link.id, target: e.sessionId, client: _name(e.uid)));
    }

    _checkins(queue, now);
    _photos(queue, now);

    for (final q in queue) {
      final uid = q.uid;
      if ((tokens.byUid[uid] ?? const {}).isEmpty) continue;
      final phone = phones[uid];
      if (phone == null) continue;
      final text = copy(q.kind, client: q.client, coach: q.coach, program: q.program, parts: q.parts, count: q.count);
      final push = PushPayload(type: q.kind, linkId: q.linkId, targetId: q.target, title: text.title, body: text.body);
      sent.add((uid: uid, push: push));
      background.contains(uid) ? phone.tap(push) : phone.receive(push);
    }
  }

  String? _name(String uid) => profiles[uid]?.name;

  /// Link [linkId] when it is active and [clientUid]'s (triggers.ts `activeLink`).
  CoachLink? _activeLink(String linkId, String clientUid) {
    final l = links[linkId];
    return l != null && l.active && l.clientUid == clientUid ? l : null;
  }

  /// The client's active link (triggers.ts `activeLinkOfClient`).
  CoachLink? _linkOfClient(String clientUid) {
    for (final l in links.all) {
      if (l.active && l.clientUid == clientUid) return l;
    }
    return null;
  }

  /// `onCheckinRequestCreated`, `onCheckinCreated` and the scheduler's
  /// `runReminder`, for the accounts with a phone.
  void _checkins(List<_Push> queue, DateTime now) {
    final requests = this.requests;
    if (requests == null) return;
    for (final uid in phones.keys) {
      for (final r in requests.of(uid)) {
        if (!_requestsSeen.add(r.id) || !r.isOpen) continue;
        if (now.difference(r.dueAt) > eventWindow) continue;
        if (_activeLink(r.linkId, uid) == null) continue;
        queue.add(_Push(uid, 'checkinRequested', r.linkId, target: r.id, coach: r.coachName, parts: r.parts));
      }
    }

    final remote = this.remote;
    if (remote != null) {
      for (final uid in phones.keys) {
        for (final MapEntry(key: id, value: fields) in remote.docs(uid, 'checkins').entries) {
          if (!_checkinsSeen.add(id) || fields['deleted'] == true) continue;
          final c = Checkin.fromFields(id, fields);
          final requestId = c?.requestId;
          if (c == null || requestId == null || c.submittedAt.difference(now) > futureSlack) continue;
          final link = _activeLink(c.linkId, uid);
          if (link == null) continue;
          final request = requests[requestId];
          // Only the check-in that answers an open request of this link counts.
          if (request == null || !request.isOpen || request.linkId != c.linkId) continue;
          requests.answer(requestId, id);
          if (now.difference(c.submittedAt) > eventWindow || !_answered.add(requestId)) continue;
          queue.add(_Push(link.coachUid, 'checkinSubmitted', link.id, target: id, client: _name(uid)));
        }
      }
    }

    for (final uid in phones.keys) {
      for (final r in requests.of(uid)) {
        if (!r.isOpen || now.difference(r.dueAt) < remindAfter || _activeLink(r.linkId, uid) == null) continue;
        if (!_reminded.add(r.id)) continue;
        queue.add(_Push(uid, 'checkinReminder', r.linkId, target: r.id, coach: r.coachName, parts: r.parts));
      }
    }
  }

  /// `onCoachEvent` for a photosShared event: the photos of it whose record is
  /// live and shared with the client's active link, under its own daily cap.
  void _photos(List<_Push> queue, DateTime now) {
    final remote = this.remote;
    if (remote == null) return;
    for (; _photoEventsSeen < events.photoEvents.length; _photoEventsSeen++) {
      final e = events.photoEvents[_photoEventsSeen];
      final link = _linkOfClient(e.uid);
      if (link == null) continue;
      final records = remote.docs(e.uid, 'photos');
      final count = {
        for (final id in e.photoIds)
          if (records[id] case final r? when r['deleted'] != true && r['sharedWithLink'] == link.id) id,
      }.length;
      if (count == 0) continue;
      final day = '${link.id}|${now.toUtc().toIso8601String().substring(0, 10)}';
      final sent = _photosPerDay[day] ?? 0;
      _photosPerDay[day] = sent + 1;
      if (sent >= maxPhotoPushesPerDay) continue;
      queue.add(_Push(link.coachUid, 'photosShared', link.id, client: _name(e.uid), count: count));
    }
  }
}

/// One push the server decided to send, before its copy.
class _Push {
  _Push(
    this.uid,
    this.kind,
    this.linkId, {
    this.target = '',
    this.client,
    this.coach,
    this.program = '',
    this.parts = const {},
    this.count = 0,
  });

  final String uid, kind, linkId, target, program;
  final String? client, coach;
  final Set<CheckinPart> parts;
  final int count;
}
