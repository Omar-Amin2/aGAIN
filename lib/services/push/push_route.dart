import '../../app_routes.dart';
import '../../state/coach_streams.dart';
import 'push_messaging.dart';

/// What a tap that can't open its screen says instead.
enum PushNotice { signedOut, ended, otherAccount }

/// Where a tapped push goes: pages pushed in order, and a line to say.
class PushRoute {
  const PushRoute(this.pages, [this.notice]);

  /// Route names with their arguments, pushed one over the other.
  final List<(String, Map<String, Object?>)> pages;
  final PushNotice? notice;
}

/// The page(s) for [p], by who the lifter is now ([uid], null when signed
/// out) and their coach ([me]). `linkId` is `<coach uid>_<client uid>`. Null
/// when the push isn't one this app knows, or isn't for the side [uid] is on.
PushRoute? pushRoute(PushPayload p, {required String? uid, required MyCoach me}) {
  const coachSide = {
    'inviteAccepted',
    'workoutFinished',
    'newRecord',
    'linkEndedByClient',
    'checkinSubmitted',
    'photosShared',
  };
  const clientSide = {'linkEndedByCoach', 'programSent', 'programUpdated', 'checkinRequested', 'checkinReminder'};
  final type = p.type;
  if (!coachSide.contains(type) && !clientSide.contains(type)) return null;

  // A payload the server never sends: no link halves, or no target where one is needed.
  final at = p.linkId.indexOf('_');
  if (at <= 0 || at == p.linkId.length - 1) return null;
  const needsTarget = {
    'programSent',
    'programUpdated',
    'workoutFinished',
    'newRecord',
    'checkinSubmitted',
    'checkinRequested',
    'checkinReminder',
  };
  if (needsTarget.contains(type) && p.targetId.isEmpty) return null;

  const mine = [(AppRoutes.myCoach, <String, Object?>{})];
  if (uid == null) return const PushRoute(mine, PushNotice.signedOut);

  final coach = p.linkId.substring(0, at);
  final client = p.linkId.substring(at + 1);
  if (uid != coach && uid != client) return const PushRoute(mine, PushNotice.otherAccount);

  final link = <String, Object?>{'linkId': p.linkId};
  if (uid == coach) {
    return switch (type) {
      'inviteAccepted' => PushRoute([(AppRoutes.coachClient, link)]),
      'workoutFinished' || 'newRecord' => PushRoute([
        (AppRoutes.coachClient, link),
        (AppRoutes.coachWorkout, {...link, 'sessionId': p.targetId}),
      ]),
      'checkinSubmitted' => PushRoute([
        (AppRoutes.coachClient, {...link, 'tab': 'checkins'}),
        (AppRoutes.coachCheckin, {...link, 'checkinId': p.targetId}),
      ]),
      'photosShared' => PushRoute([(AppRoutes.coachClient, {...link, 'tab': 'checkins'})]),
      'linkEndedByClient' => const PushRoute([(AppRoutes.clients, <String, Object?>{})]),
      _ => null,
    };
  }
  if (!clientSide.contains(type)) return null;
  if (type == 'linkEndedByCoach') return const PushRoute(mine);
  if (me is! HasCoach || me.link.id != p.linkId) return const PushRoute(mine, PushNotice.ended);
  return switch (type) {
    'checkinRequested' || 'checkinReminder' => PushRoute([
      (AppRoutes.checkin, {'requestId': p.targetId}),
    ]),
    _ => PushRoute([
      (AppRoutes.coachProgram, {'id': p.targetId}),
    ]),
  };
}
