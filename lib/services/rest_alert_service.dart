import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../config/app_info.dart';
import '../config/rest_limits.dart';
import 'rest_action_bridge.dart';
import 'rest_sounds.dart';
import '../l10n/ar_catalog.dart';
import 'rest_tone.dart';
import '../l10n/l10n.dart';

export 'rest_action_bridge.dart' show RestAction, RestActionKind, RestActionTarget;
export 'rest_sounds.dart' show RestAlertSound, RestSound;

/// The end-of-rest alert the timer wants posted: one at a time, at an
/// absolute time, so however long the platform takes, the alert and the
/// countdown on screen end together.
@immutable
class RestEndAlert {
  const RestEndAlert({
    required this.endsAt,
    this.exercise,
    this.next,
    this.inApp = true,
    this.target,
    this.canComplete = false,
  });

  final DateTime endsAt;

  /// The exercise rested after ("Next set of Bench Press."), when [next]
  /// isn't known.
  final String? exercise;

  /// What comes next: "Bench Press · Set 3 · 8 × 60 kg".
  final String? next;

  /// The app is in front: the quieter in-app channel, since the app buzzes
  /// by itself. Otherwise the heads-up one, which also shows on the lock
  /// screen.
  final bool inApp;

  /// The rest the iOS alert's Complete set acts on; null for none.
  final RestActionTarget? target;

  /// Whether there is a set to complete from the alert ([next]): iOS shows
  /// Complete set on it (the `rest_end` category). The alert arrives at
  /// zero, so it has no +15 or Skip.
  final bool canComplete;

  String get title => tr('Rest over');

  String get body => bodyAfter(exercise: exercise, next: next);

  /// What comes next once a rest after [exercise] is over: this alert's
  /// body, and the countdown's past zero ([RestOngoing.resting]), so the two
  /// on the same lock screen say the same.
  static String bodyAfter({String? exercise, String? next}) => next != null
      ? tr('Next: {0}', [next])
      : exercise != null
          ? tr('Next set of {0}.', [exercise])
          : tr('Time for your next set.');

  @override
  bool operator ==(Object other) =>
      other is RestEndAlert &&
      other.endsAt == endsAt &&
      other.exercise == exercise &&
      other.next == next &&
      other.inApp == inApp &&
      other.target == target &&
      other.canComplete == canComplete;

  @override
  int get hashCode => Object.hash(endsAt, exercise, next, inApp, target, canComplete);

  @override
  String toString() => 'RestEndAlert($endsAt, ${inApp ? 'in-app' : 'heads-up'})';
}

/// Android's lock screen during a workout, as iOS's card shows it
/// (`WorkoutCard`): one silent ongoing notification, up for the whole
/// workout while the app is away. While a rest runs its chronometer counts
/// down to [endsAt] (and up from it once the rest is over, [overtime]),
/// with the rest's buttons (roadmap P7): Complete set while there is a set
/// to do, +15 while it counts down, and Skip (Done once it is over).
/// Between rests ([RestOngoing.workout]) it names the set that is next and
/// counts the workout's clock up from [clockStart], with Complete set; a
/// paused workout says so, with no clock running and no buttons. Or, in its
/// place, a silent note without a chronometer or buttons ([RestOngoing.note]).
@immutable
class RestOngoing {
  const RestOngoing({
    required DateTime this.endsAt,
    required this.title,
    required this.body,
    this.target,
    this.overtime = false,
    this.canComplete = false,
  })  : clockStart = null,
        paused = false;

  /// A note in the countdown's place ([isNote]), gone by itself after
  /// [RestAlertService.noteFor].
  const RestOngoing.note({required this.title, required this.body})
      : endsAt = null,
        clockStart = null,
        paused = false,
        target = null,
        overtime = false,
        canComplete = false;

  /// The workout between rests ([isWorkout]): its clock counting up from
  /// [clockStart], or standing still while [paused].
  const RestOngoing.workout({
    required DateTime this.clockStart,
    required this.title,
    required this.body,
    this.paused = false,
    this.target,
    this.canComplete = false,
  })  : endsAt = null,
        overtime = false;

  /// The workout between rests, worded as the iOS card words it: the set
  /// that is next ([headline] "Bench Press", [detail] "Set 3 of 4 · 8 ×
  /// 60 kg"; "All sets done" and how to finish, once they are), its clock
  /// reading zero at [clockStart]. Paused ([pausedAt]), "Workout paused"
  /// over the set, with no buttons, as the card has none then. Complete set
  /// while there is a set that can be logged as it shows ([canComplete]).
  factory RestOngoing.between({
    required String headline,
    String? detail,
    required DateTime clockStart,
    DateTime? pausedAt,
    RestActionTarget? target,
    bool canComplete = false,
  }) {
    final paused = pausedAt != null;
    return RestOngoing.workout(
      clockStart: clockStart,
      title: paused ? tr('Workout paused') : headline,
      body: paused ? (detail == null || detail.isEmpty ? headline : '$headline · $detail') : detail ?? '',
      paused: paused,
      target: target,
      canComplete: canComplete,
    );
  }

