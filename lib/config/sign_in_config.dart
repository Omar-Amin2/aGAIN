import 'package:flutter/foundation.dart';

/// Which sign-in methods this build offers (Settings › Back up & sync).
///
/// Google and email always. **Sign in with Apple** is iOS only, and on by
/// default since launch (13 Oct): App Store guideline 4.8 asks for it next to
/// Google. It needs the "Sign in with Apple" capability (Runner.entitlements,
/// and the App ID on the Motomart team) and the Apple provider switched on in
/// Firebase (manual-steps.md). A build signed by a personal team, which can't
/// carry the capability, turns it off: `--dart-define=APPLE_SIGN_IN=false`.
abstract final class SignInConfig {
  /// The build flag.
  static const appleEnabled = bool.fromEnvironment('APPLE_SIGN_IN', defaultValue: true);

  /// Whether the account screen shows "Continue with Apple" on [platform].
  static bool offersApple(TargetPlatform platform, {bool enabled = appleEnabled}) =>
      enabled && platform == TargetPlatform.iOS;
}
