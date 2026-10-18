import '../state/favorites_store.dart';
import '../state/progress_photo_store.dart';
import '../state/routine_sections_store.dart';
import 'backup/backup_section.dart';
import 'backup/backup_service.dart';
import 'cloud/sync_engine.dart';
import 'data_eraser.dart';
import 'export/csv_export_service.dart';
import 'routine_share.dart';
import 'temporary_files.dart';

/// Which of Android's own backups carry a [StoredData.autoBackupPath].
enum AutoBackupScope {
  /// The backup to Google Drive and device-to-device transfer, on every
  /// Android version: in `data_extraction_rules.xml`'s `<cloud-backup>`
  /// and `<device-transfer>`, and in `backup_rules.xml`.
  all,

  /// Device-to-device transfer only (Android 12+'s `<device-transfer>`).
  /// The backup to Drive stops altogether once an app passes 25 MB, so a
  /// folder that grows without limit would end the database's backup too.
  /// Android 11 and below have one list for both, so it is left out there.
  deviceTransferOnly,
}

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
    this.autoBackup = AutoBackupScope.all,
    this.hiveBox,
    this.why,
  }) : assert(why != null ||
            (eraseStep != null && backupSection != null && autoBackup == AutoBackupScope.all));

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

  /// Which of Android's backups carry [autoBackupPath]; anything narrower
  /// than [AutoBackupScope.all] says [why].
  final AutoBackupScope autoBackup;

  /// The Hive box it is, by name. Hive keeps it as `<name>.hive` in the
  /// documents folder, and sync leaves it alone unless `SyncSchema` says
  /// otherwise (`SyncSchema.localOnlyStores`).
  final String? hiveBox;

  /// Why the erase, the backup file or Android's backups leave it out.
  final String? why;
}