  /// The lock screen's Complete set logged the workout's last set while the
  /// app was away (design/rest.md §11.1's "Workout done").
  factory RestOngoing.workoutDone() =>
      RestOngoing.note(title: tr('All sets done'), body: tr('Open {0} to finish the workout.', [AppInfo.name]));

  /// The lock screen's Complete set was taken while the app wasn't there to
  /// log it: it is logged when the app opens (Android's countdown,
  /// `restActionFallback`; the iOS card says the same,
  /// `WorkoutCard.savedHeadline`).
  factory RestOngoing.setSaved() =>
      RestOngoing.note(title: tr('Set saved'), body: tr('It\'s logged when you open {0}, with your next rest.', [AppInfo.name]));

  /// [RestOngoing.setSaved], with the next rest the app worked out ahead
  /// (`RestSnapshot.after`) counting down to [endsAt] from the tap: the set
  /// is kept, and the rest timed and alerted, with the app away. No
  /// buttons: there is no rest of the app's for them to act on yet.
  factory RestOngoing.savedResting(DateTime endsAt) =>
      RestOngoing(endsAt: endsAt, title: tr('Set saved · Resting'), body: savedRestingBody);

  /// What [RestOngoing.savedResting] says under its title (the iOS card too).
  static String get savedRestingBody =>
      tr('It\'s logged when you open {0}. Your next set is up when this ends.', [AppInfo.name]);

  /// The countdown of a rest after [exercise] with [next] to come
  /// ("Resting · Bench Press", "Next: Bench Press · Set 3 · 8 × 60 kg"),
  /// worded in this one place for the timer and the background isolate.
  /// Past zero ([overtime]) it reads as the rest-over alert beside it does
  /// ("Rest over · Bench Press", [RestEndAlert.bodyAfter]), counting up
  /// rather than showing a negative time under "Resting" (design/rest.md
  /// §11.1's not-resting title). Complete set is offered when there is a
  /// next set and it can be logged as it shows ([completable]: not a hold
  /// planned by time with 0 reps, which the workout can't log yet).
  factory RestOngoing.resting({
    required DateTime endsAt,
    String? exercise,
    String? next,
    bool completable = true,
    RestActionTarget? target,
    bool overtime = false,
  }) =>
      RestOngoing(
        endsAt: endsAt,
        title: overtime
            ? (exercise == null ? tr('Rest over') : tr('Rest over · {0}', [exercise]))
            : (exercise == null ? tr('Resting') : tr('Resting · {0}', [exercise])),
        body: overtime
            ? RestEndAlert.bodyAfter(exercise: exercise, next: next)
            : next == null
                ? tr('Your next set is up when this ends.')
                : tr('Next: {0}', [next]),
        target: target,
        overtime: overtime,
        canComplete: next != null && completable,
      );

  /// When the rest ends; null between rests and for a note.
  final DateTime? endsAt;

  /// Where the workout's clock reads zero, between rests ([isWorkout]);
  /// null otherwise.
  final DateTime? clockStart;

  /// The workout is paused: no clock running, no buttons.
  final bool paused;

  bool get isNote => endsAt == null && clockStart == null;

  /// The workout between rests ([RestOngoing.workout]).
  bool get isWorkout => clockStart != null;

  /// "Resting · Bench Press".
  final String title;

  /// "Next: Bench Press · Set 3 · 8 × 60 kg".
  final String body;

  /// The rest the buttons act on; null shows none.
  final RestActionTarget? target;

  /// Past zero: "Rest over", the chronometer counting up, no +15, and Skip
  /// reads Done.
  final bool overtime;

  /// There is a set to complete ([body] names it).
  final bool canComplete;

  /// The buttons, in order, with their labels.
  List<(RestActionKind, String)> get actions => target == null || paused
      ? const []
      : isWorkout
      ? [if (canComplete) (RestActionKind.complete, RestActionKind.complete.shown)]
      : [
          if (canComplete) (RestActionKind.complete, RestActionKind.complete.shown),
          if (!overtime) (RestActionKind.plus15, RestActionKind.plus15.shown),
          (RestActionKind.skip, overtime ? tr('Done') : RestActionKind.skip.shown),
        ];

  @override
  bool operator ==(Object other) =>
      other is RestOngoing &&
      other.endsAt == endsAt &&
      other.clockStart == clockStart &&
      other.paused == paused &&
      other.title == title &&
      other.body == body &&
      other.target == target &&
      other.overtime == overtime &&
      other.canComplete == canComplete;

  @override
  int get hashCode => Object.hash(endsAt, clockStart, paused, title, body, target, overtime, canComplete);
}

/// What the OS allows rest alerts to do, for the Settings status line and
/// the permission card.
@immutable
class RestPermissionStatus {
  const RestPermissionStatus({this.notifications, this.exact});

  static const unknown = RestPermissionStatus();

  /// Whether alerts can show; null when the OS can't say.
  final bool? notifications;

  /// Android 12+: whether exact alarms are allowed (the lifter can turn
  /// them off there). Null on iOS and older Androids, which have no switch.
  final bool? exact;

  /// Alerts can be minutes late: the "Exact timing" step applies.
  bool get exactDenied => exact == false;

  @override
  bool operator ==(Object other) =>
      other is RestPermissionStatus && other.notifications == notifications && other.exact == exact;

  @override
  int get hashCode => Object.hash(notifications, exact);
}

