import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/l10n.dart';

/// The sound at the end of a rest (Settings › Sounds & alerts › Sound, hevy-reference
/// H22). It plays only through the alert's notification channel (Android) or
/// the notification itself (iOS), never through an audio session the app
/// holds open: a phone's hearing-aid or headphone routing treats it as a
/// notification, as the lifter has set it up.
///
/// The five tones are synthesised by `tool/sounds/rest_sounds.py` (public
/// domain, CC0): `res/raw/rest_<id>.ogg` on Android, `Sounds/rest_<id>.caf`
/// in the iOS bundle. [version] is part of the Android channel ids
/// ([RestChannels]): bump it whenever a file changes, since a channel's sound
/// is fixed once the channel exists.
enum RestSound {
  /// The phone's own notification sound.
  phone('phone', 'Phone\'s default', 'The sound your phone uses for notifications'),
  bell('bell', 'Bell', 'One strike of a bright hand bell', version: 1),
  roundBell('round_bell', 'Round bell', 'A boxing ring\'s bell, twice', version: 1),
  chime('chime', 'Chime', 'Two soft notes going up', version: 1),
  countdown('countdown', 'Countdown', 'Beep, beep, then a long beep', version: 1),
  plates('plates', 'Plates', 'Two iron plates knocking together', version: 1),

  /// No sound: the alert still shows (and buzzes, if vibration is on).
  none('none', 'No sound', 'Silent: the alert only shows');

  const RestSound(this.id, this._label, this._detail, {this.version = 1});

  /// Stored in `settings.restSound`, and the files' names (`rest_<id>`).
  final String id;
  final String _label;
  String get label => tr(_label);
  final String _detail;
  String get detail => tr(_detail);

  /// The sound file's version, in the Android channel ids.
  final int version;

  static const fallback = RestSound.phone;

  static RestSound byId(String? id) => values.where((s) => s.id == id).firstOrNull ?? fallback;

  /// The bundled file's base name, or null for [phone] and [none].
  String? get fileName => switch (this) { phone || none => null, _ => 'rest_$id' };

  bool get plays => this != none;

  /// The iOS bundle file (`ios/Runner/Sounds`, copied to the bundle's root).
  String? get iosFile => fileName == null ? null : '$fileName.caf';

  /// Android's raw resource name (`res/raw/<name>.ogg`).
  String? get androidResource => fileName;

  /// The files [RestSound]s play, for the build checks.
  static Iterable<RestSound> get bundled => values.where((s) => s.fileName != null);
}

/// What the end of a rest sounds and feels like: a [RestSound], and whether
/// the phone vibrates with it (`settings.restVibrate`).
@immutable
class RestAlertSound {
  const RestAlertSound(this.sound, {this.vibrate = true, this.onSilent = true});

  static const fallback = RestAlertSound(RestSound.fallback);

  /// Where `SettingsController` keeps the choice; [read] is for code that
  /// has only the preferences (the background isolate).
  static const soundKey = 'settings.restSound';
  static const vibrateKey = 'settings.restVibrate';
  static const onSilentKey = 'settings.restOnSilent';

  static RestAlertSound read(SharedPreferences prefs) => RestAlertSound(
        RestSound.byId(prefs.getString(soundKey)),
        vibrate: prefs.getBool(vibrateKey) ?? true,
        onSilent: prefs.getBool(onSilentKey) ?? true,
      );

  final RestSound sound;

  /// Android: the heads-up channel vibrates. In the app the rest timer's
  /// own pulses follow it; iOS vibrates as its Sounds & Haptics settings
  /// say, which no app can change.
  final bool vibrate;

  /// The sound plays with the phone on silent (`settings.restOnSilent`, on
  /// by default; owner, 18 Oct), and ducks the lifter's music rather than
  /// stopping it. Android: the channels play on the alarm stream, which
  /// silent and vibrate modes don't mute. iOS: the app plays the bundled
  /// tone itself ([RestTone]); the phone's own sound can't, and stays a
  /// notification's.
  final bool onSilent;

  @override
  bool operator ==(Object other) =>
      other is RestAlertSound && other.sound == sound && other.vibrate == vibrate && other.onSilent == onSilent;

  @override
  int get hashCode => Object.hash(sound, vibrate, onSilent);

  @override
  String toString() =>
      'RestAlertSound(${sound.id}${vibrate ? ', vibrate' : ''}${onSilent ? ', on silent' : ''})';
}

