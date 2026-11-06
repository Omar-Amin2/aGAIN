// Home's "Coach Karim wants your check-in" card (coach-4 T9): the newest open
// request with what it asks for, opening the Check-in screen; nothing once it
// is answered, nor with Coach off.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/checkin_screen.dart';
import 'package:workout_tracker/screens/coach/my_coach_screen.dart';
import 'package:workout_tracker/widgets/coach_checkin_card.dart';

import '../screens/coach/coach_rig.dart';

PendingCheckin _request(String me, String id, DateTime at) => PendingCheckin(
  id: id,
  linkId: 'coach-1_$me',
  coachName: 'Karim',
  parts: const {CheckinPart.photos, CheckinPart.weight},
  createdAt: at,
  dueAt: at,
);

Future<CoachRig> _coached(WidgetTester tester) async {
  final r = await CoachRig.open(tester);
  await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
  r.links.put(r.link());
  await tester.pumpAndSettle();
  return r;
}

void main() {
  testWidgets('shows the open request and opens /checkin', (tester) async {
    final r = await _coached(tester);
    r.requests.put(r.me, _request(r.me, 'req-old', DateTime(2026, 11, 2)));
    r.requests.put(r.me, _request(r.me, 'req-1', DateTime(2026, 11, 5)));
    await tester.pumpAndSettle();

    expect(find.text('Coach Karim wants your check-in'), findsOneWidget);
    expect(find.text('Photos, Weight'), findsOneWidget);
    await tester.ensureVisible(find.byKey(CoachCheckinCard.openKey));
    await tester.tap(find.byKey(CoachCheckinCard.openKey));
    await tester.pumpAndSettle();

    expect(tester.widget<CheckinScreen>(find.byType(CheckinScreen)).requestId, 'req-1', reason: 'the newest');
  });

  testWidgets('Settings › Account › Coach lists it too', (tester) async {
    final r = await _coached(tester);
    r.requests.put(r.me, _request(r.me, 'req-1', DateTime(2026, 11, 5)));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.myCoach);
    await tester.pumpAndSettle();
    expect(find.byType(MyCoachScreen), findsOneWidget);
    expect(find.descendant(of: find.byType(MyCoachScreen), matching: find.text('Coach Karim wants your check-in')),
        findsOneWidget);
  });

  testWidgets('none when the request is answered', (tester) async {
    final r = await _coached(tester);
    r.requests.put(r.me, _request(r.me, 'req-1', DateTime(2026, 11, 5)));
    await tester.pumpAndSettle();
    expect(find.byType(CoachCheckinCard), findsOneWidget);
    expect(find.text('Coach Karim wants your check-in'), findsOneWidget);

    // Sent from this phone, before the server marks it.
    await r.app.checkins.add(Checkin(id: 'ck-1', linkId: r.linkId, requestId: 'req-1', submittedAt: DateTime(2026, 11, 6)));
    await tester.pumpAndSettle();
    expect(find.text('Coach Karim wants your check-in'), findsNothing);

    // And once the server has.
    r.requests.answer('req-1', 'ck-1');
    await tester.pumpAndSettle();
    expect(find.text('Coach Karim wants your check-in'), findsNothing);
  });

  testWidgets('none with the gate off', (tester) async {
    final r = await _coached(tester);
    r.source.fleet = false;
    await r.gate.refresh();
    r.requests.put(r.me, _request(r.me, 'req-1', DateTime(2026, 11, 5)));
    await tester.pumpAndSettle();

    expect(find.text('Coach Karim wants your check-in'), findsNothing);
    expect(r.requests.listeners, 0);
  });
}
