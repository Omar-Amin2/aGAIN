import 'package:flutter/foundation.dart';

import '../state/rest_store.dart';
import 'nudge_queue.dart';
import 'rest_alert_service.dart';

/// What [RestPermissionFlow.run] did.
enum RestPermissionOutcome {
  /// Asked before (on this install), whatever the answer: never again.
  alreadyAsked,

  /// Rest alerts are off in Settings: nothing to ask for.
  alertsOff,
  granted,
  denied,
}

/// Asking for what rest alerts need (roadmap §3.12), the one flow behind
/// both entry points: P5's onboarding switch "Buzz me when rest is over",
/// and the `RestPermissionCard` at the top of the first workout, before
/// any set is logged. It never runs mid-set, and the timer never asks.
///
/// 1. The OS notification prompt, at most once per install
///    (`rest.permissionAsked`), whatever the answer.
/// 2. Android 12+ with exact alarms off: "Exact timing (recommended)", which
///    opens Alarms & reminders, offered once (`rest.exactAsked`). Settings'
///    "Exact timing" row can open it again at any time.
///
/// It also remembers a rest alert found running late (`rest.lateAlertSeen`)
/// and asks [NudgeQueue] for the one card about it after the workout.
///
/// The workout's `RestPermissionCard` (`rest_alert_cards.dart`) runs both
/// steps from the lifter's taps; nothing runs them by itself.
class RestPermissionFlow {
  RestPermissionFlow({
    required RestStore store,
    required RestAlerts alerts,
    required bool Function() alertsEnabled,
    NudgeQueue? nudges,
  })  : _store = store,
        _alerts = alerts,
        _alertsEnabled = alertsEnabled,
        _nudges = nudges;

  final RestStore _store;
  final RestAlerts _alerts;
  final bool Function() _alertsEnabled;
  final NudgeQueue? _nudges;

  /// Whether the prompt has been offered on this install.
  bool get asked => _store.permissionAsked;

  /// Whether the permission card should show: alerts on, never asked.
  bool get shouldOffer => _alertsEnabled() && !asked;

  /// Step 1, [Allow] (or the onboarding switch): the OS prompt, unless it
  /// was offered before or alerts are off. Marked first, so there is one
  /// prompt whatever the answer, even if the app closes during it.
  Future<RestPermissionOutcome> run() async {
    if (!_alertsEnabled()) return RestPermissionOutcome.alertsOff;
    if (asked) return RestPermissionOutcome.alreadyAsked;
    try {
      await _store.markPermissionAsked();
    } catch (e) {
      // Asked anyway: a failed write only risks asking twice.
      debugPrint('Couldn\'t remember the rest alert prompt: $e');
    }
    final granted = await _alerts.requestNotificationPermission();
    return granted ? RestPermissionOutcome.granted : RestPermissionOutcome.denied;
  }

  /// [Not now]: the card goes, and nothing asks again.
  Future<void> decline() => _store.markPermissionAsked();

  /// Step 2: whether to offer "Exact timing (recommended)": Android 12+
  /// with exact alarms off, and not offered before. Not while the phone
  /// blocks the alerts themselves: on time or late, none would show.
  Future<bool> needsExactStep() async {
    if (_store.exactAsked) return false;
    final status = await _alerts.refreshPermissions();
    return status.exactDenied && status.notifications != false;
  }

  /// [Allow] on step 2 (or Settings' "Exact timing" row): opens Alarms &
  /// reminders. Returns whether exact alarms are allowed now.
  Future<bool> requestExact() async {
    try {
      await _store.markExactAsked();
    } catch (e) {
      debugPrint('Couldn\'t remember the exact-alarm step: $e');
    }
    return _alerts.requestExactAlarms();
  }

  /// [Not now] on step 2: the card doesn't offer it again (Settings' row
  /// still can).
  Future<void> declineExact() => _store.markExactAsked();

  /// Whether exact alarms are off on this phone now (Android 12+): the
  /// late-alert card offers [requestExact] then, however often it was
  /// offered before.
  Future<bool> exactDenied() async => (await _alerts.refreshPermissions()).exactDenied;

  /// Whether a rest alert has been found running late on this phone.
  bool get lateAlertSeen => _store.lateAlertSeen;

  /// A rest alert arrived late (found when the app came back): remembered,
  /// and the card that explains it asked for once, after the workout
  /// ([Nudge.lateRestAlerts]), never mid-set.
  Future<void> noteLateAlert() async {
    if (_store.lateAlertSeen) return;
    try {
      await _store.markLateAlertSeen();
      await _nudges?.request(Nudge.lateRestAlerts);
    } catch (e) {
      debugPrint('Couldn\'t note the late rest alert: $e');
    }
  }
}