/// Every [StoredData], and the erase steps that empty them.
///
/// `test/services/app_storage_test.dart` fails when a file in `lib/` finds
/// a path_provider folder or opens a Hive box without an entry here, and
/// when an entry's erase step, backup section or Auto Backup path isn't
/// registered. So storage added later can't merge until it is erased and
/// backed up, or says why not (`docs/plan/manual-steps.md`, "Merge
/// checklist"). P2's `favorites` and `progress_photos` boxes and its
/// progress photo folder are wired here, and P5's `routine_sections` box.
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
      owner: 'state/hive_boxes.dart',
      holds: "the lifter's starred exercises (Hive box favorites: documents/favorites.hive)",
      hiveBox: FavoritesStore.boxName,
      eraseStep: favoritesStep,
      backupSection: FavoritesStore.boxName,
      autoBackupPath: 'app_flutter/favorites.hive',
    ),
    StoredData(
      owner: 'state/hive_boxes.dart',
      holds: 'progress photo records: date, note, image path, the measurements logged with '
          'the photo (Hive box progress_photos: documents/progress_photos.hive)',
      hiveBox: ProgressPhotoStore.boxName,
      eraseStep: progressPhotosStep,
      backupSection: ProgressPhotoStore.boxName,
      autoBackupPath: 'app_flutter/progress_photos.hive',
      autoBackup: AutoBackupScope.deviceTransferOnly,
      why: 'Android: travels with its images, which Drive backup leaves out (see the folder)',
    ),
    StoredData(
      owner: 'state/hive_boxes.dart',
      holds: 'which Routines tab sections the lifter collapsed or opened, the folders they '
          'made or emptied (a folder with no routine is kept only here) and the order they '
          'put the folders in (Hive box routine_sections: documents/routine_sections.hive)',
      hiveBox: RoutineSectionsStore.boxName,
      eraseStep: routineSectionsStep,
      backupSection: RoutineSectionsStore.boxName,
      autoBackupPath: 'app_flutter/routine_sections.hive',
    ),
    StoredData(
      owner: 'services/photo_service.dart',
      holds: 'progress photo images (documents/progress), never in the gallery',
      eraseStep: progressPhotosStep,
      backupSection: progressPhotoFilesSection,
      autoBackupPath: 'app_flutter/progress',
      autoBackup: AutoBackupScope.deviceTransferOnly,
      why: 'Android: a few hundred KB a photo with no limit, so Drive backup (which stops '
          "whole above 25 MB, the database's backup with it) leaves them out; "
          'device-to-device transfer and the backup file carry them',
    ),
    StoredData(
      owner: 'services/photo_service.dart',
      holds: "InBody sheets' photos, one per scan, named by its id (documents/inbody_sheets)",
      eraseStep: DataEraser.photosStep,
      why: 'the sheet shows the name, age and height (decisions, 18 Oct): kept on this phone '
          'only, never in a backup; the values read from it are measurements, which are',
    ),
    StoredData(
      owner: 'services/photo_service.dart',
      holds: 'a machine photo taken off or replaced, while its Undo shows '
          '(documents/machine_photos_removed)',
      eraseStep: DataEraser.photosStep,
      why: 'a photo the lifter removed, kept seconds for its Undo (UX round 1) and deleted '
          'at the next launch if the app closed first: never in a backup',
    ),
    StoredData(
      owner: 'services/photo_service.dart',
      holds: 'a progress photo deleted, while its Undo shows (documents/progress_removed, '
          'kept by ProgressPhotoStore)',
      eraseStep: progressPhotosStep,
      why: 'a photo the lifter deleted, kept seconds for its Undo (UX round 1) and deleted '
          'when the store next opens if the app closed first: never in a backup',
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
      owner: 'services/opened_files.dart',
      holds: 'the copy of a routine or backup another app opened in this one '
          '(temporary/opened_files), deleted once read',
      eraseStep: 'temporary files',
      why: 'a copy of a file the lifter has elsewhere',
    ),
    StoredData(
      owner: 'services/install_marker.dart',
      holds: 'the install marker (support folder; Library/Caches on iOS)',
      why: 'it describes this install, not the lifter: the erase clears the preferences it '
          'guards, and a backup carrying it would defeat it',
    ),
    StoredData(
      owner: 'services/cloud/install_id_store.dart',
      holds: "sync's install id (no_backup on Android; Library/Caches on iOS)",
      why: 'it names this install, not the lifter: the erase keeps it, as the sync '
          "engine's own erase does, and a backup carrying it would give two phones one "
          'id (critic E9)',
    ),
  ];

  /// The erase step and restore step [register] adds for sync.
  static const syncStep = 'sync';

  /// What a restore that couldn't finish names the sync step: the lifter's
  /// word for it ("…not everything else (Back up & sync)").
  static const syncRestoreStep = 'Back up & sync';

  /// The erase step that unstars every exercise.
  static const favoritesStep = 'favorites';

  /// The erase step that deletes every progress photo, records and images.
  static const progressPhotosStep = 'progress photos';

  /// The erase step that forgets which routine sections were collapsed.
  static const routineSectionsStep = 'routine sections';

  /// The backup section of the progress photo images (`files/<id>/`); the
  /// records are the `progress_photos` section.
  static const progressPhotoFilesSection = 'progress_photo_files';

  /// Preferences "Erase all data" keeps, by prefix, with the reason: state
  /// that belongs to what the erase leaves alone (the account and the
  /// store's purchase), which only its owner's flows clear (sign-out,
  /// deletion, withdrawing consent). Everything else goes, `upsell.*`,
  /// `nudge.*`, P3's `session.*` (an open workout's tables go with the
  /// workout) and P4's `rest.*` (the rest under way, a workout's rest edits,
  /// the permission flow's flags: the phone starts over as a new install)
  /// included. The rest's alarm, outside the preferences, is `main`'s
  /// `RestStore.eraseStep`.
  static const keptPreferences = {
    'account.': 'AccountController: the account this phone backs up to (its id, email and ways '
        'in), and a cloud erase the lifter asked for that has not finished',
    'consent.': 'CloudConsentStore: the agreement of the account, which stays signed in',
    'pro.': 'EntitlementCache: the purchase, which lives with the store',
  };

  /// Registers the erase steps and backup sections [entries] name, besides
  /// the eraser's own machine photos and the backup's database, settings
  /// and machine photos. `main` and the test harness both call it, so the
  /// registry test checks what the app really runs. Later storage adds its
  /// erase step and its `BackupService.addSection` here.
  ///
  /// [favorites] is a [JsonBackupSection] (merging adds the stars the phone
  /// lacks). [progressPhotos] is two sections: the images, restored first
  /// (a record is only there once its image is), then the records (merging
  /// adds those the phone lacks, by id). [routineSections] is a
  /// [JsonBackupSection] too: a preference, so it travels (merging adds the
  /// choices the phone hasn't made).
  ///
  /// Names and labels are English: the screens show them through `tr`, so
  /// they follow a language changed since launch.
  ///
  /// [sync] is the sync engine. It gets two steps, [syncStep] and
  /// [syncRestoreStep]:
  /// - before the erase touches the database, `detach(eraseLocal: true)`:
  ///   a running sync stops, and the engine drops its record of this
  ///   phone's data (queue, tombstones, cursors, parked documents) without
  ///   sending anything, so erasing the phone never deletes anything in
  ///   the account. A failure stops the erase;
  /// - after a restore or merge, `adoptLocalDataset()`: the restore wrote
  ///   with tracking off, so every record is queued and the whole account
  ///   is read again (critic E10). The engine never takes restored rows for
  ///   ones it has already uploaded or pulled.
  ///
  /// [pauseSync] (`SyncController.pausedWhile`) runs around each whole
  /// erase and restore, steps included: the sync under way stops and none
  /// starts until it is over, then one runs.
  static void register({
    required DataEraser eraser,
    required BackupService backup,
    required CsvExportService exports,
    required RoutineShareFiles routineFiles,
    required TemporaryFiles temporaryFiles,
    required FavoritesStore favorites,
    required ProgressPhotoStore progressPhotos,
    required RoutineSectionsStore routineSections,
    SyncEngine? sync,
    Future<void> Function(Future<void> Function() body)? pauseSync,
  }) {
    eraser
      ..addStep('exports', exports.clear)
      ..addStep('backups', backup.clear)
      ..addStep('shared routines', routineFiles.clear)
      // What plugins copied there: shared and picked files.
      ..addStep('temporary files', temporaryFiles.clear)
      ..addStep(favoritesStep, favorites.clear)
      ..addStep(progressPhotosStep, progressPhotos.clear)
      ..addStep(routineSectionsStep, routineSections.clear);
    backup
      ..addSection(JsonBackupSection(
        id: FavoritesStore.boxName,
        label: 'Favourite exercises',
        countLabel: 'Favourites',
        read: () async => favorites.toJson(),
        validate: FavoritesStore.parse,
        write: (json) => favorites.replaceAll(FavoritesStore.parse(json)),
        merge: (json) => favorites.addMissing(FavoritesStore.parse(json)),
        count: (json) => FavoritesStore.parse(json).length,
      ))
      ..addSection(DirectoryBackupSection(
        id: progressPhotoFilesSection,
        label: 'Progress photo images',
        countLabel: 'Progress photo images',
        // The records' row below says how many; a count of files beside it
        // would only puzzle.
        showCount: false,
        directory: () async => progressPhotos.directory,
        // With the box in memory the records below can't be restored, so
        // the images aren't either: the phone's own stay with their records.
        writable: () => progressPhotos.canSave,
      ))
      ..addSection(JsonBackupSection(
        id: ProgressPhotoStore.boxName,
        label: 'Progress photos',
        countLabel: 'Progress photos',
        read: () async => progressPhotos.toJson(),
        validate: ProgressPhotoStore.parse,
        write: (json) => progressPhotos.replaceAll(ProgressPhotoStore.parse(json)),
        merge: (json) => progressPhotos.addMissing(ProgressPhotoStore.parse(json)),
        count: (json) => ProgressPhotoStore.parse(json).length,
      ))
      ..addSection(JsonBackupSection(
        id: RoutineSectionsStore.boxName,
        label: 'Routine sections',
        countLabel: 'Collapsed or opened sections',
        // The Routines tab's state, not something a lifter weighs up.
        showCount: false,
        read: () async => routineSections.toJson(),
        validate: RoutineSectionsStore.parse,
        write: (json) => routineSections.replaceAll(RoutineSectionsStore.parse(json)),
        merge: (json) => routineSections.addMissing(RoutineSectionsStore.parse(json)),
        count: (json) => RoutineSectionsStore.parse(json).length,
      ));
    for (final prefix in keptPreferences.keys) {
      eraser.keepPreferences(prefix);
    }
    if (sync != null) {
      eraser.addStep(syncStep, () => sync.detach(eraseLocal: true), beforeDatabase: true);
      backup.addStep(syncRestoreStep, sync.adoptLocalDataset);
    }
    if (pauseSync != null) {
      eraser.addGuard(pauseSync);
      backup.addGuard(pauseSync);
    }
  }
}