/// Where the rest timer's alerts go (roadmap §3.11). The timer says what it
/// wants ([setEnd], [setOngoing]) after every change; this makes it so.
/// None of these calls asks for a permission except the two `request`s,
/// which only the permission flow makes, before a workout, never mid-set.
/// None of them throws.
abstract class RestAlerts {
  /// The end alert wanted now; null for none. Replaces any earlier one.
  void setEnd(RestEndAlert? alert);

  /// The lock-screen countdown wanted now; null for none.
  void setOngoing(RestOngoing? ongoing);

  /// Reads what the OS allows now (on resume, and for Settings).
  Future<RestPermissionStatus> refreshPermissions();

  /// Shows the OS notification prompt. Returns whether alerts are allowed.
  Future<bool> requestNotificationPermission();

  /// Android 12+: opens "Alarms & reminders". Returns whether exact alarms
  /// are allowed afterwards (true where there is nothing to allow).
  Future<bool> requestExactAlarms();

  /// Opens the app's notification page in the phone's settings, for alerts
  /// blocked there (the OS never prompts twice). Settings' status line
  /// calls it from a tap; returns whether the page opened.
  Future<bool> openNotificationSettings();

  /// Whether the end alert for a rest that ended at [endsAt] is still
  /// waiting to be delivered more than a few seconds after it: the phone
  /// held it back (an inexact alarm, a battery killer).
  Future<bool> wasLate(DateTime endsAt);

  /// The lock screen's rest buttons, as the main isolate receives them
  /// ([RestActionPort]); `LiveWorkout` acts on them.
  Stream<RestAction> get actions;

  /// The sound and vibration the end alert uses from now on
  /// (`settings.restSound`, `settings.restVibrate`). An alert already
  /// posted is posted again with it. Called on every Settings change, so
  /// the channels are also named again once the app's language changed.
  void setSound(RestAlertSound sound);

  /// Plays [sound] once as the end alert would in the app, through the
  /// notification it uses (H22: never an audio session), for Settings'
  /// sound picker. False when it couldn't (notifications blocked, the
  /// service didn't start, the platform refused); true for "No sound",
  /// which has nothing to play.
  Future<bool> previewSound(RestAlertSound sound);

  /// Completes once every change asked for so far has reached the platform.
  /// The iOS card's buttons answer only then (`LiveWorkout`): iOS may
  /// suspend the app again as soon as they have.
  Future<void> get settled;
}

/// The few plugin calls the rest alerts make, behind an interface so tests
/// can stand in for the platform.
abstract class NotificationsGateway {
  /// Starts the plugin. Never prompts.
  /// [onResponse] hears taps that reach the main isolate (a tap on the
  /// notification itself); the rest buttons go to
  /// [restNotificationBackgroundHandler] in an isolate of their own.
  Future<void> initialize({void Function(NotificationResponse response)? onResponse});

  /// Android: creates the lock screen's channel ([PluginNotificationsGateway.ongoingChannel])
  /// and the end alert's two for [sound], named in the app's language, and
  /// deletes any other end-alert channel ([RestChannels]) and the old silent
  /// countdown's. Nothing on iOS, where each notification names its sound.
  Future<void> useChannels(RestAlertSound sound);

  /// Whether this is Android, where exact alarms and the ongoing countdown
  /// exist.
  bool get isAndroid;

  /// Whether the OS lets notifications show; null when it can't say.
  Future<bool?> notificationsEnabled();

  /// Whether Android lets the app schedule exact alarms. Never prompts.
  /// Below Android 12 always true: there is no switch to turn them off.
  Future<bool> canScheduleExact();

  /// Whether the phone has Android 12's exact-alarm switch ("Alarms &
  /// reminders", API 31+); false on iOS and older Androids, null when it
  /// can't say.
  Future<bool?> hasExactAlarmSwitch();

  /// Shows the OS notification prompt. Returns whether it was allowed.
  Future<bool> requestPermission();

  /// Opens Android's "Alarms & reminders" page for the app.
  Future<void> requestExactAlarms();

  /// Opens the app's notification settings (Android, iOS). Returns whether
  /// a page opened.
  Future<bool> openNotificationSettings();

  /// Posts notification [id] at [at]. With [exact] false, Android may
  /// deliver it a little late. [inApp] picks the in-app channel, [sound]
  /// the pair of channels (Android) or the file (iOS). [payload] goes back
  /// with a button's tap; [completeAction] gives iOS's alert its Complete
  /// set (the `rest_end` category). [muted]: iOS posts it without a sound,
  /// since the app plays the tone itself ([RestTone]).
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
    required bool inApp,
    required RestAlertSound sound,
    String? payload,
    bool completeAction = false,
    bool muted = false,
  });

  /// Shows (or updates) the ongoing countdown [id] to [endsAt] (with
  /// [countsUp], the time since it; without [chronometer], no time at all),
  /// which the OS removes after [timeout], with [actions] (an id and its
  /// label) that answer with [payload]. Android only.
  Future<void> showOngoing({
    required int id,
    required DateTime endsAt,
    required String title,
    required String body,
    required Duration timeout,
    String? payload,
    List<(RestActionKind, String)> actions = const [],
    bool countsUp = false,
    bool chronometer = true,
  });

  /// Shows a silent note [id] in place of the countdown, gone after
  /// [timeout]. Android only.
  Future<void> showNote({required int id, required String title, required String body, required Duration timeout});

  /// Shows notification [id] now on the in-app channel of [sound]: its
  /// sound, no banner over the app.
  Future<void> preview({required int id, required RestAlertSound sound});

  Future<void> cancel(int id);

  /// The ids of the scheduled notifications not delivered yet.
  Future<Set<int>> pendingIds();
}

