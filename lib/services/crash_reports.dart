import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Where a crash goes: Crashlytics in the app, a fake in tests.
abstract interface class CrashRecorder {
  Future<void> setEnabled(bool enabled);
  Future<void> recordFlutterError(FlutterErrorDetails details, {required bool fatal});
  Future<void> recordError(Object error, StackTrace stack, {required bool fatal});
}

class FirebaseCrashRecorder implements CrashRecorder {
  const FirebaseCrashRecorder();

  @override
  Future<void> setEnabled(bool enabled) => FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(enabled);

  @override
  Future<void> recordFlutterError(FlutterErrorDetails details, {required bool fatal}) => fatal
      ? FirebaseCrashlytics.instance.recordFlutterFatalError(details)
      : FirebaseCrashlytics.instance.recordFlutterError(details);

  @override
  Future<void> recordError(Object error, StackTrace stack, {required bool fatal}) =>
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: fatal);
}

/// Crash reports from store builds (launch, 12 Oct). Installed once Firebase
/// has started (CloudBootstrap); errors from before then stay on the phone.
/// Debug builds send nothing. Whatever handled errors before (Flutter's
/// console dump, a test's handler) still runs.
abstract final class CrashReports {
  static Future<void> install({CrashRecorder recorder = const FirebaseCrashRecorder(), bool? enabled}) async {
    final on = enabled ?? !kDebugMode;
    await recorder.setEnabled(on);
    if (!on) return;
    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutter?.call(details);
      recorder.recordFlutterError(details, fatal: !details.silent);
    };
    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      recorder.recordError(error, stack, fatal: true);
      return previousPlatform?.call(error, stack) ?? true;
    };
  }
}
