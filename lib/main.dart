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
import 'db/repositories/user_repository.dart';
import 'services/demo_service.dart';
import 'services/photo_service.dart';
import 'services/rest_alert_service.dart';
import 'state/auth_controller.dart';
import 'state/goal_store.dart';
import 'state/history_store.dart';
import 'state/library_store.dart';
import 'state/rest_timer_controller.dart';
import 'state/routine_store.dart';
import 'state/settings_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installPerfLog();
  // Orientation is decided from the real window size by OrientationPolicy.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final dbHelper = await DatabaseHelper.open(library: await LibrarySeed.load());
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

  // Drop sessions that were started but had nothing logged.
  await sessionRepo.pruneEmptySessions();

  // `flutter run --dart-define=DEMO_DATA=true`: sample data for demos.
  final seededDemo = DemoSeeder.enabled && await DemoSeeder(db).seedIfEmpty();

  final settings = SettingsController(prefs);
  final auth = AuthController(UserRepository(db), prefs);
  final library = LibraryStore(exerciseRepo, photos);
  final routines = RoutineStore(routineRepo);
  final history = HistoryStore(sessionRepo);
  final goals = GoalStore(goalRepo);
  await auth.restore();
  if (seededDemo && auth.status == AuthStatus.signedOut) {
    // Local test account for the demo data (see README).
    await auth.signUp(name: 'Alex Demo', email: 'demo@example.test', password: 'demo1234');
  }
  await Future.wait([
    library.load(),
    routines.load(),
    history.load(),
    goals.load(),
  ]);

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
        auth: auth,
        library: library,
        routines: routines,
        history: history,
        goals: goals,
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
  required AuthController auth,
  required LibraryStore library,
  required RoutineStore routines,
  required HistoryStore history,
  required GoalStore goals,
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
      ChangeNotifierProvider.value(value: auth),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: routines),
      ChangeNotifierProvider.value(value: history),
      ChangeNotifierProvider.value(value: goals),
    ];