/// [NotificationsGateway] on `flutter_local_notifications`.
class PluginNotificationsGateway implements NotificationsGateway {
  PluginNotificationsGateway([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// Android's status-bar icon for the alert: a white stopwatch
  /// (`res/drawable/ic_stat_rest.xml`, kept from resource shrinking by
  /// `res/raw/keep.xml`). Android draws small icons as a silhouette, so the
  /// full-colour launcher icon would show as a white square.
  static const androidSmallIcon = '@drawable/ic_stat_rest';

  /// The notification's accent on Android (icon and app name in the shade):
  /// the plate red of the app icon, `PlateColors.red`.
  static const androidAccent = Color(0xFFE0393E);

  final FlutterLocalNotificationsPlugin _plugin;

  /// The workout on the lock screen (its rest, or its clock between rests):
  /// default importance, so phones that hide silent notifications from the
  /// lock screen show it, yet without a sound or a buzz, and posted again
  /// only quietly ([showOngoing]'s `onlyAlertOnce`). Named in the app's
  /// language ([useChannels] names it again after a change). A channel's
  /// importance can't be raised once it exists, so this is a new id, and
  /// the old low-importance [legacyCountdownId] is deleted.
  static AndroidNotificationChannel get ongoingChannel => AndroidNotificationChannel(
        'workout_ongoing',
        tr('Workout in progress'),
        description: tr('The next set and your rest or the workout\'s time, on the lock screen.'),
        importance: Importance.defaultImportance,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      );

  /// The silent rest countdown's channel, before [ongoingChannel].
  static const legacyCountdownId = 'rest_countdown';

  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  bool get isAndroid => _android != null;

  /// iOS's rest-over alert with a next set: Complete set from the lock
  /// screen, without opening the app (no foreground option), handled like
  /// Android's buttons. iOS takes a category's words only when the plugin
  /// starts, so there is one per language, both made then, and each alert
  /// names the one of the app's language now ([restEndCategoryNow]).
  static const restEndCategory = 'rest_end';
  static const restEndCategoryArabic = 'rest_end_ar';

  static String get restEndCategoryNow => L10n.isArabic ? restEndCategoryArabic : restEndCategory;

  static final _darwinCategories = [
    for (final (id, label) in [
      (restEndCategory, RestActionKind.complete.label),
      (restEndCategoryArabic, arCatalog[RestActionKind.complete.label] ?? RestActionKind.complete.label),
    ])
      DarwinNotificationCategory(id, actions: [DarwinNotificationAction.plain(RestActionKind.complete.id, label)]),
  ];

  @override
  Future<void> initialize({void Function(NotificationResponse response)? onResponse}) async {
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings(androidSmallIcon),
        // Permission is asked before the first workout opens, not here.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestSoundPermission: false,
          requestBadgePermission: false,
          notificationCategories: _darwinCategories,
        ),
      ),
      onDidReceiveNotificationResponse: onResponse,
      onDidReceiveBackgroundNotificationResponse: restNotificationBackgroundHandler,
    );
    // The channels, the countdown's too, come with the sound (useChannels),
    // which the service asks for straight after.
  }

  @override
  Future<void> useChannels(RestAlertSound sound) async {
    final android = _android;
    if (android == null) return;
    // The lock screen's, named again in the app's language: Android renames
    // a channel in place, and its importance (set the first time) stays.
    await android.createNotificationChannel(ongoingChannel);
    final wanted = RestChannels.forSound(sound);
    for (final channel in wanted) {
      await android.createNotificationChannel(channel);
    }
    final keep = {for (final c in wanted) c.id};
    for (final channel in await android.getNotificationChannels() ?? const <AndroidNotificationChannel>[]) {
      if ((RestChannels.isOurs(channel.id) && !keep.contains(channel.id)) || channel.id == legacyCountdownId) {
        await android.deleteNotificationChannel(channelId: channel.id);
      }
    }
  }

  @override
  Future<bool?> notificationsEnabled() async {
    final android = _android;
    if (android != null) return android.areNotificationsEnabled();
    return (await _ios?.checkPermissions())?.isEnabled;
  }

  @override
  Future<bool> canScheduleExact() async {
    final android = _android;
    if (android == null) return true;
    return await android.canScheduleExactNotifications() ?? false;
  }

  /// Android's version (`Build.VERSION.SDK_INT`), answered by
  /// `MainActivity.kt`: the plugin has no call for it, and a device-info
  /// package for one number isn't worth a dependency.
  static const deviceChannel = MethodChannel('workout_tracker/device');

  /// Android 12, which brought the exact-alarm switch.
  static const exactAlarmSwitchSdk = 31;

  @override
  Future<bool?> hasExactAlarmSwitch() async {
    if (_android == null) return false;
    final sdk = await deviceChannel.invokeMethod<int>('androidSdk');
    return sdk == null ? null : sdk >= exactAlarmSwitchSdk;
  }

  @override
  Future<bool> requestPermission() async =>
      await _ios?.requestPermissions(alert: true, sound: true) ??
      await _android?.requestNotificationsPermission() ??
      false;

  @override
  Future<void> requestExactAlarms() async {
    await _android?.requestExactAlarmsPermission();
  }

  @override
  Future<bool> openNotificationSettings() async =>
      await _android?.openAppNotificationSettings() ??
      await _ios?.openAppNotificationSettings() ??
      false;

  /// The end alert's Android details on [channel], which they must match:
  /// the plugin makes a missing channel from them.
  static AndroidNotificationDetails _androidDetails(AndroidNotificationChannel channel, {required bool inApp}) =>
      AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: channel.description,
        importance: channel.importance,
        priority: inApp ? Priority.defaultPriority : Priority.high,
        playSound: channel.playSound,
        sound: channel.sound,
        enableVibration: channel.enableVibration,
        audioAttributesUsage: channel.audioAttributesUsage,
        category: AndroidNotificationCategory.alarm,
        visibility: NotificationVisibility.public,
        icon: androidSmallIcon,
        color: androidAccent,
      );

  /// iOS: [sound]'s file from the bundle (the phone's sound for
  /// [RestSound.phone], none for [RestSound.none], nor when [muted]).
  static DarwinNotificationDetails _darwinDetails(RestAlertSound sound,
          {required bool inApp, String? category, bool muted = false}) =>
      DarwinNotificationDetails(
        // In front, the app buzzes; only play the sound.
        presentAlert: !inApp,
        presentBanner: !inApp,
        presentList: !inApp,
        presentSound: sound.sound.plays && !muted,
        sound: muted ? null : sound.sound.iosFile,
        categoryIdentifier: category,
        // Through a Focus. iOS ignores it without the Time Sensitive
        // entitlement (Runner.entitlements).
        interruptionLevel: InterruptionLevel.timeSensitive,
      );

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
    required bool inApp,
    required RestAlertSound sound,
    String? payload,
    bool completeAction = false,
    bool muted = false,
  }) {
    final channel = inApp ? RestChannels.inApp(sound.sound, onSilent: sound.onSilent) : RestChannels.alarm(sound);
    return _plugin.zonedSchedule(
      id: id,
      scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
      title: title,
      body: body,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: _androidDetails(channel, inApp: inApp),
        iOS: _darwinDetails(sound, inApp: inApp, category: completeAction ? restEndCategoryNow : null, muted: muted),
      ),
      androidScheduleMode:
          exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> preview({required int id, required RestAlertSound sound}) => _plugin.show(
        id: id,
        title: tr('Rest over'),
        body: tr('This is how the end of a rest sounds: {0}.', [sound.sound.label]),
        notificationDetails: NotificationDetails(
          android: _androidDetails(RestChannels.inApp(sound.sound, onSilent: sound.onSilent), inApp: true),
          iOS: _darwinDetails(sound, inApp: true),
        ),
      );

  @override
  Future<void> showOngoing({
    required int id,
    required DateTime endsAt,
    required String title,
    required String body,
    required Duration timeout,
    String? payload,
    List<(RestActionKind, String)> actions = const [],
    bool countsUp = false,
    bool chronometer = true,
  }) async {
    if (_android == null) return;
    final channel = ongoingChannel;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: channel.importance,
          priority: Priority.defaultPriority,
          playSound: false,
          enableVibration: false,
          ongoing: true,
          autoCancel: false,
          // Every second's update and every change is posted again without
          // a sound, a buzz or a peek.
          onlyAlertOnce: true,
          showWhen: chronometer,
          when: endsAt.millisecondsSinceEpoch,
          // Counts down to `when` (every Android this build supports, API
          // 24+); past it, up from it ("00:30", not "−00:30"); between rests
          // up from the workout's zero.
          usesChronometer: chronometer,
          chronometerCountDown: chronometer && !countsUp,
          timeoutAfter: timeout.inMilliseconds,
          category: AndroidNotificationCategory.stopwatch,
          visibility: NotificationVisibility.public,
          channelShowBadge: false,
          icon: androidSmallIcon,
          color: androidAccent,
          // Handled without opening the app (ActionBroadcastReceiver, then
          // restNotificationBackgroundHandler). Skip takes the countdown
          // down at once; the others leave it for the app to update.
          actions: [
            for (final (kind, label) in actions)
              AndroidNotificationAction(
                kind.id,
                label,
                showsUserInterface: false,
                cancelNotification: kind == RestActionKind.skip,
              ),
          ],
        ),
      ),
    );
    // On Xiaomi's phones (HyperOS) the buttons never showed (owner, 22 Oct):
    // Android posts it again with them in its own layout
    // (`WorkoutNotificationDecorator.kt`); elsewhere it answers false. Only
    // the app's own engine has the channel, so a post from the background
    // isolate (a button pressed with the app gone) stays as the plugin made
    // it until the app posts again.
    if (actions.isEmpty) return;
    try {
      await deviceChannel.invokeMethod<bool>('decorateOngoing', id);
    } on MissingPluginException {
      // The background isolate.
    } on PlatformException catch (e) {
      debugPrint('Couldn\'t decorate the workout notification: $e');
    }
  }

  @override
  Future<void> showNote({
    required int id,
    required String title,
    required String body,
    required Duration timeout,
  }) async {
    if (_android == null) return;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          ongoingChannel.id,
          ongoingChannel.name,
          channelDescription: ongoingChannel.description,
          importance: ongoingChannel.importance,
          priority: Priority.defaultPriority,
          playSound: false,
          enableVibration: false,
          onlyAlertOnce: true,
          timeoutAfter: timeout.inMilliseconds,
          visibility: NotificationVisibility.public,
          channelShowBadge: false,
          icon: androidSmallIcon,
          color: androidAccent,
        ),
      ),
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<Set<int>> pendingIds() async =>
      {for (final r in await _plugin.pendingNotificationRequests()) r.id};
}

