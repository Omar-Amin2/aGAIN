import 'dart:io';

import 'package:clock/clock.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/rest_store.dart';
import '../state/sync_controller.dart';

/// Tells this install apart from one the phone restored from another
/// phone's backup, for the preferences that describe the install rather
/// than the lifter.
///
/// Android Auto Backup and device transfer copy the whole preferences file
/// (`res/xml/data_extraction_rules.xml` can include a file, not keys), so
/// [deviceLocalKeys] would come back on a new phone: with
/// `rest.permissionAsked` restored, the new phone would never show its
/// notification prompt and rest alerts could stay off; with
/// `rest.exactAsked`, never offer "Exact timing"; with `rest.lateAlertSeen`,
/// never explain a late alert of its own; with `rest.permissionDeclined`,
/// never show the workout's permission card; with `rest.blockedAlertSeen`,
/// never say its own alerts are blocked; with `rest.actionQueue`,
/// replay taps made on the other phone's lock screen; with
/// `sync.backedUpFor`, `sync.backupAskedFor` and `sync.backupMovedSeen`,
/// take itself for a phone the backup moved away from and never be asked
/// whether to back up. The marker file lives where no
/// backup reaches, so a restored install has none: it forgets those keys
/// once and writes the marker. (The `.wtbackup` file leaves them out by
/// `PreferencePolicy`.)
class InstallMarker {
  InstallMarker._();

  /// Keys that belong to this install: what the rest permission flow has
  /// offered or found on this phone, the taps its lock screen kept for the
  /// app ([RestStore]), and what the one backed-up phone's flow knows of it
  /// ([SyncController]: it backed up, was asked, was told the backup
  /// moved). They never travel in a `.wtbackup` either
  /// (`PreferencePolicy`). The rest under way (`rest.active`) and a
  /// workout's rest edits (`rest.sessionPlan.<id>`) belong to a workout,
  /// which Auto Backup brings along; launch's `restColdStart` and the
  /// timer's `restore` deal with them as after any relaunch (a rest whose
  /// time is long past is cleared). The rest generation
  /// (`rest.generation`) stays: it only ever grows, so keeping it can't
  /// make an old notification's button match a new rest, and forgetting it
  /// could (iOS keeps delivered alerts).
  static const deviceLocalKeys = {
    RestStore.permissionAskedKey,
    RestStore.exactAskedKey,
    RestStore.lateAlertSeenKey,
    RestStore.permissionDeclinedKey,
    RestStore.blockedAlertSeenKey,
    RestStore.actionQueueKey,
    SyncController.kBackedUpFor,
    SyncController.kBackupAskedFor,
    SyncController.kBackupMovedSeen,
  };

  static const fileName = 'install_marker';

  /// Where no backup reaches: Android's `files/` (outside Auto Backup's
  /// include list) and iOS's `Library/Caches` (never backed up; if iOS
  /// empties it, the prompt is only asked for again, and iOS shows its
  /// system prompt once per install anyway).
  static Future<Directory> directory() async =>
      Platform.isIOS ? getApplicationCacheDirectory() : getApplicationSupportDirectory();

  /// Forgets [deviceLocalKeys] when [dir] has no marker yet (a new
  /// install, or one restored from another phone), then writes it.
  /// Returns whether it did.
  static Future<bool> resetIfNewInstall(SharedPreferences prefs, Directory dir) async {
    final marker = File(p.join(dir.path, fileName));
    if (await marker.exists()) return false;
    for (final key in deviceLocalKeys) {
      await prefs.remove(key);
    }
    await dir.create(recursive: true);
    await marker.writeAsString(clock.now().toIso8601String(), flush: true);
    return true;
  }
}
