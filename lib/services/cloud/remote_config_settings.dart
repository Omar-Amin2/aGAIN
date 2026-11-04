import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

/// The one fetch setting of the app's Remote Config, used by the update check
/// and the Coach switch alike. `FirebaseRemoteConfig.instance` is shared and
/// its throttle is measured from whichever fetched last, so two callers with
/// different intervals would let the longer one hold the other back (a phone
/// that fetched for the update check would not see `coach_enabled` for an hour).
///
/// Five minutes in a release build keeps a switch flipped in the console
/// visible within minutes without hammering the 12-an-hour server limit; debug
/// and profile builds fetch every time.
class RemoteConfigFetch {
  const RemoteConfigFetch._();

  static const releaseInterval = Duration(minutes: 5);

  /// The interval for a build; [release] is `kReleaseMode`.
  static Duration interval({required bool release}) => release ? releaseInterval : Duration.zero;

  static RemoteConfigSettings settings() => RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        minimumFetchInterval: interval(release: kReleaseMode),
      );
}