/// One kind of notification the service keeps in step with what the timer
/// wants.
class _Slot<T> {
  /// What the timer asked for last.
  T? want;

  /// What was last handed to the platform.
  T? applied;

  /// Whether the timer has asked for anything yet. Until then the service
  /// leaves the OS alone: an alarm from a run that was killed mid-rest
  /// must still go off.
  bool requested = false;

  /// Whether [applied] is what the OS has. False in a fresh process, and
  /// after a change that needs the alert posted again (exact alarms
  /// allowed meanwhile).
  bool known = false;

  bool get dirty => requested && (!known || want != applied);

  void ask(T? value) {
    want = value;
    requested = true;
  }
}

/// The rest timer's notifications (roadmap §3.11): the end-of-rest alert
/// (id [endId]), on the in-app or the heads-up channel of the sound chosen
/// ([setSound]), and the Android lock-screen countdown (id [ongoingId]) with
/// its buttons; and, the other way, the buttons' taps ([actions]).
///
/// The timer hands over the state it wants after every change; one loop
/// ([_kick]) applies the latest wish one platform call at a time. A skip
/// that lands while a schedule is still talking to the platform is applied
/// right after it, so the alert ends up cancelled, never orphaned. The
/// channels for a new sound go through the same loop, ahead of the alert
/// that is then posted again on them.
class RestAlertService implements RestAlerts {
  /// [tone] plays the end's sound itself where a notification's is muted on
  /// silent (iOS, [RestAlertSound.onSilent]). The app's own service (no
  /// [gateway]) has Runner's on iOS; elsewhere none: Android's channels play
  /// on the alarm stream, and the background isolate's engine has no tone.
  RestAlertService([NotificationsGateway? gateway, RestTone? tone])
      : _gateway = gateway ?? PluginNotificationsGateway(),
        _tone = tone ??
            (gateway == null && defaultTargetPlatform == TargetPlatform.iOS ? MethodChannelRestTone() : null);

