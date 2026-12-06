// Trends' layouts (tabs on phones and small tablets, the dashboard from
// 840 dp, the lift side by side when there is width to spare), its week
// labels and lift picker, on both themes.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/lift_chart_store.dart';
import 'package:workout_tracker/state/up_next_pick.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/glass.dart';
import 'package:workout_tracker/widgets/interactive_line_chart.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

/// Six weeks of workouts, two lifts each time, and a goal.
Future<void> _fill(AppHarness app) async {
  for (var week = 0; week < 6; week++) {
    await logExercises(app, ['seed-back-squat', 'seed-bench-press'],
        ago: Duration(days: 7 * week + 1));
  }
  await logExercises(app, ['seed-lat-pulldown'], ago: const Duration(days: 2));
}

Future<AppHarness> _openTrends(WidgetTester tester,
    {Size size = phoneSize, String mode = 'dark', bool fill = true}) async {
  final app = await pumpApp(tester, size: size, prefs: {'settings.themeMode': mode});
  if (fill) await _fill(app);
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
  return app;
}

/// The card around [content] (a chart, a list).
Finder _panelOf(Finder content) =>
    find.ancestor(of: content, matching: find.byType(GlassPanel)).first;

Finder get _records => _panelOf(find.text('est. 1RM').first);

/// Every seeded lift, all weight × reps: more than a card's 8 rows.
const _tenLifts = [
  'seed-bench-press', 'seed-chest-press-machine', 'seed-lat-pulldown', 'seed-seated-cable-row', 'seed-back-squat',
  'seed-leg-press', 'seed-overhead-press', 'seed-bicep-curl', 'seed-tricep-pushdown', 'seed-cable-crunch',
];
Finder get _chart => _panelOf(find.byType(InteractiveLineChart));

