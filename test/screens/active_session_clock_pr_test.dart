import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/session/duration_sheet.dart';
import 'package:workout_tracker/widgets/session/pr_chip.dart';
import 'package:workout_tracker/widgets/session/pr_toast.dart';
import 'package:workout_tracker/widgets/session/session_actions.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session/set_keypad.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The workout's PR feedback (P3 item 5, H6) and its honest clock (P3
/// item 6, H12), on the real screen.
void main() {
  setUpAll(loadAppFonts);

  /// Haptics the screen asked for, e.g. `HapticFeedbackType.heavyImpact`.
  List<String> recordHaptics(WidgetTester tester) {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return haptics;
  }

  /// A finished Legs workout a week ago with [sets] of Back Squat.
  Future<void> lastWeek(AppHarness app, List<(double, int)> sets) async {
    final date = FakeClock.defaultStart.subtract(const Duration(days: 7));
    await app.sessions.insertSession(WorkoutSession(
      id: 'last-week',
      date: date,
      durationSeconds: 3600,
      routineId: testRoutine.id,
      finishedAt: date.add(const Duration(hours: 1)),
    ));
    var n = 1;
    for (final (kg, reps) in sets) {
      await app.sessions.insertSet(SetEntry(
        id: 'last-week-$n',
        sessionId: 'last-week',
        exerciseId: 'seed-back-squat',
        actualReps: reps,
        actualWeight: kg,
        setNumber: n++,
        loggedAt: date,
      ));
    }
    await app.history.load();
  }

  Iterable<String> announced(WidgetTester tester) => tester.takeAnnouncements().map((a) => a.message);

  group('personal records', () {
    testWidgets('a heavier set than ever: the medal, a heavy haptic, an announcement, and a toast that moves nothing',
        (tester) async {
      final haptics = recordHaptics(tester);
      final s = await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5), (100, 5)]));
      final squat = s.controller.exercises.single;
      final log = tester.getTopLeft(find.byType(LogSetButton));

      s.controller.updateDraft(squat, weight: 105);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();

      expect(find.byType(PrMedal), findsOneWidget);
      expect(find.bySemanticsLabel('Set 1, personal record. Show records'), findsOneWidget);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(announced(tester), contains('Personal record, Back Squat: best estimated one-rep max, 122.5 kilograms'));

      expect(find.byType(PrToast), findsOneWidget);
      expect(find.text('New best e1RM'), findsOneWidget);
      expect(find.text('122.5 kg'), findsOneWidget, reason: 'the number on its own line, never cut (F265)');
      expect(find.text('+2 more'), findsOneWidget, reason: 'heaviest weight and set volume too');
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getTopLeft(find.byType(LogSetButton)), log, reason: 'an overlay: nothing moves');
      final toast = tester.getRect(find.byType(PrToast));
      expect(toast.top, greaterThanOrEqualTo(0));

      // It goes by itself; the medal stays.
      await tester.pump(PrToast.hold + PrToast.slide * 2);
      await tester.pump();
      expect(find.byType(PrToast), findsNothing);
      expect(find.byType(PrMedal), findsOneWidget);

      // A set that only ties is no record.
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      expect(find.byType(PrMedal), findsOneWidget);
      expect(find.byType(PrToast), findsNothing);

      // The medal: every record it broke and what each beat, then its set
      // type (F261).
      await tester.tap(find.byType(PrMedal));
      await tester.pumpAndSettle();
      expect(find.text('3 personal records'), findsOneWidget);
      expect(find.text('New best e1RM · 122.5 kg'), findsOneWidget);
      expect(find.text('Heaviest weight · 105 kg'), findsOneWidget);
      expect(find.text('was 100 kg'), findsOneWidget);
      expect(find.text('See all sets'), findsNothing, reason: "the summary's: here the sets are in view");
      await tester.tap(find.text('Change set type'));
      await tester.pumpAndSettle();
      expect(find.text('Warm-up'), findsWidgets, reason: 'the set type sheet');
    });

    testWidgets("a Beginner's record leads with the weight lifted, the estimate last (F262)", (tester) async {
      final s = await pumpSession(tester,
          prefs: {'training.level': 'beginner'}, beforeStart: (app) => lastWeek(app, [(100, 5), (100, 5)]));
      final squat = s.controller.exercises.single;
      s.controller.updateDraft(squat, weight: 105);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      final toast = find.byType(PrToast);
      expect(find.descendant(of: toast, matching: find.text('Heaviest weight')), findsOneWidget);
      expect(find.descendant(of: toast, matching: find.text('105 kg')), findsOneWidget);
      expect(announced(tester), contains('Personal record, Back Squat: heaviest weight, 105 kilograms'));
      await tester.pump(PrToast.hold + PrToast.slide * 2);
      await tester.pump();

      // Its records, the estimate last; no set types for a Beginner.
      await tester.tap(find.byType(PrMedal));
      await tester.pumpAndSettle();
      final rows = [
        for (final t in ['Heaviest weight · 105 kg', 'Best set volume · 525 kg', 'New best e1RM · 122.5 kg'])
          tester.getTopLeft(find.text(t)).dy,
      ];
      expect(rows, orderedEquals([...rows]..sort()));
      expect(find.text('Change set type'), findsNothing);
    });

    testWidgets("a record on a single-side set's second side: its medal and label on that side's line (F259)",
        (tester) async {
      final s = await pumpSession(tester, beforeStart: (app) async {
        await lastWeek(app, [(100, 5), (100, 5)]);
        // No weaker side: left is listed first, right second.
        await app.library.setDetails('seed-back-squat', isUnilateral: true);
      });
      final squat = s.controller.exercises.single;

      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      expect(find.byType(PrMedal), findsNothing, reason: 'the left side only tied');
      s.controller.updateDraft(squat, weight: 105);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();

      expect(find.byType(PrMedal), findsOneWidget, reason: "on the right side's line, the second");
      expect(find.bySemanticsLabel('Set 1, right side, personal record'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('personal record')), findsOneWidget, reason: 'the left side has none');
      final medal = tester.getRect(find.byType(PrMedal));
      final leftTag = tester.getRect(find.text('L').first);
      expect(medal.top, greaterThan(leftTag.bottom), reason: 'below the first line, not on it');
      expect(find.textContaining('Back Squat · Right'), findsOneWidget, reason: 'the toast names the side');
      expect(announced(tester),
          contains('Personal record, Back Squat, right side: best estimated one-rep max, 122.5 kilograms'));
    });

    testWidgets('a rep max alone is recorded quietly: no toast, no medal', (tester) async {
      final haptics = recordHaptics(tester);
      final s = await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5), (60, 12)]));
      final squat = s.controller.exercises.single;
      s.controller.updateDraft(squat, weight: 65, reps: 8);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      expect(squat.prHits.values.single.single.kind.name, 'repMax');
      expect(find.byType(PrToast), findsNothing);
      expect(find.byType(PrMedal), findsNothing);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      expect(announced(tester).where((m) => m.startsWith('Personal record')), isEmpty);
    });

    testWidgets('a logged set corrected into a record is celebrated; corrected back, the loss is announced (F263)',
        (tester) async {
      final haptics = recordHaptics(tester);
      final s = await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5), (100, 5)]));
      final squat = s.controller.exercises.single;
      Finder key(String label) => find.descendant(of: find.byType(SetKeypad), matching: find.text(label));
      Future<void> correctReps(String reps) async {
        await tester.tap(find.bySemanticsLabel('Set 1 reps'));
        await tester.pumpAndSettle();
        await tester.tap(key(reps));
        await tester.tap(find.bySemanticsLabel('Hide keypad'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Logged as planned, 100 × 5: a tie, no record.
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      expect(find.byType(PrMedal), findsNothing);
      haptics.clear();
      announced(tester);

      // They got 7.
      await correctReps('7');
      expect(squat.sets.first.actualReps, 7);
      expect(find.byType(PrMedal), findsOneWidget);
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.byType(PrToast), findsOneWidget);
      expect(announced(tester).where((m) => m.startsWith('Personal record, Back Squat')), hasLength(1));
      await tester.pumpAndSettle(PrToast.hold + PrToast.slide * 2);

      // 8 adds nothing new to see: the medal was already there.
      haptics.clear();
      await correctReps('8');
      expect(haptics, isNot(contains('HapticFeedbackType.heavyImpact')));
      expect(find.byType(PrToast), findsNothing);
      expect(announced(tester).where((m) => m.startsWith('Personal record')), isEmpty);

      // Back to 5: the medal goes, and a screen reader is told.
      await correctReps('5');
      await tester.pumpAndSettle();
      expect(find.byType(PrMedal), findsNothing);
      expect(announced(tester), contains('Set 1: no longer a personal record'));
    });

    testWidgets('a record far above the best is asked about, not cheered: Undo while it is live (F267)',
        (tester) async {
      final haptics = recordHaptics(tester);
      final s = await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5), (100, 5)]));
      final squat = s.controller.exercises.single;

      // A doubled 0: 1000 for 100.
      s.controller.updateDraft(squat, weight: 1000);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      expect(find.byType(PrMedal), findsOneWidget, reason: 'it is still the best, until fixed');
      expect(haptics, isNot(contains('HapticFeedbackType.heavyImpact')));
      expect(haptics, contains('HapticFeedbackType.lightImpact'));
      expect(find.text('Typo? Your best was 100 kg. Undo it if so.'), findsOneWidget);
      expect(announced(tester).where((m) => m.endsWith('Typo? Your best was 100 kg. Undo it if so.')), hasLength(1));
      await tester.pumpAndSettle(PrToast.hold + PrToast.slide * 2);

      // A real record keeps its cheer.
      haptics.clear();
      s.controller.updateDraft(squat, weight: 1005);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      expect(haptics, contains('HapticFeedbackType.heavyImpact'));
      expect(find.textContaining('Typo?'), findsNothing);
    });

    for (final newer in [false, true]) {
      testWidgets(
          newer
              ? 'a slip whose toast waits while a newer set is logged is fixed on the set, not by Undo (F267)'
              : 'a slip whose toast waits its turn offers Undo while Undo still takes it back (F267)', (tester) async {
        // Squat and bench, each done last week; their records toast one at
        // a time (F268).
        const bench = RoutineExercise(
            id: 'item-bench', routineId: 'routine-legs', exerciseId: 'seed-bench-press', targetSets: 3,
            targetReps: 5, targetWeight: 60, orderInRoutine: 1, restSeconds: 90);
        final s = await pumpSession(tester, items: [...testRoutineItems, bench], beforeStart: (app) async {
          await lastWeek(app, [(100, 5)]);
          await app.sessions.insertSet(SetEntry(
              id: 'last-week-bench', sessionId: 'last-week', exerciseId: 'seed-bench-press', actualReps: 5,
              actualWeight: 60, setNumber: 1, loggedAt: FakeClock.defaultStart.subtract(const Duration(days: 7))));
          await app.history.load();
        });
        final c = s.controller;
        final [squat, press] = c.exercises;
        final context = tester.element(find.byType(LogSetButton));
        Future<void> log(SessionExercise e, double kg) async {
          c.updateDraft(e, weight: kg);
          unawaited(logSet(context, e));
          await tester.pump();
        }

        Finder inToast(String text) => find.descendant(of: find.byType(PrToast), matching: find.text(text));
        await log(squat, 105);
        expect(inToast('Back Squat'), findsOneWidget);
        // A doubled 0 on the bench: its toast waits for the squat's.
        await log(press, 600);
        expect(find.textContaining('Typo?'), findsNothing, reason: 'it waits');
        expect(c.undoable?.entry.id, press.sets.single.id);
        if (newer) {
          await log(squat, 100);
          expect(squat.prEntryIds, hasLength(1), reason: "no record: today's 105 was more");
          expect(c.undoable?.entry.id, squat.sets.last.id, reason: 'Undo would take back the squat now');
        }
        // The squat's goes after its short hold; then the bench's shows.
        await tester.pump(PrToast.slide);
        await tester.pump(PrToast.shortHold + PrToast.slide * 2);
        await tester.pump();
        expect(inToast('Barbell Bench Press'), findsOneWidget);
        expect(
            inToast(newer
                ? 'Typo? Your best was 60 kg. Tap the set to fix it.'
                : 'Typo? Your best was 60 kg. Undo it if so.'),
            findsOneWidget);
        await tester.pumpAndSettle(PrToast.hold + PrToast.slide * 2);
        s.rest.skip();
      });
    }

    testWidgets('a set corrected to a slip of its value is asked about, fixed on the set (F267)', (tester) async {
      final haptics = recordHaptics(tester);
      final s = await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5), (100, 5)]));
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      haptics.clear();
      Finder key(String label) => find.descendant(of: find.byType(SetKeypad), matching: find.text(label));

      // 5 reps corrected to 55: set volume is a record, the reps a slip.
      await tester.tap(find.bySemanticsLabel('Set 1 reps'));
      await tester.pumpAndSettle();
      await tester.tap(key('5').last); // the last: the field reads 5 too
      await tester.tap(key('5').last);
      await tester.tap(find.bySemanticsLabel('Hide keypad'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(s.controller.exercises.single.sets.first.actualReps, 55);
      expect(haptics, isNot(contains('HapticFeedbackType.heavyImpact')));
      expect(find.text('Typo? Check the reps. Tap the set to fix it.'), findsOneWidget,
          reason: "Undo would take the whole set back, not the correction");
    });

    testWidgets("in an exercise's first workout, which has no records, a slip is still asked about (F266, F267)",
        (tester) async {
      final haptics = recordHaptics(tester);
      final s = await pumpSession(tester);
      final squat = s.controller.exercises.single;
      Finder key(String label) => find.descendant(of: find.byType(SetKeypad), matching: find.text(label));
      Future<void> logIt() async {
        await tester.tap(find.byType(LogSetButton));
        await tester.pump();
      }

      // 100 × 5 twice, then a doubled 0 corrected into set 2.
      await logIt();
      await logIt();
      expect(find.byType(PrToast), findsNothing);
      await tester.tap(find.bySemanticsLabel('Set 2 weight'));
      await tester.pumpAndSettle();
      for (final k in ['1', '0', '0', '0']) {
        await tester.tap(key(k).last);
      }
      await tester.tap(find.bySemanticsLabel('Hide keypad'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(squat.sets.last.actualWeight, 1000);
      expect(find.byType(PrMedal), findsNothing, reason: "the squat's first workout");
      expect(find.text('Typo? Check the weight. Tap the set to fix it.'), findsOneWidget,
          reason: "today's earlier sets are no best to name");
      await tester.pumpAndSettle(PrToast.hold + PrToast.slide * 2);

      // Fixed back to 100: nothing to ask.
      await tester.tap(find.bySemanticsLabel('Set 2 weight'));
      await tester.pumpAndSettle();
      for (final k in ['1', '0', '0']) {
        await tester.tap(key(k).last);
      }
      await tester.tap(find.bySemanticsLabel('Hide keypad'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(squat.sets.last.actualWeight, 100);
      expect(find.byType(PrToast), findsNothing);

      // Logged as 1000: asked, with the dock's Undo.
      haptics.clear();
      announced(tester);
      s.controller.updateDraft(squat, weight: 1000);
      await tester.pump();
      await logIt();
      expect(find.byType(PrMedal), findsNothing);
      expect(haptics, isNot(contains('HapticFeedbackType.heavyImpact')));
      expect(haptics, contains('HapticFeedbackType.lightImpact'));
      expect(find.text('Typo? Check the weight. Undo it if so.'), findsOneWidget);
      expect(announced(tester), contains('Back Squat. Typo? Check the weight. Undo it if so.'));
      await tester.pumpAndSettle(PrToast.hold + PrToast.slide * 2);
      s.rest.skip();
    });

    testWidgets("PREVIOUS's long press reads the best from the records", (tester) async {
      await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5), (90, 8)]));
      await tester.longPress(find.textContaining('100 × 5').first);
      await tester.pump();
      expect(find.textContaining('Best: 100 × 5'), findsOneWidget);
    });

    /// Logs a 110 kg squat over last week's 100, and lets its toast slide in.
    Future<SessionHarness> logRecord(WidgetTester tester) async {
      final s = await pumpSession(tester, beforeStart: (app) => lastWeek(app, [(100, 5)]));
      s.controller.updateDraft(s.controller.exercises.single, weight: 110);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PrToast), findsOneWidget);
      return s;
    }

    testWidgets('the toast sits under the header, whose buttons stay in reach, and goes with the workout',
        (tester) async {
      await logRecord(tester);
      final toast = tester.getRect(find.byType(PrToast));
      for (final button in [find.byTooltip('Minimise workout'), find.text('Finish'), find.byTooltip('Change this rest')]) {
        expect(toast.top, greaterThanOrEqualTo(tester.getRect(button).bottom), reason: 'below $button');
      }
      // A tap on it is its own: nothing under it gets it.
      final viewport = tester.renderObject(find.descendant(of: find.byType(ListView), matching: find.byType(Viewport)));
      final hit = tester.hitTestOnBinding(toast.center).path.map((e) => e.target);
      expect(hit, isNot(contains(viewport)));

      await tester.tap(find.text('Finish'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Finish workout?'), findsOneWidget);
      await tester.tap(find.text('Finish').last);
      for (var i = 0; i < 15 && find.byType(ActiveSessionScreen).evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ActiveSessionScreen), findsNothing);
      await tester.pump();
      expect(find.byType(PrToast), findsNothing, reason: 'well before its 3 s were up');
    });

    testWidgets('a tap or a swipe up sends the toast away at once', (tester) async {
      final s = await logRecord(tester);
      await tester.tap(find.byType(PrToast));
      await tester.pump();
      await tester.pump(PrToast.slide);
      await tester.pump();
      expect(find.byType(PrToast), findsNothing);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);

      s.rest.skip();
      s.controller.updateDraft(s.controller.exercises.single, weight: 120);
      await tester.pump();
      await tester.tap(find.byType(LogSetButton));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PrToast), findsOneWidget);
      await tester.fling(find.byType(PrToast), const Offset(0, -60), 800);
      await tester.pump();
      await tester.pump(PrToast.slide);
      await tester.pump();
      expect(find.byType(PrToast), findsNothing);
      s.rest.skip();
    });

    testWidgets("Undo takes the toast back with the record; so does a deleted set's", (tester) async {
      final s = await logRecord(tester);
      await tester.tap(find.byType(UndoLogButton));
      await tester.pump();
      await tester.pump(PrToast.slide);
      await tester.pump();
      expect(find.byType(PrToast), findsNothing, reason: 'nothing left to celebrate');
      expect(find.byType(PrMedal), findsNothing);

      await tester.tap(find.byType(LogSetButton));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PrToast), findsOneWidget);
      final squat = s.controller.exercises.single;
      await s.controller.removeSet(squat, 1)!.saved;
      await tester.pump();
      await tester.pump(PrToast.slide);
      await tester.pump();
      expect(find.byType(PrToast), findsNothing);
      s.rest.skip();
    });
  });

  group('the clock', () {
    testWidgets('Pause in the Duration sheet stops the clock; the banner sits above the dock; a set resumes',
        (tester) async {
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        final log = tester.getTopLeft(find.byType(LogSetButton));
        await tester.pump(const Duration(seconds: 65));
        expect(find.text('1:05'), findsOneWidget, reason: 'the header shows the active time');

        await tester.tap(find.bySemanticsLabel(RegExp(r'^Legs\. Duration 1 minute 5 seconds')));
        await tester.pumpAndSettle();
        expect(find.text('Started at'), findsOneWidget);
        await tester.tap(find.text('Pause workout'));
        await tester.pump();
        expect(c.isPaused, isTrue);
        expect(find.text('Resume workout'), findsOneWidget, reason: 'the button turns into Resume');
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();

        expect(find.byType(PausedBanner), findsOneWidget);
        final frozen = c.activeSeconds;
        await tester.pump(const Duration(seconds: 30));
        expect(c.activeSeconds, frozen);
        expect(find.text(formatDuration(frozen)), findsOneWidget, reason: 'the header clock is frozen');
        expect(find.textContaining('Paused · 0:3'), findsOneWidget);
        expect(tester.getTopLeft(find.byType(LogSetButton)), log, reason: 'the glass grows upward; Log stays put');

        await tester.tap(find.bySemanticsLabel('Mark set 1 done').first);
        await tester.pump();
        expect(c.isPaused, isFalse);
        expect(find.byType(PausedBanner), findsNothing);
        expect(announced(tester), contains('Workout resumed'));
        expect(s.controller.exercises.single.sets, hasLength(1));
      });
    });

    testWidgets('a start picked later than now is turned down, not moved to yesterday', (tester) async {
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        final start = c.startedAt;
        await tester.pump(const Duration(minutes: 1));
        await tester.tap(find.bySemanticsLabel(RegExp(r'^Legs\. Duration')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Started at'));
        await tester.pumpAndSettle();
        // 6:15 PM, a quarter of an hour from now, typed in the picker.
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(1), '15');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('The start can\'t be in the future.'), findsOneWidget);
        expect(c.startedAt, start, reason: 'not 18:15 yesterday, a 24-hour workout');
        expect(c.activeSeconds, lessThan(5 * 60));
        expect((await s.app.sessions.getSession(c.session.id))!.date, start);
      });
    });

    test('a picked start is today, or yesterday only for a workout that crossed midnight', () {
      final now = DateTime(2026, 10, 6, 0, 20);
      expect(startFromPickedTime(const TimeOfDay(hour: 23, minute: 15),
              startedAt: DateTime(2026, 10, 5, 23, 30), now: now),
          DateTime(2026, 10, 5, 23, 15));
      expect(startFromPickedTime(const TimeOfDay(hour: 0, minute: 10),
              startedAt: DateTime(2026, 10, 5, 23, 30), now: now),
          DateTime(2026, 10, 6, 0, 10));
      final morning = DateTime(2026, 10, 6, 10, 30);
      expect(startFromPickedTime(const TimeOfDay(hour: 10, minute: 45),
              startedAt: DateTime(2026, 10, 6, 10, 30), now: morning),
          DateTime(2026, 10, 6, 10, 45), reason: 'in the future, for changeStart to turn down');
      expect(startFromPickedTime(const TimeOfDay(hour: 10, minute: 5),
              startedAt: DateTime(2026, 10, 6, 10, 30), now: morning),
          DateTime(2026, 10, 6, 10, 5));
    });

    testWidgets('the banner resumes the workout too', (tester) async {
      final s = await pumpSession(tester);
      s.controller.pause();
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Resume workout'));
      await tester.pump();
      expect(s.controller.isPaused, isFalse);
      expect(find.byType(PausedBanner), findsNothing);
    });

    testWidgets('after 14 h away the gap is left out, with a passive note; a pulled-down shade is not away',
        (tester) async {
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester);
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        s.rest.skip();
        await tester.pump();

        // The notification shade: inactive, then back. Not time away.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        time.advance(const Duration(minutes: 40));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(find.textContaining('Paused while you were away'), findsNothing);
        expect(s.controller.activeSeconds, greaterThanOrEqualTo(40 * 60));

        // The phone goes in the bag overnight.
        for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        final before = s.controller.activeSeconds;
        time.advance(const Duration(hours: 14));
        for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump();
        expect(find.text('Paused while you were away · 14h 00m'), findsOneWidget);
        expect(find.byType(SnackBarAction), findsNothing, reason: 'no undo');
        expect(s.controller.activeSeconds, before);
        expect(s.controller.isPaused, isFalse, reason: 'the gap is left out; the workout goes on');
        final stored = await s.app.sessions.getSession(s.controller.session.id);
        expect(stored!.pausedSeconds, 14 * 3600);
      });
    });

    testWidgets('a workout reopened from Home leaves out the time since it was left', (tester) async {
      final time = FakeClock();
      await time.run(() async {
        final app = await pumpApp(tester);
        await app.routines.save(testRoutine, testRoutineItems);
        final start = FakeClock.defaultStart.subtract(const Duration(hours: 20));
        await app.sessions.insertSession(WorkoutSession(
          id: 'left',
          date: start,
          durationSeconds: 0,
          routineId: testRoutine.id,
          name: testRoutine.name,
        ));
        await app.sessions.insertSet(SetEntry(
          id: 'left-1',
          sessionId: 'left',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: 100,
          setNumber: 1,
          loggedAt: start.add(const Duration(minutes: 40)),
        ));
        await app.history.load();
        await tester.pumpAndSettle();
        final session = app.history.inProgress.single;
        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), session));
        await tester.pumpAndSettle();
        final screen = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen));
        expect(find.textContaining('Paused while you were away · 19h 20m'), findsOneWidget);
        expect(screen.controller.activeSeconds, closeTo(40 * 60, 2), reason: 'the 40 minutes it really took');
      });
    });

    testWidgets('the Duration sheet and the banner hold up at 200% on a 360 × 640 phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await pumpSession(tester, size: const Size(360, 640));
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Legs\. Duration')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause workout'));
      await tester.pumpAndSettle();
      expect(s.controller.isPaused, isTrue);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byType(PausedBanner), findsOneWidget);
      expect(tester.getRect(find.byType(LogSetButton)).bottom, lessThanOrEqualTo(640));
      // A RenderFlex overflow would have failed the test by now.
    });
  });
}
