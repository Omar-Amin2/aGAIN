import 'package:flutter/foundation.dart';

/// Which platform's conventions the UI follows: a `CupertinoNavigationBar`
/// or an `AppBar`, a header `+` or a floating button, Cupertino or Material
/// icons.
///
/// It reads [defaultTargetPlatform] rather than `dart:io`'s
/// `Platform.isIOS`: the answer is the same on a phone, but a widget test
/// can change it (`debugDefaultTargetPlatformOverride`, or [debugIsIOS] for
/// the platform-specific screens alone), and the theme's page transitions
/// and adaptive dialogs read the same value.
abstract final class AppPlatform {
  /// Forces [isIOS] in tests; null follows the target platform.
  static bool? debugIsIOS;

  static bool get isIOS => debugIsIOS ?? defaultTargetPlatform == TargetPlatform.iOS;

  /// Android's own settings: Settings' "Exact timing" and lock-screen
  /// countdown rows, which have nothing behind them elsewhere. Never true
  /// while [isIOS] is.
  static bool get isAndroid => !isIOS && defaultTargetPlatform == TargetPlatform.android;
}
