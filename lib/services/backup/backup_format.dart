import 'package:path/path.dart' as p;

import '../../config/app_info.dart';
import '../../l10n/l10n.dart';

/// The `.wtbackup` file (logging.md §12): a zip holding `manifest.json`
/// and each section's entries.
///
/// ```text
/// format                           "workout_tracker_backup", stored first
/// manifest.json                    format, versions, sections, checksums
/// database.json                    the database section (DatabaseBackupSection)
/// preferences.json                 settings (PreferencesBackupSection)
/// files/machine_photos/<name>.jpg  machine photos (DirectoryBackupSection)
/// ```
///
/// The manifest:
///
/// ```json
/// {"format": "workout_tracker_backup", "version": 1, "schema_version": 5,
///  "created_at": "2026-10-06T18:00:00.000+02:00", "created_at_ms": 1791302400000,
///  "sections": {"database": {"version": 1, "counts": {"workouts": 120}}, ...},
///  "files": {"database.json": {"sha256": "...", "size": 51234}, ...}}
/// ```
///
/// A reader refuses a file whose [version] or `schema_version` is newer
/// than its own ("update the app first"), checks every entry against the
/// manifest's SHA-256 (the zip library doesn't check its CRCs), and never
/// writes outside a section's own folder.
class BackupFormat {
  BackupFormat._();

  /// The manifest's `format`: what tells our backup from any other zip.
  static const id = 'workout_tracker_backup';

  /// The container's version: the manifest and how entries are laid out.
  /// Sections carry their own versions, and the database its schema.
  static const version = 1;

  /// The first schema with a backup format. Nothing older can exist.
  static const minSchemaVersion = 5;

  static const extension = '.wtbackup';
  static const mimeType = 'application/zip';
  static const manifestName = 'manifest.json';

  /// The first entry, holding just [id] uncompressed (as EPUB's
  /// `mimetype`): it tells a backup cut short, whose manifest (written
  /// last) is gone, from someone else's zip.
  static const markerName = 'format';

  /// Every entry's uncompressed size together: a zip that claims more is
  /// refused before anything is unpacked.
  static const maxTotalBytes = 1024 * 1024 * 1024;

  /// `workout_tracker_2026-10-06.wtbackup`.
  static String fileName(DateTime day) => 'workout_tracker_${_date(day)}$extension';

  /// `pre-restore_2026-10-06_181502.wtbackup`: the copy taken before a
  /// restore replaces this phone's data.
  static String safetyFileName(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'pre-restore_${_date(at)}_${two(at.hour)}${two(at.minute)}${two(at.second)}$extension';
  }

  /// `weekly_2026-10-06_181502.wtbackup`: the automatic weekly copy.
  static String weeklyFileName(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'weekly_${_date(at)}_${two(at.hour)}${two(at.minute)}${two(at.second)}$extension';
  }

  /// When a safety or weekly copy named by [safetyFileName] or
  /// [weeklyFileName] was made; null for any other name.
  static DateTime? timeOf(String fileName) {
    final m = RegExp(r'(\d{4})-(\d\d)-(\d\d)_(\d\d)(\d\d)(\d\d)').firstMatch(fileName);
    if (m == null) return null;
    return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!),
        int.parse(m[5]!), int.parse(m[6]!));
  }

  static String _date(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  /// Whether [name] is a safe entry name: relative, `/`-separated, no `..`
  /// or empty segments, and no backslash. A crafted backup can't make a
  /// restore write outside its folder ("zip slip").
  static bool isSafeEntryName(String name) {
    if (name.isEmpty || name.length > 255) return false;
    if (name.startsWith('/') || name.contains('\\') || name.contains('\u0000')) return false;
    final parts = name.split('/');
    if (parts.any((s) => s.isEmpty || s == '.' || s == '..')) return false;
    return p.posix.normalize(name) == name;
  }
}

/// Why a file can't be restored. [message] is for the lifter, in the app's
/// language: a getter, read on the main isolate where the screen shows it
/// (the archive is read in `Isolate.run`, where the language was never
/// set), each one literal so the catalog test sees it.
sealed class BackupException implements Exception {
  const BackupException(this.detail);

  /// What went wrong, for logs.
  final String detail;

  String get message;

  @override
  String toString() => '$runtimeType: $detail';
}

/// Not one of our backups: another app's zip, a CSV, a photo.
class NotABackupException extends BackupException {
  const NotABackupException(super.detail);

  @override
  String get message =>
      tr('This file isn\'t an {0} backup. Backups end in {1}.', [AppInfo.name, BackupFormat.extension]);
}

/// One of our backups, but cut short or changed since it was made.
class BackupDamagedException extends BackupException {
  const BackupDamagedException(super.detail);

  @override
  String get message => tr('This backup is damaged, so it can\'t be restored. Nothing on this phone was changed. Try another copy of it.');
}

/// Made by a newer version of the app than this one.
class BackupTooNewException extends BackupException {
  const BackupTooNewException(super.detail);

  @override
  String get message =>
      tr('This backup was made by a newer version of {0}. Update the app, then restore it.', [AppInfo.name]);
}

/// The backup read fine, but its data didn't fit this phone's database
/// (a broken link between rows, a value out of range). The restore was
/// rolled back.
class BackupRestoreFailedException extends BackupException {
  const BackupRestoreFailedException(super.detail, {required this.table, this.rowId});

  final String table;

  /// The row's id, when it has one.
  final String? rowId;

  /// The table and row stay in [toString], for logs: a lifter can't act on
  /// `set_entries (3f2a…)`, in English or Arabic.
  @override
  String get message => tr('Part of this backup doesn\'t fit this phone\'s data, so it wasn\'t restored. Nothing on this phone was changed.');

  @override
  String toString() => '$runtimeType: $table${rowId == null ? '' : ' ($rowId)'}: $detail';
}
