import 'package:flutter/foundation.dart';

/// Which sign-in methods this build offers (Settings › Back up & sync).
///
/// Google and email always. **Sign in with Apple** is iOS only and off
/// until the Apple Developer Program exists (roadmap §7 decision 8, critic
/// E25): it needs the "Sign in with Apple" capability on the Runner target,
/// which a personal team can't sign, and the Apple provider switched on in
/// Firebase (manual-steps.md). App Store guideline 4.8 asks for it next to
/// Google once the app ships there. Switch it on at build time:
/// `flutter build ipa --dart-define=APPLE_SIGN_IN=true`.
abstract final class SignInConfig {
  /// The build flag.
  static const appleEnabled = bool.fromEnvironment('APPLE_SIGN_IN');

  /// Whether the account screen shows "Continue with Apple" on [platform].
  static bool offersApple(TargetPlatform platform, {bool enabled = appleEnabled}) =>
      enabled && platform == TargetPlatform.iOS;
}
