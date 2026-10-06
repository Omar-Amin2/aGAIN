import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'cloud/cloud_bootstrap.dart';
import 'utils/perf_log.dart';
import 'db/database_helper.dart';
import 'db/demo_seeder.dart';
import 'db/repositories/exercise_repository.dart';
import 'db/repositories/goal_repository.dart';
import 'db/repositories/profile_repository.dart';
import 'db/repositories/routine_repository.dart';
import 'db/repositories/session_repository.dart';
import 'services/demo_service.dart';
import 'services/legacy_auth_migration.dart';
import 'services/photo_service.dart';
import 'services/rest_alert_service.dart';
import 'services/rest_permission_flow.dart';
import 'state/account_controller.dart';
import 'state/account_links.dart';
import 'state/goal_store.dart';
import 'state/history_store.dart';
import 'state/live_workout.dart';
import 'state/library_store.dart';
import 'state/pro_controller.dart';
import 'state/rest_store.dart';
import 'state/routine_store.dart';
import 'state/settings_controller.dart';
import 'state/training_profile.dart';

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

  final exerciseRepo = ExerciseRepository(db);
  final routineRepo = RoutineRepository(db);
  final sessionRepo = SessionRepository(db);
  final goalRepo = GoalRepository(db);
  final profileRepo = ProfileRepository(db);

  // Drop sessions that were started but had nothing logged.
  await sessionRepo.pruneEmptySessions();

  // Installs from before guest-first keep their name and rest, and skip
  // Welcome if they have data. Before anything reads those preferences.
  await LegacyAuthMigration.run(db, prefs);

  final settings = SettingsController(prefs);
  final training = TrainingProfile(prefs);

  // `flutter run --dart-define=DEMO_DATA=true`: sample data for demos.
  if (DemoSeeder.enabled) {
    await DemoSeeder(db).seedIfEmpty(settings: settings, training: training);
  }

  final library = LibraryStore(exerciseRepo, photos);
  final routines = RoutineStore(routineRepo);
  final history = HistoryStore(sessionRepo);
  final goals = GoalStore(goalRepo);
  // Pro shows from the cached entitlement at once; the store starts after
  // the first frame and never holds up launch (see ProController).
  final pro = ProController.create(prefs: prefs, cloud: cloud);
  // The optional account (Settings › Back up & sync). Nothing waits for
  // it, and Pro follows its sign-ins.
  final account = AccountController.firebase(cloud: cloud, prefs: prefs);
  linkProToAccount(account, pro);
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
      ),
      child: const WorkoutTrackerApp(),
    ),
  );
  startCloudAfterFirstFrame(pro: pro, account: account);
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
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: training),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: routines),
      ChangeNotifierProvider.value(value: history),
      // The workout minimised to the tabs (H11), kept while it goes on.
      Provider<LiveWorkout>(
        create: (context) => LiveWorkout(context.read<HistoryStore>()),
        dispose: (_, live) => live.dispose(),
      ),
      ChangeNotifierProvider.value(value: goals),
      ChangeNotifierProvider.value(value: pro),
      ChangeNotifierProvider.value(value: account),
    ];

/// The store and the account start once the first frame is up, so neither
/// can hold up launch. Neither shows anything by itself: no paywall and no
/// sign-in prompt at start (roadmap §5.3).
void startCloudAfterFirstFrame({
  required ProController pro,
  required AccountController account,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    pro.start();
    account.start();
  });
}
