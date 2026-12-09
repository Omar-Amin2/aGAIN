import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
import 'db/repositories/body_measurement_repository.dart';
import 'db/repositories/checkin_repository.dart';
import 'db/repositories/exercise_repository.dart';
import 'db/repositories/goal_repository.dart';
import 'db/repositories/profile_repository.dart';
import 'db/repositories/routine_repository.dart';
import 'db/repositories/session_repository.dart';
import 'db/sqlite_sync_store.dart';
import 'models/checkin.dart';
import 'models/coach_program.dart';
import 'services/block_weeks.dart';
import 'services/image_shrinker.dart';
import 'services/app_storage.dart';
import 'services/app_update.dart';
import 'services/backup/backup_exclusion.dart';
import 'services/backup/backup_service.dart';
import 'services/cloud/backup_phone.dart';
import 'services/cloud/client_data.dart';
import 'services/cloud/coach_access.dart';
import 'services/cloud/firestore_sync_remote.dart';
import 'services/cloud/avatar_storage.dart';
import 'services/cloud/coach_api.dart';
import 'services/cloud/form_check_api.dart';
import 'services/cloud/mcp_pairing.dart';
import 'services/cloud/coach_events.dart';
import 'services/cloud/coach_links.dart';
import 'services/cloud/checkin_requests.dart';
import 'services/cloud/shared_photos.dart';
import 'services/cloud/coach_programs.dart';
import 'services/cloud/fake_sync_remote.dart';
import 'services/cloud/install_id_store.dart';
import 'services/cloud/network_watch.dart';
import 'services/cloud/photo_backup.dart';
import 'services/cloud/photo_sharing.dart';
import 'services/cloud/photo_storage.dart';
import 'services/cloud/public_profiles.dart';
import 'services/cloud/sync_engine.dart';
import 'services/data_eraser.dart';
import 'services/demo_service.dart';
import 'services/document_picker.dart';
import 'services/export/csv_export_service.dart';
import 'services/file_sharer.dart';
import 'services/form_video_service.dart';
import 'services/import/import_service.dart';
import 'services/install_marker.dart';
import 'services/legacy_auth_migration.dart';
import 'services/health_exporter.dart';
import 'services/live_activity_service.dart';
import 'services/app_links.dart';
import 'services/opened_files.dart';
import 'services/photo_service.dart';
import 'services/push/push_messaging.dart';
import 'services/push/push_permission_ask.dart';
import 'services/push/push_tokens.dart';
import 'services/rest_alert_service.dart';
import 'services/rest_permission_flow.dart';
import 'services/routine_sections.dart';
import 'services/routine_share.dart';
import 'services/screen_awake.dart';
import 'services/temporary_files.dart';
import 'state/shell_tabs.dart';
import 'state/account_controller.dart';
import 'state/account_name.dart';
import 'state/account_return.dart';
import 'state/account_links.dart';
import 'state/body_store.dart';
import 'state/checkin_draft_store.dart';
import 'state/checkin_store.dart';
import 'state/client_data_store.dart';
import 'state/coach_gate.dart';
import 'state/coach_workout_events.dart';
import 'state/coach_streams.dart';
import 'state/profile_controller.dart';
import 'state/favorites_store.dart';
import 'state/goal_store.dart';
import 'state/hive_boxes.dart';
import 'state/history_store.dart';
import 'state/library_store.dart';
import 'state/live_workout.dart';
import 'state/photo_backup_controller.dart';
import 'state/photo_share_links.dart';
import 'state/pro_controller.dart';
import 'state/progress_photo_store.dart';
import 'state/push_registrar.dart';
import 'state/rest_store.dart';
import 'state/routine_sections_store.dart';
import 'state/routine_store.dart';
import 'state/session_layout_store.dart';
import 'l10n/l10n.dart';
import 'state/settings_controller.dart';
import 'state/sync_controller.dart';
import 'state/training_profile.dart';
import 'state/workout_live_activity.dart';
import 'state/workout_hooks.dart';
import 'theme/app_palette.dart';
import 'utils/week_start.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // First of all, before the preferences are read: from here on a lock
  // screen's rest button reaches this isolate (the service holds the tap
  // until LiveWorkout listens) instead of the queue the background isolate
  // keeps when nobody answers. LiveWorkout acts on it; the plugin starts
  // with Settings' sound below.
  final restAlerts = RestAlertService()..listenForActions();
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
    // Its model, for the account's list of phones and the backed-up one.
    describeDevice: describeThisPhone,
  );
  final installId = await SyncController.prepareInstall(syncEngine);

  // iOS: the workout's lock-screen card (the Live Activity). Android's lock
  // screen is the workout's ongoing notification (RestAlertService).
  final liveActivities =
      defaultTargetPlatform == TargetPlatform.iOS ? LiveActivityService(MethodChannelLiveActivityGateway()) : null;
  // Finished workouts to Apple Health, when the lifter turns it on (P8).
  // Health Connect on Android is a manual step.
  final health = HealthExport(
      prefs, defaultTargetPlatform == TargetPlatform.iOS ? const ChannelHealthExporter() : const NoHealthExporter());
  // Its buttons' taps kept while the app wasn't running wait with the
  // notifications' (rest.actionQueue) from here on, before anything reads
  // that queue: the workout replays them when it opens.
  if (liveActivities != null) {
    await keepCardTaps(liveActivities, RestStore(prefs))
        .timeout(const Duration(seconds: 2), onTimeout: () => const <String>{});
  }

  // Drop sessions this phone started but had nothing logged in (another
  // phone's are its own to drop), and workouts that have been in Recently
  // deleted for 30 days. A workout whose set the lock screen took while the
  // app was closed stays, set or not: it is logged when the workout opens.
  // So does one with exercises put together (a routine's, or added; its
  // saved tables list them): the app being closed on it, minimised or not,
  // doesn't end it (UX round 2).
  final awaitingSet = await RestStore(prefs).workoutsAwaitingSet();
  final putTogether = SessionLayoutStore(prefs).withExercises();
  await sessionRepo.pruneEmptySessions(keep: {...awaitingSet, ...putTogether}, deviceId: installId);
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
  // Both languages' date names, before the first DateFormat.
  await L10n.init();
  final settings = SettingsController(prefs,
      defaultWeekStart: await WeekStart.deviceDefault(), training: training);
  // The alerts start with Settings' sound (its channels exist before any
  // alert), then follow it.
  await restAlerts.init(sound: settings.restAlertSound);
  linkRestSoundToSettings(settings, restAlerts);
  // Nothing is counting a lock-screen countdown left by an earlier run.
  restAlerts.setOngoing(null);

  // `flutter run --dart-define=DEMO_DATA=true`: sample data for demos.
  if (DemoSeeder.enabled) {
    await DemoSeeder(db)
        .seedIfEmpty(settings: settings, training: training, favorites: favorites);
  }

  final library = LibraryStore(exerciseRepo, photos);
  final routines = RoutineStore(routineRepo, prefs: prefs)..clientFolders = () => settings.coachSent.clientFolders;
  // Read again: a phone restored from another one forgot that phone's taps
  // (InstallMarker), and its workout kept above is pruned next launch.
  final history = HistoryStore(sessionRepo,
      awaitingSet: await settings.rest.workoutsAwaitingSet(),
      withExercises: settings.sessionLayouts.withExercises());
  final goals = GoalStore(goalRepo);
  // Weigh-ins and tape measurements (Measures, Settings' body weight, the
  // photo compare and, later, bodyweight volume).
  final body = BodyStore(BodyMeasurementRepository(db));
  // The check-ins answered for a coach (synced).
  final checkins = CheckinStore(CheckinRepository(db));
  // Pro shows from the cached entitlement at once; the store starts after
  // the first frame and never holds up launch (see ProController).
  final pro = ProController.create(prefs: prefs);
  // The optional account (Settings › Back up & sync). Nothing waits for
  // it, and Pro follows its sign-ins. Its sign-out, deletion and
  // withdrawal stop the engine before they let go of the account; "remove
  // workouts from this phone" erases what the engine syncs, then the stores
  // read again.
  late final SyncController sync;
  late final PhotoBackupController photoBackup;
  final account = AccountController.firebase(
    cloud: cloud,
    prefs: prefs,
    // The photo pass too: an upload in flight ends, and sends no record,
    // before the erase lists the account's images.
    stopSync: () async {
      await syncEngine.detach();
      await photoBackup.idle();
    },
    eraseLocalData: () async {
      await syncEngine.detach(eraseLocal: true);
      await sync.reloadAll();
    },
  );
  linkProToAccount(account, pro);
  // Whether the phone has a network: sync's retries and a check-in's Send.
  final network = ConnectivityNetworkWatch();
  sync = SyncController(
    engine: syncEngine,
    account: account,
    sessions: sessionRepo,
    library: library,
    routines: routines,
    history: history,
    goals: goals,
    body: body,
    checkins: checkins,
    installId: installId,
    network: network,
    prefs: prefs,
    bodyDataOnPhone: () => SqliteSyncStore.hasBodyData(db),
  );
  // Progress-photo backup (Pro, opt-in, audit C1): the images in Cloud
  // Storage and a record each in the account's `photos` collection, through
  // the engine's remote, after each sync that went through.
  photoBackup = PhotoBackupController(
    backup: PhotoBackup(
      store: progressPhotos,
      remote: syncEngine.remote,
      files: FirebasePhotoStorage(),
      ledger: PhotoBackupLedger(prefs),
    ),
    account: account,
    sync: sync,
    proUsable: () => pro.earlyAccessUsable,
    proChanges: pro,
  );
  // Coach shows for every account while the fleet switch is on.
  final coachGate = CoachGate(account: account, source: FirebaseCoachAccessSource(cloud));
  final coachEvents = FirestoreCoachEvents(cloud);
  // Photos shared with a coach: shrunk to 1600 px and stripped of their
  // location first, uploaded and marked one batch at a time (coach-4).
  final photoSharing = installId == null
      ? null
      : PhotoSharing(
          store: progressPhotos,
          remote: syncEngine.remote,
          files: photoBackup.backup.files,
          backup: photoBackup,
          shrinker: const IsolateImageShrinker(),
          events: coachEvents,
          installId: installId,
          temp: Directory('${Directory.systemTemp.path}/coach_photo_shares'),
        );
  // Coach pushes reach Android and iOS only (PushRegistrar).
  final pushPlatform = switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    _ => null,
  };
  final pushes = pushPlatform != null;
  // Live sync between several phones is Pro; free backs up one phone.
  linkSyncToPro(pro, sync);
  await Future.wait([
    library.load(),
    routines.load(),
    history.load(),
    goals.load(),
    body.load(),
    checkins.load(),
  ]);
  // Workouts that didn't reach Health yet go now, and on each return to the
  // app (access allowed again in the Health app): F274. One History couldn't
  // read back at its finish is read from the database.
  health.retryOnResume(() => history.sessions, read: sessionRepo.getSession);
  // A rest left by an earlier run: its alert stays only while its workout
  // is still open (reopening it restores the rest).
  await restColdStart(
    alerts: restAlerts,
    store: settings.rest,
    openSessions: {for (final s in history.inProgress) s.id},
  );
  // The cards an earlier run left: only an open workout's stays, for that
  // workout to take over when it opens; none with Settings' switch off.
  await liveActivities
      ?.cleanUp({if (settings.restLockScreen) ...history.inProgress.map((s) => s.id)})
      .timeout(const Duration(seconds: 2), onTimeout: () {});
  // Stars on exercises that are gone (a deleted custom one), and from now
  // on a merge or delete moves or drops its star.
  await favorites.prune(library.byId.keys);
  linkFavoritesToLibrary(library, favorites);
  // Pro's blocks, a week at a time while Pro is on.
  linkBlockWeeks(routines: routines, history: history, pro: pro, library: library, settings: settings);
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
        coachGate: coachGate,
        push: pushes ? FirebasePushMessaging(cloud, prefs) : null,
        pushTokens: pushes ? FirestorePushTokens(cloud) : null,
        pushPlatform: pushPlatform ?? 'android',
        prefs: prefs,
        profiles: FirestorePublicProfiles(cloud),
        coachLinks: FirestoreCoachLinks(cloud),
        coachEvents: coachEvents,
        photoSharing: photoSharing,
        network: network,
        coachPrograms: FirestoreCoachPrograms(cloud),
        checkinRequests: FirestoreCheckinRequests(cloud),
        sharedPhotos: FirestoreSharedPhotos(cloud),
        coachTemplates: FirestoreCoachTemplates(cloud),
        clientData: FirestoreClientData(cloud),
        avatars: FirebaseAvatarStorage(cloud, photos.documents),
        photos: photos,
        demos: demos,
        restAlerts: restAlerts,
        liveActivities: liveActivities,
        health: health,
        sessionRepo: sessionRepo,
        profileRepo: profileRepo,
        settings: settings,
        training: training,
        library: library,
        routines: routines,
        history: history,
        goals: goals,
        body: body,
        checkins: checkins,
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
        photoBackup: photoBackup,
        updates: AppUpdateCheck(
          current: AppVersion.tryParse(AppInfo.version)!,
          source: RemoteConfigUpdateSource(cloud,
              platform: defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'),
          prefs: prefs,
        ),
      ),
      child: const WorkoutTrackerApp(),
    ),
  );
  startCloudAfterFirstFrame(pro: pro, account: account, sync: sync, photoBackup: photoBackup);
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
  required BodyStore body,
  required CheckinStore checkins,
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
  ImageShrinker imageShrinker = const IsolateImageShrinker(),
  DocumentPicker documentPicker = const SystemDocumentPicker(),
  RoutineShareFiles routineFiles = const RoutineShareFiles(),
  ScreenAwake screenAwake = const WakelockScreenAwake(),
  OpenedFiles? openedFiles,
  AppLinkSource? appLinks,
  LiveActivityService? liveActivities,
  HealthExport? health,
  PhotoBackupController? photoBackup,
  PhotoSharing? photoSharing,
  NetworkWatch? network,
  AppUpdateCheck? updates,
  CoachGate? coachGate,
  PublicProfiles? profiles,
  AvatarStorage? avatars,
  CoachApi? coachApi,
  FormCheckApi? formCheckApi,
  FormVideoService? formVideos,
  CoachLinks? coachLinks,
  CoachPrograms? coachPrograms,
  CheckinRequests? checkinRequests,
  SharedPhotos? sharedPhotos,
  CoachTemplates? coachTemplates,
  ClientDataSource? clientData,
  CoachEvents? coachEvents,
  required SharedPreferences prefs,
  PushMessaging? push,
  PushTokens? pushTokens,
  String pushPlatform = 'android',
}) =>
    [
      Provider.value(value: dbHelper),
      Provider.value(value: cloud),
      // Whether Coach shows (spec §14); always off unless one is given.
      if (coachGate != null)
        ChangeNotifierProvider.value(value: coachGate)
      else
        // Owned by the tree: it listens to the account.
        ChangeNotifierProvider(create: (_) => CoachGate.off(account)),
      // `profiles/{uid}`; in memory unless one is given.
      Provider<PublicProfiles>.value(value: profiles ?? FakePublicProfiles()),
      // Profile photos; in memory (under the system temp folder) unless one is given.
      Provider<AvatarStorage>.value(value: avatars ?? FakeAvatarStorage(Directory.systemTemp)),
      // The coach routes, on the account's ID token; tests give one on a mock client.
      Provider<CoachApi>.value(value: coachApi ?? CoachApi(idToken: account.idToken)),
      Provider<FormCheckApi>.value(
        value: formCheckApi ??
            FormCheckApi(
              idToken: FormCheckApi.defaultOrigin == McpConnect.origin
                  ? account.idToken
                  : () async => (await account.idToken()) ?? 'dev',
            ),
      ),
      Provider<FormVideoService>.value(value: formVideos ?? FormVideoService()),
      // `coachLinks`; in memory unless one is given.
      Provider<CoachLinks>.value(value: coachLinks ?? FakeCoachLinks()),
      // The programs coaches send and the coach's templates; in memory unless given.
      Provider<CoachPrograms>.value(value: coachPrograms ?? FakeCoachPrograms()),
      Provider<CheckinRequests>.value(value: checkinRequests ?? FakeCheckinRequests()),
      // The photos a client shared with the coach; an empty in-memory set
      // unless given.
      Provider<SharedPhotos>(
        create: (c) {
          final links = c.read<CoachLinks>();
          return sharedPhotos ??
              FakeSharedPhotos(
                links: links is FakeCoachLinks ? links : FakeCoachLinks(),
                coachUid: () => account.user?.uid,
              );
        },
      ),
      Provider<CoachTemplates>.value(value: coachTemplates ?? FakeCoachTemplates()),
      Provider.value(value: photos),
      Provider.value(value: demos),
      // Typed as the interface so tests can provide a fake.
      Provider<RestAlerts>.value(value: restAlerts),
      // The iOS lock-screen card (null elsewhere): its taps open the
      // workout (`LiveActivityLinks`), Settings' row says whether it shows.
      Provider<LiveActivityService?>.value(value: liveActivities),
      // Finished workouts to the health app (opt-in, P8); null in tests
      // that don't need it.
      Provider<HealthExport?>.value(value: health),
      // The update modal's check (UpdatePrompter); none in tests.
      Provider<AppUpdateCheck?>.value(value: updates),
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
      // The nutrition targets' answers, kept with Settings' preferences.
      ChangeNotifierProvider.value(value: settings.nutrition),
      ChangeNotifierProvider.value(value: training),
      // A lifter coming back to an account from Welcome (Welcome back).
      ChangeNotifierProvider(create: (_) => AccountReturn()),
      ChangeNotifierProvider(create: (_) => ShellTabs()),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: routines),
      // A workout deleted or brought back is told to the health app (F272).
      ChangeNotifierProvider.value(value: history..health = health),
      // The workout minimised to the tabs (H11), kept while it goes on,
      // and where the lock screen's rest buttons land: made at launch, so a
      // tap that arrives before any screen asks for it isn't missed.
      Provider<LiveWorkout>(
        lazy: false,
        create: (context) => _withProAfterWorkouts(pro, LiveWorkout(context.read<HistoryStore>(),
            layouts: context.read<SettingsController>().sessionLayouts,
            // A minimised rest follows Settings' rest switches.
            settings: context.read<SettingsController>(),
            // Its "Next: …" follows the level's fresh drafts too (P5a).
            training: context.read<TrainingProfile>(),
            alerts: restAlerts,
            // And, on iOS, its lock-screen card, in the app's theme (every
            // look until Pro is on sale, ProController.proLooksUsable).
            liveActivities: liveActivities,
            themeId: () => AppPalettes.forPro(context.read<SettingsController>().palette.id,
                hasPro: pro.proLooksUsable))),
        dispose: (_, live) => live.dispose(),
      ),
      ChangeNotifierProvider.value(value: goals),
      ChangeNotifierProvider.value(value: body),
      ChangeNotifierProvider.value(value: checkins),
      ChangeNotifierProvider.value(value: pro),
      ChangeNotifierProvider.value(value: account),
      // The lifter's name follows the account (owner, 21 Oct).
      Provider<AccountName>(
        lazy: false,
        create: (c) => AccountName(
          account: account,
          settings: settings,
          profiles: c.read<PublicProfiles>(),
          gate: c.read<CoachGate>(),
        ),
        dispose: (_, n) => n.dispose(),
      ),
      // The signed-in account's own profile, for Profile and its row.
      ChangeNotifierProvider<ProfileController>(
        create: (c) => ProfileController(
          account: account,
          profiles: c.read<PublicProfiles>(),
          avatars: c.read<AvatarStorage>(),
          settings: settings,
        ),
      ),
      // The coach and clients, live; both follow the account and CoachGate.
      StreamProvider<MyCoach>(
        initialData: const MyCoachLoading(),
        create: (c) => myCoachStream(
          account: account,
          gate: c.read<CoachGate>(),
          links: c.read<CoachLinks>(),
          profiles: c.read<PublicProfiles>(),
        ),
      ),
      // Programs sent to this account that wait to be started.
      StreamProvider<List<PendingProgram>>(
        initialData: const [],
        // Each list with sends in it forgets the Not nows of sends gone since.
        create: (c) => pendingProgramsStream(
          account: account,
          gate: c.read<CoachGate>(),
          programs: c.read<CoachPrograms>(),
          links: c.read<CoachLinks>(),
        ).map((sends) {
          if (sends.isNotEmpty) unawaited(settings.coachProgramSeen.keepOnly([for (final p in sends) p.id]));
          return sends;
        }),
      ),
      // Check-ins coaches asked this account for that are still open.
      // Null until this account's first answer.
      StreamProvider<List<PendingCheckin>?>(
        initialData: null,
        create: (c) => openCheckinsStream(
          account: account,
          gate: c.read<CoachGate>(),
          requests: c.read<CheckinRequests>(),
          links: c.read<CoachLinks>(),
        ),
      ),
      // Null until the first list arrives: Clients shows progress, not the
      // empty state, meanwhile.
      StreamProvider<List<ClientSummary>?>(
        initialData: null,
        create: (c) => myClientsStream(
          account: account,
          gate: c.read<CoachGate>(),
          links: c.read<CoachLinks>(),
          profiles: c.read<PublicProfiles>(),
        ),
      ),
      // The coach's in-memory view of each client's synced data; an empty
      // in-memory Firestore unless a source is given.
      Provider<ClientDataStore>(
        create: (c) {
          final links = c.read<CoachLinks>();
          return ClientDataStore(
            source: clientData ??
                FakeClientData(
                  FakeSyncRemote(),
                  links: links is FakeCoachLinks ? links : FakeCoachLinks(),
                  coachUid: () => account.user?.uid,
                ),
            account: account,
            gate: c.read<CoachGate>(),
            links: links,
          );
        },
        dispose: (_, store) => store.dispose(),
      ),
      // Owned by the tree, so its timers end with the app (a test's too).
      ChangeNotifierProvider<SyncController>(create: (_) => sync, lazy: false),
      // FCM, behind an interface: null where there are no coach pushes
      // (desktop), a fake in tests.
      Provider<PushMessaging?>.value(value: push),
      // When to show the OS notification prompt (after accepting a coach,
      // when inviting a client); none without a PushMessaging.
      Provider<PushPermissionAsk?>(create: (_) => push == null ? null : PushPermissionAsk(prefs, push)),
      // This phone's push token, while signed in with Coach and backup on
      // (coach-3); none without a PushMessaging.
      Provider<PushRegistrar?>(
        lazy: false,
        create: (c) => push == null
            ? null
            : PushRegistrar(
                account: account,
                gate: c.read<CoachGate>(),
                settings: settings,
                messaging: push,
                tokens: pushTokens ?? FakePushTokens(),
                prefs: prefs,
                installId: sync.installId,
                platform: pushPlatform,
              ),
        dispose: (_, registrar) => registrar?.dispose(),
      ),
      // Null in tests that don't set it up: the photo screens then show no
      // backup row.
      ChangeNotifierProvider<PhotoBackupController?>.value(value: photoBackup),
      // Share and unshare progress photos with the coach; none without one.
      Provider<PhotoSharing?>.value(value: photoSharing),
      // Whether the phone has a network; none in tests that don't set it up
      // (then it counts as online).
      Provider<NetworkWatch?>.value(value: network),
      // The check-in being filled in, per account (coach-4).
      Provider<CheckinDraftStore>(create: (_) => CheckinDraftStore(prefs)),
      // Marks of links that ended go; follows the coach on a stream of its
      // own, so it hears each answer in order (Loading before the answer).
      if (photoSharing != null)
        Provider<PhotoShareLinks?>(
          lazy: false,
          create: (c) => PhotoShareLinks(
            account: account,
            gate: c.read<CoachGate>(),
            sharing: photoSharing,
            coach: myCoachStream(
              account: account,
              gate: c.read<CoachGate>(),
              links: c.read<CoachLinks>(),
              profiles: c.read<PublicProfiles>(),
            ),
          ),
          dispose: (_, links) => links?.dispose(),
        ),
      // Tells the coach of each finished workout once it has synced
      // (coach-3); none without a CoachEvents.
      Provider<CoachWorkoutEvents?>(
        lazy: false,
        create: (c) => coachEvents == null
            ? null
            : CoachWorkoutEvents(
                prefs: prefs,
                account: account,
                gate: c.read<CoachGate>(),
                sync: sync,
                history: history,
                library: library,
                links: c.read<CoachLinks>(),
                events: coachEvents,
              ),
        dispose: (_, events) => events?.dispose(),
      ),
      // The workout's seam to sync (device id, set numbers, pushes) and to
      // the coach.
      Provider<WorkoutHooks>(
        create: (c) {
          final events = c.read<CoachWorkoutEvents?>();
          return events == null ? sync.workoutHooks : CoachEventHooks(sync.workoutHooks, events);
        },
      ),
      Provider.value(value: csvExport),
      Provider.value(value: eraser),
      // Typed as the interface so tests can record what is shared.
      Provider<FileSharer>.value(value: fileSharer),
      // Photos shared with a coach are shrunk to 1600 px first (coach-4).
      Provider<ImageShrinker>.value(value: imageShrinker),
      Provider.value(value: importService),
      // Typed as the interface so tests can hand over a file.
      Provider<DocumentPicker>.value(value: documentPicker),
      Provider.value(value: backup),
      Provider.value(value: routineFiles),
      // A routine or backup opened from another app (AppGate opens it);
      // an interface so tests hand one over.
      Provider<OpenedFiles>(
        create: (_) => openedFiles ?? PlatformOpenedFiles(),
        dispose: (_, files) {
          if (files is PlatformOpenedFiles) unawaited(files.dispose());
        },
      ),
      // A coach's invite link opened in the app (AppGate opens it); an
      // interface so tests hand one over.
      Provider<AppLinkSource>(
        create: (_) => appLinks ?? MethodChannelAppLinks(),
        dispose: (_, links) {
          if (links is MethodChannelAppLinks) unawaited(links.dispose());
        },
      ),
      // The screen stays on while a workout screen holds it (H22); the
      // phone behind an interface so tests can record it.
      Provider<KeepScreenAwake>(create: (_) => KeepScreenAwake(screenAwake)),
    ];

