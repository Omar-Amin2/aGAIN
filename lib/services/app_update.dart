import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cloud/cloud_bootstrap.dart';
import '../l10n/l10n.dart';

/// A version as pubspec.yaml writes it: "1.0.2", or "1.0.2+12" with the
/// build. Compared part by part; the build only counts when both have one,
/// so a minimum of "1.0.2" lets every build of 1.0.2 through.
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.parts, {this.build});

  final List<int> parts;
  final int? build;

  /// [raw] as a version, or null when it isn't one (an empty Remote Config
  /// value, a typo).
  static AppVersion? tryParse(String raw) {
    final match = RegExp(r'^\s*(\d+(?:\.\d+)*)(?:\+(\d+))?\s*$').firstMatch(raw);
    if (match == null) return null;
    return AppVersion(
      [for (final p in match.group(1)!.split('.')) int.parse(p)],
      build: match.group(2) == null ? null : int.parse(match.group(2)!),
    );
  }

  @override
  int compareTo(AppVersion other) {
    final n = parts.length > other.parts.length ? parts.length : other.parts.length;
    for (var i = 0; i < n; i++) {
      final a = i < parts.length ? parts[i] : 0;
      final b = i < other.parts.length ? other.parts[i] : 0;
      if (a != b) return a.compareTo(b);
    }
    if (build == null || other.build == null) return 0;
    return build!.compareTo(other.build!);
  }

  bool operator <(AppVersion other) => compareTo(other) < 0;

  /// "1.0.2", as the lifter reads it (the build is for the stores).
  String get name => parts.join('.');

  @override
  String toString() => build == null ? name : '$name+$build';

  @override
  bool operator ==(Object other) => other is AppVersion && compareTo(other) == 0 && build == other.build;

  @override
  int get hashCode => Object.hash(Object.hashAll(parts), build);
}

/// What the app is told about versions: the newest in the store and the
/// oldest still allowed, each null when not set. [notes] is what the modal
/// shows under its line ("What's new"), in the app's language, or empty.
class UpdateFacts {
  const UpdateFacts({this.latest, this.minimum, this.notes = ''});

  final AppVersion? latest;
  final AppVersion? minimum;
  final String notes;
}

/// Where [UpdateFacts] come from: Remote Config in the app, a fake in tests.
abstract interface class UpdateSource {
  /// Null when nothing could be read (no cloud this launch).
  Future<UpdateFacts?> fetch();
}

/// The versions from Firebase Remote Config, set by hand in the console
/// once a release is live in a store (publish-checklist.md, "The update
/// modal"):
///
/// - `ios_latest_version` / `android_latest_version`: the store's newest.
///   An older app offers it, once a week until it is installed.
/// - `ios_minimum_version` / `android_minimum_version`: the oldest that may
///   still run. An older app shows only "Update", and can't be closed.
/// - `update_notes` / `update_notes_ar`: optional, a line or two of what's
///   new (Arabic falls back to English).
///
/// All empty by default, so a new project, or one nobody has set, asks for
/// nothing. Read at most once an hour; offline, the last values read stay.
class RemoteConfigUpdateSource implements UpdateSource {
  RemoteConfigUpdateSource(this._cloud, {required this.platform});

  final CloudBootstrap _cloud;

  /// "ios" or "android": the keys' prefix.
  final String platform;

  @override
  Future<UpdateFacts?> fetch() async {
    if (!await _cloud.ready) return null;
    try {
      final config = FirebaseRemoteConfig.instance;
      await config.setConfigSettings(RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        minimumFetchInterval: const Duration(hours: 1),
      ));
      await config.setDefaults(const {
        'ios_latest_version': '',
        'ios_minimum_version': '',
        'android_latest_version': '',
        'android_minimum_version': '',
        'update_notes': '',
        'update_notes_ar': '',
      });
      try {
        await config.fetchAndActivate();
      } catch (e) {
        // Offline or throttled: the values activated last time still hold.
        debugPrint("Couldn't fetch the update versions: $e");
      }
      final arabic = L10n.locale.languageCode == 'ar' ? config.getString('update_notes_ar').trim() : '';
      return UpdateFacts(
        latest: AppVersion.tryParse(config.getString('${platform}_latest_version')),
        minimum: AppVersion.tryParse(config.getString('${platform}_minimum_version')),
        notes: arabic.isNotEmpty ? arabic : config.getString('update_notes').trim(),
      );
    } catch (e) {
      debugPrint("Couldn't read the update versions: $e");
      return null;
    }
  }
}