  static const endId = 1114;
  static const ongoingId = 1115;

  /// Settings' sound preview: its own id, so it never replaces an alert.
  static const previewId = 1116;

  /// How long a preview stays in the shade before it is taken down.
  static const previewFor = Duration(seconds: 4);

  /// How long a note ("Set saved", "All sets done") stays in place of the
  /// countdown ([RestOngoing.note]).
  static const noteFor = Duration(minutes: 10);

  /// How long the workout between rests ([RestOngoing.workout]) stays up
  /// after it was last posted: the app posts it again with every change, so
  /// only one the app was closed on (swiped away, killed) runs out, rather
  /// than count a workout's clock on the lock screen for ever.
  static const workoutFor = Duration(hours: 4);

  /// The plugin rejects times that aren't in the future, and an alert this
  /// close would arrive with the in-app one anyway.
  static const _minLead = Duration(seconds: 1);

  /// An end alert still waiting this long after its time was held back.
  static const lateAfter = Duration(seconds: 5);

  final NotificationsGateway _gateway;
  final RestTone? _tone;

  /// Whether [_tone] is armed for the alert posted last.
  bool _toneArmed = false;
  bool _ready = false;
  bool _exact = false;
  bool _draining = false;
  Completer<void>? _drained;

  final _end = _Slot<RestEndAlert>();
  final _ongoing = _Slot<RestOngoing>();
  final _channels = _Slot<RestAlertSound>();
  RestAlertSound _sound = RestAlertSound.fallback;

  /// Whether the channels were last named in Arabic (their names go through
  /// [tr]).
  bool _channelsArabic = false;
  Timer? _previewTimer;

  /// The taps, to whoever listens ([actions]). A tap that arrives while
  /// nobody does (early in launch, before `LiveWorkout`) waits in
  /// [_unheard] for the first listener; a broadcast stream, so a listener
  /// made again later (a new provider tree) never meets "already listened
  /// to".
  late final _actions = StreamController<RestAction>.broadcast(onListen: _deliverUnheard);
  final _unheard = <RestAction>[];
  RestActionPort? _port;