/// The Android notification channels of the end-of-rest alert, one pair per
/// [RestAlertSound] (roadmap §3.11's channel table, with sound choice).
///
/// A channel's sound, vibration and importance can't change once it exists
/// (and a deleted channel comes back with its old settings if its id is
/// used again), so each choice has channels of its own, and the ids carry
/// [version] and the sound's own [RestSound.version]. Only the chosen pair
/// is kept: [isOurs] finds the rest, P4's `rest_timer` and
/// `rest_timer_inapp` included, for the service to delete.
///
/// - The heads-up channel (app away): high importance, the alarm category,
///   on the lock screen; it vibrates when [RestAlertSound.vibrate] is on.
/// - The in-app channel (app in front): default importance, so no heads-up
///   over the workout; never vibrates, since the app buzzes by itself.
/// - With [RestAlertSound.onSilent] both play on the alarm stream
///   (`USAGE_ALARM`), which silent and vibrate modes don't mute; its ids end
///   in `_alarm`. A sound that doesn't loop only ducks other audio while it
///   plays, so the lifter's music carries on.
/// - The lock screen's workout (1115) has its own quiet channel,
///   `PluginNotificationsGateway.ongoingChannel`.
class RestChannels {
  RestChannels._();

  /// The channels' own version: bump it if anything but the sound changes
  /// (importance, usage), so every pair is made anew.
  static const version = 2;

  /// P4's channels, from before sound choice.
  static const legacyIds = {'rest_timer', 'rest_timer_inapp'};

  static const _alarmPrefix = 'rest_end_';
  static const _inAppPrefix = 'rest_inapp_';

  static String _sound(RestSound s) => '${s.id}${s.version}';

  static String _usage(bool onSilent) => onSilent ? '_alarm' : '';

  /// `rest_end_v2_bell1_buzz_alarm`: the channels' [version], the sound and
  /// its own version, whether it vibrates, and whether it plays on silent.
  static String alarmId(RestAlertSound s) =>
      '${_alarmPrefix}v${version}_${_sound(s.sound)}_${s.vibrate ? 'buzz' : 'still'}${_usage(s.onSilent)}';

  /// `rest_inapp_v2_bell1_alarm`.
  static String inAppId(RestSound s, {bool onSilent = true}) =>
      '${_inAppPrefix}v${version}_${_sound(s)}${_usage(onSilent)}';

  static AudioAttributesUsage _audioUsage(bool onSilent) =>
      onSilent ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification;

  /// The alert with the app away: heads-up and on the lock screen.
  static AndroidNotificationChannel alarm(RestAlertSound s) => AndroidNotificationChannel(
        alarmId(s),
        tr('Rest timer'),
        description: tr('Tells you when rest between sets is over. Sound: {0}.', [s.sound.label]),
        importance: Importance.high,
        playSound: s.sound.plays,
        sound: _resource(s.sound),
        enableVibration: s.vibrate,
        audioAttributesUsage: _audioUsage(s.onSilent),
      );

  /// The alert with the app in front: the sound only.
  static AndroidNotificationChannel inApp(RestSound s, {bool onSilent = true}) => AndroidNotificationChannel(
        inAppId(s, onSilent: onSilent),
        tr('Rest timer (in the app)'),
        description: tr('The sound when rest is over while the app is open. Sound: {0}.', [s.label]),
        playSound: s.plays,
        sound: _resource(s),
        enableVibration: false,
        audioAttributesUsage: _audioUsage(onSilent),
      );

  static AndroidNotificationSound? _resource(RestSound s) {
    final name = s.androidResource;
    return name == null ? null : RawResourceAndroidNotificationSound(name);
  }

  /// The pair [s] posts on.
  static List<AndroidNotificationChannel> forSound(RestAlertSound s) =>
      [alarm(s), inApp(s.sound, onSilent: s.onSilent)];

  /// Whether channel [id] is one of the end alert's, of any choice or
  /// version (the countdown's isn't).
  static bool isOurs(String id) =>
      legacyIds.contains(id) || id.startsWith(_alarmPrefix) || id.startsWith(_inAppPrefix);

  /// Every channel a choice can have, for the build checks.
  static Iterable<AndroidNotificationChannel> get all sync* {
    for (final sound in RestSound.values) {
      for (final onSilent in const [true, false]) {
        for (final vibrate in const [true, false]) {
          yield alarm(RestAlertSound(sound, vibrate: vibrate, onSilent: onSilent));
        }
        yield inApp(sound, onSilent: onSilent);
      }
    }
  }
}
