import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/services/screen_awake.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// Keeping the screen on in a workout (hevy-reference H22): on by default,
/// only while the workout screen is up, switched in the Workout settings
/// sheet and kept as the lifter's choice.
void main() {
  setUpAll(loadAppFonts);

  group('KeepScreenAwake', () {
    test('on while anything holds it; the phone hears of changes only', () {
      final phone = FakeScreenAwake();
      final awake = KeepScreenAwake(phone);
      final a = Object();
      final b = Object();
      awake.hold(a);
      awake.hold(a);
      expect(awake.isOn, isTrue);
      expect(phone.calls, [true]);
      // A second screen opening before the first has gone.
      awake.hold(b);
      awake.release(a);
      expect(awake.isOn, isTrue);
      expect(phone.calls, [true]);
      awake.release(b);
      awake.release(b);
      expect(awake.isOn, isFalse);
      expect(phone.calls, [true, false]);
    });
  });

  group('the setting', () {
    test('on by default; the choice is kept and read again on reload', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsController(prefs);
      expect(settings.keepScreenAwake, isTrue);
      var notified = 0;
      settings.addListener(() => notified++);
      await settings.setKeepScreenAwake(false);
      expect((settings.keepScreenAwake, prefs.getBool('settings.keepScreenAwake'), notified), (false, false, 1));
      await prefs.remove('settings.keepScreenAwake');
      settings.reload();
      expect(settings.keepScreenAwake, isTrue);
    });
  });

  testWidgets('the screen stays on only while the workout screen is up', (tester) async {
    final s = await pumpSession(tester, items: [
      ...testRoutineItems,
      testRoutineItems.single.copyWith(id: 'item-squat-2', orderInRoutine: 1),
    ]);
    final phone = s.app.screenAwake;
    expect(phone.on, isTrue);

    // Minimised to the tabs: it may sleep.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(phone.on, isFalse);

    // Back in the workout.
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(phone.on, isTrue);

    // Finished: off for good.
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    expect(phone.on, isFalse);
    expect(phone.calls, [true, false, true, false]);
  });

  testWidgets("Workout settings' switch applies at once and is kept", (tester) async {
    final s = await pumpSession(tester);
    final phone = s.app.screenAwake;
    expect(phone.on, isTrue);
    await tester.scrollUntilVisible(find.text('Workout settings'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Workout settings'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'Keep screen awake');
    await tester.scrollUntilVisible(toggle, 100, scrollable: find.byType(Scrollable).last);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(phone.on, isFalse, reason: 'at once, in this workout');
    expect(s.app.prefs.getBool('settings.keepScreenAwake'), isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(phone.on, isTrue);
    expect(s.app.prefs.getBool('settings.keepScreenAwake'), isTrue);
  });

  testWidgets('switched off before, a workout never keeps the screen on', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.keepScreenAwake': false});
    expect(s.app.screenAwake.calls, isEmpty);
    await discardFromList(tester, confirm: false);
    expect(s.app.screenAwake.calls, isEmpty);
  });
}
