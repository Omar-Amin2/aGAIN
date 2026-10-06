import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps folders out of the phone's own backups, so they match what the
/// app's backup file carries (logging.md §12.5): the lifter's data goes,
/// caches and copies don't.
///
/// - **Android** needs nothing here: `res/xml/data_extraction_rules.xml`
///   (API 31+) and `res/xml/backup_rules.xml` (API 30 and below) list what
///   Auto Backup and device transfer copy: the database, the preferences
///   and the machine photos. The demo image cache, safety copies and the
///   cloud merge's install id (in `no_backup`) stay behind.
/// - **iOS** backs up Documents and Library except `Caches`. The demo
///   image cache (downloadable again; Apple's storage guidelines keep
///   such files out of iCloud) and the safety copies (a copy of what is
///   backed up already) are marked excluded by `AppDelegate.swift`. The
///   install id is in `Library/Caches`, which is never backed up.
abstract class BackupExclusion {
  /// Marks [dir] (created if missing) and everything in it as left out.
  Future<void> exclude(Directory dir);
}

/// The platform's: a method channel on iOS, nothing elsewhere.
class PlatformBackupExclusion implements BackupExclusion {
  /// [ios] stands in for the platform check (tests).
  const PlatformBackupExclusion({bool? ios}) : _ios = ios;

  final bool? _ios;

  static const channel = MethodChannel('workout_tracker/backup_exclusion');

  /// What the app keeps out: the demo image cache and the folder of safety
  /// and weekly copies.
  static List<Directory> appFolders({required Directory demos, required Directory copies}) =>
      [demos, copies];

  /// Excludes each of [dirs]; a failure is logged, never thrown.
  Future<void> excludeAll(Iterable<Directory> dirs) async {
    for (final d in dirs) {
      await exclude(d);
    }
  }

  @override
  Future<void> exclude(Directory dir) async {
    if (!(_ios ?? (!kIsWeb && Platform.isIOS))) return;
    try {
      await dir.create(recursive: true);
      await channel.invokeMethod<void>('exclude', dir.path);
    } catch (e) {
      // The folder is only backed up by the phone as well.
      debugPrint('Backup exclusion for ${dir.path} failed: $e');
    }
  }
}
