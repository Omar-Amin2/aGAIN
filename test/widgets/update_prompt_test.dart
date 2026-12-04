import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/services/app_update.dart';
import 'package:workout_tracker/widgets/update_prompt.dart';

import '../support/harness.dart';
import '../support/workout_bar.dart';
import '../support/workouts.dart';

class _Source implements UpdateSource {
  _Source([this.facts]);
  UpdateFacts? facts;
  Completer<void>? hold;
  int fetches = 0;

  @override
  Future<UpdateFacts?> fetch() async {
    fetches++;
    await hold?.future;
    return facts;
  }
}

AppVersion v(String s) => AppVersion.tryParse(s)!;

void main() {
  testWidgets('a newer version opens the modal on Home; "Not now" closes it for a week', (tester) async {
    final source = _Source(UpdateFacts(latest: v('9.0.0'), notes: 'Rest timer fixes'));
    final app = await pumpApp(tester, updates: source);

    expect(find.byType(UpdateModal), findsOneWidget);
    expect(find.text('A new version is ready'), findsOneWidget);
    expect(find.textContaining('AGAIN 9.0.0 is on'), findsOneWidget);
    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('Rest timer fixes'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);

    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsNothing);
    expect(app.prefs.getString(AppUpdateCheck.kSnoozedVersion), '9.0.0');
  });

  testWidgets('"Update" opens the store and closes the optional one without snoozing it', (tester) async {
    final app = await pumpApp(tester, updates: _Source(UpdateFacts(latest: v('9.0.0'))));
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsNothing);
    expect(app.prefs.getString(AppUpdateCheck.kSnoozedVersion), isNull);
  });

  testWidgets('a tap outside the optional one is "Not now" too', (tester) async {
    final app = await pumpApp(tester, updates: _Source(UpdateFacts(latest: v('9.0.0'))));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsNothing);
    expect(app.prefs.getString(AppUpdateCheck.kSnoozedVersion), '9.0.0');
  });

  testWidgets('below the minimum: only Update, and nothing closes it', (tester) async {
    await pumpApp(tester, updates: _Source(UpdateFacts(minimum: v('9.0.0'))));

    expect(find.text('Update to keep going'), findsOneWidget);
    expect(find.textContaining('Update to 9.0.0 to keep training'), findsOneWidget);
    expect(find.text('Not now'), findsNothing);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsOneWidget, reason: 'a tap outside');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsOneWidget, reason: 'Back');
  });

  testWidgets('the required one shows over Welcome', (tester) async {
    await pumpApp(tester, onboarded: false, updates: _Source(UpdateFacts(minimum: v('9.0.0'))));
    expect(find.text('Update to keep going'), findsOneWidget);
  });

  testWidgets('the optional one is not shown over Welcome', (tester) async {
    await pumpApp(tester, onboarded: false, updates: _Source(UpdateFacts(latest: v('9.0.0'))));
    expect(find.byType(UpdateModal), findsNothing);
  });

  testWidgets('the same version or nothing set: no modal', (tester) async {
    final source = _Source(const UpdateFacts());
    await pumpApp(tester, updates: source);
    expect(source.fetches, 1);
    expect(find.byType(UpdateModal), findsNothing);
  });

  testWidgets('it waits for a workout to end, kept or on screen', (tester) async {
    final source = _Source(UpdateFacts(minimum: v('9.0.0')))..hold = Completer<void>();
    final app = await pumpApp(tester, updates: source);
    final [push, pull, _] = await savePushPullLegs(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    // Home's Up next, so its Start: a program running (owner, 4 Dec).
    await app.routines.createProgram('PPL', ['push', 'pull', 'legs']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);

    source.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsNothing, reason: 'on screen');

    // Minimised: kept, so still a workout.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(find.byType(UpdateModal), findsNothing, reason: 'kept');

    await discardFromBar(tester);
    await tester.pumpAndSettle();
    expect(find.byType(UpdateModal), findsOneWidget);
  });
}
