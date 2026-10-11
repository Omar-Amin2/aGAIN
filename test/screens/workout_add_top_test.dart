// "Add exercise" in a workout. UX round 1 (owner feedback) put it at the top
// too, costing no set row (§7.6): the header's "+" wherever the header has
// room for it with the title's duration line whole (every phone at its
// usual text size). UX round 2 (owner feedback: one way to do each thing)
// made that "+" the workout's one Add: no line above a freeform workout's
// first card and no button at the end of the list beside it. Only where the
// header has no room (a small phone at large text) is "Add exercise" in the
// list instead, one of it: above a freeform workout's first card (round 1's
// ask, adding while seeing the top), at the end of a routine's (H11), with
// every card's ⋮ › "Add exercise below" adding after it. An empty workout
// keeps its empty state's button.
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
final _end = find.byKey(ActiveSessionScreen.addEndKey, skipOffstage: false);
final _top = find.byKey(ActiveSessionScreen.addTopKey, skipOffstage: false);

/// Every "Add exercise" button in the list (the header's "+" is an icon).
Finder get _listAdds => find.widgetWithText(OutlinedButton, 'Add exercise', skipOffstage: false);

void main() {
  setUpAll(loadAppFonts);

  testWidgets("freeform: the empty state's button, then the header's + and the list end's; it adds at the end, in view",
      (tester) async {
    final s = await pumpSession(tester, freeform: true, size: const Size(390, 700));
    // Empty: the empty state's own button, beside the header's +.
    expect(find.text('Freeform workout'), findsWidgets);
    expect(_header, findsOneWidget);
    await tester.tap(find.text('Add exercise'));
    await tester.pumpAndSettle();
    await _pick(tester, 'Back Squat');
    expect(_cards(tester), ['Back Squat']);

    // With a card: no line above it; the header's + and the list end's
    // button, both "Add exercise" (owner: both ends).
    expect(_listAdds, findsOneWidget, reason: "the end of the list has one too");
    expect(_end, findsOneWidget);
    expect(_top, findsNothing);
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Workout settings'), findsOneWidget, reason: 'the end of the list');
    expect(_header.hitTestable(), findsOneWidget, reason: 'in reach from the end too');

    await tester.tap(_header);
    await tester.pumpAndSettle();
    await _pick(tester, 'Leg Press');
    expect(_cards(tester), ['Back Squat', 'Leg Press'], reason: 'at the end');
    expect(find.text('Leg Press').hitTestable(), findsWidgets, reason: 'scrolled into view');

    // The first set in: the same two Adds, and nothing in the list moved.
    list.position.jumpTo(0);
    await tester.pumpAndSettle();
    final card = tester.getTopLeft(find.byType(SessionExerciseCard).first).dy;
    await tester.tap(find.textContaining('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(SessionExerciseCard).first).dy, card, reason: 'no row moved');
    expect(_header, findsOneWidget);
    expect(_listAdds, findsOneWidget, reason: 'the end of the list still has one');
    await tester.tap(_header);
    await tester.pumpAndSettle();
    await _pick(tester, 'Lat Pulldown');
    expect(_cards(tester), ['Back Squat', 'Leg Press', 'Lat Pulldown']);
  });

  testWidgets("a routine's workout: the header's + adds at the end, in view, and costs its first card "
      'no row; the end of the list has Add exercise too', (tester) async {
    await pumpSession(tester, size: const Size(390, 844));
    expect(_header, findsOneWidget);
    expect(find.byTooltip('Add exercise'), findsOneWidget, reason: 'read "Add exercise"');
    expect(tester.getSize(_header).height, greaterThanOrEqualTo(48));
    expect(_listAdds, findsOneWidget, reason: 'the end of the list has one too');
    expect(_end, findsOneWidget);
    final first = tester.getTopLeft(find.byType(SessionExerciseCard).first);

    await tester.tap(_header);
    await tester.pumpAndSettle();
    await _pick(tester, 'Leg Press');
    expect(_cards(tester).last, 'Leg Press', reason: 'at the end');
    expect(find.text('Leg Press').hitTestable(), findsWidgets, reason: 'scrolled into view');

    // After the first set, it is still there.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(SessionExerciseCard).first), first);
    await tester.tap(find.textContaining('Log set 1').first);
    await tester.pumpAndSettle();
    expect(_header.hitTestable(), findsOneWidget);
  });

  testWidgets('a 360 dp phone has the + too; at 200% text it gives way to the title and the end of '
      'the list has "Add exercise" instead, the one Add there; the ⋮ has "Add exercise below"',
      (tester) async {
    await pumpSession(tester, size: const Size(360, 640));
    expect(_header, findsOneWidget, reason: 'its usual text size');
    expect(_end, findsOneWidget, reason: 'both ends');
    expect(tester.takeException(), isNull);

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(_header, findsNothing, reason: "the title's duration line stays whole");
    expect(_end, findsOneWidget, reason: "the end of a routine's list is its home here");
    expect(_top, findsNothing, reason: 'a line above would cost the first card a set row (§7.6)');
    expect(tester.takeException(), isNull, reason: 'nothing overflows');

    // The end of the list clears the dock, which is most of the screen at
    // 200%.
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byKey(ActiveSessionScreen.addEndKey).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(ActiveSessionScreen.addEndKey));
    await tester.pumpAndSettle();
    await _pick(tester, 'Leg Press');
    expect(_cards(tester), ['Back Squat', 'Leg Press'], reason: 'it does the job: at the end');

    list.position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options for Back Squat'));
    await tester.pumpAndSettle();
    expect(find.text('Add exercise below'), findsOneWidget, reason: 'the way in from the top there');
  });

  testWidgets('a freeform workout at 200% on a 360 dp phone: "Add exercise" above its first card is its one Add, '
      'in view from the top, none at the end; it adds at the end and shows it', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSession(tester, freeform: true, size: const Size(360, 640));
    expect(_header, findsNothing);
    expect(_top, findsNothing, reason: "empty: its empty state's button");
    final empty = find.text('Add exercise', skipOffstage: false);
    expect(empty, findsOneWidget, reason: "the empty state's");
    await tester.ensureVisible(empty);
    await tester.pumpAndSettle();
    await tester.tap(empty);
    await tester.pumpAndSettle();
    await _pick(tester, 'Back Squat');
    expect(_cards(tester), ['Back Squat']);
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(0);
    await tester.pumpAndSettle();

    expect(_top.hitTestable(), findsOneWidget, reason: 'at the top, in view');
    expect(_end, findsOneWidget, reason: 'and at the end of the list');
    expect(tester.getSize(_top).height, greaterThanOrEqualTo(48));
    expect(tester.getTopLeft(_top).dy, lessThan(tester.getTopLeft(find.byType(SessionExerciseCard).first).dy));
    await tester.tap(_top);
    await tester.pumpAndSettle();
    await _pick(tester, 'Leg Press');
    expect(_cards(tester), ['Back Squat', 'Leg Press'], reason: 'at the end');
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
  });
}
