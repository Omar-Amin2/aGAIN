import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'utils/perf_log.dart';
import 'db/database_helper.dart';
import 'db/demo_seeder.dart';
import 'db/library_seed.dart';
import 'db/repositories/exercise_repository.dart';
import 'db/repositories/goal_repository.dart';
import 'db/repositories/profile_repository.dart';
import 'db/repositories/routine_repository.dart';
import 'db/repositories/session_repository.dart';
import 'services/app_storage.dart';
import 'services/backup/backup_exclusion.dart';
import 'services/backup/backup_service.dart';
import 'services/data_eraser.dart';
import 'services/demo_service.dart';
import 'services/document_picker.dart';
import 'services/export/csv_export_service.dart';
import 'services/file_sharer.dart';
import 'services/import/import_service.dart';
import 'services/install_marker.dart';
import 'services/legacy_auth_migration.dart';
import 'services/photo_service.dart';
import 'services/rest_alert_service.dart';
import 'services/routine_share.dart';
import 'services/temporary_files.dart';
import 'state/goal_store.dart';
import 'state/history_store.dart';
import 'state/library_store.dart';
import 'state/rest_timer_controller.dart';
import 'state/routine_store.dart';
import 'state/settings_controller.dart';
import 'state/training_profile.dart';
import 'utils/week_start.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installPerfLog();
  // Orientation is decided from the real window size by OrientationPolicy.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final dbHelper = await DatabaseHelper.instance;
  final db = dbHelper.db;
  final prefs = await SharedPreferences.getInstance();
  final photos = await PhotoService.init();
  final demos = await DemoService.init();
  final restAlerts = RestAlertService();
  await restAlerts.init();

  final exerciseRepo = ExerciseRepository(db);
  final routineRepo = RoutineRepository(db);
  final sessionRepo = SessionRepository(db);
  final goalRepo = GoalRepository(db);
  final profileRepo = ProfileRepository(db);

  // Drop sessions that were started but had nothing logged, and workouts
  // that have been in Recently deleted for 30 days.
  await sessionRepo.pruneEmptySessions();
  await sessionRepo.purgeDeleted();

  // Installs from before guest-first keep their name and rest, and skip
  // Welcome if they have data. Before anything reads those preferences.
  await LegacyAuthMigration.run(db, prefs);
  // A phone restored from another one's Auto Backup has that phone's
  // preferences file: this install's own keys start afresh.
  try {
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
  } catch (e) {
    debugPrint('Install marker: $e');
  }

  final settings = SettingsController(prefs, defaultWeekStart: await WeekStart.deviceDefault());
  final training = TrainingProfile(prefs);

  // `flutter run --dart-define=DEMO_DATA=true`: sample data for demos.
  if (DemoSeeder.enabled) {
    await DemoSeeder(db).seedIfEmpty(settings: settings, training: training);
  }

  final library = LibraryStore(exerciseRepo, photos);
  final routines = RoutineStore(routineRepo);
  final history = HistoryStore(sessionRepo);
  final goals = GoalStore(goalRepo);
  await Future.wait([
    library.load(),
    routines.load(),
    history.load(),
    goals.load(),
  ]);

  final csvExport = CsvExportService(db);
  final importService = ImportService(db);
  // Later storage (P2's Hive boxes and progress photos) adds a section in
  // AppStorage.register; sync adds its restore steps and lists its tables
  // in BackupTables.
  final backup = BackupService.standard(
    db: db,
    prefs: prefs,
    machinePhotos: () async => photos.directory,
  );
  // Later storage (P2's Hive boxes and progress photos, sync caches)
  // registers its erase step and backup section in AppStorage.register.
  final eraser = DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: LibrarySeed.load);
  AppStorage.register(
    eraser: eraser,
    backup: backup,
    exports: csvExport,
    routineFiles: const RoutineShareFiles(),
    temporaryFiles: const TemporaryFiles(),
  );
  eraser.addStep('rest alert', restAlerts.cancel);
  // iOS: the demo cache and the safety copies stay out of iCloud backups
  // (Android lists what Auto Backup takes in res/xml).
  unawaited(() async {
    const exclusion = PlatformBackupExclusion();
    await exclusion.excludeAll(PlatformBackupExclusion.appFolders(
        demos: demos.directory, copies: await backup.safetyDirectory()));
  }());
  // The weekly local copy (logging.md §12.4), once launch is over.
  unawaited(() async {
    await Future<void>.delayed(const Duration(seconds: 20));
    try {
      await backup.writeWeeklyCopyIfDue();
    } catch (e) {
      debugPrint('Weekly copy failed: $e');
    }
  }());

  // Keep demos for every exercise in a saved routine ready for offline use.
  demos.prefetch({
    for (final r in routines.routines)
      for (final i in routines.itemsFor(r.id))
        if (library.find(i.exerciseId) != null) library.find(i.exerciseId)!,
  });

  runApp(
    MultiProvider(
      providers: appProviders(
        dbHelper: dbHelper,
        photos: photos,
        demos: demos,
        restAlerts: restAlerts,
        sessionRepo: sessionRepo,
        profileRepo: profileRepo,
        settings: settings,
        training: training,
        library: library,
        routines: routines,
        history: history,
        goals: goals,
        csvExport: csvExport,
        eraser: eraser,
        importService: importService,
        backup: backup,
      ),
      child: const WorkoutTrackerApp(),
    ),
  );
}

/// Everything the widget tree reads. The test harness builds the app from
/// this same list, so tests run against the app's real dependencies.
List<SingleChildWidget> appProviders({
  required DatabaseHelper dbHelper,
  required PhotoService photos,
  required DemoService demos,
  required RestAlerts restAlerts,
  required SessionRepository sessionRepo,
  required ProfileRepository profileRepo,
  required SettingsController settings,
  required TrainingProfile training,
  required LibraryStore library,
  required RoutineStore routines,
  required HistoryStore history,
  required GoalStore goals,
  required CsvExportService csvExport,
  required DataEraser eraser,
  required ImportService importService,
  required BackupService backup,
  FileSharer fileSharer = const SystemFileSharer(),
  DocumentPicker documentPicker = const SystemDocumentPicker(),
  RoutineShareFiles routineFiles = const RoutineShareFiles(),
}) =>
    [
      Provider.value(value: dbHelper),
      Provider.value(value: photos),
      Provider.value(value: demos),
      // Typed as the interface so tests can provide a fake.
      Provider<RestAlerts>.value(value: restAlerts),
      Provider.value(value: sessionRepo),
      Provider.value(value: profileRepo),
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: training),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: routines),
      ChangeNotifierProvider.value(value: history),
      ChangeNotifierProvider.value(value: goals),
      Provider.value(value: csvExport),
      Provider.value(value: eraser),
      // Typed as the interface so tests can record what is shared.
      Provider<FileSharer>.value(value: fileSharer),
      Provider.value(value: importService),
      // Typed as the interface so tests can hand over a file.
      Provider<DocumentPicker>.value(value: documentPicker),
      Provider.value(value: backup),
      Provider.value(value: routineFiles),
    ];
