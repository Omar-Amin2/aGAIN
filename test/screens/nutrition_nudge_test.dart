// The nutrition targets after onboarding (owner, 13 Oct): onboarding offers
// them only on kGoHomeLabel, so nothing stands between a Start
// and the workout (roadmap §4.5). A lifter it went straight past gets Home's
// one-time card after the first workout, through P3's NudgeQueue: "Set up"
// opens them, × is "Not now", and either answers it for good. Onboarding's
// step says it is optional and has a big "Skip for now".
import 'package:flutter/widgets.dart' show Scrollable;
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart' show kGoHomeLabel;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/nutrition_screen.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/state/nutrition_profile.dart';

import '../support/harness.dart';

const _toOffer = {NutritionProfile.offeredKey: false};

Finder get _card => find.text('Nutrition targets');

/// [n] finished workouts.
Future<void> _seedWorkouts(Database db, int n) async {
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
  testWidgets('after the first workout, Home offers the targets once', (tester) async {
    final app = await pumpApp(tester, prefs: _toOffer, seed: (db) => _seedWorkouts(db, 1));
    expect(_card, findsOneWidget);
    expect(find.text('Daily calories and macros from your measurements.'), findsOneWidget);
    await tester.pump();
    expect(app.prefs.getString(NudgeQueue.kLastShown), 'nutrition@home', reason: "the day's one nudge");

    // Under the stats and the muscles (workout-ui): scrolled to.
    await tester.ensureVisible(find.byTooltip('Not now'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Not now'));
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
    expect(app.settings.nutrition.offered, isTrue, reason: 'Not now answers it for good');
  });

  testWidgets('"Set up" opens the targets and answers the card', (tester) async {
    final app = await pumpApp(tester, prefs: _toOffer, seed: (db) => _seedWorkouts(db, 1));
    await Scrollable.ensureVisible(tester.element(find.text('Set up')), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(find.text('Save targets'), findsOneWidget, reason: 'the screen itself, not the onboarding step');
    expect(app.settings.nutrition.offered, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(MainShell), findsOneWidget);
    expect(_card, findsNothing);
  });

  testWidgets('not before a workout', (tester) async {
    await pumpApp(tester, prefs: _toOffer);
    expect(_card, findsNothing);
  });

  testWidgets('not once onboarding offered it', (tester) async {
    await pumpApp(tester, seed: (db) => _seedWorkouts(db, 1));
    expect(_card, findsNothing);
  });

  testWidgets('not once set up', (tester) async {
    await pumpApp(tester, prefs: {
      ..._toOffer,
      NutritionProfile.sexKey: 'male',
      NutritionProfile.birthYearKey: 1990,
      NutritionProfile.goalKey: 'maintain',
    }, seed: (db) => _seedWorkouts(db, 1));
    expect(_card, findsNothing);
  });

  testWidgets('one card a day: the backup card first, the targets another day', (tester) async {
    await pumpApp(tester, prefs: _toOffer, seed: (db) => _seedWorkouts(db, 10));
    expect(find.text('Back up your workouts'), findsOneWidget);
    expect(_card, findsNothing, reason: 'one card per screen');
  });

  testWidgets("onboarding's step says it is optional; Skip for now goes on", (tester) async {
    final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary, prefs: _toOffer);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    await tap(find.text('Get started'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    await tap(find.text(kGoHomeLabel));
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(find.text('Last step, optional'), findsOneWidget);
    await tap(find.text('Skip for now'));
    expect(find.byType(NutritionScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.training.isOnboarded, isTrue);
    expect(app.settings.nutrition.offered, isTrue);
  });
}
