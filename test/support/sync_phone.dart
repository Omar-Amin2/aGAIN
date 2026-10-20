// One phone for sync tests, wired as `main` wires it: the app's v7 database
// (real triggers) with its repositories and stores, the sync engine on
// SqliteSyncStore, the optional account on FakeAuthService, and a
// SyncController following both. Every phone of a test shares one
// FakeSyncRemote, an in-memory Firestore that enforces firestore.rules:
// nothing here reaches the real project.
//
// Run under `testWidgets`, so timers (the 2 s push, the 10-minute sync,
// backoff) move with `tester.pump`. Call [SyncPhone.close] before the test
// body ends: a controller left running keeps its timers.

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/db/sqlite_sync_store.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/cloud/backup_phone.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/network_watch.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/goal_store.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/sync_controller.dart';
import 'package:uuid/uuid.dart';

/// The account every phone signs in to.
const syncEmail = 'sam@example.com';
const syncPassword = 'secret123';

/// Waits for [future] while fake time moves on: the fake account service
/// answers after a zero-length timer, as a real call never completes at
/// once, and under `testWidgets` timers fire only when time is pumped.
Future<T> drive<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  Object? error;
  StackTrace? trace;
  future.then((v) {
    value = v;
    done = true;
  }, onError: (Object e, StackTrace st) {
    error = e;
    trace = st;
    done = true;
  });
  for (var i = 0; !done; i++) {
    if (i > 100000) fail('never completed');
    await tester.pump(const Duration(milliseconds: 1));
  }
  if (error != null) Error.throwWithStackTrace(error!, trace!);
  return value;
}

/// A shared in-memory Firestore. Like the engine it runs on the wall clock,
/// which the v7 triggers stamp with (SQLite's `julianday('now')`): on a
/// phone they are one clock, and a test moving only the Dart clock (`pump`)
/// would otherwise order edits by two clocks at once.
FakeSyncRemote testRemote() => FakeSyncRemote(clockMicros: () => DateTime.now().microsecondsSinceEpoch);

/// Lets the wall clock move on (a few real milliseconds), so the next edit
/// is stamped after the last one on any phone: the triggers and the engine
/// stamp on the wall clock, which `pump` doesn't move.
Future<void> wallClockTick(WidgetTester tester) =>
    tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));

class SyncPhone {
  SyncPhone._({
    required this.name,
    required this.helper,
    required this.remote,
    required this.auth,
    required this.account,
    required this.engine,
    required this.sync,
    required this.network,
    required this.sessions,
    required this.routineRepo,
    required this.library,
    required this.routines,
    required this.history,
    required this.goals,
    required this.installId,
    required Directory photos,
  }) : _photos = photos;

