// Plan with AI › Copy & paste (was "Ask your AI", owner 12 Oct): from
// Routines › Create › Plan with AI, it copies a prompt for any chat AI and reads its answer back into Add a shared
// routine, which adds the routines (here into the folder the AI named).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/widgets/plan_with_ai.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/routines_tab.dart';

void main() {
  /// The system clipboard, as the app sets and reads it.
  String? clipboard;

  setUp(() => clipboard = null);

  void fakeClipboard(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          clipboard = (call.arguments as Map)['text'] as String?;
        case 'Clipboard.getData':
          return clipboard == null ? null : {'text': clipboard};
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  }

  const answer = '''
Here is your plan. Two days, as you asked:

```json
{"format": "workout_tracker_routine", "version": 2, "folder": "AI Upper Lower", "routines": [
  {"name": "AI Upper", "exercises": [
    {"name": "Barbell Bench Press", "muscle_group": "Chest", "equipment": "Barbell", "sets": 3, "reps": 6, "reps_max": 10, "rest_seconds": 150},
    {"name": "Lat Pulldown", "muscle_group": "Back", "equipment": "Machine", "sets": 3, "reps": 10, "rest_seconds": 90}
  ]},
  {"name": "AI Lower", "exercises": [
    {"name": "Back Squat", "muscle_group": "Legs", "equipment": "Barbell", "sets": 4, "reps": "5-8", "rest_seconds": 180},
    {"name": "Banded Hip Thrust", "muscle_group": "Legs", "equipment": "Band", "sets": 3, "reps": 12, "rest_seconds": 60}
  ]}
]}
```

Want me to add a third day?''';

  testWidgets('Create › Plan with AI: without backup it opens on Copy & paste; copy the prompt, paste the answer, see both days, add them in their folder',
      (tester) async {
    fakeClipboard(tester);
    final app = await pumpApp(tester);
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
    await tester.pumpAndSettle();
    await createFromRoutines(tester, kPlanWithAiLabel);
    expect(find.text('Copy the prompt'), findsWidgets);

    await tester.tap(find.widgetWithText(GlassButton, 'Copy the prompt'));
    await tester.pumpAndSettle();
    expect(clipboard, contains(SharedRoutine.format));
    expect(clipboard, contains('Barbell Bench Press'), reason: "this phone's exercises, by name");
    expect(find.text('Copied. Paste it into your AI chat.'), findsOneWidget);
    expect(find.widgetWithText(GlassButton, 'Copy the prompt again'), findsOneWidget);

    // The AI answered; its whole answer is on the clipboard.
    clipboard = answer;
    await tester.ensureVisible(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    expect(find.text('Add a shared routine'), findsOneWidget);
    expect(find.text('2 routines'), findsOneWidget);
    expect(find.text('AI Upper'), findsOneWidget);
    expect(find.text('AI Lower'), findsOneWidget);
    expect(find.text('Put them in AI Upper Lower'), findsOneWidget);
    // Its new names, each once, to map to one of this phone's (F70).
    expect(find.text('New exercises'), findsOneWidget);
    expect(find.text('Banded Hip Thrust'), findsOneWidget);

    await tester.ensureVisible(find.text('Add 2 routines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 routines'));
    await tester.pumpAndSettle();
    final added = {for (final r in app.routines.routines) r.name: r};
    expect(added.keys, containsAll(['AI Upper', 'AI Lower']));
    final lower = app.routines.itemsFor(added['AI Lower']!.id);
    expect([for (final i in lower) (i.targetSets, i.targetReps, i.targetRepsMax)], [(4, 5, 8), (3, 12, null)]);
    expect(app.library.all.where((e) => e.name == 'Banded Hip Thrust' && e.isCustom), hasLength(1),
        reason: 'a name the library lacks is added as the lifter\'s own');
    expect({added['AI Upper']!.folder, added['AI Lower']!.folder}, {'AI Upper Lower'});
  });

  testWidgets('Paste the answer with nothing copied says so and stays open', (tester) async {
    fakeClipboard(tester);
    await pumpApp(tester);
    showPlanWithAi(tester.element(find.byType(GlassNavBar)), way: PlanWithAiWay.paste).ignore();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    expect(find.text("Nothing to paste. Copy the AI's whole answer first."), findsOneWidget);
    expect(find.text('Add a shared routine'), findsNothing);
  });

  testWidgets("pasting the AI's questions says it isn't the plan yet and stays open", (tester) async {
    fakeClipboard(tester);
    await pumpApp(tester);
    showPlanWithAi(tester.element(find.byType(GlassNavBar)), way: PlanWithAiWay.paste).ignore();
    await tester.pumpAndSettle();
    clipboard = 'I need to know your goal first. How many days a week?';
    await tester.ensureVisible(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    expect(find.textContaining("That's not the plan yet."), findsOneWidget);
    expect(find.text('Add a shared routine'), findsNothing);
    expect(find.text('Copy the prompt'), findsWidgets, reason: 'the steps stay on screen');

    // A plan the app can't read is not "not the plan yet".
    clipboard = '```json\n{"format": "${SharedRoutine.format}", "version": 0, "name": "Push", "exercises": []}\n```';
    await tester.ensureVisible(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste the answer'));
    await tester.pumpAndSettle();
    expect(find.textContaining("The AI's plan has a mistake"), findsOneWidget);
    expect(find.text('Add a shared routine'), findsNothing);
  });

  testWidgets('Settings has it under Connections, Plan with AI', (tester) async {
    await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.connections);
    await tester.tap(find.text(kPlanWithAiLabel));
    await tester.pumpAndSettle();
    expect(find.text('Copy & paste'), findsOneWidget);
    expect(find.text('Paste the answer'), findsOneWidget);
  });
}
