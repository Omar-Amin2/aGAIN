// A phone restored from another phone's Android Auto Backup gets that
// phone's preferences file; the install marker makes it forget the keys
// that belong to an install (the notification prompt having been shown).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/settings_controller.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wt_marker');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  Future<SharedPreferences> prefs(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  test('a restored install asks for notifications again; the settings stay', () async {
    // What Auto Backup brings back: the old phone's whole preferences file.
    final restored = await prefs({'rest.permissionAsked': true, 'settings.unit': 'lb'});
    expect(SettingsController(restored).restPermissionAsked, isTrue);

    expect(await InstallMarker.resetIfNewInstall(restored, dir), isTrue);
    expect(SettingsController(restored).restPermissionAsked, isFalse,
        reason: 'the prompt shows on this phone too');
    expect(restored.getString('settings.unit'), 'lb', reason: 'the lifter\'s choice travels');
    expect(File(p.join(dir.path, InstallMarker.fileName)).existsSync(), isTrue);
  });

  test('on the install that wrote the marker nothing is forgotten', () async {
    final first = await prefs({});
    await InstallMarker.resetIfNewInstall(first, dir);
    final settings = SettingsController(first);
    await settings.markRestPermissionAsked();

    // The next launches.
    expect(await InstallMarker.resetIfNewInstall(first, dir), isFalse);
    expect(SettingsController(first).restPermissionAsked, isTrue);
  });
}