  /// Starts the plugin and the channels for [sound]. Asks for nothing: the
  /// prompt waits for the first workout.
  Future<void> init({RestAlertSound sound = RestAlertSound.fallback}) async {
    _sound = sound;
    _channelsArabic = L10n.isArabic;
    try {
      await _gateway.initialize(onResponse: _onResponse);
      _ready = true;
    } catch (e) {
      debugPrint('Rest alerts unavailable: $e');
      return;
    }
    // Never requested from here: without them Android uses inexact alarms.
    try {
      _exact = await _gateway.canScheduleExact();
    } catch (e) {
      _exact = false;
      debugPrint('Couldn\'t check exact alarms: $e');
    }
    // The channels exist before anything is posted on them.
    _channels.ask(sound);
    _kick();
    await settled;
  }

  /// The lock screen's buttons reach this isolate from now on: registers
  /// the [RestActionPort] the background isolate looks for. Only the app's
  /// own service does (`main`); one made in the background isolate to post
  /// for it must not take the name.
  void listenForActions() {
    (_port ??= RestActionPort(onAction: receive)).open();
  }

  /// Stops listening ([listenForActions]).
  void closeActionPort() {
    _port?.close();
    _port = null;
  }

  @override
  Stream<RestAction> get actions => _actions.stream;

  /// A rest button's tap, from the port or the plugin's own callback.
  void receive(RestAction action) {
    if (_actions.hasListener) {
      _actions.add(action);
    } else {
      _unheard.add(action);
    }
  }

  void _deliverUnheard() {
    if (_unheard.isEmpty) return;
    final waiting = [..._unheard];
    _unheard.clear();
    // After the listener's own subscription is set up.
    scheduleMicrotask(() => waiting.forEach(receive));
  }

  /// A tap that reached the main isolate through the plugin (one on the
  /// notification itself opens the app and is no rest action).
  void _onResponse(NotificationResponse response) {
    final action = RestAction.fromResponse(response, at: clock.now());
    if (action != null) receive(action);
  }

  @override
  void setEnd(RestEndAlert? alert) {
    _end.ask(alert);
    _kick();
  }

  @override
  void setOngoing(RestOngoing? ongoing) {
    _ongoing.ask(ongoing);
    _kick();
  }

  /// The sound the end alert uses now.
  RestAlertSound get sound => _sound;

  @override
  void setSound(RestAlertSound sound) {
    final arabic = L10n.isArabic;
    if (sound == _sound && arabic == _channelsArabic) return;
    final resound = sound != _sound;
    _sound = sound;
    _channelsArabic = arabic;
    // A new sound's channels, or the same ones named in the new language.
    _channels
      ..ask(sound)
      ..known = false;
    // Posted on the old sound's channel: again, on the new one.
    if (resound && _end.requested) _end.known = false;
    _kick();
  }

  @override
  Future<bool> previewSound(RestAlertSound sound) async {
    if (!_ready) return false;
    if (!sound.sound.plays) return true;
    try {
      // A blocked app's notification is posted without a sound: say so
      // rather than play nothing.
      if (await _gateway.notificationsEnabled() == false) return false;
      // Its channels first (a sound picked just now is still on its way).
      await settled;
      _previewTimer?.cancel();
      await _gateway.preview(id: previewId, sound: sound);
      _previewTimer = Timer(previewFor, () {
        _gateway.cancel(previewId).catchError((Object e) => debugPrint('Couldn\'t take the preview down: $e'));
      });
      return true;
    } catch (e) {
      debugPrint('Couldn\'t play the rest sound: $e');
      return false;
    }
  }

  /// Completes once every wish so far has reached the platform.
  @override
  Future<void> get settled => _draining ? (_drained ??= Completer<void>()).future : Future<void>.value();

