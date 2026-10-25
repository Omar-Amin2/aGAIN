import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/ar_catalog.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/utils/app_platform.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// "Rest alerts were late on this phone." (roadmap §3.12): asked for when
/// a late alert is found (never shown mid-set), shown once after the
/// workout through [NudgeQueue], with [Allow exact timing] where it
/// applies and the battery settings of the makers known to hold alarms.
void main() {
  setUpAll(loadAppFonts);

  const title = 'Rest alerts were late on this phone.';

  Future<void> finish(WidgetTester tester) async {
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
  }

  Future<void> scrollToCard(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text(title), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
  }

  testWidgets('a late alert found mid-workout: nothing then, the card once after, with exact timing',
      (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester);
      s.alerts
        ..late = true
        ..exactAllowed = false;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      time.advance(const Duration(minutes: 3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(s.app.prefs.getBool(RestStore.lateAlertSeenKey), isTrue);
      expect(s.app.settings.nudges.isRequested(Nudge.lateRestAlerts), isTrue);
      expect(find.text(title), findsNothing, reason: 'never in the workout');
      s.rest.skip();

      await finish(tester);
      await scrollToCard(tester);
      expect(find.text(title), findsOneWidget);
      expect(s.app.settings.nudges.isRequested(Nudge.lateRestAlerts), isFalse, reason: 'shown, so resolved');
      expect(find.text('Xiaomi: '), findsNothing, reason: 'a span, not its own text');
      for (final maker in ['Xiaomi', 'Oppo / Realme', 'Tecno, Infinix, itel', 'Samsung']) {
        expect(find.textContaining('$maker: ', findRichText: true), findsOneWidget, reason: maker);
      }
      await tester.tap(find.text('Allow exact timing'));
      await tester.pumpAndSettle();
      expect(s.alerts.exactRequests, 1);
      await leaveSummary(tester);
    });
  });

  testWidgets('blocked notifications: a rest that ran out while away says so once, after the workout', (tester) async {
    const blocked = 'Rest alerts were blocked on this phone.';
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester);
      s.alerts.notificationsShown = false;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      time.advance(const Duration(minutes: 3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(s.app.prefs.getBool(RestStore.blockedAlertSeenKey), isTrue);
      expect(s.app.settings.nudges.isRequested(Nudge.blockedRestAlerts), isTrue);
      expect(find.text(blocked), findsNothing, reason: 'never in the workout');
      s.rest.skip();

      await finish(tester);
      await tester.scrollUntilVisible(find.text(blocked), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(s.app.settings.nudges.isRequested(Nudge.blockedRestAlerts), isFalse, reason: 'shown, so resolved');
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(s.alerts.settingsOpened, 1);
      await tester.tap(find.text('Turn off rest alerts'));
      await tester.pumpAndSettle();
      expect(s.app.settings.restAlerts, isFalse, reason: 'for a lifter who chose silence');
      expect(find.text(blocked), findsNothing);
      await leaveSummary(tester);
    });
  });

  testWidgets('blocked then, allowed since: the card is dropped unseen', (tester) async {
    const blocked = 'Rest alerts were blocked on this phone.';
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester);
      s.alerts.notificationsShown = false;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      time.advance(const Duration(minutes: 3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(s.app.settings.nudges.isRequested(Nudge.blockedRestAlerts), isTrue);
      s.rest.skip();

      // Allowed in the phone's settings before the workout ends.
      s.alerts.notificationsShown = true;
      await finish(tester);
      await tester.pumpAndSettle();
      expect(find.text(blocked), findsNothing);
      expect(s.app.settings.nudges.isRequested(Nudge.blockedRestAlerts), isFalse, reason: 'resolved unseen');
      await leaveSummary(tester);
    });
  });

  testWidgets('exact alarms allowed: no button; after another nudge today it waits', (tester) async {
    final s = await pumpSession(tester);
    await s.app.settings.nudges.request(Nudge.lateRestAlerts);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await finish(tester);
    await scrollToCard(tester);
    expect(find.text('Allow exact timing'), findsNothing, reason: 'exact alarms are allowed');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text(title), findsNothing);
  });

  testWidgets("another nudge shown today: the card waits for another day's summary", (tester) async {
    final s = await pumpSession(tester, prefs: {
      NudgeQueue.kLastShownDay: NudgeQueue.dayKey(DateTime.now()),
      NudgeQueue.kLastShown: '${Nudge.rating.name}@${NudgeScreen.workoutSummary.name}',
    });
    await s.app.settings.nudges.request(Nudge.lateRestAlerts);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await finish(tester);
    expect(find.text(title, skipOffstage: false), findsNothing);
    expect(s.app.settings.nudges.isRequested(Nudge.lateRestAlerts), isTrue, reason: 'still waiting');
  });

  testWidgets('Android: the dontkillmyapp.com link opens in the browser; when it can\'t, the card says so',
      (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final launched = <Map<Object?, Object?>>[];
    var opens = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return null;
      launched.add(call.arguments as Map<Object?, Object?>);
      return opens;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    final s = await pumpSession(tester);
    await s.app.settings.nudges.request(Nudge.lateRestAlerts);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await finish(tester);
    await scrollToCard(tester);
    final link = find.text('Other phones: dontkillmyapp.com');
    await tester.scrollUntilVisible(link, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.ancestor(of: link, matching: find.byType(TextButton))).height,
        greaterThanOrEqualTo(48));

    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(launched.single['url'], LateRestAlertsCard.dontKillMyAppUrl.toString());
    expect((launched.single['useWebView'], launched.single['useSafariVC']), (false, false),
        reason: 'the browser, not a view inside the app');
    expect(find.textContaining("Couldn't open dontkillmyapp.com"), findsNothing);

    opens = false;
    await tester.tap(link);
    await tester.pump();
    expect(find.text("Couldn't open dontkillmyapp.com. Try it in your browser."), findsOneWidget);
    expect(launched, hasLength(2));
  });

  testWidgets('iOS: what to check, no Android battery settings', (tester) async {
    AppPlatform.debugIsIOS = true;
    addTearDown(() => AppPlatform.debugIsIOS = null);
    final s = await pumpSession(tester);
    s.alerts.exactApplies = false;
    await s.app.settings.nudges.request(Nudge.lateRestAlerts);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await finish(tester);
    await scrollToCard(tester);
    expect(find.textContaining('Settings › Notifications'), findsOneWidget);
    expect(find.textContaining('Samsung: ', findRichText: true), findsNothing);
    expect(find.text('Allow exact timing'), findsNothing);
    expect(find.textContaining('dontkillmyapp'), findsNothing, reason: 'its steps are for Android phones');
  });

  test("battery tips: the phone's maker when known, every one otherwise", () {
    expect(BatteryTip.forManufacturer('Xiaomi').map((t) => t.maker), ['Xiaomi']);
    expect(BatteryTip.forManufacturer('POCO').map((t) => t.maker), ['Xiaomi']);
    expect(BatteryTip.forManufacturer('realme').map((t) => t.maker), ['Oppo / Realme']);
    expect(BatteryTip.forManufacturer('INFINIX MOBILITY LIMITED').map((t) => t.maker), ['Tecno, Infinix, itel']);
    expect(BatteryTip.forManufacturer('samsung').map((t) => t.maker), ['Samsung']);
    expect(BatteryTip.forManufacturer(null), BatteryTip.all);
    expect(BatteryTip.forManufacturer('Google'), BatteryTip.all, reason: 'not one of them: all of them');
  });

  test('each battery tip is in Arabic too, with the app named', () {
    for (final t in BatteryTip.all) {
      expect(arCatalog[t.tip], isNotNull, reason: t.maker);
      expect(t.tip, contains('{0}'), reason: 'the app name goes in through tr()');
    }
  });
}
