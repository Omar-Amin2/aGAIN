// The Progress and Body tabs of a client's page (coach-2 T9).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/interactive_line_chart.dart';

import '../../cloud/client_data_test.dart' show pushed;
import '../../support/harness.dart' show FakeClock;
import 'coach_rig.dart';

// Wednesday 4 November 2026, 7 pm.
final _now = DateTime(2026, 11, 4, 19);

Map<String, Object?> _session(String id, DateTime at) => pushed(
  SyncEntity.session,
  WorkoutSession(id: id, date: at, durationSeconds: 3600, finishedAt: at.add(const Duration(hours: 1))).toMap(),
);

Map<String, Object?> _set(String id, String session, String exercise, String name, double kg, int reps, DateTime at) =>
    pushed(
      SyncEntity.set,
      SetEntry(
        id: id,
        sessionId: session,
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: 1,
        loggedAt: at,
      ).toMap(),
      extra: {'exerciseName': name},
    );

Map<String, Object?> _exercise(String id, String name) => pushed(
  SyncEntity.exercise,
  Exercise(
    id: id,
    name: name,
    muscleGroup: 'Chest',
    equipmentType: 'Barbell',
    isCustom: true,
    tracking: ExerciseTracking.weightReps,
  ).toMap(),
);

Map<String, Object?> _measure(String id, MeasurementKind kind, double v, DateTime at) =>
    pushed(SyncEntity.measurement, BodyMeasurement(id: id, kind: kind, value: v, measuredAt: at).toMap());

/// Bench 100 kg × 2 (the top e1RM) on 2 Nov and squat 60 kg × 5 on 3 Nov.
void _lifts(CoachRig r) {
  final mon = DateTime(2026, 11, 2, 18);
  final tue = DateTime(2026, 11, 3, 18);
  r.app.remote
    ..seed('mona', 'exercises', 'bench', _exercise('bench', 'Bench press'))
    ..seed('mona', 'exercises', 'squat', _exercise('squat', 'Squat'))
    ..seed('mona', 'sessions', 'a', _session('a', mon))
    ..seed('mona', 'sets', 'a1', _set('a1', 'a', 'bench', 'Bench press', 100, 2, mon))
    ..seed('mona', 'sessions', 'b', _session('b', tue))
    ..seed('mona', 'sets', 'b1', _set('b1', 'b', 'squat', 'Squat', 60, 5, tue));
}

Future<CoachRig> _rig(WidgetTester tester, {bool shareBody = false}) async {
  final r = await CoachRig.open(tester);
  await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona'));
  final l = await r.client('mona');
  if (shareBody) r.links.put(l.copyWith(shareBody: true));
  return r;
}

Future<void> _open(WidgetTester tester, String tab) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.clients);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mona'));
  await tester.pumpAndSettle();
  // A small phone scrolls the tabs: to it first, as a person would.
  await tester.ensureVisible(find.byTooltip(tab));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip(tab));
  await tester.pumpAndSettle();
}

List<double> _chartValues(WidgetTester tester) => tester.widget<InteractiveLineChart>(find.byType(InteractiveLineChart)).values;

