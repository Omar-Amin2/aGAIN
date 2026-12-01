// A client's page on the coach's phone (coach-2 T8): the header with their
// photo and contact, the tabs, and the Workouts tab, live, with a workout's
// sets on its own page.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/screens/coach/client_workout_screen.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/profile_avatar.dart';

import '../../cloud/client_data_test.dart' show pushed;
import '../../support/harness.dart' show FakeClock;
import 'coach_rig.dart';

// Wednesday 4 November 2026, 7 pm.
final _now = DateTime(2026, 11, 4, 19);

Map<String, Object?> _session(String id, DateTime at, {String? routineId, String? name, bool finished = true}) => pushed(
  SyncEntity.session,
  WorkoutSession(
    id: id,
    date: at,
    durationSeconds: finished ? 3600 : 0,
    finishedAt: finished ? at.add(const Duration(hours: 1)) : null,
    routineId: routineId,
    name: name,
    notes: finished ? 'Felt strong' : null,
  ).toMap(),
);

Map<String, Object?> _set(
  String id,
  String session,
  String exercise,
  String name,
  int n, {
  double kg = 0,
  int reps = 0,
  SetType type = SetType.normal,
  double? rpe,
  int? seconds,
  double? meters,
  required DateTime at,
}) => pushed(
  SyncEntity.set,
  SetEntry(
    id: id,
    sessionId: session,
    exerciseId: exercise,
    actualReps: reps,
    actualWeight: kg,
    setNumber: n,
    setType: type,
    rpe: rpe,
    durationSeconds: seconds,
    distanceM: meters,
    loggedAt: at,
  ).toMap(),
  extra: {'exerciseName': name},
);

Map<String, Object?> _exercise(String id, String name, ExerciseTracking tracking) => pushed(
  SyncEntity.exercise,
  Exercise(id: id, name: name, muscleGroup: 'Chest', equipmentType: 'Barbell', isCustom: true, tracking: tracking).toMap(),
);

/// Mona's Tuesday workout: a warm-up and two bench sets, a plank, a run.
void _tuesday(CoachRig r) {
  final at = DateTime(2026, 11, 3, 18);
  r.app.remote
    ..seed('mona', 'exercises', 'c-bench', _exercise('c-bench', 'Bench press', ExerciseTracking.weightReps))
    ..seed('mona', 'exercises', 'c-plank', _exercise('c-plank', 'Plank', ExerciseTracking.duration))
    ..seed('mona', 'exercises', 'c-run', _exercise('c-run', 'Run', ExerciseTracking.cardio))
    ..seed('mona', 'sessions', 'b', _session('b', at))
    ..seed('mona', 'sets', 'b1', _set('b1', 'b', 'c-bench', 'Bench press', 1, kg: 40, reps: 10, type: SetType.warmup, at: at))
    ..seed('mona', 'sets', 'b2', _set('b2', 'b', 'c-bench', 'Bench press', 2, kg: 80, reps: 8, rpe: 8, at: at.add(const Duration(minutes: 3))))
    ..seed('mona', 'sets', 'b3', _set('b3', 'b', 'c-bench', 'Bench press', 3, kg: 80, reps: 8, at: at.add(const Duration(minutes: 6))))
    ..seed('mona', 'sets', 'b4', _set('b4', 'b', 'c-plank', 'Plank', 1, seconds: 45, at: at.add(const Duration(minutes: 10))))
    ..seed('mona', 'sets', 'b5', _set('b5', 'b', 'c-run', 'Run', 1, seconds: 600, meters: 2000, at: at.add(const Duration(minutes: 15))));
}

