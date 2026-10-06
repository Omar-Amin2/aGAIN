import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'sync_store.dart';

/// Keeps this install's id in a small file, in a folder that backups and
/// phone-to-phone transfers leave out (critic E9, roadmap U18). The app
/// wires [FileInstallIdStore.noBackup] into `SyncEngine`.
///
/// - **Android:** the app's `no_backup` folder (`Context.getNoBackupFilesDir()`).
///   Auto Backup and device-to-device transfer always skip it, whatever the
///   backup rules say, and "Clear cache" doesn't touch it. It sits next to
///   the `files` folder that path_provider returns.
/// - **iOS:** `Library/Caches`, which iCloud and computer backups (and so a
///   restore onto a new iPhone) never include. iOS may empty it when the
///   phone is nearly out of space. The id is then made again, and the engine
///   treats that like a restore: the upload queue is kept, and a workout in
///   progress under the old id counts as another phone's until the user
///   continues it here.
/// - **Elsewhere** (desktop runs): the app support folder.
///
/// A database restored from a backup therefore never brings its old phone's
/// id with it, and the engine gives it this install's id.
class FileInstallIdStore implements InstallIdStore {
  FileInstallIdStore(this._directory, {this.fileName = defaultFileName});

  /// The app's store, in the platform's no-backup folder.
  factory FileInstallIdStore.noBackup() => FileInstallIdStore(noBackupDirectory);

  static const defaultFileName = 'sync_install_id';

  final Future<Directory> Function() _directory;
  final String fileName;

  Future<File> _file() async => File(p.join((await _directory()).path, fileName));

  @override
  Future<String?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final id = (await file.readAsString()).trim();
      return _valid.hasMatch(id) ? id : null;
    } on FileSystemException catch (e) {
      debugPrint('Install id not readable, making a new one: $e');
      return null;
    }
  }

  @override
  Future<void> write(String id) async {
    assert(_valid.hasMatch(id), 'install ids are 1-64 letters, digits, - or _');
    final file = await _file();
    await file.parent.create(recursive: true);
    // Write, then rename over the old file, so a crash never leaves half an id.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(id, flush: true);
    await tmp.rename(file.path);
  }

  /// What the security rules accept as a `deviceId`.
  static final _valid = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
}

/// The folder [FileInstallIdStore.noBackup] uses on this platform.
Future<Directory> noBackupDirectory() => noBackupDirectoryFor(
  defaultTargetPlatform,
  support: getApplicationSupportDirectory,
  cache: getApplicationCacheDirectory,
);

/// [noBackupDirectory] with the platform folders passed in, for tests.
@visibleForTesting
Future<Directory> noBackupDirectoryFor(
  TargetPlatform platform, {
  required Future<Directory> Function() support,
  required Future<Directory> Function() cache,
}) async => switch (platform) {
  // Context.getNoBackupFilesDir() is `<data dir>/no_backup`, and
  // getFilesDir() (path_provider's support folder) is `<data dir>/files`.
  TargetPlatform.android => Directory(p.join(p.dirname((await support()).path), 'no_backup')),
  TargetPlatform.iOS => await cache(),
  _ => await support(),
};