void main() {
  testWidgets('records list the top lift by e1RM from 100 kg × 2', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _lifts(r);
      await _open(tester, 'Progress');

      expect(find.textContaining(WeightUnit.kg.format(StatsService.estimatedOneRepMax(100, 2))), findsOneWidget);
      expect(find.textContaining('Heaviest 100 kg'), findsOneWidget);
      final bench = tester.getTopLeft(find.text('Bench press').first).dy;
      final squat = tester.getTopLeft(find.text('Squat').first).dy;
      expect(bench, lessThan(squat));
      // The chart starts on the top lift: one workout of it.
      expect(_chartValues(tester), [WeightUnit.kg.fromKg(StatsService.estimatedOneRepMax(100, 2))]);
    });
  });

  testWidgets('picking another lift redraws its chart', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _lifts(r);
      await _open(tester, 'Progress');
      final before = _chartValues(tester);

      await tester.tap(find.byType(DropdownMenu<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Squat').last);
      await tester.pumpAndSettle();

      expect(_chartValues(tester), [StatsService.estimatedOneRepMax(60, 5)]);
      expect(_chartValues(tester), isNot(before));
    });
  });

  testWidgets('no workouts: "No records yet."', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      await _open(tester, 'Progress');

      expect(find.text('No records yet.'), findsOneWidget);
      expect(find.byType(InteractiveLineChart), findsNothing);
    });
  });

  testWidgets('body off shows "Mona hasn\'t shared body data." and reads no measurements', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.app.remote.seed('mona', 'measurements', 'm1', _measure('m1', MeasurementKind.weight, 80, DateTime(2026, 11, 1)));
      await _open(tester, 'Body');

      expect(find.text("Mona hasn't shared body data."), findsOneWidget);
      expect(r.app.remote.queriesBy['measurements'] ?? 0, 0);
    });
  });

  testWidgets('turning body off while open switches to that line without an error', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, shareBody: true);
      r.app.remote.seed('mona', 'measurements', 'm1', _measure('m1', MeasurementKind.weight, 80, DateTime(2026, 11, 1)));
      await _open(tester, 'Body');
      expect(find.text('Body weight 80 kg'), findsOneWidget);

      r.links.put(r.links['${r.me}_mona']!.copyWith(shareBody: false));
      await tester.pumpAndSettle();

      expect(find.text("Mona hasn't shared body data."), findsOneWidget);
      expect(find.text('Body weight 80 kg'), findsNothing);
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('InBody values show the change since the last scan', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, shareBody: true);
      r.app.remote
        ..seed('mona', 'measurements', 'w1', _measure('w1', MeasurementKind.weight, 81, DateTime(2026, 10, 1)))
        ..seed('mona', 'measurements', 'w2', _measure('w2', MeasurementKind.weight, 80, DateTime(2026, 11, 1)))
        ..seed('mona', 'measurements', 's1', _measure('s1', MeasurementKind.skeletalMuscle, 31.7, DateTime(2026, 10, 1)))
        ..seed('mona', 'measurements', 's2', _measure('s2', MeasurementKind.skeletalMuscle, 32.1, DateTime(2026, 11, 1)))
        ..seed('mona', 'measurements', 'b1', _measure('b1', MeasurementKind.bmi, 24, DateTime(2026, 11, 1)));
      await _open(tester, 'Body');

      expect(find.text('Skeletal muscle 32.1 kg (+0.4)'), findsOneWidget);
      expect(find.text('Body weight 80 kg (−1)'), findsOneWidget);
      expect(find.text('BMI 24'), findsOneWidget);
      expect(find.byType(InteractiveLineChart), findsOneWidget);
      expect(find.text('Tap a point to see its value.'), findsOneWidget,
          reason: 'the coach can tap each point, as the lifter can');
    });
  });

  testWidgets('shared but empty: "No body data yet."', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester, shareBody: true);
      await _open(tester, 'Body');

      expect(find.text('No body data yet.'), findsOneWidget);
    });
  });

  testWidgets('offline with nothing loaded: Progress shows the offline line, not a blank list', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _lifts(r);
      r.app.remote.offline = true;
      await _open(tester, 'Progress');

      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(find.text('No records yet.'), findsNothing);
    });
  });

  testWidgets('turning body off releases the measurements watch and reads no more of them', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, shareBody: true);
      r.app.remote.seed('mona', 'measurements', 'm1', _measure('m1', MeasurementKind.weight, 80, DateTime(2026, 11, 1)));
      await _open(tester, 'Body');
      expect(r.app.remote.newestListeners('mona', 'measurements'), 1);
      final reads = r.app.remote.queriesBy['measurements'];

      r.links.put(r.links['${r.me}_mona']!.copyWith(shareBody: false));
      await tester.pumpAndSettle();
      expect(r.app.remote.newestListeners('mona', 'measurements'), 0);

      // Other data still moves the page; measurements are not read again.
      _lifts(r);
      await tester.pumpAndSettle();
      expect(r.app.remote.queriesBy['measurements'], reads);
      expect(find.text("Mona hasn't shared body data."), findsOneWidget);
    });
  });

  testWidgets('sharing back on reads the measurements again', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, shareBody: true);
      r.app.remote.seed('mona', 'measurements', 'm1', _measure('m1', MeasurementKind.weight, 80, DateTime(2026, 11, 1)));
      await _open(tester, 'Body');
      final id = '${r.me}_mona';
      r.links.put(r.links[id]!.copyWith(shareBody: false));
      await tester.pumpAndSettle();

      r.links.put(r.links[id]!.copyWith(shareBody: true));
      await tester.pumpAndSettle();

      expect(find.text('Body weight 80 kg'), findsOneWidget);
      expect(r.app.remote.newestListeners('mona', 'measurements'), 1);
    });
  });
}
