import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The native setup the lock-screen buttons and a Play release depend on
/// (roadmap P7), which no Dart test runs: read from the files, so a merge
/// or a Flutter upgrade that drops a line fails here rather than on a phone.
void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();

  /// The receivers inside `<application>`, by name.
  Map<String, String> receivers() {
    final application = manifest.substring(manifest.indexOf('<application'), manifest.indexOf('</application>'));
    return {
      for (final m in RegExp(r'<receiver\b([^>]*)/?>', dotAll: true).allMatches(application))
        RegExp(r'android:name="([^"]+)"').firstMatch(m.group(1)!)!.group(1)!: m.group(1)!,
    };
  }

  group('the manifest', () {
    test("declares the plugin's action receiver, not exported, beside the alarm's", () {
      final r = receivers();
      const action = 'com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver';
      expect(r.keys, containsAll([action, 'com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver']));
      expect(r[action], contains('android:exported="false"'), reason: 'only the system may send it the taps');
    });

    test("declares the plugin's boot receiver, so a rest's alarm is set again after a reboot or an update", () {
      // Since flutter_local_notifications 16 the app declares it (the plugin's
      // own manifest has only VIBRATE and POST_NOTIFICATIONS).
      expect(manifest, contains('<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>'));
      const boot = 'com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver';
      expect(receivers()[boot], contains('android:exported="false"'));
      final from = manifest.indexOf(boot);
      final declared = manifest.substring(from, manifest.indexOf('</receiver>', from));
      for (final action in [
        'android.intent.action.BOOT_COMPLETED',
        'android.intent.action.MY_PACKAGE_REPLACED',
        'android.intent.action.QUICKBOOT_POWERON',
      ]) {
        expect(declared, contains('<action android:name="$action"/>'), reason: action);
      }
    });

    test('keeps SCHEDULE_EXACT_ALARM and never asks for USE_EXACT_ALARM (Play policy)', () {
      expect(manifest, contains('android.permission.SCHEDULE_EXACT_ALARM'));
      expect(manifest, isNot(contains('android.permission.USE_EXACT_ALARM')));
    });
  });

  group('the release build', () {
    test('targets API 36, pinned', () {
      expect(RegExp(r'^\s*targetSdk = 36\s*$', multiLine: true).hasMatch(gradle), isTrue);
      expect(gradle, isNot(contains('targetSdk = flutter.targetSdkVersion')));
    });

    test('signs with the upload key from key.properties, else the debug key with a warning', () {
      expect(gradle, contains('rootProject.file("key.properties")'));
      for (final key in ['storeFile', 'storePassword', 'keyAlias', 'keyPassword']) {
        expect(gradle, contains('keystoreProperties.getProperty("$key")'), reason: key);
      }
      expect(gradle, contains('signingConfigs.getByName(if (hasUploadKey) "release" else "debug")'));
      expect(gradle, contains('logger.warn('));
      // No secret in the build file itself.
      expect(RegExp(r'(store|key)Password\s*=\s*"').hasMatch(gradle), isFalse);
    });

    test('the key never reaches git; the example says what to fill in', () {
      final ignored = File('android/.gitignore').readAsStringSync();
      expect(ignored, contains('key.properties'));
      expect(ignored, contains('**/*.jks'));
      final example = File('android/key.properties.example').readAsStringSync();
      for (final key in ['storeFile=', 'storePassword=', 'keyAlias=', 'keyPassword=']) {
        expect(example, contains(key));
      }
      expect(File('android/key.properties').existsSync() && _tracked('android/key.properties'), isFalse);
    });

    test("R8 keeps the notification plugin's stored models and receivers", () {
      final rules = File('android/app/proguard-rules.pro').readAsStringSync();
      expect(rules, contains('-keep class com.dexterous.flutterlocalnotifications.models.** { *; }'));
      expect(rules, contains('com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver'));
      final keep = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
      expect(keep, contains('@drawable/ic_stat_rest'));
    });
  });

  test("iOS: the plugin's headless engine for Complete set gets the app's plugins", () {
    final delegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(delegate, contains('import flutter_local_notifications'));
    expect(delegate, contains('FlutterLocalNotificationsPlugin.setPluginRegistrantCallback'));
    expect(delegate.indexOf('setPluginRegistrantCallback'), lessThan(delegate.indexOf('flutterEngine.run()')),
        reason: 'set before the engine runs, so a launch for a tap finds it');
  });
}

/// Whether git tracks [path] (a key committed by mistake).
bool _tracked(String path) {
  try {
    final r = Process.runSync('git', ['ls-files', '--error-unmatch', path]);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}
