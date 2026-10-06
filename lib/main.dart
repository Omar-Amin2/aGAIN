import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'cloud/cloud_bootstrap.dart';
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
import 'state/account_controller.dart';
import 'state/account_links.dart';
import 'state/pro_controller.dart';
import 'state/routine_store.dart';
import 'state/settings_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installPerfLog();
  // Optional cloud features start in the background and never hold up or
  // break an offline launch (see CloudBootstrap).
  final cloud = CloudBootstrap()..start();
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

  final auth = AuthController(UserRepository(db), prefs);
  final library = LibraryStore(exerciseRepo, photos);
  final routines = RoutineStore(routineRepo);
  final history = HistoryStore(sessionRepo);
  final goals = GoalStore(goalRepo);
  // Pro shows from the cached entitlement at once; the store starts after
  // the first frame and never holds up launch (see ProController).
  final pro = ProController.create(prefs: prefs, cloud: cloud);
  // The optional account (Back up & sync); Pro follows its sign-ins.
  final account = AccountController.firebase(cloud: cloud, prefs: prefs);
  linkProToAccount(account, pro);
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
      providers: [
        Provider.value(value: dbHelper),
        Provider.value(value: cloud),
        Provider.value(value: photos),
        Provider.value(value: demos),
        Provider.value(value: restAlerts),
        Provider.value(value: sessionRepo),
        Provider.value(value: profileRepo),
        ChangeNotifierProvider.value(value: SettingsController(prefs)),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: library),
        ChangeNotifierProvider.value(value: routines),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider.value(value: goals),
        ChangeNotifierProvider.value(value: pro),
        ChangeNotifierProvider.value(value: account),
      ],
      child: const WorkoutTrackerApp(),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    pro.start();
    account.start();
  });
}
