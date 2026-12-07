// The app's identity outside Flutter: launcher icons on both platforms, the
// rest alert's status-bar icon, and the package description. These files are
// generated or hand-written outside Dart, so nothing else would notice them
// going missing or wrong.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/config/sign_in_config.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

const _res = 'android/app/src/main/res';
const _appIcon = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';

/// A PNG's width, height and colour type (2 = RGB, 6 = RGBA) from its
/// header.
(int, int, int) _png(String path) {
  final bytes = File(path).readAsBytesSync();
  expect(bytes.sublist(1, 4), 'PNG'.codeUnits, reason: '$path is a PNG');
  final header = ByteData.sublistView(bytes, 16, 26);
  return (header.getUint32(0), header.getUint32(4), bytes[25]);
}

void main() {
  test('the pubspec says what the app is', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('A new Flutter project')));
    expect(RegExp(r'^description: ".*strength training.*"$', multiLine: true).hasMatch(pubspec),
        isTrue);
  });

  test("AppInfo.version is the pubspec's version (sync reports it in its health documents)", () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(pubspec)!.group(1);
    expect(AppInfo.version, version, reason: 'bump AppInfo.version with the pubspec');
  });

  test('the app name is written once, in AppInfo (a rename is one line)', () {
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.replaceAll(r'\', '/').endsWith('config/app_info.dart')) continue;
      // Code only (comments may name the app), with adjacent string
      // literals joined, so a name split across two lines is found too.
      final code = f
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n')
          .replaceAll(RegExp(r"'\s*\n\s*'"), '');
      if (code.contains(AppInfo.name)) found.add(f.path);
    }
    expect(found, isEmpty, reason: 'use AppInfo.name');
  });

  test('the old name is gone from the app, however it is split (renamed AGAIN, 12 Oct)', () {
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final code = f.readAsStringSync().replaceAll(RegExp(r"'\s*\n\s*'"), '').replaceAll(r'\n', ' ');
      if (RegExp(r'Workout\s+Tracker').hasMatch(code)) found.add(f.path);
    }
    expect(found, isEmpty, reason: 'use AppInfo.name');
  });

  test('iOS says the app uses only exempt encryption, so uploads skip the export question', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, matches(RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>')));
  });

  test('the App Store upload checks pass: Health purpose strings, and the extension has a display name', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<key>NSHealthShareUsageDescription</key>'));
    expect(plist, contains('<key>NSHealthUpdateUsageDescription</key>'));
    expect(File('ios/RestTimerLive/Info.plist').readAsStringSync(), contains('<key>CFBundleDisplayName</key>'));
  });

  test('iOS offers Sign in with Apple next to Google (guideline 4.8)', () {
    expect(File('ios/Runner/Runner.entitlements').readAsStringSync(), contains('com.apple.developer.applesignin'));
    expect(SignInConfig.appleEnabled, isTrue);
  });

  test('the App Store export uploads straight to App Store Connect, signed by the team', () {
    final plist = File('ios/ExportOptions.plist').readAsStringSync();
    expect(plist, matches(RegExp(r'<key>method</key>\s*<string>app-store-connect</string>')));
    expect(plist, matches(RegExp(r'<key>destination</key>\s*<string>upload</string>')));
    expect(plist, contains('7CSS4WLJ7Y'));
  });

  test('Android applies the Crashlytics Gradle plugin, so release crashes are symbolicated', () {
    expect(File('android/app/build.gradle.kts').readAsStringSync(), contains('id("com.google.firebase.crashlytics")'));
    expect(File('android/settings.gradle.kts').readAsStringSync(), contains('id("com.google.firebase.crashlytics")'));
  });

  test('the icon art is 1024 px, and the opaque one has no alpha', () {
    // Made from Omar's artwork by tool/art/app_icon_neon.py (14 Oct).
    expect(File('assets/icon/source/again_neon.png').existsSync(), isTrue);
    expect(_png('assets/icon/app_icon.png'), (1024, 1024, 2));
    expect(_png('assets/icon/app_icon_background.png'), (1024, 1024, 2));
    expect(_png('assets/icon/play_icon_512.png'), (512, 512, 2), reason: 'the Play listing wants 512 px');
    for (final name in ['app_icon_foreground', 'app_icon_monochrome', 'app_icon_ios_dark']) {
      final (w, h, type) = _png('assets/icon/$name.png');
      expect((w, h), (1024, 1024), reason: name);
      expect(type, 6, reason: '$name sits on transparent');
    }
  });

  test('Android has adaptive and themed launcher icons', () {
    final adaptive = File('$_res/mipmap-anydpi-v26/ic_launcher.xml').readAsStringSync();
    expect(adaptive, contains('@drawable/ic_launcher_foreground'));
    expect(adaptive, contains('<monochrome>'), reason: 'Android 13 themed icons');
    expect(adaptive, contains('@drawable/ic_launcher_background'), reason: 'the streaks, an image');
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(File('$_res/mipmap-$density/ic_launcher.png').existsSync(), isTrue, reason: density);
      expect(File('$_res/drawable-$density/ic_launcher_foreground.png').existsSync(), isTrue);
      expect(File('$_res/drawable-$density/ic_launcher_background.png').existsSync(), isTrue);
    }
  });

  test('iOS has the full icon set, the store icon opaque, plus dark and tinted', () {
    expect(_png('$_appIcon/Icon-App-1024x1024@1x.png'), (1024, 1024, 2),
        reason: 'App Store Connect rejects an icon with alpha');
    expect(File('$_appIcon/Icon-App-Dark-1024x1024@1x.png').existsSync(), isTrue);
    expect(File('$_appIcon/Icon-App-Tinted-1024x1024@1x.png').existsSync(), isTrue);
    expect(File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
        isNot(contains('GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = AppIcon')),
        reason: 'flutter_launcher_icons rewrites that setting; it must stay YES');
  });

  test('the rest alert shows a white status-bar icon that release builds keep', () {
    expect(PluginNotificationsGateway.androidSmallIcon, '@drawable/ic_stat_rest');
    final icon = File('$_res/drawable/ic_stat_rest.xml').readAsStringSync();
    expect(icon, contains('<vector'));
    final colours = {
      for (final m in RegExp(r'android:(?:fill|stroke)Color="([^"]+)"').allMatches(icon)) m[1],
    };
    expect(colours, {'#FFFFFFFF'}, reason: 'Android draws small icons as a white silhouette');
    expect(File('$_res/raw/keep.xml').readAsStringSync(), contains('@drawable/ic_stat_rest'));
  });
}
