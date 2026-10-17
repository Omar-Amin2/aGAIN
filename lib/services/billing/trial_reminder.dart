import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../l10n/l10n.dart';
import 'entitlements.dart';

/// The one local notification before a store trial turns into a payment
/// (owner, 17 Oct; Masareefy's trial push, done on the phone since aGAIN
/// has no server): two days before the trial ends, in the daytime, and only
/// while the store says it will renew. It follows each store answer, so a
/// cancellation seen by the app takes it down and a moved end moves it.
///
/// It asks for nothing: like the rest alerts' notifications it shows only
/// if the lifter allowed the app's notifications, and the only prompt stays
/// the rest-alert one before a workout, never mid-workout (roadmap §3.12).
/// A cancellation made in the store while the app stays closed can't take
/// it down, so its words are true either way.
class TrialReminder {
  TrialReminder(this._notifications, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  /// Beside the rest alerts' 1114-1116.
  static const id = 1117;

  /// How long before the trial ends; the App Store takes a cancellation up
  /// to 24 hours before, so it lands 36 to 48 hours ahead.
  static const lead = Duration(days: 2);

  /// The daytime window on the phone's clock: 10:00 to 21:59.
  static const firstHour = 10;
  static const lastHour = 22;

  final TrialReminderNotifications _notifications;
  final DateTime Function() _now;

  /// Changes one at a time, in order.
  Future<void> _last = Future.value();

  /// What this run last put on the phone (null: nothing), once [_synced].
  ({DateTime at, String title})? _shown;
  var _synced = false;

  /// When to remind about [store]'s trial: [lead] before it ends, moved into
  /// the daytime window. Null without a trial that will renew, or once that
  /// moment has passed (it was shown, or the app learnt of the trial late).
  /// A trial beside a lifetime bought during it still charges, so it counts
  /// ([StoreEntitlement.trialChargesAt]).
  static DateTime? timeFor(StoreEntitlement? store, {required DateTime now}) {
    final end = store?.trialChargesAt;
    if (end == null) return null;
    var at = end.subtract(lead).toLocal();
    if (at.hour < firstHour) {
      at = DateTime(at.year, at.month, at.day, firstHour);
    } else if (at.hour >= lastHour) {
      at = DateTime(at.year, at.month, at.day + 1, firstHour);
    }
    return at.isAfter(now) ? at : null;
  }

  /// Puts the reminder on, moves it or takes it down to match [store], the
  /// app's latest word from the store. The first call of a run always
  /// reaches the phone, so a reminder an earlier run left is set right.
  Future<void> follow(StoreEntitlement? store) => _last = _last.then((_) => _apply(store));

  Future<void> _apply(StoreEntitlement? store) async {
    final at = timeFor(store, now: _now());
    // The weekday on the lifter's clock and in the app's language.
    final want = at == null
        ? null
        : (at: at, title: tr('Your Pro free trial ends on {0}', [DateFormat.EEEE().format(store!.trialChargesAt!.toLocal())]));
    if (_synced && want == _shown) return;
    try {
      if (want == null) {
        await _notifications.cancel(id);
      } else {
        await _notifications.schedule(
          id: id,
          at: want.at,
          title: want.title,
          body: tr('If you don\'t cancel, your subscription then carries on by itself. You can see or change it in Settings, under Pro.'),
        );
      }
      _shown = want;
      _synced = true;
    } catch (e) {
      // Notifications unavailable here: the next answer tries again.
      debugPrint('Couldn\'t set the trial reminder: $e');
    }
  }
}

/// The notifications plugin as [TrialReminder] uses it; tests stand in.
abstract class TrialReminderNotifications {
  Future<void> schedule({required int id, required DateTime at, required String title, required String body});
  Future<void> cancel(int id);
}

/// flutter_local_notifications, which `RestAlertService.init` starts (and
/// its time zones) before the first frame, asking for no permission.
class PluginTrialReminderNotifications implements TrialReminderNotifications {
  PluginTrialReminderNotifications([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  /// Its own Android channel, at the default importance: in the shade with
  /// the phone's usual sound, no heads-up, nothing through Do Not Disturb.
  /// Not one of the rest alert's (`RestChannels.isOurs`), which the rest
  /// alerts delete when the sound changes.
  static AndroidNotificationChannel get channel => AndroidNotificationChannel(
        'pro_trial',
        tr('Free trial reminder'),
        description: tr('One reminder, two days before a free trial of Pro turns into a payment.'),
      );

  @override
  Future<void> schedule({required int id, required DateTime at, required String title, required String body}) {
    final c = channel;
    return _plugin.zonedSchedule(
      id: id,
      scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          c.id,
          c.name,
          channelDescription: c.description,
          importance: c.importance,
          category: AndroidNotificationCategory.reminder,
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      // A few minutes late is fine, and needs no exact-alarm permission.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);
}
