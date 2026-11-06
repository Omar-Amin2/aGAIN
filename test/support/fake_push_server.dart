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
// 12 h window, one push per workout and the daily cap per link. Not mirrored:
// the claim documents (a change is seen once, here, by diffing), Arabic copy,
// the check that the session exists in the synced copy.
//
// A push goes only to an account with a token document. It arrives as
// `receive` (the app is open) or, for a uid in [background], as `tap` (the
// lifter tapped it from the tray). A phone that is not running misses it, so
// a test brings the recipient's app up before calling [deliver]; nothing is
// lost meanwhile, because the changes are found by comparing.
import 'package:clock/clock.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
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
  });

  final FakeCoachLinks links;
  final FakeCoachPrograms programs;
  final FakeCoachEvents events;
  final FakePublicProfiles profiles;
  final FakePushTokens tokens;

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

  final _links = <String, ({bool active, DateTime createdAt})>{};
  final _programs = <String>{};
  var _eventsSeen = 0;
  final _perDay = <String, int>{};

  static const kinds = [
    'inviteAccepted',
    'programSent',
    'programUpdated',
    'workoutFinished',
    'newRecord',
    'linkEndedByCoach',
    'linkEndedByClient',
  ];

  /// `pushCopy(kind, 'en', args)` of functions/src/coach/push.ts.
  static ({String title, String body}) copy(String kind, {String? client, String? coach, String program = ''}) {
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
      _ => throw ArgumentError('Not a push kind: $kind'),
    };
  }

  /// Finds what changed on the server since the last call and pushes it.
  Future<void> deliver() async {
    final queue = <(String uid, String kind, String linkId, String target, String? client, String? coach, String program)>[];

    for (final l in links.all) {
      final before = _links[l.id];
      if (l.active && (before == null || !before.active || before.createdAt != l.createdAt)) {
        queue.add((l.coachUid, 'inviteAccepted', l.id, '', _name(l.clientUid), null, ''));
      } else if (!l.active && before != null && before.active) {
        if (links.endedBy[l.id] == l.coachUid) {
          queue.add((l.clientUid, 'linkEndedByCoach', l.id, '', null, _name(l.coachUid), ''));
        } else {
          queue.add((l.coachUid, 'linkEndedByClient', l.id, '', _name(l.clientUid), null, ''));
        }
      }
      _links[l.id] = (active: l.active, createdAt: l.createdAt);
    }

    for (final uid in phones.keys) {
      for (final p in programs.of(uid)) {
        if (!_programs.add(p.id) || p.status != PendingStatus.pending) continue;
        final link = links[p.linkId];
        if (link == null || !link.active || link.clientUid != uid) continue;
        queue.add((uid, p.update ? 'programUpdated' : 'programSent', p.linkId, p.id, null, p.coachName, p.program.name));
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
      queue.add((link.coachUid, kind, link.id, e.sessionId, _name(e.uid), null, ''));
    }

    for (final (uid, kind, linkId, target, client, coach, program) in queue) {
      if ((tokens.byUid[uid] ?? const {}).isEmpty) continue;
      final phone = phones[uid];
      if (phone == null) continue;
      final text = copy(kind, client: client, coach: coach, program: program);
      final push = PushPayload(type: kind, linkId: linkId, targetId: target, title: text.title, body: text.body);
      sent.add((uid: uid, push: push));
      background.contains(uid) ? phone.tap(push) : phone.receive(push);
    }
  }

  String? _name(String uid) => profiles[uid]?.name;
}
