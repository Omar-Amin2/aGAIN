import 'backup/backup_service.dart';
import 'data_eraser.dart';
import 'export/csv_export_service.dart';
import 'routine_share.dart';
import 'temporary_files.dart';

/// One place the app keeps files or a Hive box on the phone, outside the
/// database (the schema registry and `BackupTables`) and the preferences
/// (`PreferencePolicy`), and what "Erase all data" and the backup file do
/// with it.
class StoredData {
  const StoredData({
    required this.owner,
    required this.holds,
    this.eraseStep,
    this.backupSection,
    this.autoBackupPath,
    this.why,
  }) : assert(why != null || (eraseStep != null && backupSection != null));

  /// The file under `lib/` that finds the folder or opens the box.
  final String owner;

  /// What it holds, for the reader.
  final String holds;

  /// The [DataEraser] step that empties it, by name; null when "Erase all
  /// data" leaves it, and [why] says so.
  final String? eraseStep;

  /// The `BackupSection.id` that carries it; null when the backup file
  /// leaves it out, and [why] says so.
  final String? backupSection;

  /// Its path in Android Auto Backup's `root` domain
  /// (`res/xml/data_extraction_rules.xml` and `backup_rules.xml`), for
  /// what the backup file carries: the phone's backup carries it too.
  final String? autoBackupPath;

  /// Why the erase or the backup leaves it out.
  final String? why;
}

/// Every [StoredData], and the erase steps that empty them.
///
/// `test/services/app_storage_test.dart` fails when a file in `lib/` finds
/// a path_provider folder or opens a Hive box without an entry here, and
/// when an entry's erase step, backup section or Auto Backup path isn't
/// registered. So later storage (P2's `favorites` and `progress_photos`
/// boxes and its progress photo folder) can't merge until it is erased and
/// backed up, or says why not (`docs/plan/manual-steps.md`, "Merge
/// checklist").
abstract final class AppStorage {
  static const entries = <StoredData>[
    StoredData(
      owner: 'services/photo_service.dart',
      holds: 'machine photos (documents/machine_photos)',
      eraseStep: DataEraser.photosStep,
      backupSection: 'machine_photos',
      autoBackupPath: 'app_flutter/machine_photos',
    ),
    StoredData(
      owner: 'services/demo_service.dart',
      holds: 'exercise demo images (documents/demos)',
      why: 'the public library\'s images, downloaded again when needed: not the lifter\'s '
          'data, and kept by an erase so demos still work offline',
    ),
    StoredData(
      owner: 'services/export/csv_export_service.dart',
      holds: 'CSV exports for the share sheet (temporary/exports)',
      eraseStep: 'exports',
      why: 'copies of the database, made to be shared',
    ),
    StoredData(
      owner: 'services/backup/backup_service.dart',
      holds: 'backup files for the share sheet (temporary/backups), and the safety and '
          'weekly copies (documents/backups)',
      eraseStep: 'backups',
      why: 'copies of what the backup carries',
    ),
    StoredData(
      owner: 'services/routine_share.dart',
      holds: '.wtroutine files for the share sheet (temporary/shared_routines)',
      eraseStep: 'shared routines',
      why: 'copies of routines the database holds',
    ),
    StoredData(
      owner: 'services/temporary_files.dart',
      holds: 'the temporary folder: what plugins copied there (shared and picked files)',
      eraseStep: 'temporary files',
      why: 'copies only; nothing the lifter keeps lives there',
    ),
    StoredData(
      owner: 'services/document_picker.dart',
      holds: 'the file picker\'s copy of a picked file, deleted once read',
      eraseStep: 'temporary files',
      why: 'a copy of a file the lifter has elsewhere',
    ),
    StoredData(
      owner: 'services/install_marker.dart',
      holds: 'the install marker (support folder; Library/Caches on iOS)',
      why: 'it describes this install, not the lifter: the erase clears the preferences it '
          'guards, and a backup carrying it would defeat it',
    ),
  ];

  /// Registers the erase steps [entries] name, besides the eraser's own
  /// machine photos. `main` and the test harness both call it, so the
  /// registry test checks what the app really runs. Later storage adds its
  /// erase step and its `BackupService.addSection` here.
  static void register({
    required DataEraser eraser,
    required BackupService backup,
    required CsvExportService exports,
    required RoutineShareFiles routineFiles,
    required TemporaryFiles temporaryFiles,
  }) {
    eraser
      ..addStep('exports', exports.clear)
      ..addStep('backups', backup.clear)
      ..addStep('shared routines', routineFiles.clear)
      // What plugins copied there: shared and picked files.
      ..addStep('temporary files', temporaryFiles.clear);
  }
}