/// Mona's Monday workout, of her "Push day".
void _monday(CoachRig r) {
  final at = DateTime(2026, 11, 2, 18);
  r.app.remote
    ..seed('mona', 'routines', 'r1', pushed(SyncEntity.routine, Routine(id: 'r1', name: 'Push day', createdAt: DateTime(2026, 10, 1)).toMap(), items: const []))
    ..seed('mona', 'sessions', 'a', _session('a', at, routineId: 'r1', name: 'Push day'))
    ..seed('mona', 'sets', 'a1', _set('a1', 'a', 'c-bench', 'Bench press', 1, kg: 60, reps: 10, at: at));
}

Future<CoachRig> _rig(WidgetTester tester, {Size size = const Size(390, 844), Map<String, Object> prefs = const {}}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  final r = await CoachRig.open(tester, size: size, prefs: prefs);
  await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona', whatsapp: '+201012345678', photoVersion: 2));
  await r.client('mona');
  return r;
}

/// Clients, then Mona's row.
Future<void> _open(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.clients);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mona'));
  await tester.pumpAndSettle();
}

Finder _inPage(Finder f) => find.descendant(of: find.byType(ClientScreen), matching: f);

void main() {
  testWidgets("shows the client's name, photo and WhatsApp", (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      await _open(tester);

      expect(find.byType(ClientScreen), findsOneWidget);
      expect(_inPage(find.text('Mona')), findsOneWidget);
      final avatar = tester.widget<ProfileAvatar>(_inPage(find.byType(ProfileAvatar)));
      expect(avatar.uid, 'mona');
      expect(avatar.version, 2);
      expect(_inPage(find.text('WhatsApp')), findsOneWidget);
      for (final tab in ['Workouts', 'Progress', 'Body', 'Plan']) {
        expect(_inPage(find.byTooltip(tab)), findsOneWidget);
      }
    });
  });

  testWidgets('lists finished workouts newest first with sets and volume in lb for a lb coach', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, prefs: {'settings.unit': 'lb'});
      _monday(r);
      _tuesday(r);
      await _open(tester);

      final tuesday = find.text('Workout');
      final monday = find.text('Push day');
      expect(tuesday, findsOneWidget);
      expect(monday, findsOneWidget);
      expect(tester.getTopLeft(tuesday).dy, lessThan(tester.getTopLeft(monday).dy));
      expect(find.text('Yesterday · 18:00'), findsOneWidget);
      expect(find.text('Monday · 18:00'), findsOneWidget);
      // Tuesday: 2 bench sets of 80 kg × 8 (the warm-up neither counts nor
      // weighs), the plank and the run: 4 sets, 1280 kg = 2.8k lb.
      expect(find.text('4 sets · 2.8k lb'), findsOneWidget);
      // Monday: 60 kg × 10 = 600 kg = 1.3k lb.
      expect(find.text('1 set · 1.3k lb'), findsOneWidget);
    });
  });

  testWidgets("a workout finished on the client's phone appears without reopening", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _monday(r);
      await _open(tester);
      expect(find.text('Push day'), findsOneWidget);
      expect(find.text('Workout'), findsNothing);

      _tuesday(r);
      await tester.pumpAndSettle();

      expect(find.text('Workout'), findsOneWidget);
      expect(find.text('4 sets · 1.3k kg'), findsOneWidget);
    });
  });

  testWidgets('Training now shows an unfinished workout', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _monday(r);
      r.app.remote.seed('mona', 'sessions', 'live', _session('live', DateTime(2026, 11, 4, 18, 5), finished: false));
      await _open(tester);

      final live = find.text('Training now · started 18:05');
      expect(live, findsOneWidget);
      expect(tester.getTopLeft(live).dy, lessThan(tester.getTopLeft(find.text('Push day')).dy));
    });
  });

  testWidgets('the workout page shows warm-ups and sets in order', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _tuesday(r);
      await _open(tester);

      await tester.tap(find.text('Workout'));
      await tester.pumpAndSettle();

      expect(find.byType(ClientWorkoutScreen), findsOneWidget);
      expect(find.text('Tuesday, Nov 3 · 18:00'), findsOneWidget);
      expect(find.text('1h 00m'), findsOneWidget);
      expect(find.text('Felt strong'), findsOneWidget);
      final lines = [
        'Bench press',
        'Warm-up · 40 kg × 10',
        'Set 1 · 80 kg × 8 @8',
        'Set 2 · 80 kg × 8',
        'Plank',
        'Set 1 · 0:45',
        'Run',
        'Set 1 · 2 km · 10:00',
      ];
      final tops = [
        for (final l in lines) tester.getTopLeft(find.text(l)).dy,
      ];
      for (var i = 1; i < tops.length; i++) {
        expect(tops[i], greaterThan(tops[i - 1]), reason: '${lines[i]} after ${lines[i - 1]}');
      }
    });
  });

  testWidgets("the workout page shows sets in a lb coach's unit", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, prefs: {'settings.unit': 'lb'});
      _tuesday(r);
      await _open(tester);

      await tester.tap(find.text('Workout'));
      await tester.pumpAndSettle();

      expect(find.text('Warm-up · 88.2 lb × 10'), findsOneWidget);
      expect(find.text('Set 1 · 176.4 lb × 8 @8'), findsOneWidget);
      expect(find.text('Set 1 · 1.24 mi · 10:00'), findsOneWidget);
    });
  });

  testWidgets('tapping Training now opens that workout', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.app.remote
        ..seed('mona', 'sessions', 'live', _session('live', DateTime(2026, 11, 4, 18, 5), finished: false))
        ..seed('mona', 'sets', 'l1', _set('l1', 'live', 'c-bench', 'Bench press', 1, kg: 70, reps: 5, at: DateTime(2026, 11, 4, 18, 10)));
      await _open(tester);

      await tester.tap(find.text('Training now · started 18:05'));
      await tester.pumpAndSettle();

      expect(find.byType(ClientWorkoutScreen), findsOneWidget);
      expect(find.text('Training now'), findsOneWidget);
      expect(find.text('Set 1 · 70 kg × 5'), findsOneWidget);
    });
  });

  testWidgets('a 2-day-old unfinished workout is listed, not Training now', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.app.remote.seed('mona', 'sessions', 'old', _session('old', DateTime(2026, 11, 2, 18), name: 'Leg day', finished: false));
      await _open(tester);

      expect(find.textContaining('Training now'), findsNothing);
      expect(find.text('Leg day'), findsOneWidget);
      expect(find.text('Monday · 18:00'), findsOneWidget);

      await tester.tap(find.text('Leg day'));
      await tester.pumpAndSettle();
      expect(find.byType(ClientWorkoutScreen), findsOneWidget);
      expect(find.text('Training now'), findsNothing);
    });
  });

  testWidgets('two unfinished workouts both appear', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.app.remote
        ..seed('mona', 'sessions', 'old', _session('old', DateTime(2026, 11, 2, 18), name: 'Leg day', finished: false))
        ..seed('mona', 'sessions', 'live', _session('live', DateTime(2026, 11, 4, 18, 5), finished: false));
      await _open(tester);

      expect(find.text('Training now · started 18:05'), findsOneWidget);
      expect(find.text('Leg day'), findsOneWidget);
    });
  });

  testWidgets('a workout deleted on their phone says so', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _tuesday(r);
      await _open(tester);
      await tester.tap(find.text('Workout'));
      await tester.pumpAndSettle();

      r.app.remote.seed('mona', 'sessions', 'b', {'updatedAt': 3, 'deviceId': 'phone-1', 'deleted': true});
      await tester.pumpAndSettle();

      expect(find.text('This workout was deleted.'), findsOneWidget);
    });
  });

  testWidgets('offline keeps the list with the offline line', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _monday(r);
      await _open(tester);
      expect(find.text('Offline: showing what loaded before.'), findsNothing);

      r.app.remote.offline = true;
      // A change the listener sees, whose read then fails.
      _tuesday(r);
      await tester.pumpAndSettle();

      expect(find.text('Offline: showing what loaded before.'), findsOneWidget);
      expect(find.text('Push day'), findsOneWidget);
      final line = tester.getTopLeft(find.text('Offline: showing what loaded before.')).dy;
      expect(line, lessThan(tester.getTopLeft(find.byTooltip('Workouts')).dy));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Try again on the offline line reads again once back online', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _monday(r);
      await _open(tester);
      r.app.remote.offline = true;
      _tuesday(r);
      await tester.pumpAndSettle();
      expect(find.text('Offline: showing what loaded before.'), findsOneWidget);

      // Back online, and nothing new on their side for a listener to hear.
      r.app.remote.offline = false;
      await tester.tap(find.widgetWithText(TextButton, 'Try again'));
      await tester.pumpAndSettle();

      expect(find.text('Offline: showing what loaded before.'), findsNothing);
      expect(find.text('Try again'), findsNothing);
    });
  });

  // 29 Nov: on a phone the five tabs were cut ("Workou…", "Check-…"); 1 Dec:
  // scrolling them felt crowded and hid one. Now five icons always fit, and
  // only the selected one shows its name, whole.
  for (final (language, width, scale) in [
    ('english', 320.0, 1.0),
    ('english', 375.0, 1.0),
    ('arabic', 320.0, 1.0),
    ('english', 320.0, 2.0),
    ('english', 1280.0, 1.0),
  ]) {
    testWidgets('all five tabs fit, $language at $width wide, text ×$scale; each one opens', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await FakeClock(_now).run(() async {
        await _rig(tester, size: Size(width, 700), prefs: {SettingsController.languageKey: language});
        await _open(tester);
        final names = [tr('Workouts'), tr('Progress'), tr('Body'), tr('Check-ins'), tr('Plan')];
        for (var i = 0; i < names.length; i++) {
          final tab = _inPage(find.byTooltip(names[i]));
          expect(tab, findsOneWidget);
          final box = tester.getRect(tab);
          expect(box.left, greaterThanOrEqualTo(0), reason: '${names[i]} is off the left');
          expect(box.right, lessThanOrEqualTo(width), reason: '${names[i]} is off the right');
          await tester.tap(tab);
          await tester.pumpAndSettle();
          expect(DefaultTabController.of(tester.element(tab)).index, i);
          // The selected tab shows its name, all of it.
          final label = _inPage(find.descendant(of: tab, matching: find.text(names[i])));
          expect(label, findsOneWidget);
          expect(tester.getRect(label).right, lessThanOrEqualTo(width));
        }
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('Arabic at text scale 2.0 on 320×568', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, size: const Size(320, 568), prefs: {SettingsController.languageKey: 'arabic'});
      _monday(r);
      _tuesday(r);
      r.app.remote.seed('mona', 'sessions', 'live', _session('live', DateTime(2026, 11, 4, 18, 5), finished: false));
      await _open(tester);

      expect(L10n.isArabic, isTrue);
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(find.text('التمارين'), findsWidgets);
      expect(find.textContaining('يتمرّن الآن'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tuesday's freeform workout, "Workout" in Arabic.
      await tester.drag(find.byType(NestedScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تمرين'));
      await tester.pumpAndSettle();
      expect(find.byType(ClientWorkoutScreen), findsOneWidget);
      expect(find.text('إحماء · 40 kg × 10'), findsOneWidget);
      expect(find.text('المجموعة 1 · 80 kg × 8 @8'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('at 1280×800 the content is at most 960 wide', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, size: const Size(1280, 800));
      _monday(r);
      await _open(tester);

      expect(find.byType(ClientScreen), findsOneWidget);
      expect(tester.getSize(find.byType(TabBarView)).width, lessThanOrEqualTo(ClientScreen.maxWidth));
      expect(tester.getSize(find.byType(TabBarView)).width, greaterThan(700));
    });
  });
}
