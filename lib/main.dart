import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'cloud/cloud_bootstrap.dart';
import 'config/app_info.dart';
import 'utils/perf_log.dart';
import 'db/database_helper.dart';
import 'db/demo_seeder.dart';
import 'db/library_seed.dart';
import 'db/repositories/exercise_repository.dart';
import 'db/repositories/goal_repository.dart';
import 'db/repositories/profile_repository.dart';
import 'db/repositories/routine_repository.dart';
import 'db/repositories/session_repository.dart';
import 'db/sqlite_sync_store.dart';
import 'services/app_storage.dart';
import 'services/backup/backup_exclusion.dart';
import 'services/backup/backup_service.dart';
import 'services/cloud/firestore_sync_remote.dart';
import 'services/cloud/install_id_store.dart';
import 'services/cloud/network_watch.dart';
import 'services/cloud/sync_engine.dart';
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
import 'services/rest_permission_flow.dart';
import 'services/routine_sections.dart';
import 'services/routine_share.dart';
import 'services/screen_awake.dart';
import 'services/temporary_files.dart';
import 'state/account_controller.dart';
import 'state/account_links.dart';
import 'state/favorites_store.dart';
import 'state/goal_store.dart';
import 'state/hive_boxes.dart';
import 'state/history_store.dart';
import 'state/library_store.dart';
import 'state/live_workout.dart';
import 'state/pro_controller.dart';
import 'state/progress_photo_store.dart';
import 'state/rest_store.dart';
import 'state/routine_sections_store.dart';
import 'state/routine_store.dart';
import 'state/settings_controller.dart';
import 'state/sync_controller.dart';
import 'state/training_profile.dart';
import 'state/workout_hooks.dart';
import 'utils/week_start.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installPerfLog();
  // Optional cloud features start in the background and never hold up or
  // break an offline launch (see CloudBootstrap).
  final cloud = CloudBootstrap()..start();
  // Orientation is decided from the real window size by OrientationPolicy.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final dbHelper = await DatabaseHelper.instance;
  final db = dbHelper.db;
  final prefs = await SharedPreferences.getInstance();
  final photos = await PhotoService.init();
  final demos = await DemoService.init();
  final restAlerts = RestAlertService();
  await restAlerts.init();
  // Nothing is counting a lock-screen countdown left by an earlier run.
  restAlerts.setOngoing(null);
  // Hive holds small device-local documents (favorites, progress photos,
  // the Routines tab's collapsed sections); SQLite the relational data,
  // SharedPreferences the settings.
  await initHive();
  final favorites = await FavoritesStore.open();
  final progressPhotos = await ProgressPhotoStore.open(photos.documents);
  final routineSections = await RoutineSectionsStore.open();

  final exerciseRepo = ExerciseRepository(db);
  final routineRepo = RoutineRepository(db);
  final sessionRepo = SessionRepository(db);
  final goalRepo = GoalRepository(db);
  final profileRepo = ProfileRepository(db);

  // Backup and sync (P9): the v7 store on this database and the account's
  // Firestore copy. Its install id lives where no backup reaches (critic
  // E9), and is fixed before anything prunes or opens a workout. Nothing
  // here touches the network; SyncController starts after the first frame.
  final syncEngine = SyncEngine(
    store: SqliteSyncStore.forApp(db),
    remote: FirestoreSyncRemote(),
    installIds: FileInstallIdStore.noBackup(),
    appVersion: AppInfo.version,
  );
  final installId = await SyncController.prepareInstall(syncEngine);

  // Drop sessions this phone started but had nothing logged in, and
  // workouts that have been in Recently deleted for 30 days.
  await sessionRepo.pruneEmptySessions(deviceId: installId);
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

  final training = TrainingProfile(prefs);
  // Listens to the profile: the effort scale follows the level until picked.
  final settings = SettingsController(prefs,
      defaultWeekStart: await WeekStart.deviceDefault(), training: training);

  // `flutter run --dart-define=DEMO_DATA=true`: sample data for demos.
  if (DemoSeeder.enabled) {
    await DemoSeeder(db)
        .seedIfEmpty(settings: settings, training: training, favorites: favorites);
  }

  final library = LibraryStore(exerciseRepo, photos);
  final routines = RoutineStore(routineRepo);
  final history = HistoryStore(sessionRepo);
  final goals = GoalStore(goalRepo);
  // Pro shows from the cached entitlement at once; the store starts after
  // the first frame and never holds up launch (see ProController).
  final pro = ProController.create(prefs: prefs, cloud: cloud);
  // The optional account (Settings › Back up & sync). Nothing waits for
  // it, and Pro follows its sign-ins. Its sign-out, deletion and
  // withdrawal stop the engine before they let go of the account; "remove
  // workouts from this phone" erases what the engine syncs, then the stores
  // read again.
  late final SyncController sync;
  final account = AccountController.firebase(
    cloud: cloud,
    prefs: prefs,
    stopSync: syncEngine.detach,
    eraseLocalData: () async {
      await syncEngine.detach(eraseLocal: true);
      await sync.reloadAll();
    },
  );
  linkProToAccount(account, pro);
  sync = SyncController(
    engine: syncEngine,
    account: account,
    sessions: sessionRepo,
    library: library,
    routines: routines,
    history: history,
    goals: goals,
    installId: installId,
    network: ConnectivityNetworkWatch(),
    prefs: prefs,
    bodyDataOnPhone: () => SqliteSyncStore.hasBodyData(db),
  );
  await Future.wait([
    library.load(),
    routines.load(),
    history.load(),
    goals.load(),
  ]);
  // A rest left by an earlier run: its alert stays only while its workout
  // is still open (reopening it restores the rest).
  await restColdStart(
    alerts: restAlerts,
    store: settings.rest,
    openSessions: {for (final s in history.inProgress) s.id},
  );
  // Stars on exercises that are gone (a deleted custom one), and from now
  // on a merge or delete moves or drops its star.
  await favorites.prune(library.byId.keys);
  linkFavoritesToLibrary(library, favorites);
  // Collapsed sections of programs and folders that are gone.
  await routineSections.prune(RoutineSection.keysFor(routines.routines, routines.programs));

  final csvExport = CsvExportService(db);
  final importService = ImportService(db);
  // The Hive boxes and progress photos add their sections in
  // AppStorage.register; v7 lists sync's tables in BackupTables.
  final backup = BackupService.standard(
    db: db,
    prefs: prefs,
    machinePhotos: () async => photos.directory,
  );
  // Every store outside the database and the preferences (P2's Hive boxes
  // and progress photos too) registers its erase step and backup section
  // in AppStorage.register. The sync engine is there too: an erase lets go
  // of the account's bookkeeping and a restore is queued for upload, and
  // sync pauses for both.
  final eraser = DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: LibrarySeed.load);
  AppStorage.register(
    eraser: eraser,
    backup: backup,
    exports: csvExport,
    routineFiles: const RoutineShareFiles(),
    temporaryFiles: const TemporaryFiles(),
    favorites: favorites,
    progressPhotos: progressPhotos,
    routineSections: routineSections,
    sync: syncEngine,
    pauseSync: sync.pausedWhile,
  );
  // A rest left by an earlier run, whose alarm cold start kept for a
  // workout still open (a minimised one's goes with `LiveWorkout.end`).
  eraser.addStep(RestStore.eraseStep, () => stopRest(alerts: restAlerts, store: settings.rest));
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
  unawaited(demos.prefetch({
    for (final r in routines.routines)
      for (final i in routines.itemsFor(r.id))
        if (library.find(i.exerciseId) != null) library.find(i.exerciseId)!,
  }));

  runApp(
    MultiProvider(
      providers: appProviders(
        dbHelper: dbHelper,
        cloud: cloud,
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
        pro: pro,
        account: account,
        sync: sync,
        csvExport: csvExport,
        eraser: eraser,
        importService: importService,
        backup: backup,
        favorites: favorites,
        progressPhotos: progressPhotos,
        routineSections: routineSections,
      ),
      child: const WorkoutTrackerApp(),
    ),
  );
  startCloudAfterFirstFrame(pro: pro, account: account, sync: sync);
}

