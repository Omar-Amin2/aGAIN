// A phone restored from another phone's Android Auto Backup gets that
// phone's preferences file; the install marker makes it forget the keys
// that belong to an install (the notification prompt having been shown,
// "Exact timing" offered, a late rest alert found).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/services/rest_permission_flow.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/sync_controller.dart';

import '../support/harness.dart' show FakeRestAlerts;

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
    await settings.rest.markPermissionAsked();

    // The next launches.
    expect(await InstallMarker.resetIfNewInstall(first, dir), isFalse);
    expect(SettingsController(first).restPermissionAsked, isTrue);
  });

  test("the rest flow's flags belong to the install; the rest under way stays with its workout",
      () async {
    final restored = await prefs({
      RestStore.permissionAskedKey: true,
      RestStore.exactAskedKey: true,
      RestStore.lateAlertSeenKey: true,
      RestStore.permissionDeclinedKey: true,
      RestStore.blockedAlertSeenKey: true,
      RestStore.activeKey: '{}',
      RestStore.sessionPlanKey('open'): '{}',
      // P7: taps the other phone's lock screen kept, and the generation.
      RestStore.actionQueueKey: ['{}'],
      RestStore.generationKey: 9,
      'settings.restTimersEnabled': false,
      'settings.restLockScreen': false,
      'settings.keepScreenAwake': false,
      'settings.compactRestBar': true,
      'settings.restSound': 'chime',
      'settings.restVibrate': false,
      // P5a's (main into p7): the lifter's, so a restored phone keeps them.
      'training.level': 'beginner',
      'training.onboardedAt': 1,
      'training.daysPerWeek': 4,
      'training.flag.restControls': true,
      // P5b's (main into p5b): the answer to "Want weight suggestions on
      // your own routines?" and the level-up card's promise (2 a level).
      'training.suggestOwnRoutines': true,
      'training.suggestOwnRoutinesAsked': true,
      'training.levelUp.count.beginner': 2,
      'training.levelUp.snoozedUntil': 5,
    });
    expect(await InstallMarker.resetIfNewInstall(restored, dir), isTrue);
    final store = RestStore(restored);
    expect((store.permissionAsked, store.exactAsked, store.lateAlertSeen, store.permissionDeclined),
        (false, false, false, false));
    expect(store.blockedAlertSeen, isFalse);
    expect(restored.containsKey(RestStore.activeKey), isTrue,
        reason: 'restColdStart and the timer read it as after any relaunch');
    expect(restored.containsKey(RestStore.sessionPlanKey('open')), isTrue);
    expect(restored.containsKey(RestStore.actionQueueKey), isFalse,
        reason: "taps on the other phone's lock screen are that phone's");
    expect(store.restGeneration, 9, reason: 'it only grows, so an old button never matches a new rest');
    final settings = SettingsController(restored);
    expect((settings.restTimersEnabled, settings.restLockScreen, settings.keepScreenAwake), (false, false, false),
        reason: "the lifter's choices travel");
    expect(settings.compactRestBar, isTrue);
    expect(settings.restAlertSound, const RestAlertSound(RestSound.chime, vibrate: false));
    expect([for (final k in ['training.level', 'training.onboardedAt', 'training.daysPerWeek']) restored.get(k)],
        ['beginner', 1, 4],
        reason: 'the level and onboarding are the lifter\'s: no second onboarding');
    expect(restored.getBool('training.flag.restControls'), isTrue);
    expect(
        [for (final k in ['training.suggestOwnRoutines', 'training.suggestOwnRoutinesAsked', 'training.levelUp.count.beginner', 'training.levelUp.snoozedUntil']) restored.get(k)],
        [true, true, 2, 5],
        reason: 'asked once and at most 2 cards a level, on the new phone too');
  });

  test("the one backed-up phone's memory belongs to the install; what the merge left twice doesn't", () async {
    final restored = await prefs({
      SyncController.kBackedUpFor: 'uid-1',
      SyncController.kBackupAskedFor: 'uid-1',
      SyncController.kBackupMovedSeen: 'uid-1|install-B|5',
      SyncController.kDuplicatesOffered: true,
    });
    expect(await InstallMarker.resetIfNewInstall(restored, dir), isTrue);
    expect(
        [for (final k in [SyncController.kBackedUpFor, SyncController.kBackupAskedFor, SyncController.kBackupMovedSeen])
          restored.containsKey(k)],
        [false, false, false],
        reason: 'a restored phone never backed up nor was asked: it is asked, not told the backup moved');
    expect(restored.getBool(SyncController.kDuplicatesOffered), isTrue, reason: 'about the database, which came too');
  });

  test('the notification prompt is asked at most once per install', () async {
    final phone = await prefs({});
    final alerts = FakeRestAlerts();
    RestPermissionFlow flow() =>
        RestPermissionFlow(store: RestStore(phone), alerts: alerts, alertsEnabled: () => true);

    expect(await InstallMarker.resetIfNewInstall(phone, dir), isTrue, reason: 'first launch');
    expect(await flow().run(), RestPermissionOutcome.granted);
    // Later launches of the same install: the marker is there.
    for (var launch = 0; launch < 2; launch++) {
      expect(await InstallMarker.resetIfNewInstall(phone, dir), isFalse);
      expect(await flow().run(), RestPermissionOutcome.alreadyAsked);
    }
    expect(alerts.permissionRequests, 1);

    // Auto Backup to a new phone: its own install, so its own prompt.
    final newPhone = Directory.systemTemp.createTempSync('wt_marker_new');
    addTearDown(() => newPhone.deleteSync(recursive: true));
    expect(await InstallMarker.resetIfNewInstall(phone, newPhone), isTrue);
    expect(await flow().run(), RestPermissionOutcome.granted);
    expect(alerts.permissionRequests, 2);
  });
}