  /// A phone on [remote], with its own database, account service and
  /// install id (`install-<name>`). [prefs] go to its controllers; the
  /// preferences are one store per test, so a second phone gets none.
  /// [photoFiles] go with the account's erase, and [alsoStop] (the photo
  /// pass) is awaited after the engine stops, as `main` wires them.
  static Future<SyncPhone> open(
    String name, {
    required FakeSyncRemote remote,
    SharedPreferences? prefs,
    LibrarySeed library = LibrarySeed.empty,
    PhotoStorage? photoFiles,
    Future<void> Function()? alsoStop,
  }) async {
    sqfliteFfiInit();
    final helper = await DatabaseHelper.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
      library: library,
      singleInstance: false,
    );
    final db = helper.db;
    final photosDir = Directory.systemTemp.createTempSync('wt_sync_phone');
    final sessions = SessionRepository(db);
    final routineRepo = RoutineRepository(db);
    final libraryStore = LibraryStore(ExerciseRepository(db), PhotoService.forTesting(photosDir));
    final routines = RoutineStore(routineRepo, prefs: prefs);
    final history = HistoryStore(sessions);
    final goals = GoalStore(GoalRepository(db));
    await Future.wait([libraryStore.load(), routines.load(), history.load(), goals.load()]);
    // The controller's timers and the account follow the test's clock
    // (`testWidgets` moves it with `pump`); the engine stamps on the wall
    // clock, as the triggers do ([testRemote]).
    DateTime now() => clock.now();
    final engine = SyncEngine(
      store: SqliteSyncStore.forApp(db, library: () async => library),
      remote: remote,
      installIds: MemoryInstallIdStore('install-$name'),
      yieldToUi: () async {},
      // "Phone A" in the account's list of phones and as the backed-up one.
      describeDevice: () async => SyncDevice(name: 'Phone $name', platform: SyncDevice.android),
    );
    final installId = await SyncController.prepareInstall(engine);
    final auth = FakeAuthService(clock: now)..addAccount(email: syncEmail, password: syncPassword);
    late final SyncController sync;
    final account = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: FirestoreDataEraser(documents: remote, photoFiles: photoFiles),
      prefs: prefs,
      clock: now,
      stopSync: () async {
        await engine.detach();
        await alsoStop?.call();
      },
      eraseLocalData: () async {
        await engine.detach(eraseLocal: true);
        await sync.reloadAll();
      },
    );
    final network = ManualNetworkWatch();
    sync = SyncController(
      engine: engine,
      account: account,
      sessions: sessions,
      library: libraryStore,
      routines: routines,
      history: history,
      goals: goals,
      installId: installId,
      network: network,
      prefs: prefs,
      now: now,
      bodyDataOnPhone: () => SqliteSyncStore.hasBodyData(db),
    );
    await account.start();
    sync.start();
    return SyncPhone._(
      name: name,
      helper: helper,
      remote: remote,
      auth: auth,
      account: account,
      engine: engine,
      sync: sync,
      network: network,
      sessions: sessions,
      routineRepo: routineRepo,
      library: libraryStore,
      routines: routines,
      history: history,
      goals: goals,
      installId: installId!,
      photos: photosDir,
    );
  }

  final String name;
  final DatabaseHelper helper;
  final FakeSyncRemote remote;
  final FakeAuthService auth;
  final AccountController account;
  final SyncEngine engine;
  final SyncController sync;
  final ManualNetworkWatch network;
  final SessionRepository sessions;
  final RoutineRepository routineRepo;
  final LibraryStore library;
  final RoutineStore routines;
  final HistoryStore history;
  final GoalStore goals;
  final String installId;
  final Directory _photos;

  Database get db => helper.db;

  /// Agrees to backup (with [bodyData]) and signs in with email, as the
  /// account screen does.
  Future<void> signIn(WidgetTester tester, {bool bodyData = false}) async {
    await account.recordConsent(bodyData: bodyData);
    expect(await drive(tester, account.signInWithEmail(email: syncEmail, password: syncPassword)), isTrue);
  }

  /// Starts a workout as the launcher does: the row, then this phone as its
  /// writer.
  Future<String> startWorkout({String? routineId, String? name}) async {
    final id = const Uuid().v4();
    await sessions.insertSession(
      WorkoutSession(id: id, date: clock.now(), durationSeconds: 0, routineId: routineId, name: name),
    );
    await sync.workoutHooks.started(id);
    return id;
  }

  /// Logs a set as the workout does, and tells sync.
  Future<String> logSet(String sessionId, {int setNumber = 1, String exerciseId = 'seed-bench-press', int reps = 5}) async {
    final id = const Uuid().v4();
    await sessions.insertSet(SetEntry(
      id: id,
      sessionId: sessionId,
      exerciseId: exerciseId,
      actualReps: reps,
      actualWeight: 60,
      setNumber: setNumber,
      loggedAt: clock.now(),
    ));
    sync.workoutHooks.setSaved(sessionId);
    return id;
  }

  /// Finishes a workout as the controller does, then tells sync.
  Future<void> finishWorkout(String sessionId) async {
    await sessions.finishSession(sessionId, 1800, clock.now());
    await sync.workoutHooks.finished(sessionId);
  }

  Future<Routine> saveRoutine(String name, {String? id, List<String> exercises = const ['seed-bench-press']}) async {
    final rid = id ?? const Uuid().v4();
    final routine = Routine(id: rid, name: name, createdAt: clock.now());
    await routines.save(routine, [
      for (final (i, e) in exercises.indexed)
        RoutineExercise(
          id: '$rid-item-$i',
          routineId: rid,
          exerciseId: e,
          targetSets: 3,
          targetReps: 8,
          targetWeight: 60,
          orderInRoutine: i,
        ),
    ]);
    return routine;
  }

  /// Lets every sync, timer and write that is due run.
  static Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      await tester.idle();
    }
  }

  /// Stops the controller (its timers) and closes the database.
  Future<void> close() async {
    sync.dispose();
    account.dispose();
    auth.dispose();
    await network.dispose();
    await helper.close();
    if (_photos.existsSync()) _photos.deleteSync(recursive: true);
  }
}

/// The app on [SyncPhone] killed and opened again: its database, install
/// id store, sign-in and [prefs] stay, while the account and sync
/// controllers start afresh, so whatever they kept only in memory is gone.
/// The install id is read again, as `main` does. Close the phone it returns,
/// not this one.
extension SyncPhoneRelaunch on SyncPhone {
  Future<SyncPhone> relaunch({SharedPreferences? prefs}) async {
    sync.dispose();
    account.dispose();
    await network.dispose();
    final id = await SyncController.prepareInstall(engine) ?? installId;
    DateTime now() => clock.now();
    late final SyncController again;
    final signedIn = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: FirestoreDataEraser(documents: remote),
      prefs: prefs,
      clock: now,
      stopSync: engine.detach,
      eraseLocalData: () async {
        await engine.detach(eraseLocal: true);
        await again.reloadAll();
      },
    );
    final online = ManualNetworkWatch();
    again = SyncController(
      engine: engine,
      account: signedIn,
      sessions: sessions,
      library: library,
      routines: routines,
      history: history,
      goals: goals,
      installId: id,
      network: online,
      prefs: prefs,
      now: now,
      bodyDataOnPhone: () => SqliteSyncStore.hasBodyData(db),
    );
    await signedIn.start();
    again.start();
    return SyncPhone._(
      name: name,
      helper: helper,
      remote: remote,
      auth: auth,
      account: signedIn,
      engine: engine,
      sync: again,
      network: online,
      sessions: sessions,
      routineRepo: routineRepo,
      library: library,
      routines: routines,
      history: history,
      goals: goals,
      installId: id,
      photos: _photos,
    );
  }
}