  /// Applies what is wanted, one call at a time, until nothing has changed
  /// meanwhile. Only one loop runs; a wish made while it waits on the
  /// platform is picked up when it gets back.
  void _kick() {
    if (!_ready || _draining) return;
    _draining = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (_channels.dirty || _end.dirty || _ongoing.dirty) {
        if (_channels.dirty) await _applyChannels();
        if (_end.dirty) await _applyEnd();
        if (_ongoing.dirty) await _applyOngoing();
      }
    } finally {
      _draining = false;
      final drained = _drained;
      _drained = null;
      drained?.complete();
    }
  }

  Future<void> _applyChannels() async {
    final sound = _channels.want;
    _channels
      ..applied = sound
      ..known = true;
    if (sound == null) return;
    try {
      await _gateway.useChannels(sound);
    } catch (e) {
      debugPrint('Couldn\'t set up the rest alert\'s channels: $e');
    }
  }

  Future<void> _applyEnd() async {
    final alert = _end.want;
    _end
      ..applied = alert
      ..known = true;
    try {
      await _gateway.cancel(endId);
      if (alert == null || !alert.endsAt.isAfter(clock.now().add(_minLead))) {
        await _disarmTone();
        return;
      }
      // Changed while cancelling: the loop goes round for the newer wish.
      if (_end.want != alert) return;
      final muted = await _armTone(alert);
      if (_end.want != alert) return;
      try {
        await _schedule(alert, exact: _exact, muted: muted);
      } on PlatformException catch (e) {
        if (!_exact) rethrow;
        // Exact alarms were turned off in system settings.
        debugPrint('Exact rest alert refused, using an inexact one: $e');
        _exact = false;
        if (_end.want != alert) return;
        await _schedule(alert, exact: false, muted: muted);
      }
    } catch (e) {
      debugPrint('Couldn\'t schedule the rest alert: $e');
    }
  }

  /// Arms [_tone] for [alert] when the sound is to play on silent and the
  /// tone can play it; true when it is armed, and the alert goes without a
  /// sound of its own.
  Future<bool> _armTone(RestEndAlert alert) async {
    final tone = _tone;
    final s = _sound;
    if (tone == null || !s.onSilent || s.sound.iosFile == null) {
      await _disarmTone();
      return false;
    }
    _toneArmed = await tone.arm(endsAt: alert.endsAt, sound: s.sound, vibrate: s.vibrate);
    return _toneArmed;
  }

  Future<void> _disarmTone() async {
    if (!_toneArmed) return;
    _toneArmed = false;
    await _tone?.disarm();
  }

  Future<void> _schedule(RestEndAlert alert, {required bool exact, bool muted = false}) => _gateway.schedule(
        id: endId,
        at: alert.endsAt,
        title: alert.title,
        body: alert.body,
        exact: exact,
        inApp: alert.inApp,
        sound: _sound,
        payload: alert.target?.encode(),
        completeAction: alert.canComplete && alert.target != null,
        muted: muted,
      );

  Future<void> _applyOngoing() async {
    final ongoing = _ongoing.want;
    _ongoing
      ..applied = ongoing
      ..known = true;
    try {
      if (ongoing == null) {
        await _gateway.cancel(ongoingId);
        return;
      }
      final clockStart = ongoing.clockStart;
      if (clockStart != null) {
        await _gateway.showOngoing(
          id: ongoingId,
          endsAt: clockStart,
          title: ongoing.title,
          body: ongoing.body,
          timeout: workoutFor,
          payload: ongoing.target?.encode(),
          actions: ongoing.actions,
          countsUp: true,
          chronometer: !ongoing.paused,
        );
        return;
      }
      final endsAt = ongoing.endsAt;
      if (endsAt == null) {
        await _gateway.showNote(id: ongoingId, title: ongoing.title, body: ongoing.body, timeout: noteFor);
        return;
      }
      // Gone by itself once the overtime is over, if nothing takes it
      // down: from the rest's end, however late in it this is posted again.
      final timeout = endsAt.add(RestLimits.overtimeCap).difference(clock.now());
      if (timeout <= Duration.zero) {
        await _gateway.cancel(ongoingId);
        return;
      }
      await _gateway.showOngoing(
        id: ongoingId,
        endsAt: endsAt,
        title: ongoing.title,
        body: ongoing.body,
        timeout: timeout,
        payload: ongoing.target?.encode(),
        actions: ongoing.actions,
        countsUp: ongoing.overtime,
      );
    } catch (e) {
      debugPrint('Couldn\'t show the rest countdown: $e');
    }
  }

  @override
  Future<RestPermissionStatus> refreshPermissions() async {
    if (!_ready) return RestPermissionStatus.unknown;
    bool? notifications;
    bool? exact;
    bool? exactSwitch;
    try {
      notifications = await _gateway.notificationsEnabled();
    } catch (e) {
      debugPrint('Couldn\'t check notification permission: $e');
    }
    if (_gateway.isAndroid) {
      try {
        exact = await _gateway.canScheduleExact();
      } catch (e) {
        debugPrint('Couldn\'t check exact alarms: $e');
      }
      try {
        exactSwitch = await _gateway.hasExactAlarmSwitch();
      } catch (e) {
        // Then as if it had one: the plugin's answer stands.
        debugPrint('Couldn\'t read the Android version: $e');
      }
    }
    final nowExact = exact ?? !_gateway.isAndroid;
    if (nowExact && !_exact) {
      // Allowed since the alert was posted: post it again, on time.
      _end.known = false;
    }
    _exact = nowExact;
    _kick();
    // Below Android 12 exact alarms can't be turned off: nothing to say
    // about them, and no "Exact timing" to offer (roadmap §3.12 row 6).
    return RestPermissionStatus(notifications: notifications, exact: exactSwitch == false ? null : exact);
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (!_ready) return false;
    try {
      final granted = await _gateway.requestPermission();
      await refreshPermissions();
      return granted;
    } catch (e) {
      debugPrint('Couldn\'t ask for notification permission: $e');
      return false;
    }
  }

  @override
  Future<bool> requestExactAlarms() async {
    if (!_ready) return false;
    if (!_gateway.isAndroid) return true;
    try {
      await _gateway.requestExactAlarms();
      return (await refreshPermissions()).exact ?? false;
    } catch (e) {
      debugPrint('Couldn\'t ask for exact alarms: $e');
      return false;
    }
  }

  @override
  Future<bool> openNotificationSettings() async {
    if (!_ready) return false;
    try {
      return await _gateway.openNotificationSettings();
    } catch (e) {
      debugPrint('Couldn\'t open the notification settings: $e');
      return false;
    }
  }

  @override
  Future<bool> wasLate(DateTime endsAt) async {
    if (!_ready || clock.now().isBefore(endsAt.add(lateAfter))) return false;
    try {
      return (await _gateway.pendingIds()).contains(endId);
    } catch (e) {
      debugPrint('Couldn\'t check the rest alert: $e');
      return false;
    }
  }
}
