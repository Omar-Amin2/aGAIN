// The gate in front of a client's page (coach-2 T8): progress while the
// clients list loads, and back to Clients with "You no longer coach this
// client." when the link isn't there, at open or later, never an error.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/screens/coach/client_workout_screen.dart';
import 'package:workout_tracker/screens/coach/clients_screen.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/state/coach_streams.dart';
import 'package:workout_tracker/widgets/route_guard.dart';

import '../cloud/client_data_test.dart' show pushed;
import '../screens/coach/coach_rig.dart';

const _gone = 'You no longer coach this client.';

NavigatorState _nav(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

void main() {
  testWidgets('null list shows progress', (tester) async {
    await CoachRig.open(tester);
    _nav(tester).push(MaterialPageRoute<void>(
      builder: (_) => Provider<List<ClientSummary>?>.value(
        value: null,
        child: ClientLinkGate(linkId: 'x', builder: (_, _) => const SizedBox(key: Key('page'))),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('page')), findsNothing);
    expect(find.text(_gone), findsNothing);
  });

  testWidgets('a list that never comes says offline after 15 s, not a spinner forever', (tester) async {
    await CoachRig.open(tester);
    _nav(tester).push(MaterialPageRoute<void>(
      builder: (_) => Provider<List<ClientSummary>?>.value(
        value: null,
        child: ClientLinkGate(linkId: 'x', builder: (_, _) => const SizedBox(key: Key('page'))),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 14));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text("You're offline. Connect and try again."), findsOneWidget);
  });

  testWidgets('unknown link id lands on Clients with "You no longer coach this client."', (tester) async {
    final r = await CoachRig.open(tester);
    await r.client('mona', name: 'Mona');
    await tester.pumpAndSettle();

    _nav(tester).pushNamed(AppRoutes.coachClient, arguments: {'linkId': '${r.me}_nobody'});
    await tester.pumpAndSettle();

    expect(find.byType(ClientsScreen), findsOneWidget);
    expect(find.byType(ClientScreen), findsNothing);
    expect(find.text(_gone), findsOneWidget);
    expect(find.text('Mona'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the link ending while open does the same, with no exception', (tester) async {
    final r = await CoachRig.open(tester);
    final link = await r.client('mona', name: 'Mona');
    _nav(tester).pushNamed(AppRoutes.clients);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mona'));
    await tester.pumpAndSettle();
    expect(find.byType(ClientScreen), findsOneWidget);

    r.links.put(link.copyWith(active: false));
    await tester.pumpAndSettle();

    expect(find.byType(ClientScreen), findsNothing);
    expect(find.byType(ClientsScreen), findsOneWidget);
    expect(find.text(_gone), findsOneWidget);
    expect(find.textContaining('permission'), findsNothing);
    expect(tester.takeException(), isNull);
    // Back to the Clients it came from, not a second one on top of it.
    _nav(tester).pop();
    await tester.pumpAndSettle();
    expect(find.byType(ClientsScreen), findsNothing);
  });

  testWidgets('the link ending with a workout open goes back to Clients too', (tester) async {
    final r = await CoachRig.open(tester);
    final link = await r.client('mona', name: 'Mona');
    final at = DateTime(2026, 11, 3, 18);
    r.app.remote.seed(
      'mona',
      'sessions',
      'a',
      pushed(
        SyncEntity.session,
        WorkoutSession(id: 'a', date: at, durationSeconds: 3600, finishedAt: at.add(const Duration(hours: 1)))
            .toMap(),
      ),
    );
    _nav(tester).pushNamed(AppRoutes.clients);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mona'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ClientWorkoutScreen), findsOneWidget);

    r.links.put(link.copyWith(active: false));
    await tester.pumpAndSettle();

    expect(find.byType(ClientWorkoutScreen), findsNothing);
    expect(find.byType(ClientScreen), findsNothing);
    expect(find.byType(ClientsScreen), findsOneWidget);
    expect(find.text(_gone), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The page and the gate both saw the end: one leave, one Clients.
    _nav(tester).pop();
    await tester.pumpAndSettle();
    expect(find.byType(ClientsScreen), findsNothing);
  });
}