void main() {
  setUpAll(loadAppFonts);

  for (final mode in ['dark', 'light']) {
    testWidgets('a phone ($mode) gets Overview | Lifts | Goals tabs', (tester) async {
      await _openTrends(tester, mode: mode);
      expect(find.byType(TabBar), findsOneWidget);
      expect([for (final t in tester.widgetList<Tab>(find.byType(Tab))) t.text],
          ['Overview', 'Lifts', 'Goals']);

      // Overview: the totals, the weeks and the muscles; nothing of Lifts.
      expect(find.text('Workouts'), findsOneWidget);
      expect(find.text('Weight lifted per week'), findsOneWidget);
      expect(find.byType(SparkLine), findsNothing);

      await tester.tap(find.widgetWithText(Tab, 'Lifts'));
      await tester.pumpAndSettle();
      expect(find.text('Estimated 1RM progression'), findsOneWidget);
      expect(find.text('Personal records'), findsOneWidget);

      await tester.tap(find.widgetWithText(Tab, 'Goals'));
      await tester.pumpAndSettle();
      expect(find.text('Your goals'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Add goal'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('weeks are labelled "Oct 5"; this week is outlined and marked "so far"',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _openTrends(tester);
    final now = DateTime.now();
    final thisWeek = StatsService.startOfWeek(now);
    final chart = tester.widget<SimpleBarChart>(find.byType(SimpleBarChart));
    expect(chart.data, hasLength(8));
    expect(chart.data.last.label, DateFormat.MMMd().format(thisWeek));
    expect(chart.data.first.label,
        DateFormat.MMMd().format(DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 49)));
    expect([for (final d in chart.data) d.partial], [...List.filled(7, false), true]);
    expect(chart.data.last.note, 'so far');
    expect(find.text('so far'), findsOneWidget);
    final p = AppPalettes.competition;
    expect(chart.data.last.color, p.selectionEdge, reason: 'outlined, in the selection colour');

    // One node, read as words rather than eight numbers.
    expect(find.semantics.byLabel(RegExp(r'^Weight lifted per week, last 8 weeks: .*this week so far')),
        findsOne);
    semantics.dispose();
  });

  testWidgets('the weekly chart counts duration, volume or sets, led by this week',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _openTrends(tester);
    final weeks = StatsService.weeklyVolume(
        sessions: app.history.sessions, setsBySession: app.history.setsBySession, now: DateTime.now());
    List<double> bars() => [for (final d in tester.widget<SimpleBarChart>(find.byType(SimpleBarChart)).data) d.value];

    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Volume')).selected, isTrue);
    expect(bars(), [for (final w in weeks) w.volume]);
    // No caption line (22 Oct: the (?) says the span), whatever the chip:
    // the chips stay under the thumb.
    final chips = tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Volume')).dy;
    expect(find.text('Last 8 weeks. The outlined bar is this week so far.'), findsNothing);
    expect(find.textContaining('this week · ${weeks.last.sessions} workout'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Duration'));
    await tester.pumpAndSettle();
    expect(find.text('Time trained per week'), findsOneWidget);
    expect(find.text('Weight lifted per week'), findsNothing);
    expect(bars(), [for (final w in weeks) w.durationSeconds / 60]);
    expect(bars().reduce((a, b) => a + b), 7 * 60, reason: 'seven one-hour workouts');
    expect(find.semantics.byLabel(RegExp(r'^Time trained per week, last 8 weeks: .*this week so far')),
        findsOne);
    expect(tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Volume')).dy, chips);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Sets'));
    await tester.pumpAndSettle();
    expect(find.text('Sets per week'), findsOneWidget);
    expect(bars(), [for (final w in weeks) w.sets.toDouble()]);
    expect(bars().reduce((a, b) => a + b), 13, reason: 'two sets a week for six weeks, plus one');
    expect(find.text(plural(weeks.last.sets, 'set')), findsOneWidget, reason: 'the headline');
    expect(tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Volume')).dy, chips);

    // How each is counted, all three whatever the chip, behind the (?).
    await tester.tap(find.byTooltip('How weekly totals are counted'));
    await tester.pumpAndSettle();
    expect(find.text('Each workout from start to finish, added up'), findsOneWidget);
    expect(find.textContaining('Reps × weight, added up over every working set'), findsOneWidget);
    expect(find.textContaining('Every working set logged'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    semantics.dispose();
  });

  testWidgets('the lift picker lists the logged lifts A–Z and charts the one chosen',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _openTrends(tester);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    final picker = find.byType(DropdownMenu<String>);
    expect(picker, findsOneWidget);

    await tester.tap(picker);
    await tester.pumpAndSettle();
    final names = [
      for (final b in find.byType(MenuItemButton).evaluate())
        tester.widget<Text>(find.descendant(of: find.byWidget(b.widget), matching: find.byType(Text))).data!,
    ];
    expect(names, ['Back Squat', 'Barbell Bench Press', 'Lat Pulldown']);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Lat Pulldown'));
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel(RegExp(r'^Estimated one-rep max for Lat Pulldown')), findsOne);
    expect(find.textContaining('first logged'), findsOneWidget, reason: 'one workout of it');

    // A record row opens its lift's records and history (H18); back here,
    // it is the lift charted, and says so.
    final backSquatRecord = find.text('Back Squat').last;
    await tester.scrollUntilVisible(
      backSquatRecord,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(backSquatRecord);
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Back Squat')), findsOneWidget);
    Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel(RegExp(r'^Estimated one-rep max for Back Squat over 6 workouts')),
        findsOne);
    expect(
      tester.getSemantics(find.ancestor(of: find.text('Back Squat').last, matching: find.byType(InkWell)).first),
      isSemantics(isSelected: true, isButton: true),
    );
    semantics.dispose();
  });

  testWidgets('the lift picked is kept after the app is closed; before one, the lift done most is charted',
      (tester) async {
    final app = await _openTrends(tester);
    // A heavy leg press once: the strongest, but not the lift followed.
    final start = DateTime.now().subtract(const Duration(days: 4));
    await app.sessions.insertSession(WorkoutSession(id: 'press', date: start, durationSeconds: 0));
    await app.sessions.insertSet(SetEntry(
        id: 'press-1', sessionId: 'press', exerciseId: 'seed-leg-press', actualReps: 5, actualWeight: 200,
        setNumber: 1));
    await app.sessions.finishSession('press', 3600, start.add(const Duration(hours: 1)));
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    String? charted() => tester.widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>)).initialSelection;
    expect(charted(), 'seed-bench-press', reason: 'seven workouts in 8 weeks, more than any other');

    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Lat Pulldown'));
    await tester.pumpAndSettle();
    expect(app.prefs.getString(LiftChartStore.liftKey), 'seed-lat-pulldown');

    // The app opened again: the same lift.
    final again = await pumpApp(tester, prefs: {LiftChartStore.liftKey: 'seed-lat-pulldown'});
    await _fill(again);
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.trends);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(charted(), 'seed-lat-pulldown');
    expect(find.semantics.byLabel(RegExp(r'^Estimated one-rep max for Lat Pulldown')), findsOne);
  });

  testWidgets('a saved lift with no sets any more charts the default, and is kept for when they come back',
      (tester) async {
    final app = await pumpApp(tester, prefs: {LiftChartStore.liftKey: 'seed-overhead-press'});
    await _fill(app);
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.trends);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>)).initialSelection,
        isNot('seed-overhead-press'));
    expect(app.prefs.getString(LiftChartStore.liftKey), 'seed-overhead-press');
    await logExercises(app, ['seed-overhead-press'], ago: const Duration(hours: 3));
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>)).initialSelection,
        'seed-overhead-press');
  });

  testWidgets('the 1RM chart is placed by date over 4M | 1Y | All, with its dates, as an exercise\'s page',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _openTrends(tester);
    await logExercises(app, ['seed-back-squat'], ago: const Duration(days: 200));
    await logExercises(app, ['seed-leg-press'], ago: const Duration(days: 150));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    Future<void> pick(String lift) async {
      await tester.tap(find.byType(DropdownMenu<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, lift).last);
      await tester.pumpAndSettle();
    }

    ChartRange range() =>
        tester.widget<SegmentedButton<ChartRange>>(find.byType(SegmentedButton<ChartRange>)).selected.single;
    await pick('Back Squat');
    expect(range(), ChartRange.fourMonths, reason: 'done in the last 4 months');
    final now = DateTime.now();
    final line = tester.widget<InteractiveLineChart>(find.byType(InteractiveLineChart));
    expect(line.dates, hasLength(6), reason: 'the 200-day-old squat is out of range');
    expect(DateUtils.isSameDay(line.rangeEnd, now), isTrue, reason: 'range runs through today');
    expect(find.semantics.byLabel(RegExp(r'^Estimated one-rep max for Back Squat over 6 workouts in the last 4 months')),
        findsOne);
    expect(find.text(DateFormat.MMMd().format(DateTime(now.year, now.month - 4, now.day))), findsOneWidget,
        reason: "the range's start under the line");

    await tester.tap(find.text('1Y'));
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel(RegExp(r'^Estimated one-rep max for Back Squat over 7 workouts in the last year')),
        findsOne);
    // Kept as the lift changes: Leg Press, 150 days ago, is in the year.
    await pick('Leg Press');
    expect(range(), ChartRange.year);
    expect(tester.widget<InteractiveLineChart>(find.byType(InteractiveLineChart)).dates, hasLength(1));
    await tester.tap(find.text('4M'));
    await tester.pumpAndSettle();
    expect(find.text('No workouts with it in the last 4 months.'), findsOneWidget);
    expect(find.byType(SegmentedButton<ChartRange>), findsOneWidget, reason: 'the range can be changed back');
    expect(find.textContaining('Latest'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a lift not done in 4 months opens on All', (tester) async {
    final app = await _openTrends(tester, fill: false);
    await logExercises(app, ['seed-leg-press'], ago: const Duration(days: 160));
    await logExercises(app, ['seed-leg-press'], ago: const Duration(days: 130));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(tester.widget<SegmentedButton<ChartRange>>(find.byType(SegmentedButton<ChartRange>)).selected,
        {ChartRange.all});
    final chart = tester.widget<InteractiveLineChart>(find.byType(InteractiveLineChart));
    expect(chart.dates, hasLength(2), reason: 'all time keeps both workouts');
    expect(chart.rangeStart, chart.dates.first, reason: 'all time starts with the first workout');
  });

  // logging.md §17.5: the 1RM chip row hides exercises with no e1RM data.
  testWidgets('bodyweight work at 0 kg is neither in the lift picker nor in the records', (tester) async {
    final app = await pumpApp(tester, seed: (db) => db.insert('exercises', {
          'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
          'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
        }));
    Future<void> pullUps({required int daysAgo, double added = 0}) async {
      final id = 'pull-$daysAgo';
      final start = DateTime.now().subtract(Duration(days: daysAgo, hours: 1));
      await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
      await app.sessions.insertSet(SetEntry(
          id: '$id-1', sessionId: id, exerciseId: 'pullup', actualReps: 10, actualWeight: added, setNumber: 1));
      await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
      await app.history.load();
    }

    await pullUps(daysAgo: 3);
    await pullUps(daysAgo: 1);
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.trends);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(find.text('No weighted lifts yet'), findsOneWidget, reason: 'no empty chart');
    expect(find.byType(DropdownMenu<String>), findsNothing);
    expect(find.text('0 kg'), findsNothing);

    await logExercises(app, ['seed-back-squat'], ago: const Duration(days: 2));
    // A weighted pull-up has an e1RM of its added weight only: left out too.
    await pullUps(daysAgo: 0, added: 10);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, 'Back Squat'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.text('Pull-up'), findsNothing, reason: 'not in Personal records either');
    expect(find.textContaining('est. 1RM'), findsOneWidget, reason: 'the squat\'s row');
  });

  testWidgets('with no workouts every tab says what fills it', (tester) async {
    await _openTrends(tester, fill: false);
    expect(find.text('Trends need a workout'), findsOneWidget);
    // No routine to start: freeform, with its bolt rather than a +.
    final freeform = find.widgetWithText(ElevatedButton, 'Start freeform workout');
    expect(freeform, findsOneWidget);
    expect(find.descendant(of: freeform, matching: find.byIcon(Icons.bolt_rounded)), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(find.text('No lifts to chart yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Goals'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Set a 1RM target or a weekly workout count'), findsOneWidget);
  });

  testWidgets('with routines and no workouts, the empty states start Up next, not a blank workout',
      (tester) async {
    final app = await _openTrends(tester, fill: false);
    // A routine with nothing in it can't start: still freeform.
    await app.routines.save(Routine(id: 'empty', name: 'Empty', createdAt: DateTime(2026)), []);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ElevatedButton, 'Start freeform workout'), findsOneWidget);

    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ElevatedButton, 'Start freeform workout'), findsOneWidget,
        reason: 'no program running: no Up next to start (owner, 4 Dec)');
    final program = await app.routines.createProgram('PPL', ['push', 'pull', 'legs']);
    await tester.pumpAndSettle();
    final push = find.widgetWithText(ElevatedButton, 'Start Push');
    expect(push, findsOneWidget, reason: "the program's first day, as Home offers it");
    expect(find.descendant(of: push, matching: find.byIcon(Icons.play_arrow_rounded)), findsOneWidget);

    // Home's Change pick is the one Trends names.
    await app.settings.upNextPick.save(UpNextPick(routineId: 'legs', programId: program.id));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ElevatedButton, 'Start Legs'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(find.text('No lifts to chart yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Start Legs'));
    await tester.pumpAndSettle();
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
        'legs');
  });

  for (final mode in ['dark', 'light']) {
    testWidgets('from 840 dp ($mode) a dashboard, its cards paired at equal heights',
        (tester) async {
      await _openTrends(tester, size: const Size(1024, 1366), mode: mode);
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Weight lifted per week'), findsOneWidget);
      expect(find.text('Estimated 1RM progression'), findsOneWidget);
      expect(find.text('Goals'), findsOneWidget);

      // The titles start on one line and the cards end on one: IntrinsicHeight
      // stretches the shorter card, so no gap opens under it.
      expect(tester.getTopLeft(find.text('Weight lifted per week')).dy,
          tester.getTopLeft(find.text('Hard sets per muscle')).dy);
      final weekly = _panelOf(find.byType(SimpleBarChart));
      final muscles = _panelOf(find.byType(HorizontalBars));
      expect(tester.getBottomLeft(weekly).dy, tester.getBottomLeft(muscles).dy);

      // Upright, the chart pairs with the goals, and the records span the
      // width below them.
      expect(tester.getTopLeft(find.text('Goals')).dy,
          tester.getTopLeft(find.text('Estimated 1RM progression')).dy);
      expect(tester.getTopLeft(_records).dy, greaterThan(tester.getBottomLeft(_chart).dy));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a screen reader reads each paired title with its own card', (tester) async {
    final semantics = tester.ensureSemantics();
    await _openTrends(tester, size: const Size(1024, 1366));
    final labels = <String>[];
    void visit(SemanticsNode node) {
      if (node.label.isNotEmpty) labels.add(node.label);
      for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
        visit(child);
      }
    }

    visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    int at(String start) => labels.indexWhere((l) => l.startsWith(start));
    expect(at('Weight lifted per week'), lessThan(at('Weight lifted per week, last 8 weeks')));
    expect(at('Weight lifted per week, last 8 weeks'), lessThan(at('Hard sets per muscle')));
    expect(at('Hard sets per muscle'), lessThan(at('Muscle map of hard sets')));
    // The next row, brought into view under the Progress tab's header.
    await tester.ensureVisible(find.text('Estimated 1RM progression'));
    await tester.pumpAndSettle();
    labels.clear();
    visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    expect(at('Estimated 1RM progression'), lessThan(at('Estimated one-rep max for')));
    expect(at('Estimated one-rep max for'), lessThan(at('Goals')));
    semantics.dispose();
  });

  testWidgets('on an iPad the weekly bars stop growing beside the tall muscle map', (tester) async {
    await _openTrends(tester, size: const Size(1032, 1376));
    final chart = find.bySemanticsLabel(RegExp('^Weight lifted per week, last 8 weeks'));
    expect(chart, findsOneWidget);
    expect(tester.getSize(chart).height, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tablet held sideways shows the lift as chart and records side by side',
      (tester) async {
    await _openTrends(tester, size: const Size(1366, 1024));
    expect(find.byType(TabBar), findsNothing);
    expect(tester.getTopLeft(_records).dy, tester.getTopLeft(_chart).dy);
    expect(tester.getSize(_records).height, tester.getSize(_chart).height);
    expect(tester.getTopLeft(_records).dx, greaterThan(tester.getTopRight(_chart).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a small tablet keeps the tabs; sideways, Lifts goes side by side',
      (tester) async {
    await _openTrends(tester, size: const Size(800, 600));
    expect(find.byType(TabBar), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_records).dy, tester.getTopLeft(_chart).dy);
    expect(tester.takeException(), isNull);
  });

  testWidgets('upright, a small tablet stacks the chart over the records', (tester) async {
    await _openTrends(tester, size: const Size(700, 1000));
    expect(find.byType(TabBar), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_records).dy, greaterThan(tester.getBottomLeft(_chart).dy));
  });

  testWidgets('past 8 lifts the dashboard\'s records say "See all", a page that lists and filters every one',
      (tester) async {
    final app = await _openTrends(tester, size: const Size(1024, 1366), fill: false);
    await logExercises(app, _tenLifts, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    expect(find.text('est. 1RM'), findsNWidgets(8));
    final seeAll = find.widgetWithText(TextButton, 'See all 10 records');
    await tester.ensureVisible(seeAll);
    await tester.pumpAndSettle();
    await tester.tap(seeAll);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Personal records')), findsOneWidget);
    expect(find.text('est. 1RM'), findsNWidgets(10));

    // From 9 a search, so the curl is a word away.
    await tester.enterText(find.byType(TextField), 'curl');
    await tester.pumpAndSettle();
    expect(find.text('est. 1RM'), findsOneWidget);
    await tester.tap(find.text('Dumbbell Bicep Curl'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Dumbbell Bicep Curl'), findsWidgets, reason: 'the lift picked there is charted here');
    expect(tester.widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>)).initialSelection,
        'seed-bicep-curl');
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a phone the Lifts tab lists every record, with no "See all"', (tester) async {
    final app = await _openTrends(tester, fill: false);
    await logExercises(app, _tenLifts, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Personal records'));
    await tester.pumpAndSettle();
    expect(find.text('est. 1RM'), findsNWidgets(10));
    expect(find.textContaining('See all'), findsNothing);
  });

  testWidgets('side by side the records keep 8 rows, as tall as the chart', (tester) async {
    final app = await _openTrends(tester, size: const Size(1366, 1024));
    await logExercises(app, _tenLifts, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    expect(find.text('est. 1RM'), findsNWidgets(8));
    expect(find.widgetWithText(TextButton, 'See all 10 records'), findsOneWidget);
    expect(tester.getSize(_records).height, tester.getSize(_chart).height);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a window crossing 600 dp (the rail) or 840 (the dashboard) keeps every tab as it was',
      (tester) async {
    await _openTrends(tester, size: const Size(500, 900));
    State<StatefulWidget> stateOf(Type t) => tester.state(find.byType(t, skipOffstage: false));
    final home = stateOf(HomeScreen);
    final history = stateOf(HistoryScreen);
    final trends = stateOf(TrendsScreen);
    int tab() => DefaultTabController.of(tester.element(find.byType(TabBarView))).index;
    Future<void> resize(Size size) async {
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      await tester.pumpAndSettle();
    }

    await tester.tap(find.widgetWithText(ChoiceChip, 'Sets'));
    await tester.pumpAndSettle();
    // Swiped, not tapped: the tab bar's taps alone would miss it.
    await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(tab(), TrendsSection.lifts.index);

    // A foldable unfolding: the bottom bar gives way to the rail.
    await resize(const Size(700, 900));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect((stateOf(HomeScreen), stateOf(HistoryScreen), stateOf(TrendsScreen)), (home, history, trends));
    expect(tab(), TrendsSection.lifts.index);

    // Wider still: the dashboard, then back to the tab it left.
    await resize(const Size(900, 900));
    expect(find.byType(TabBar), findsNothing);
    await resize(const Size(500, 900));
    expect(find.byType(NavigationRail), findsNothing);
    expect((stateOf(HomeScreen), stateOf(HistoryScreen), stateOf(TrendsScreen)), (home, history, trends));
    expect(tab(), TrendsSection.lifts.index);
    await tester.tap(find.widgetWithText(Tab, 'Overview'));
    await tester.pumpAndSettle();
    expect(find.text('Sets per week'), findsOneWidget, reason: 'the metric picked is kept too');
    expect(tester.takeException(), isNull);
  });
}
