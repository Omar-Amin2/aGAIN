// A client's workout by its own route (coach-3 T6): what a push about it opens.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/screens/coach/client_workout_screen.dart';
import 'package:workout_tracker/screens/coach/clients_screen.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

import '../../cloud/client_data_test.dart' show pushed;
import 'coach_rig.dart';

NavigatorState _nav(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

void main() {
  testWidgets('coachWorkout opens the workout for an active link', (tester) async {
    final r = await CoachRig.open(tester);
    final link = await r.client('mona', name: 'Mona');
    final at = DateTime(2026, 11, 3, 18);
    r.app.remote.seed(
      'mona',
      'sessions',
      'w1',
      pushed(
        SyncEntity.session,
        WorkoutSession(
          id: 'w1',
          date: at,
          durationSeconds: 3600,
          finishedAt: at.add(const Duration(hours: 1)),
          notes: 'Felt strong',
        ).toMap(),
      ),
    );
    await tester.pumpAndSettle();

    openClientWorkout(tester.element(find.byType(Navigator).first), link.id, 'w1');
    await tester.pumpAndSettle();

    final screen = tester.widget<ClientWorkoutScreen>(find.byType(ClientWorkoutScreen));
    expect((screen.clientUid, screen.sessionId), ('mona', 'w1'));
    expect(find.text('Felt strong'), findsOneWidget);
  });

  testWidgets('an ended link lands on Clients with "You no longer coach this client."', (tester) async {
    final r = await CoachRig.open(tester);
    final link = await r.client('mona', name: 'Mona');
    r.links.put(link.copyWith(active: false));
    await tester.pumpAndSettle();

    _nav(tester).pushNamed(AppRoutes.coachWorkout, arguments: {'linkId': link.id, 'sessionId': 'w1'});
    await tester.pumpAndSettle();

    expect(find.byType(ClientWorkoutScreen), findsNothing);
    expect(find.byType(ClientScreen), findsNothing);
    expect(find.byType(ClientsScreen), findsOneWidget);
    expect(find.text('You no longer coach this client.'), findsOneWidget);
  });
}
