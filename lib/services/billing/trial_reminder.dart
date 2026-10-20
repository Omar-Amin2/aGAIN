import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../l10n/l10n.dart';
import 'billing_config.dart';
import 'entitlements.dart';

/// The one local notification before a store trial turns into a payment
/// (owner, 17 Oct; Masareefy's trial push, done on the phone since AGAIN
/// has no server): two days before the trial ends, in the daytime, and only
/// while the store says it will renew. It follows each store answer, so a
/// cancellation seen by the app takes it down and a moved end moves it.
/// Only its own customer's answers take it down: the trial is billed to the
/// phone's store account whatever the app's account, so a sign-out or a
/// deleted account (the cache cleared, then a guest's new customer) leaves
/// it on. Kept so, it names the store that bills the trial instead of
/// Settings › Pro, where the free screen then shows no trial and no Manage.
///
/// It asks for nothing: like the rest alerts' notifications it shows only
/// if the lifter allowed the app's notifications, and the only prompt stays
/// the rest-alert one before a workout, never mid-workout (roadmap §3.12).
/// A cancellation made in the store while the app stays closed can't take
/// it down, so its words are true either way.
class TrialReminder {
  TrialReminder(this._notifications, {DateTime Function()? clock, SharedPreferences? prefs})
    : _now = clock ?? DateTime.now,
      _prefs = prefs,
      _trial = _read(prefs);

  /// The store answer whose trial the reminder on the phone is for.
  static const kTrial = 'pro.trialReminder.trial';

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
  final SharedPreferences? _prefs;

  /// Whose trial the reminder on the phone is for, and when it charges
  /// (null: none known), kept across launches in [kTrial].
  StoreEntitlement? _trial;

  /// Changes one at a time, in order.
  Future<void> _last = Future.value();

  /// What this run last put on the phone (null: nothing), once [_synced].
  ({DateTime at, String title, String body})? _shown;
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
  /// reaches the phone, so a reminder an earlier run left is set right, for
  /// the trial another customer's word keeps (above) too.
  Future<void> follow(StoreEntitlement? store) => _last = _last.then((_) => _apply(store));

  Future<void> _apply(StoreEntitlement? store) async {
    final now = _now();
    // Another customer's word, or none, keeps the trial it is for (above).
    final kept = timeFor(store, now: now) == null && !_isOwner(store);
    final trial = kept ? _trial : store;
    final at = timeFor(trial, now: now);
    if (kept && at == null) return;
    // The weekday on the lifter's clock and in the app's language.
    final want = at == null
        ? null
        : (
            at: at,
            title: tr('Your Pro free trial ends on {0}', [DateFormat.EEEE().format(trial!.trialChargesAt!.toLocal())]),
            body: kept
                ? tr('If you don\'t cancel, your subscription then carries on by itself. You can see or change it in {0}.', [
                    BillingConfig.storeName(defaultTargetPlatform, boughtIn: trial.billedBy),
                  ])
                : tr('If you don\'t cancel, your subscription then carries on by itself. You can see or change it in Settings, under Pro.'),
          );
    final owner = want == null ? null : trial;
    if (_synced && want == _shown) return _remember(owner);
    try {
      if (want == null) {
        await _notifications.cancel(id);
      } else {
        await _notifications.schedule(id: id, at: want.at, title: want.title, body: want.body);
      }
      _shown = want;
      _synced = true;
    } catch (e) {
      // Notifications unavailable here: the next answer tries again.
      debugPrint('Couldn\'t set the trial reminder: $e');
      return;
    }
    await _remember(owner);
  }

  /// Whether [store] may take the reminder down: an answer from the
  /// customer whose trial it is (or with no customer), or any answer once
  /// no trial is known. No answer at all (a cleared cache) never does.
  bool _isOwner(StoreEntitlement? store) {
    final owner = _trial?.customerId;
    if (owner == null) return true;
    return store != null && (store.customerId == null || store.customerId == owner);
  }

  Future<void> _remember(StoreEntitlement? trial) async {
    if (trial == _trial) return;
    _trial = trial;
    final prefs = _prefs;
    if (prefs == null) return;
    if (trial == null) {
      await prefs.remove(kTrial);
    } else {
      await prefs.setString(kTrial, jsonEncode(trial.toJson()));
    }
  }

  static StoreEntitlement? _read(SharedPreferences? prefs) {
    final raw = prefs?.getString(kTrial);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, Object?>) throw FormatException('not an object', raw);
      return StoreEntitlement.fromJson(json);
    } catch (e) {
      // Only an app bug writes it broken; the next trial answer replaces it.
      debugPrint('Ignoring a broken trial reminder pref: $e');
      return null;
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
