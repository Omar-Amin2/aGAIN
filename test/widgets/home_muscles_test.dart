// Home's "Muscles this week" (workout-ui): this week's hard sets per muscle
// as bars, the big muscles not trained for a week, nothing without recent
// history, and a tap to Trends.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/widgets/home/home_muscles.dart';

import '../support/harness.dart';

Future<AppHarness> _pump(WidgetTester tester) => pumpApp(tester, size: const Size(390, 1400), seed: (db) async {
      Future<void> m(String id, List<String> p, List<String> s) => db.update(
          'exercises', {'primary_muscles': jsonEncode(p), 'secondary_muscles': jsonEncode(s)},
          where: 'id = ?', whereArgs: [id]);
      await m('seed-bench-press', ['chest'], ['shoulders', 'triceps']);
      await m('seed-back-squat', ['quadriceps'], ['glutes']);
    });

/// A finished workout [daysAgo] days ago at noon, of [sets] working sets of
/// [exerciseId].
Future<void> _log(AppHarness app, String id, String exerciseId, {required int daysAgo, int sets = 3}) async {
  final now = DateTime.now();
  final d = DateTime(now.year, now.month, now.day - daysAgo, 12);
  await app.sessions.insertSession(
      WorkoutSession(id: id, date: d, durationSeconds: 1800, finishedAt: d.add(const Duration(minutes: 30))));
  for (var k = 0; k < sets; k++) {
    await app.sessions.insertSet(SetEntry(
        id: '$id-$k', sessionId: id, exerciseId: exerciseId, actualReps: 8, actualWeight: 60, setNumber: k + 1,
        loggedAt: d));
  }
}

Finder get _card => find.byKey(HomeMuscles.panelKey);

void main() {
  testWidgets('nothing without a workout in the last eight weeks', (tester) async {
    final app = await _pump(tester);
    await _log(app, 'old', 'seed-back-squat', daysAgo: 70);
    await app.history.load();
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
  });

  testWidgets("this week's muscles as bars, most first; the big ones not trained for a week named; "
      'a tap opens Trends', (tester) async {
    final app = await _pump(tester);
    await _log(app, 'squat', 'seed-back-squat', daysAgo: 0, sets: 4);
    await _log(app, 'bench', 'seed-bench-press', daysAgo: 9);
    await app.history.load();
    await tester.pumpAndSettle();

    final card = find.descendant(of: _card, matching: find.byType(Text));
    final texts = [for (final t in tester.widgetList<Text>(card)) t.data];
    expect(texts, containsAllInOrder(['Muscles this week', 'Quads', '4', 'Glutes', '2']));
    expect(texts, contains('Not trained in 7+ days: Chest, Shoulders'));
    expect(texts, isNot(contains('Triceps')), reason: 'a small muscle is never named as due');

    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(_card),
      matchesSemantics(
        label: 'Muscles this week. Quads: 4 hard sets, Glutes: 2 hard sets. '
            'Not trained in 7+ days: Chest, Shoulders',
        hint: 'Opens Trends',
        isButton: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();

    await tester.ensureVisible(_card);
    await tester.tap(_card);
    await tester.pumpAndSettle();
    expect(find.byType(TrendsScreen), findsOneWidget);
  });

  testWidgets('a week with no hard sets yet says so, and still names what is due', (tester) async {
    final app = await _pump(tester);
    await _log(app, 'bench', 'seed-bench-press', daysAgo: 12);
    await app.history.load();
    await tester.pumpAndSettle();
    expect(find.descendant(of: _card, matching: find.text('No hard sets this week yet.')), findsOneWidget);
    expect(find.descendant(of: _card, matching: find.text('Not trained in 7+ days: Chest, Shoulders')),
        findsOneWidget);
  });
}
