// Home's one-time "Pick your level" card (P5): an install from before levels
// was put on Intermediate without being asked (`migrateLegacy`), so Home asks
// once, through P3's NudgeQueue. "Choose my level" opens Training settings; ×
// keeps Intermediate; either answers it for good.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/services/legacy_auth_migration.dart';
import 'package:workout_tracker/services/nudge_queue.dart';

import '../support/harness.dart';

const _pending = {'training.legacyIntro': true, 'training.level': 'intermediate'};

Finder get card => find.text('Pick your level');

/// [n] finished workouts, for the backup card's 10.
Future<void> seedWorkouts(Database db, int n) async {
  final start = DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch;
  for (var i = 0; i < n; i++) {
    final ms = start - i * 86400000;
    await db.insert('workout_sessions',
        {'id': 'w$i', 'date': ms, 'finished_at': ms + 3600000, 'duration_seconds': 3600});
    await db.insert('set_entries', {
      'id': 'w$i-1', 'session_id': 'w$i', 'exercise_id': 'seed-back-squat',
      'actual_reps': 5, 'actual_weight': 100, 'set_number': 1,
    });
  }
}

void main() {
  testWidgets('an upgraded install from before levels is asked once, on Home', (tester) async {
    final app = await pumpApp(
      tester,
      onboarded: false,
      prefs: {LegacyAuthMigration.sessionKey: 'u'},
      v3Seed: (db) async {
        await db.insert('users', {
          'id': 'u', 'email': 'u@example.test', 'display_name': 'Sam Lifter',
          'password_hash': 'hash', 'salt': 'salt', 'created_at': 1000,
        });
        await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 5000});
      },
    );
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.training.level, ExperienceLevel.intermediate);
    expect(card, findsOneWidget);
    expect(find.textContaining("You're on Intermediate"), findsOneWidget);
    await tester.pump();
    expect(app.prefs.getString(NudgeQueue.kLastShown), 'levelPick@home',
        reason: "it is the day's one nudge");
  });

  testWidgets('"Customize workout settings" opens Workout settings and answers it', (tester) async {
    final app = await pumpApp(tester, prefs: _pending);
    expect(card, findsOneWidget);
    // Under Up next (workout-ui): scrolled to first.
    await tester.ensureVisible(find.text('Customize workout settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customize workout settings'));
    await tester.pumpAndSettle();
    expect(find.byType(TrainingSettingsScreen), findsOneWidget);
    expect(app.training.legacyIntroPending, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  testWidgets('× keeps Intermediate and answers it; picking a level elsewhere does too',
      (tester) async {
    final app = await pumpApp(tester, prefs: _pending);
    await tester.tap(find.byTooltip('Keep Intermediate'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(app.training.level, ExperienceLevel.intermediate);
    expect(app.training.legacyIntroPending, isFalse);

    await app.prefs.setBool('training.legacyIntro', true);
    app.training.reload();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    await app.training.setLevel(ExperienceLevel.beginner);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  testWidgets('it waits for a day with no other nudge, and comes before the backup card',
      (tester) async {
    await pumpApp(tester, prefs: {
      ..._pending,
      NudgeQueue.kLastShownDay: NudgeQueue.dayKey(DateTime.now()),
      NudgeQueue.kLastShown: 'rating@workoutSummary',
    });
    expect(card, findsNothing, reason: 'one nudge a day');
  });

  testWidgets('one card on Home: the level card first, then nothing else that day', (tester) async {
    final app = await pumpApp(tester, prefs: _pending, seed: (db) => seedWorkouts(db, 10));
    expect(card, findsOneWidget);
    expect(find.text('Back up your workouts'), findsNothing, reason: 'one card per screen');
    await tester.tap(find.byTooltip('Keep Intermediate'));
    await tester.pumpAndSettle();
    expect(find.text('Back up your workouts'), findsNothing, reason: "today's nudge was the level card");
    expect(app.prefs.getString(NudgeQueue.kLastShown), 'levelPick@home');
  });

  testWidgets('not for a lifter who chose, or a new install', (tester) async {
    await pumpApp(tester, prefs: {'training.level': 'intermediate'});
    expect(card, findsNothing);
  });
}
