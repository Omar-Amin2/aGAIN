import 'package:flutter/foundation.dart';

import '../state/rest_store.dart';
import 'nudge_queue.dart';
import 'rest_alert_service.dart';

/// The rest-alert switch's name (`settings.restAlerts`) on every page that
/// has it: onboarding's plan page, Settings › Rest timer and the workout's
/// settings sheet. One setting, one name (UX round 2); vibration is its own
/// switch (`settings.restVibrate`), so the name says alert, not buzz.
const kRestAlertsTitle = 'Alert when rest ends';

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
/// both entry points: P5's onboarding switch ([kRestAlertsTitle]),
/// and the `RestPermissionCard` at the top of the first workout, before
/// any set is logged. It never runs mid-set, and the timer never asks.
///
/// 1. The OS notification prompt, at most once per install
///    (`rest.permissionAsked`, set only when it is shown), whatever the
///    answer. The card's [Not now] puts the card away for good
///    (`rest.permissionDeclined`) without asking: Settings' "Alert when rest
///    ends" can still show the prompt, since the phone has none to show
///    otherwise (iOS lists no Notifications switch for an app that never
///    asked).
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

  /// Opens the phone's notification settings for the app, where a denied
  /// permission is turned back on.
  Future<bool> openSettings() => _alerts.openNotificationSettings();
  final bool Function() _alertsEnabled;
  final NudgeQueue? _nudges;

  /// Whether the OS prompt has been shown on this install.
  bool get asked => _store.permissionAsked;

  /// Whether the card was put away with [Not now] (nothing asked).
  bool get declined => _store.permissionDeclined;

  /// Whether the permission card should show: alerts on, never asked, and
  /// not put away before.
  bool get shouldOffer => _alertsEnabled() && !asked && !declined;

  /// Step 1, [Allow] (the card's, Settings', or the onboarding switch): the
  /// OS prompt, unless it was shown before or alerts are off. Marked first,
  /// so there is one prompt whatever the answer, even if the app closes
  /// during it. A card put away before doesn't stop it: the lifter asks.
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

  /// [Not now]: the card goes for good. Nothing was asked, so Settings
  /// still offers the prompt ([run]).
  Future<void> decline() => _store.markPermissionDeclined();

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

  /// [needsExactStep] worked out ahead by [prepareCard]; null when it
  /// wasn't.
  bool? _exactStepAhead;

  /// Works out, before a workout's screen opens, whether its card will
  /// offer step 2 on its own (asked before, exact alarms off), so the card
  /// is there in the screen's first frame instead of appearing over the
  /// list a moment later and pushing it down. The launcher awaits it with
  /// the workout's other reads; the card takes it once
  /// ([takeExactStepAhead]).
  Future<void> prepareCard() async {
    _exactStepAhead = null;
    if (!_alertsEnabled() || shouldOffer || declined) return;
    try {
      _exactStepAhead = await needsExactStep();
    } catch (e) {
      debugPrint('Couldn\'t check exact alarms: $e');
    }
  }

  /// [prepareCard]'s answer, once; null when there is none (the card then
  /// asks [needsExactStep] itself).
  bool? takeExactStepAhead() {
    final ahead = _exactStepAhead;
    _exactStepAhead = null;
    return ahead;
  }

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

  /// Whether a rest has ended in silence on this phone, its alert blocked.
  bool get blockedAlertSeen => _store.blockedAlertSeen;

  /// A rest ran out while the app was away with notifications blocked, so
  /// its alert never came (found when the app came back): remembered, and
  /// the card that says so asked for once, after the workout
  /// ([Nudge.blockedRestAlerts]), as a late one is; never mid-set.
  ///
  /// Not before the phone has been asked ([asked]): an unasked iOS or
  /// Android 13+ answers "not allowed" too, and that isn't blocked, it is
  /// the permission card's to ask (owner, 25 Oct: the card showed on a
  /// phone whose alerts work).
  Future<void> noteBlockedAlert() async {
    if (_store.blockedAlertSeen || !asked) return;
    try {
      await _store.markBlockedAlertSeen();
      await _nudges?.request(Nudge.blockedRestAlerts);
    } catch (e) {
      debugPrint('Couldn\'t note the blocked rest alert: $e');
    }
  }
}