/// Everything the widget tree reads. The test harness builds the app from
/// this same list, so tests run against the app's real dependencies.
List<SingleChildWidget> appProviders({
  required DatabaseHelper dbHelper,
  required CloudBootstrap cloud,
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
  required ProController pro,
  required AccountController account,
  required SyncController sync,
  required CsvExportService csvExport,
  required DataEraser eraser,
  required ImportService importService,
  required BackupService backup,
  required FavoritesStore favorites,
  required ProgressPhotoStore progressPhotos,
  required RoutineSectionsStore routineSections,
  FileSharer fileSharer = const SystemFileSharer(),
  DocumentPicker documentPicker = const SystemDocumentPicker(),
  RoutineShareFiles routineFiles = const RoutineShareFiles(),
  ScreenAwake screenAwake = const WakelockScreenAwake(),
}) =>
    [
      Provider.value(value: dbHelper),
      Provider.value(value: cloud),
      Provider.value(value: photos),
      Provider.value(value: demos),
      // Typed as the interface so tests can provide a fake.
      Provider<RestAlerts>.value(value: restAlerts),
      // Asking for alerts, at most once and never mid-set.
      Provider<RestPermissionFlow>(
        create: (_) => RestPermissionFlow(
          store: settings.rest,
          alerts: restAlerts,
          alertsEnabled: () => settings.restAlerts,
          nudges: settings.nudges,
        ),
      ),
      Provider.value(value: sessionRepo),
      Provider.value(value: profileRepo),
      // Views listen to the boxes themselves (`favorites.listenable()`).
      Provider.value(value: favorites),
      Provider.value(value: progressPhotos),
      Provider.value(value: routineSections),
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: training),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: routines),
      ChangeNotifierProvider.value(value: history),
      // The workout minimised to the tabs (H11), kept while it goes on.
      Provider<LiveWorkout>(
        create: (context) => LiveWorkout(context.read<HistoryStore>(),
            layouts: context.read<SettingsController>().sessionLayouts,
            // A minimised rest follows Settings' rest switches.
            settings: context.read<SettingsController>()),
        dispose: (_, live) => live.dispose(),
      ),
      ChangeNotifierProvider.value(value: goals),
      ChangeNotifierProvider.value(value: pro),
      ChangeNotifierProvider.value(value: account),
      // Owned by the tree, so its timers end with the app (a test's too).
      ChangeNotifierProvider<SyncController>(create: (_) => sync, lazy: false),
      // The workout's seam to sync (device id, set numbers, pushes).
      Provider<WorkoutHooks>.value(value: sync.workoutHooks),
      Provider.value(value: csvExport),
      Provider.value(value: eraser),
      // Typed as the interface so tests can record what is shared.
      Provider<FileSharer>.value(value: fileSharer),
      Provider.value(value: importService),
      // Typed as the interface so tests can hand over a file.
      Provider<DocumentPicker>.value(value: documentPicker),
      Provider.value(value: backup),
      Provider.value(value: routineFiles),
      // The screen stays on while a workout screen holds it (H22); the
      // phone behind an interface so tests can record it.
      Provider<KeepScreenAwake>(create: (_) => KeepScreenAwake(screenAwake)),
    ];

/// The store, the account and sync start once the first frame is up, so
/// none can hold up launch. None shows anything by itself: no paywall and
/// no sign-in prompt at start (roadmap §5.3).
void startCloudAfterFirstFrame({
  required ProController pro,
  required AccountController account,
  SyncController? sync,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    pro.start();
    account.start();
    sync?.start();
  });
}