/// Keeps the rest alert's sound and vibration on Settings' choice
/// (`settings.restSound`, `settings.restVibrate`), including after an erase
/// or a restore reloads Settings. Returns how to stop.
VoidCallback linkRestSoundToSettings(SettingsController settings, RestAlerts alerts) {
  void apply() => alerts.setSound(settings.restAlertSound);
  apply();
  settings.addListener(apply);
  return () => settings.removeListener(apply);
}

/// Pro is looked at again when a workout closes (audit D6): the shell's
/// refresh on coming back to the app skips an open workout, so an end that
/// passed while it was open shows now, not at the next store answer.
/// [changes] ticks when a workout opens, is minimised or closes (as
/// `LiveWorkout.changes`); [inWorkout] says whether one is open. Returns
/// how to stop.
VoidCallback refreshProAfterWorkouts(
  ProController pro, {
  required Listenable changes,
  required bool Function() inWorkout,
}) {
  var open = inWorkout();
  void follow() {
    final now = inWorkout();
    // After the frame that closed it: `changes` may tick during a build.
    if (open && !now) scheduleMicrotask(() => unawaited(pro.catchUp()));
    open = now;
  }

  changes.addListener(follow);
  return () => changes.removeListener(follow);
}

/// [live], followed by [refreshProAfterWorkouts] for as long as it lives
/// (its `changes` go with it).
LiveWorkout _withProAfterWorkouts(ProController pro, LiveWorkout live) {
  refreshProAfterWorkouts(pro, changes: live.changes, inWorkout: () => live.onScreen || live.keeping);
  return live;
}

/// The store, the account and sync start once the first frame is up, so
/// none can hold up launch. None shows anything by itself: no paywall and
/// no sign-in prompt at start (roadmap §5.3).
void startCloudAfterFirstFrame({
  required ProController pro,
  required AccountController account,
  SyncController? sync,
  PhotoBackupController? photoBackup,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    pro.start();
    account.start();
    sync?.start();
    photoBackup?.start();
  });
}
