import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/rest_permission_flow.dart';
import 'package:workout_tracker/state/rest_store.dart';

import '../support/harness.dart' show FakeRestAlerts;

/// Asking for what rest alerts need (roadmap §3.12): at most once, never
/// mid-set, the exact-alarm step on Android 12+, and the late-alert note.
void main() {
  late SharedPreferences prefs;
  late FakeRestAlerts alerts;
  late NudgeQueue nudges;
  var alertsOn = true;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    alerts = FakeRestAlerts();
    nudges = NudgeQueue(prefs);
    alertsOn = true;
  });

  RestPermissionFlow flow() => RestPermissionFlow(
        store: RestStore(prefs),
        alerts: alerts,
        alertsEnabled: () => alertsOn,
        nudges: nudges,
      );

  test('the prompt is asked at most once, across both entry points and installs of the flow', () async {
    final card = flow();
    expect(card.shouldOffer, isTrue);
    expect(await card.run(), RestPermissionOutcome.granted);
    expect(prefs.getBool(RestStore.permissionAskedKey), isTrue);

    // The onboarding switch, or the card again in a later workout.
    final onboarding = flow();
    expect(onboarding.shouldOffer, isFalse);
    expect(await onboarding.run(), RestPermissionOutcome.alreadyAsked);
    expect(alerts.permissionRequests, 1);
  });

  test('marked before the prompt: one prompt whatever the answer', () async {
    alerts.grantPermission = false;
    expect(await flow().run(), RestPermissionOutcome.denied);
    expect(await flow().run(), RestPermissionOutcome.alreadyAsked);
    expect(alerts.permissionRequests, 1);
  });

  test('"Not now" puts the card away but asks nothing; with alerts off there is nothing to ask', () async {
    alertsOn = false;
    expect(flow().shouldOffer, isFalse);
    expect(await flow().run(), RestPermissionOutcome.alertsOff);
    expect(prefs.getBool(RestStore.permissionAskedKey), isNull, reason: 'asked once alerts are on');

    alertsOn = true;
    await flow().decline();
    expect(flow().shouldOffer, isFalse, reason: 'the card stays away');
    expect((flow().asked, flow().declined), (false, true), reason: 'no prompt was shown');
    expect(alerts.permissionRequests, 0);
    // Settings' Allow (the lifter asking) still shows it, once.
    expect(await flow().run(), RestPermissionOutcome.granted);
    expect(await flow().run(), RestPermissionOutcome.alreadyAsked);
    expect(alerts.permissionRequests, 1);
  });

  test('step 2: exact timing is offered once, only when exact alarms are off', () async {
    expect(await flow().needsExactStep(), isFalse, reason: 'allowed already');
    alerts.exactAllowed = false;
    expect(await flow().needsExactStep(), isTrue);
    expect(await flow().requestExact(), isFalse);
    expect(prefs.getBool(RestStore.exactAskedKey), isTrue);
    expect(await flow().needsExactStep(), isFalse, reason: 'offered once');
    expect(alerts.exactRequests, 1);

    // Settings' "Exact timing" row can still open it.
    alerts.exactAllowed = true;
    expect(await flow().requestExact(), isTrue);
    expect(alerts.exactRequests, 2);
  });

  test("step 2 isn't offered where it can't help or doesn't exist; Not now ends it", () async {
    alerts.exactAllowed = false;
    alerts.grantPermission = false;
    expect(await flow().needsExactStep(), isFalse, reason: 'alerts blocked: on time or late, none show');
    alerts.grantPermission = true;
    alerts.exactApplies = false;
    expect(await flow().needsExactStep(), isFalse, reason: 'iOS or Android before 12');
    expect(await flow().exactDenied(), isFalse);

    alerts.exactApplies = true;
    expect(await flow().exactDenied(), isTrue);
    await flow().declineExact();
    expect(prefs.getBool(RestStore.exactAskedKey), isTrue);
    expect(await flow().needsExactStep(), isFalse);
    expect(await flow().exactDenied(), isTrue, reason: 'the late card can still offer it');
    expect(alerts.exactRequests, 0);
  });

  test('a late alert is remembered and asks for one card after the workout', () async {
    final f = flow();
    expect(f.lateAlertSeen, isFalse);
    await f.noteLateAlert();
    expect(f.lateAlertSeen, isTrue);
    expect(nudges.isRequested(Nudge.lateRestAlerts), isTrue);
    expect(nudges.mayShow(NudgeScreen.activeSession, Nudge.lateRestAlerts), isFalse, reason: 'never mid-set');

    await nudges.resolve(Nudge.lateRestAlerts);
    await f.noteLateAlert();
    expect(nudges.isRequested(Nudge.lateRestAlerts), isFalse, reason: 'one card');
  });

  test('a blocked alert is remembered and asks for one card after the workout, as a late one', () async {
    await prefs.setBool(RestStore.permissionAskedKey, true);
    final f = flow();
    expect(f.blockedAlertSeen, isFalse);
    await f.noteBlockedAlert();
    expect(f.blockedAlertSeen, isTrue);
    expect(nudges.isRequested(Nudge.blockedRestAlerts), isTrue);
    expect(nudges.mayShow(NudgeScreen.activeSession, Nudge.blockedRestAlerts), isFalse, reason: 'never mid-set');

    await nudges.resolve(Nudge.blockedRestAlerts);
    await f.noteBlockedAlert();
    expect(nudges.isRequested(Nudge.blockedRestAlerts), isFalse, reason: 'once per install');
  });

  test('not yet asked: "not allowed" is the permission card\'s to ask, not "blocked"', () async {
    final f = flow();
    expect(f.asked, isFalse);
    await f.noteBlockedAlert();
    expect(f.blockedAlertSeen, isFalse);
    expect(nudges.isRequested(Nudge.blockedRestAlerts), isFalse);
  });
}
