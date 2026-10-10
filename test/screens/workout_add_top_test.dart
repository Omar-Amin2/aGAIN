// "Add exercise" at the top of a workout too (owner feedback, UX round 1),
// costing no set row (§7.6): the header's "+" in any workout where the
// header has room for it with the title's duration line whole (every phone
// at its usual text size), and a freeform workout's line above its first
// card, before and after the first set, so nothing moves. A small phone at
// large text keeps every card's ⋮ › "Add exercise below".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

Future<void> _pick(WidgetTester tester, String name) async {
  await tester.enterText(find.byType(TextField).first, name.toLowerCase());
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).first);
  await tester.pump();
  await tester.tap(find.text('Add 1 exercise'));
  await tester.pumpAndSettle();
}

List<String> _cards(WidgetTester tester) => [
      for (final c in tester.widgetList<SessionExerciseCard>(find.byType(SessionExerciseCard, skipOffstage: false)))
        c.item.exercise.name,
    ];

final _header = find.byKey(ActiveSessionScreen.addHeaderKey);

void main() {
  setUpAll(loadAppFonts);

  testWidgets('freeform: empty, then above the first card, before and after the first set; '
      'it adds at the end', (tester) async {
    final s = await pumpSession(tester, freeform: true, size: const Size(390, 700));
    // Empty: the empty state's own button is at the top.
    expect(find.byKey(ActiveSessionScreen.addTopKey), findsNothing);
    expect(find.text('Freeform workout'), findsWidgets);
    await tester.tap(find.text('Add exercise'));
    await tester.pumpAndSettle();
    await _pick(tester, 'Back Squat');
    expect(_cards(tester), ['Back Squat']);

    final top = find.byKey(ActiveSessionScreen.addTopKey);
    expect(top, findsOneWidget);
    expect(tester.getTopLeft(top).dy, lessThan(tester.getTopLeft(find.byType(SessionExerciseCard)).dy),
        reason: 'above the first card');
    await tester.tap(top);
    await tester.pumpAndSettle();
    await _pick(tester, 'Leg Press');
    expect(_cards(tester), ['Back Squat', 'Leg Press'], reason: 'at the end, as from the bottom');
    expect(find.text('Leg Press').hitTestable(), findsWidgets, reason: 'scrolled into view');

    // The first set in: the line stays (UX round 1 review), so nothing in
    // the list moves.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();
    final card = tester.getTopLeft(find.byType(SessionExerciseCard).first).dy;
    await tester.tap(find.textContaining('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(SessionExerciseCard).first).dy, card, reason: 'no row moved');
    expect(top, findsOneWidget, reason: 'still there after the first set');
    await tester.tap(top);
    await tester.pumpAndSettle();
    await _pick(tester, 'Lat Pulldown');
    expect(_cards(tester), ['Back Squat', 'Leg Press', 'Lat Pulldown']);
  });

  testWidgets("a routine's workout: the header's + adds at the end, in view, and costs its first card "
      'no row (UX round 1 review)', (tester) async {
    await pumpSession(tester, size: const Size(390, 844));
    expect(find.byKey(ActiveSessionScreen.addTopKey), findsNothing, reason: 'no line over the list');
    expect(_header, findsOneWidget);
    expect(find.byTooltip('Add exercise'), findsOneWidget, reason: 'read "Add exercise"');
    expect(tester.getSize(_header).height, greaterThanOrEqualTo(48));
    final first = tester.getTopLeft(find.byType(SessionExerciseCard).first);

    await tester.tap(_header);
    await tester.pumpAndSettle();
    await _pick(tester, 'Leg Press');
    expect(_cards(tester).last, 'Leg Press', reason: 'at the end, as from the bottom');
    expect(find.text('Leg Press').hitTestable(), findsWidgets, reason: 'scrolled into view');

    // After the first set, it is still there.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(SessionExerciseCard).first), first);
    await tester.tap(find.textContaining('Log set 1').first);
    await tester.pumpAndSettle();
    expect(_header.hitTestable(), findsOneWidget);
  });

  testWidgets('a 360 dp phone has it too; at 200% text it gives way to the title, and the ⋮ has '
      '"Add exercise below"', (tester) async {
    await pumpSession(tester, size: const Size(360, 640));
    expect(_header, findsOneWidget, reason: 'its usual text size');
    expect(tester.takeException(), isNull);

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(_header, findsNothing, reason: "the title's duration line stays whole");
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    await tester.tap(find.byTooltip('Options for Back Squat'));
    await tester.pumpAndSettle();
    expect(find.text('Add exercise below'), findsOneWidget, reason: 'the way in from the top there');
  });
}