/// What the modal asks: an update the lifter may put off, or one they must
/// install to keep going.
enum UpdateNeed { optional, required }

class UpdateOffer {
  const UpdateOffer({required this.need, required this.version, this.notes = ''});

  final UpdateNeed need;

  /// The version offered: the store's newest when it is known, else the
  /// minimum.
  final AppVersion version;
  final String notes;
}

/// Whether to show the update modal, and remembering "Not now".
///
/// - Older than the minimum: [UpdateNeed.required], every time.
/// - Older than the store's newest: [UpdateNeed.optional], unless "Not now"
///   was said to that same version in the last [snoozeFor]. A newer one
///   asks again at once.
class AppUpdateCheck {
  AppUpdateCheck({
    required this.current,
    required UpdateSource source,
    required SharedPreferences prefs,
    DateTime Function()? clock,
  })  : _source = source,
        _prefs = prefs,
        _now = clock ?? DateTime.now;

  static const kSnoozedVersion = 'update.snoozedVersion';
  static const kSnoozedAt = 'update.snoozedAt';

  /// How long "Not now" keeps the same version from asking again.
  static const snoozeFor = Duration(days: 7);

  final AppVersion current;
  final UpdateSource _source;
  final SharedPreferences _prefs;
  final DateTime Function() _now;

  /// The offer to show now, or null. Never throws.
  Future<UpdateOffer?> check() async {
    final UpdateFacts? facts;
    try {
      facts = await _source.fetch();
    } catch (e) {
      debugPrint("Couldn't check for an update: $e");
      return null;
    }
    if (facts == null) return null;
    return decide(facts);
  }

  /// [check]'s answer for [facts].
  @visibleForTesting
  UpdateOffer? decide(UpdateFacts facts) {
    final minimum = facts.minimum;
    final latest = facts.latest;
    if (minimum != null && current < minimum) {
      // The newest, when it is at least the minimum: one update, not two.
      final target = latest != null && !(latest < minimum) ? latest : minimum;
      return UpdateOffer(need: UpdateNeed.required, version: target, notes: facts.notes);
    }
    if (latest == null || !(current < latest)) return null;
    if (_snoozed(latest)) return null;
    return UpdateOffer(need: UpdateNeed.optional, version: latest, notes: facts.notes);
  }

  bool _snoozed(AppVersion version) {
    if (_prefs.getString(kSnoozedVersion) != version.toString()) return false;
    final at = DateTime.tryParse(_prefs.getString(kSnoozedAt) ?? '');
    return at != null && _now().difference(at) < snoozeFor;
  }

  /// "Not now" on [version]: it doesn't ask again for [snoozeFor].
  Future<void> snooze(AppVersion version) async {
    await _prefs.setString(kSnoozedVersion, version.toString());
    await _prefs.setString(kSnoozedAt, _now().toIso8601String());
  }
}

/// The app's page in its store, where "Update" goes: the App Store app on
/// iOS, the Play Store app on Android, the web page if neither opens.
abstract final class AppStorePage {
  /// App Store Connect's app id and Play's package (store-setup.md).
  static const appStoreId = '6822027386';
  static const playPackage = 'com.againgym.app';

  static List<Uri> urlsFor(TargetPlatform platform) => platform == TargetPlatform.iOS
      ? [
          Uri.parse('itms-apps://apps.apple.com/app/id$appStoreId'),
          Uri.parse('https://apps.apple.com/app/id$appStoreId'),
        ]
      : [
          Uri.parse('market://details?id=$playPackage'),
          Uri.parse('https://play.google.com/store/apps/details?id=$playPackage'),
        ];

  /// Opens the first of [urlsFor] that works; false when none did.
  static Future<bool> open({Future<bool> Function(Uri)? launch}) async {
    final go = launch ?? (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
    for (final uri in urlsFor(defaultTargetPlatform)) {
      try {
        if (await go(uri)) return true;
      } catch (e) {
        debugPrint("Couldn't open $uri: $e");
      }
    }
    return false;
  }
}
