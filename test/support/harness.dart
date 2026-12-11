// Shared setup for widget and DB tests: the real app on an in-memory
// database, with fakes for everything that would reach outside the test
// (notifications, the wall clock, the network, Firebase and the store).
//
//   testWidgets('...', (tester) async {
//     final s = await pumpSession(tester);
//     await tester.tap(find.text('Log set 1'));
//     await tester.pump(const Duration(seconds: 30));
//     expect(s.alerts.calls, ['schedule 90s Back Squat']);
//   });
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/app.dart';
import 'package:workout_tracker/cloud/cloud_bootstrap.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/checkin_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/db/sqlite_sync_store.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/form_check_api.dart';
import 'package:workout_tracker/services/form_video_service.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/shared_photos.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_photo_storage.dart';
import 'package:workout_tracker/services/cloud/photo_backup.dart';
import 'package:workout_tracker/services/cloud/photo_sharing.dart';
import 'package:workout_tracker/services/image_shrinker.dart';
import 'package:workout_tracker/state/photo_backup_controller.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/main.dart' show appProviders, linkRestSoundToSettings, startCloudAfterFirstFrame;
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/block_weeks.dart';
import 'package:workout_tracker/services/app_storage.dart';
import 'package:workout_tracker/services/app_update.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/services/cloud/client_data.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/network_watch.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/file_sharer.dart';
import 'package:workout_tracker/services/import/import_service.dart';
import 'package:workout_tracker/services/legacy_auth_migration.dart';
import 'package:workout_tracker/services/health_exporter.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/services/app_links.dart';
import 'package:workout_tracker/services/opened_files.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/screen_awake.dart';
import 'package:workout_tracker/services/temporary_files.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/nutrition_profile.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/account_links.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/body_store.dart';
import 'package:workout_tracker/state/checkin_store.dart';
import 'package:workout_tracker/state/favorites_store.dart';
import 'package:workout_tracker/state/goal_store.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/routine_sections_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';
import 'package:workout_tracker/state/tips.dart';
import 'package:workout_tracker/state/sync_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/state/workout_live_activity.dart';
import 'package:workout_tracker/widgets/undo_snack.dart' show kUndoDuration;

import '../db/fixtures/schema_v3.dart';
import 'fake_live_activities.dart';

/// Logical size of an iPhone 13/14, as in `widget_test.dart`.
const phoneSize = Size(390, 844);

/// Records what the rest timer asks for instead of posting notifications.
/// Like the real service it only acts on a change: the same wish twice is
/// one call.
class FakeRestAlerts implements RestAlerts {
  /// Every end-alert change in order, e.g. `schedule 90s Back Squat`, then
  /// `cancel`. The seconds are from the call to the alert's end time; an
  /// alert on the heads-up channel (the app away) ends in ` hidden`.
  final calls = <String>[];

  /// The end alert wanted now; null when none is.
  RestEndAlert? end;

  /// When the alert that is scheduled right now ends; null when none is.
  DateTime? get endsAt => end?.endsAt;

  /// How far ahead [endsAt] was when it was scheduled, to the second.
  Duration? pending;

  /// The exercise named by the pending alert.
  String? pendingExercise;

  /// The lock-screen countdown wanted now, and every change to it
  /// (`show 90s Resting · Back Squat`, `note All sets done`, between rests
  /// `workout Back Squat` or `paused`, `hide`).
  RestOngoing? ongoing;
  final ongoingCalls = <String>[];

  /// How many times the notification prompt was shown.
  int permissionRequests = 0;

  /// What the prompt answers.
  bool grantPermission = true;

  /// What the OS reports about notifications before any prompt; null
  /// follows [grantPermission]. Once the prompt is answered the OS reports
  /// that answer, as a phone does: false here and true in [grantPermission]
  /// is a phone that was never asked.
  bool? notificationsShown;

  /// How many times the app's notification settings were opened.
  int settingsOpened = 0;

  /// When set, the prompt stays up until this completes.
  Completer<void>? permissionGate;

  /// How many times "Alarms & reminders" was opened, and what it ends with.
  int exactRequests = 0;
  bool exactAllowed = true;

  /// Whether the phone has the exact-alarm switch at all (Android 12+);
  /// false reads as iOS or an older Android, where the OS can't say.
  bool exactApplies = true;

  /// How many times the permissions were read.
  int permissionChecks = 0;

  /// How long the OS takes to say what it allows (a platform call's
  /// round trip); none by default.
  Duration statusDelay = Duration.zero;

  /// Each late check, and what it finds.
  final lateChecks = <DateTime>[];
  bool late = false;

  static Duration _ahead(DateTime at) =>
      Duration(seconds: (at.difference(clock.now()).inMilliseconds / 1000).round());

  @override
  void setEnd(RestEndAlert? alert) {
    if (alert == end) return;
    end = alert;
    if (alert == null) {
      calls.add('cancel');
      pending = null;
      pendingExercise = null;
      return;
    }
    final ahead = _ahead(alert.endsAt);
    final exercise = alert.exercise;
    calls.add('schedule ${ahead.inSeconds}s${exercise == null ? '' : ' $exercise'}${alert.inApp ? '' : ' hidden'}');
    pending = ahead;
    pendingExercise = exercise;
  }

  @override
  void setOngoing(RestOngoing? ongoing) {
    if (ongoing == this.ongoing) return;
    this.ongoing = ongoing;
    final endsAt = ongoing?.endsAt;
    ongoingCalls.add(switch (ongoing) {
      null => 'hide',
      _ when ongoing.paused => 'paused',
      _ when ongoing.isWorkout => 'workout ${ongoing.title}',
      _ when endsAt == null => 'note ${ongoing.title}',
      _ => 'show ${_ahead(endsAt).inSeconds}s ${ongoing.title}',
    });
  }

  @override
  Future<RestPermissionStatus> refreshPermissions() async {
    permissionChecks++;
    if (statusDelay > Duration.zero) await Future<void>.delayed(statusDelay);
    return RestPermissionStatus(
        notifications: notificationsShown ?? grantPermission, exact: exactApplies ? exactAllowed : null);
  }

  @override
  Future<bool> requestNotificationPermission() async {
    permissionRequests++;
    await permissionGate?.future;
    if (notificationsShown != null) notificationsShown = grantPermission;
    return grantPermission;
  }

  @override
  Future<bool> requestExactAlarms() async {
    exactRequests++;
    return exactAllowed;
  }

  @override
  Future<bool> openNotificationSettings() async {
    settingsOpened++;
    return true;
  }

  @override
  Future<bool> wasLate(DateTime endsAt) async {
    lateChecks.add(endsAt);
    return late;
  }

  /// Every change is on the "phone" at once.
  @override
  Future<void> get settled async {}

  final _actions = StreamController<RestAction>.broadcast();

  @override
  Stream<RestAction> get actions => _actions.stream;

  /// A lock-screen button's tap reaches the app's main isolate, as the
  /// port would hand it over. Whether anybody listened (`LiveWorkout`).
  bool tap(RestAction action) {
    final heard = _actions.hasListener;
    _actions.add(action);
    return heard;
  }

  /// A tap on button [kind] of the lock-screen countdown on show now (its
  /// payload), at [at] (now by default). Fails when the countdown isn't up
  /// or doesn't offer it.
  RestAction tapOngoing(RestActionKind kind, {DateTime? at}) {
    final shown = ongoing;
    if (shown == null) throw StateError('No lock-screen countdown is up');
    if (!shown.actions.any((a) => a.$1 == kind)) throw StateError('The countdown has no ${kind.id}');
    final action = RestAction(kind: kind, target: shown.target!, at: at ?? clock.now());
    tap(action);
    return action;
  }

  /// The sound the alerts were last given ([setSound]), and every change.
  RestAlertSound sound = RestAlertSound.fallback;
  final soundCalls = <RestAlertSound>[];

  @override
  void setSound(RestAlertSound sound) {
    if (sound == this.sound) return;
    this.sound = sound;
    soundCalls.add(sound);
  }

  /// Every sound played by Settings' picker, and whether it could play.
  final previews = <RestAlertSound>[];
  bool previewPlays = true;

  @override
  Future<bool> previewSound(RestAlertSound sound) async {
    previews.add(sound);
    return previewPlays;
  }
}

/// Records whether the screen is being kept on instead of reaching the
/// phone (`wakelock_plus`).
class FakeScreenAwake implements ScreenAwake {
  /// What the phone was last told; false until told anything.
  bool on = false;

  /// Every change, in order: `true` keeps the screen on, `false` lets it
  /// sleep.
  final calls = <bool>[];

  @override
  Future<void> setOn(bool on) async {
    this.on = on;
    calls.add(on);
  }
}

/// The cloud as on a phone where Firebase didn't start, so widget tests
/// never touch Firebase. The account and Pro run on fakes instead
/// ([FakeAuthService], [FakeBilling]).
class UnavailableCloud extends CloudBootstrap {
  UnavailableCloud() : super(initialize: () => throw StateError('No Firebase in tests'));

  @override
  CloudStatus get status => CloudStatus.unavailable;

  @override
  bool get isReady => false;

  @override
  Future<bool> start() async => false;

  @override
  Future<bool> get ready async => false;

  @override
  Future<bool> retry() async => false;
}

/// Records what would have gone to the share sheet.
class FakeFileSharer implements FileSharer {
  /// Each shared file's path, with the contents it had when shared.
  final shared = <(String path, List<int> bytes, String mimeType)>[];

  /// When set, sharing throws this.
  Object? error;

  /// What the lifter does with the sheet: by default, picks a target.
  ShareOutcome outcome = ShareOutcome.shared;

  @override
  Future<ShareOutcome> shareFile(File file,
      {required String mimeType, String? subject, Rect? origin}) async {
    if (error != null) throw error!;
    shared.add((file.path, file.readAsBytesSync(), mimeType));
    return outcome;
  }

  /// How many files each share held, in order.
  final shares = <int>[];

  @override
  Future<ShareOutcome> shareFiles(List<File> files,
      {required String mimeType, String? subject, Rect? origin}) async {
    if (error != null) throw error!;
    shares.add(files.length);
    for (final f in files) {
      shared.add((f.path, f.readAsBytesSync(), mimeType));
    }
    return outcome;
  }

  /// Each shared text, in order.
  final sharedText = <String>[];

  @override
  Future<ShareOutcome> shareText(String text, {String? subject, Rect? origin}) async {
    if (error != null) throw error!;
    sharedText.add(text);
    return outcome;
  }
}

/// Hands the import screen [next] instead of opening the system picker.
class FakeDocumentPicker implements DocumentPicker {
  /// What the next pick returns; null is a closed picker.
  PickedDocument? next;

  /// When set, picking throws this.
  Object? error;

  int picks = 0;

  /// The `maxBytes` the last pick was given.
  int? lastMaxBytes;

  @override
  Future<PickedDocument?> pickDocument({int? maxBytes}) async {
    picks++;
    lastMaxBytes = maxBytes;
    if (error != null) throw error!;
    final doc = next;
    if (doc != null && maxBytes != null && doc.bytes.length > maxBytes) throw DocumentTooLarge(doc.bytes.length);
    return doc;
  }
}

/// Runs a background computation in place: work on another isolate never
/// finishes under `testWidgets`' fake time.
Future<R> runInPlace<R>(FutureOr<R> Function() computation) async => computation();

/// A [SessionRepository] whose writes can be told to fail or to wait, for
/// the paths a real database rarely takes.
class FlakySessionRepository extends SessionRepository {
  FlakySessionRepository(super.db);

  bool failInsert = false;

  /// Read when each update starts, so one of two overlapping updates can
  /// fail.
  bool failUpdate = false;
  bool failFinish = false;
  bool failDelete = false;

  /// Deleting or putting back sets mid-workout (swipe, Undo).
  bool failDeleteSets = false;
  bool failRestore = false;

  /// Moving the start of a workout in progress (the Duration sheet).
  bool failUpdateStart = false;

  /// When set, each insert waits for it before writing: a slow disk.
  Completer<void>? insertGate;

  /// When set, each set update waits for it before writing.
  Completer<void>? updateGate;

  /// When set, finishing the session waits for it before writing.
  Completer<void>? finishGate;

  /// When set, putting sets back (Undo) waits for it before writing.
  Completer<void>? restoreGate;

  @override
  Future<void> insertSet(SetEntry e) async {
    await insertGate?.future;
    if (failInsert) throw StateError('insert failed (test)');
    return super.insertSet(e);
  }

  @override
  Future<void> updateSet(SetEntry e) async {
    final fail = failUpdate;
    await updateGate?.future;
    if (fail) throw StateError('update failed (test)');
    return super.updateSet(e);
  }

  @override
  Future<void> finishSession(String sessionId, int seconds, DateTime finishedAt,
      {int? pausedSeconds, DateTime? start, Map<String, int> occurrences = const {}}) async {
    await finishGate?.future;
    if (failFinish) throw StateError('finish failed (test)');
    // A past workout is moved to its day as it is finished.
    if (failTiming && start != null) throw StateError('timing update failed (test)');
    return super.finishSession(sessionId, seconds, finishedAt,
        pausedSeconds: pausedSeconds, start: start, occurrences: occurrences);
  }

  @override
  Future<void> deleteSets(List<String> setIds, List<SetEntry> renumbered) async {
    if (failDeleteSets) throw StateError('delete sets failed (test)');
    return super.deleteSets(setIds, renumbered);
  }

  @override
  Future<void> putBackSets(List<SetEntry> entries, List<SetEntry> renumbered) async {
    await restoreGate?.future;
    if (failRestore) throw StateError('restore failed (test)');
    return super.putBackSets(entries, renumbered);
  }

  @override
  Future<void> updateStart(String id, DateTime start, {int? pausedSeconds}) async {
    if (failUpdateStart) throw StateError('update start failed (test)');
    return super.updateStart(id, start, pausedSeconds: pausedSeconds);
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    if (failDelete) throw StateError('delete failed (test)');
    return super.deleteSession(sessionId);
  }

  /// Makes moving a workout (a new date or length, or a past workout to
  /// its day as it is finished) fail.
  bool failTiming = false;

  @override
  Future<void> updateTiming(String id, {DateTime? start, int? durationSeconds}) async {
    if (failTiming) throw StateError('timing update failed (test)');
    return super.updateTiming(id, start: start, durationSeconds: durationSeconds);
  }

  /// Makes saving a workout's notes fail.
  bool failNotes = false;

  @override
  Future<void> updateNotes(String id, String? notes) async {
    if (failNotes) throw StateError('notes update failed (test)');
    return super.updateNotes(id, notes);
  }
}

/// An [ExerciseRepository] whose writes can be told to fail.
class FlakyExerciseRepository extends ExerciseRepository {
  FlakyExerciseRepository(super.db);

  bool failInsert = false;
  bool failUpdate = false;

  /// When set, each notes or single-side update waits for it first.
  Completer<void>? updateGate;

  @override
  Future<void> insert(Exercise exercise) async {
    if (failInsert) throw StateError('insert failed (test)');
    return super.insert(exercise);
  }

  @override
  Future<void> updateDetails(Exercise e) async {
    await updateGate?.future;
    if (failUpdate) throw StateError('update failed (test)');
    return super.updateDetails(e);
  }
}

/// A [GoalRepository] whose inserts and updates can be told to fail.
class FlakyGoalRepository extends GoalRepository {
  FlakyGoalRepository(super.db);

  bool failInsert = false;
  bool failUpdate = false;

  @override
  Future<void> insert(Goal goal) async {
    if (failInsert) throw StateError('insert failed (test)');
    return super.insert(goal);
  }

  @override
  Future<void> update(Goal goal) async {
    if (failUpdate) throw StateError('update failed (test)');
    return super.update(goal);
  }
}

/// Test time for code that reads `clock.now()` (package:clock).
///
/// Inside [run], `clock.now()` starts at the given date ([defaultStart] if
/// none). Created inside `testWidgets` or `fakeAsync`, it also follows their
/// fake time, so `tester.pump(d)` moves it by d and fires the timers due on
/// the way. Elsewhere it stays frozen. [advance] jumps ahead without firing
/// timers, like a phone left locked.
class FakeClock {
  FakeClock([DateTime? start]) : this._(start ?? defaultStart, _fakeTimeOrNull());

  FakeClock._(this._start, this._outer) : _outerStart = _outer?.now();

  /// Monday 5 January 2026, 18:00: an ordinary evening workout.
  static final defaultStart = DateTime(2026, 1, 5, 18);

  /// The zone's clock when it is a fake one. `const Clock()` is the real
  /// system clock, which must not leak in.
  static Clock? _fakeTimeOrNull() => identical(clock, const Clock()) ? null : clock;

  final DateTime _start;
  final Clock? _outer;
  final DateTime? _outerStart;
  Duration _skipped = Duration.zero;

  DateTime now() {
    final outer = _outer;
    final followed = outer == null ? Duration.zero : outer.now().difference(_outerStart!);
    return _start.add(_skipped + followed);
  }

  void advance(Duration by) => _skipped += by;

  /// Runs [body] (and every timer and future it starts) on this clock.
  T run<T>(T Function() body) => withClock(Clock(now), body);
}

/// The bundled exercise library (`assets/data/exercises.json`), read once.
LibrarySeed get bundledLibrary =>
    _bundled ??= LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
LibrarySeed? _bundled;

/// A fresh database at the latest schema, in memory and closed when the test
/// ends. It runs on the test's own isolate, so it also works inside
/// `testWidgets`, where work on another isolate never completes.
///
/// sqflite keeps one open database per path, so a second call in the same
/// test returns the first database, unless [own]: then it is a database of
/// its own (another phone, in a test of two).
Future<DatabaseHelper> openTestDatabase({LibrarySeed library = LibrarySeed.empty, bool own = false}) async {
  sqfliteFfiInit();
  final helper = await DatabaseHelper.open(
    factory: databaseFactoryFfiNoIsolate,
    path: inMemoryDatabasePath,
    library: library,
    singleInstance: !own,
  );
  addTearDown(helper.close);
  return helper;
}

/// A database file at v3 (the last schema before P1) that [fill] wrote,
/// opened through the app's helper and so upgraded, as on a phone that
/// installed a new build over an old one. [prefs] gets what the upgrade
/// keeps outside the database (the old accounts' names). Closed and deleted
/// when the test ends.
Future<DatabaseHelper> openUpgradedV3Database(Future<void> Function(Database db) fill,
    {SharedPreferences? prefs}) async {
  sqfliteFfiInit();
  final dir = Directory.systemTemp.createTempSync('wt_v3_install');
  addTearDown(() => dir.deleteSync(recursive: true));
  final path = p.join(dir.path, DatabaseHelper.fileName);
  final old = await databaseFactoryFfiNoIsolate.openDatabase(path,
      options: OpenDatabaseOptions(
        version: 3,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          for (final s in schemaV3) {
            await db.execute(s);
          }
          await fill(db);
        },
      ));
  await old.close();
  final helper = await DatabaseHelper.open(factory: databaseFactoryFfiNoIsolate, path: path, prefs: prefs);
  addTearDown(helper.close);
  return helper;
}

var _favoritesBoxes = 0;

/// Favorites in a Hive box held in memory, closed when the test ends: no
/// file, so it works in `testWidgets`' fake time. Each call gets its own
/// box, so tests can't see each other's stars.
Future<FavoritesStore> openTestFavorites() async {
  final box = await Hive.openBox<dynamic>('test-favorites-${_favoritesBoxes++}',
      bytes: Uint8List(0));
  addTearDown(box.close);
  return FavoritesStore(box);
}

var _photoBoxes = 0;

/// Progress photos in a Hive box held in memory (closed when the test
/// ends), with their files in a fresh temporary folder (deleted then): the
/// documents folder of [pumpApp]'s `PhotoService`. [canSave] false is the
/// store a damaged box leaves.
Future<ProgressPhotoStore> openTestProgressPhotos(Directory documents, {bool canSave = true}) async {
  final box = await Hive.openBox<dynamic>('test-progress-photos-${_photoBoxes++}',
      bytes: Uint8List(0));
  addTearDown(box.close);
  return ProgressPhotoStore(box, documents, canSave: canSave);
}

var _sectionBoxes = 0;

/// The Routines tab's collapsed sections in a Hive box held in memory,
/// closed when the test ends.
Future<RoutineSectionsStore> openTestRoutineSections() async {
  final box = await Hive.openBox<dynamic>('test-routine-sections-${_sectionBoxes++}',
      bytes: Uint8List(0));
  addTearDown(box.close);
  return RoutineSectionsStore(box);
}

/// The running app from [pumpApp], with everything it was built from so
/// tests can arrange data and check what was saved.
class AppHarness {
  AppHarness._({
    required this.db,
    required this.prefs,
    required this.alerts,
    required this.sessions,
    required this.settings,
    required this.training,
    required this.library,
    required this.routines,
    required this.history,
    required this.goals,
    required this.body,
    required this.checkins,
    required this.cloud,
    required this.auth,
    required this.account,
    required this.billing,
    required this.pro,
    required this.remote,
    required this.syncEngine,
    required this.sync,
    required this.network,
    required this.sharer,
    required this.eraser,
    required this.photos,
    required this.picker,
    required this.importer,
    required this.backup,
    required this.favorites,
    required this.progressPhotos,
    required this.routineSections,
    required this.documents,
    required this.demos,
    required this.screenAwake,
    required this.push,
    required this.pushTokens,
    required this.events,
    required this.photoSharing,
    required this.photoFiles,
    required this.shrinker,
    this.liveActivities,
    this.cards,
  });

  final DatabaseHelper db;
  final SharedPreferences prefs;
  final FakeRestAlerts alerts;
  final SessionRepository sessions;
  final SettingsController settings;
  final TrainingProfile training;
  final LibraryStore library;
  final RoutineStore routines;
  final HistoryStore history;
  final GoalStore goals;

  /// Weigh-ins and tape measurements (Measures).
  final BodyStore body;

  /// The check-ins answered for a coach.
  final CheckinStore checkins;

  /// Always unavailable: see [UnavailableCloud].
  final CloudBootstrap cloud;

  /// The sign-in service behind [account]: add accounts or sign in with it.
  final FakeAuthService auth;

  /// The optional account (Settings › Back up & sync), as `main` makes it.
  final AccountController account;

  /// The test store behind [pro], in the US.
  final FakeBilling billing;
  final ProController pro;

  /// The in-memory Firestore sync and account deletion talk to.
  final FakeSyncRemote remote;

  /// Sync on this database ([testInstallId]), and the controller that runs
  /// it as in `main`; [network] is what `connectivity_plus` would report.
  final SyncEngine syncEngine;
  final SyncController sync;
  final ManualNetworkWatch network;

  final FakeFileSharer sharer;
  final DataEraser eraser;
  final PhotoService photos;

  /// What the import screen's "Choose CSV file" gets.
  final FakeDocumentPicker picker;
  final ImportService importer;

  /// Writes its files under [documents] (`share/`, `backups/`).
  final BackupService backup;

  final FavoritesStore favorites;
  final ProgressPhotoStore progressPhotos;

  /// The Routines tab's collapsed sections.
  final RoutineSectionsStore routineSections;

  /// The app's documents folder (temporary, deleted after the test): what
  /// [photos] and [progressPhotos] store in, and this test's own.
  final Directory documents;

  /// [documents], by the name the data tests use.
  Directory get photoDir => documents;

  /// The demo frames' cache: offline unless [pumpApp] was given one.
  final DemoService demos;

  /// Whether the workout screen keeps the screen on (H22).
  final FakeScreenAwake screenAwake;

  /// FCM and `users/{uid}/pushTokens`, in memory (coach-3).
  final PushMessaging push;
  final PushTokens pushTokens;

  /// `users/{uid}/coachEvents`, in memory (coach-3): the finished workouts the
  /// app told the coach of.
  final FakeCoachEvents events;

  /// Sharing progress photos with the coach (coach-4), on [photoFiles]
  /// (Cloud Storage in memory) and [remote], with an identity [shrinker].
  /// Photo backup itself isn't started in the harness: no backup row shows.
  final PhotoSharing photoSharing;
  final FakePhotoStorage photoFiles;
  final FakeImageShrinker shrinker;

  /// The iOS lock-screen card's service, on [cards]; null unless
  /// [pumpApp] was given a [FakeLiveActivities] (Android, and most tests).
  final LiveActivityService? liveActivities;

  /// What ActivityKit was asked, and the cards up.
  final FakeLiveActivities? cards;
}

/// The name [pumpApp] gives the lifter unless told otherwise.
const testLifterName = 'Test Lifter';

/// This install's sync id in [pumpApp] (sessions it starts carry it).
const testInstallId = 'install-test';

/// Builds the app the way `main` does, on an in-memory database with
/// [prefs] as the stored preferences, and shows it at [size] (logical
/// pixels). [seed] runs on the empty database before the stores load.
/// [v3Seed] instead fills a v3 database, which the app then upgrades
/// ([openUpgradedV3Database]): an install from before P1.
///
/// With [onboarded] (the default) the lifter is past Welcome, on the tabs,
/// and named [testLifterName] unless [prefs] says otherwise. Without it the
/// app starts as the preferences and data leave it: a fresh install shows
/// Welcome, and an install from before P1 (`auth.currentUserId` and data)
/// goes through `LegacyAuthMigration` as on a phone.
///
/// [sessionRepository], [exerciseRepository], [goalRepository] and
/// [programRepository] replace those repositories, e.g. with ones that fail
/// on purpose; [importService] replaces the importer. [imagePicker] stands in for the camera and photo
/// library. [librarySeed] is the exercise library to add to the 10 core
/// exercises ([bundledLibrary] for the app's own). [photoBoxOpens] false
/// starts the progress photos as a damaged box leaves them: in memory,
/// adding off.
///
/// The optional account and Pro start after the first frame, as in `main`,
/// on [FakeAuthService] and [FakeBilling]. With [accountsReady] false the
/// account behaves as on a phone where Firebase didn't start. [demos]
/// replaces the demo frames' cache, which is otherwise offline.
/// [openedFiles] is where files opened from other apps come from: the
/// platform's channel, which nothing answers, unless a test mocks it.
/// [liveActivities] stands in for ActivityKit: the app then keeps the
/// workout's iOS lock-screen card on it, as `main` does on iOS (the launch's
/// clean-up included). [updates] is what the update modal reads (Remote
/// Config in the app); without it the modal never shows. [syncRemote] is the
/// in-memory Firestore the app syncs with (a fresh one unless given), so a
/// [FakeCoachApi] given the same one writes where this phone pulls. [push]
/// and [pushTokens] are FCM and the token documents, a [FakePushMessaging]
/// and a [FakePushTokens] unless given; the app registers on them only while
/// Coach and backup are on.
/// [ownDatabase]: a database of this app's own, not the one an earlier
/// [pumpApp] of the test opened (another phone of a two-phone test).
Future<AppHarness> pumpApp(
  WidgetTester tester, {
  bool onboarded = true,
  bool accountsReady = true,
  Map<String, Object> prefs = const {},
  Size size = phoneSize,
  LibrarySeed librarySeed = LibrarySeed.empty,
  Future<void> Function(Database db)? seed,
  Future<void> Function(Database db)? v3Seed,
  SessionRepository Function(Database db)? sessionRepository,
  ExerciseRepository Function(Database db)? exerciseRepository,
  GoalRepository Function(Database db)? goalRepository,
  ProgramRepository Function(Database db)? programRepository,
  ImportService Function(Database db)? importService,
  ImagePicker? imagePicker,
  bool photoBoxOpens = true,
  DemoService? demos,
  OpenedFiles? openedFiles,
  AppLinkSource? appLinks,
  FakeLiveActivities? liveActivities,
  FakeHealthExporter? health,
  bool proOnSale = false,
  UpdateSource? updates,
  CoachGate Function(AccountController account)? coachGate,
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
  FakeSyncRemote? syncRemote,
  PushMessaging? push,
  PushTokens? pushTokens,
  FakeCoachEvents? coachEvents,
  FakePhotoStorage? photoFiles,
  void Function(FakeAuthService auth, FakeSyncRemote remote)? beforeLaunch,
  bool ownDatabase = false,
}) async {
  assert(seed == null || v3Seed == null, 'Seed one database, not both');
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({
    if (onboarded) SettingsController.displayNameKey: testLifterName,
    // First-time tips off unless a test turns them on (tips_test).
    Tips.enabledKey: false,
    // Onboarding's optional nutrition step off unless a test turns it on
    // (nutrition_screen_test).
    NutritionProfile.offeredKey: true,
    ...prefs,
  });
  final sharedPrefs = await SharedPreferences.getInstance();
  final dbHelper = v3Seed == null
      ? await openTestDatabase(library: librarySeed, own: ownDatabase)
      // A file, whose open waits on real I/O that fake time never finishes.
      : (await tester.runAsync(() => openUpgradedV3Database(v3Seed, prefs: sharedPrefs)))!;
  final db = dbHelper.db;
  await seed?.call(db);

  // Offline: every demo download fails, as in a gym with no signal.
  demos ??= DemoService(
    Directory(p.join(Directory.systemTemp.path, 'workout_tracker_test_demos')),
    MockClient((_) async => http.Response('', 404)),
  );
  // Its own folder, so erasing photos in one test can't touch another's.
  final documents = Directory.systemTemp.createTempSync('wt_documents');
  addTearDown(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    try {
      if (documents.existsSync()) documents.deleteSync(recursive: true);
    } on FileSystemException {
      // On Windows, Image.file's async codec can still hold a temp file open briefly.
    }
  });
  final photos = PhotoService.forTesting(documents, imagePicker);
  final alerts = FakeRestAlerts();
  final sessionRepo = sessionRepository?.call(db) ?? SessionRepository(db);
  // As `main` starts it on iOS: the card's buttons' taps kept while the app
  // wasn't running wait with the notifications' from here on.
  final cardService = liveActivities == null ? null : LiveActivityService(liveActivities);
  if (cardService != null) await keepCardTaps(cardService, RestStore(sharedPrefs));
  // Read when called, so they follow a FakeClock the test runs under.
  DateTime now() => clock.now();
  // Sync as `main` wires it, on an in-memory Firestore that enforces the
  // rules: never the real project. The engine and the remote stamp on the
  // wall clock, as the v7 triggers do (SQLite's own time), so a test's
  // FakeClock can't put one phone's edits on two clocks; the controller's
  // timers and lines follow the test's clock.
  final remote = syncRemote ?? FakeSyncRemote();
  final installIds = MemoryInstallIdStore(testInstallId);
  final syncEngine = SyncEngine(
    store: SqliteSyncStore.forApp(db, library: () async => LibrarySeed.empty),
    remote: remote,
    installIds: installIds,
    yieldToUi: () async {},
  );
  final installId = await SyncController.prepareInstall(syncEngine);
  // As `main` prunes: a workout a lock-screen set waits for stays, and one
  // with exercises put together.
  await sessionRepo.pruneEmptySessions(deviceId: installId, keep: {
    ...await RestStore(sharedPrefs).workoutsAwaitingSet(),
    ...SessionLayoutStore(sharedPrefs).withExercises(),
  });
  await sessionRepo.purgeDeleted();
  // Onboarded first, so [seed] data is a current lifter's, not a legacy
  // install's.
  final training = TrainingProfile(sharedPrefs);
  if (onboarded && !training.isOnboarded) await training.completeOnboarding();
  await LegacyAuthMigration.run(db, sharedPrefs);

  final settings = SettingsController(sharedPrefs, training: training);
  final library = LibraryStore(exerciseRepository?.call(db) ?? ExerciseRepository(db), photos);
  final routines = RoutineStore(RoutineRepository(db), programs: programRepository?.call(db), prefs: sharedPrefs)
    ..clientFolders = () => settings.coachSent.clientFolders;
  final history = HistoryStore(sessionRepo,
      awaitingSet: await settings.rest.workoutsAwaitingSet(), withExercises: settings.sessionLayouts.withExercises());
  final goals = GoalStore(goalRepository?.call(db) ?? GoalRepository(db));
  final body = BodyStore(BodyMeasurementRepository(db));
  final checkins = CheckinStore(CheckinRepository(db));
  final cloud = UnavailableCloud();
  final auth = FakeAuthService(clock: now);
  // A phone that is already signed in as it starts (a reinstall that kept
  // the sign-in).
  beforeLaunch?.call(auth, remote);
  late final SyncController sync;
  final account = AccountController(
    auth: auth,
    cloudReady: () async => accountsReady,
    eraser: FirestoreDataEraser(documents: remote),
    prefs: sharedPrefs,
    clock: now,
    stopSync: syncEngine.detach,
    eraseLocalData: () async {
      await syncEngine.detach(eraseLocal: true);
      await sync.reloadAll();
    },
  );
  final network = ManualNetworkWatch();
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
    prefs: sharedPrefs,
    now: now,
    bodyDataOnPhone: () => SqliteSyncStore.hasBodyData(db),
  );
  // Like a release build today: Pro isn't on sale until a test says so.
  final billing = FakeBilling(countryCode: 'US', clock: now, purchasesEnabled: proOnSale);
  final pro = ProController(
    billing: billing,
    cache: EntitlementCache(sharedPrefs),
    upsell: UpsellPolicy(sharedPrefs, clock: now),
    clock: now,
  );
  final unlinkPro = linkProToAccount(account, pro);
  addTearDown(() {
    unlinkPro();
    // The tree owns (and disposed) the sync controller.
    account.dispose();
    pro.dispose();
    auth.dispose();
    network.dispose();
  });
  await Future.wait([library.load(), routines.load(), history.load(), goals.load(), body.load(), checkins.load()]);
  final favorites = await openTestFavorites();
  final progressPhotos = await openTestProgressPhotos(documents, canSave: photoBoxOpens);
  final routineSections = await openTestRoutineSections();
  linkFavoritesToLibrary(library, favorites);
  addTearDown(linkBlockWeeks(routines: routines, history: history, pro: pro, library: library, settings: settings));
  final csvExport = CsvExportService(db,
      directory: () async => Directory(p.join(documents.path, 'exports')),
      runInBackground: runInPlace);
  final backup = BackupService.standard(
    db: db,
    prefs: sharedPrefs,
    machinePhotos: () async => photos.directory,
    shareDirectory: () async => Directory(p.join(documents.path, 'share')),
    safetyDirectory: () async => Directory(p.join(documents.path, BackupService.folder)),
    runInBackground: runInPlace,
  );
  final routineFiles =
      RoutineShareFiles(directory: () async => Directory(p.join(documents.path, 'routines')));
  final eraser = DataEraser(
      db: db, prefs: sharedPrefs, photos: photos, loadLibrary: () async => LibrarySeed.empty);
  // The app's own erase steps, on this test's folders.
  AppStorage.register(
    eraser: eraser,
    backup: backup,
    exports: csvExport,
    routineFiles: routineFiles,
    temporaryFiles:
        TemporaryFiles(directory: () async => Directory(p.join(documents.path, 'temporary'))),
    favorites: favorites,
    progressPhotos: progressPhotos,
    routineSections: routineSections,
    sync: syncEngine,
    pauseSync: sync.pausedWhile,
  );
  // As `main` adds it: a rest no timer holds (an earlier run's) goes too.
  eraser.addStep(RestStore.eraseStep, () => stopRest(alerts: alerts, store: settings.rest));
  // As `main` does on iOS: the cards an earlier run left.
  await cardService?.cleanUp({if (settings.restLockScreen) ...history.inProgress.map((s) => s.id)});
  final sharer = FakeFileSharer();
  final picker = FakeDocumentPicker();
  final importer = importService?.call(db) ?? ImportService(db, runInBackground: runInPlace);
  final screenAwake = FakeScreenAwake();
  // As `main` links them: the alerts follow Settings' sound.
  final unlinkSound = linkRestSoundToSettings(settings, alerts);
  addTearDown(unlinkSound);

  startCloudAfterFirstFrame(pro: pro, account: account, sync: sync);
  // Sharing photos needs photo backup's pass lock; the controller is not
  // started, so it never runs a pass here.
  coachEvents ??= FakeCoachEvents();
  // Storage: the phone's own unless one is given (two phones of one account,
  // or a client's images that the coach's fake reads).
  photoFiles ??= FakePhotoStorage();
  final shrinker = FakeImageShrinker();
  final photoSharing = PhotoSharing(
    store: progressPhotos,
    remote: remote,
    files: photoFiles,
    backup: PhotoBackupController(
      backup: PhotoBackup(store: progressPhotos, remote: remote, files: photoFiles, ledger: PhotoBackupLedger.memory()),
      account: account,
      sync: sync,
      proUsable: () => pro.earlyAccessUsable,
    ),
    shrinker: shrinker,
    events: coachEvents,
    installId: testInstallId,
    temp: Directory(p.join(documents.path, 'shared_photos')),
  );
  push ??= FakePushMessaging();
  pushTokens ??= FakePushTokens();
  // One set of links for the app and the coach's reads of its clients.
  final links = coachLinks ?? FakeCoachLinks();
  await tester.pumpWidget(MultiProvider(
    providers: appProviders(
      dbHelper: dbHelper,
      cloud: cloud,
      // A gate left on a failed check retries on a timer. A test that ends on
      // one must dispose the gate in its body: the pending-timer check runs
      // before addTearDown callbacks.
      coachGate: coachGate?.call(account),
      prefs: sharedPrefs,
      push: push,
      pushTokens: pushTokens,
      coachEvents: coachEvents,
      photoSharing: photoSharing,
      network: network,
      profiles: profiles,
      avatars: avatars,
      coachApi: coachApi,
      formCheckApi: formCheckApi,
      formVideos: formVideos,
      coachLinks: links,
      coachPrograms: coachPrograms,
      checkinRequests: checkinRequests,
      sharedPhotos: sharedPhotos,
      coachTemplates: coachTemplates,
      // The coach reads other accounts in the same in-memory Firestore, by
      // the links the app is given.
      clientData: clientData ??
          FakeClientData(
            remote,
            links: links is FakeCoachLinks ? links : FakeCoachLinks(),
            coachUid: () => account.user?.uid,
          ),
      photos: photos,
      demos: demos,
      restAlerts: alerts,
      sessionRepo: sessionRepo,
      profileRepo: ProfileRepository(db),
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
      fileSharer: sharer,
      importService: importer,
      documentPicker: picker,
      backup: backup,
      routineFiles: routineFiles,
      favorites: favorites,
      progressPhotos: progressPhotos,
      routineSections: routineSections,
      screenAwake: screenAwake,
      openedFiles: openedFiles,
      appLinks: appLinks ?? FakeAppLinks(),
      liveActivities: cardService,
      health: health == null ? null : HealthExport(sharedPrefs, health),
      updates: updates == null
          ? null
          : AppUpdateCheck(current: AppVersion.tryParse(AppInfo.version)!, source: updates, prefs: sharedPrefs),
    ),
    child: const WorkoutTrackerApp(),
  ));
  await tester.pumpAndSettle();

  return AppHarness._(
    db: dbHelper,
    prefs: sharedPrefs,
    alerts: alerts,
    sessions: sessionRepo,
    settings: settings,
    training: training,
    library: library,
    routines: routines,
    history: history,
    goals: goals,
    body: body,
    checkins: checkins,
    cloud: cloud,
    auth: auth,
    account: account,
    billing: billing,
    pro: pro,
    remote: remote,
    syncEngine: syncEngine,
    sync: sync,
    network: network,
    sharer: sharer,
    eraser: eraser,
    photos: photos,
    picker: picker,
    importer: importer,
    backup: backup,
    favorites: favorites,
    progressPhotos: progressPhotos,
    routineSections: routineSections,
    documents: documents,
    demos: demos,
    screenAwake: screenAwake,
    push: push,
    pushTokens: pushTokens,
    events: coachEvents,
    photoSharing: photoSharing,
    photoFiles: photoFiles,
    shrinker: shrinker,
    liveActivities: cardService,
    cards: liveActivities,
  );
}

/// Welcome's "Get started", then Skip on the first question: past
/// onboarding at Intermediate, on the tabs, as a fresh install that wants
/// none of it.
Future<void> skipOnboardingFromWelcome(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Get started'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Get started'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Skip'));
  await tester.pumpAndSettle();
}

/// The routine [pumpSession] starts unless told otherwise.
final testRoutine = Routine(id: 'routine-legs', name: 'Legs', createdAt: DateTime(2026));

/// Back Squat 3 × 5 at 100 kg with 1:30 rest.
const testRoutineItems = [
  RoutineExercise(
    id: 'item-squat',
    routineId: 'routine-legs',
    exerciseId: 'seed-back-squat',
    targetSets: 3,
    targetReps: 5,
    targetWeight: 100,
    orderInRoutine: 0,
    restSeconds: 90,
  ),
];

/// A workout in progress on top of [pumpApp].
class SessionHarness {
  SessionHarness._(this._tester, this.app, this.controller);

  final WidgetTester _tester;
  final AppHarness app;
  final ActiveSessionController controller;

  FakeRestAlerts get alerts => app.alerts;

  /// The session screen's rest timer.
  RestTimerController get rest => _tester
      .element(find
          .descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scaffold))
          .first)
      .read<RestTimerController>();
}

/// Starts a workout through `startWorkout`, as the app does, and waits for
/// the session screen. It saves and runs [routine] with [items] (by default
/// [testRoutine]: Back Squat 3 × 5 at 100 kg); [freeform] starts an empty
/// workout instead. [beforeStart] runs once the routine is saved, just
/// before the workout starts (e.g. to add the history it pre-fills from).
/// The other arguments go to [pumpApp].
///
/// Unless [firstWorkout], the lifter has answered the rest-alert card
/// before (`rest.permissionAsked`), as on every workout after the first,
/// so it doesn't take the top of the list; [prefs] can still say
/// otherwise. [librarySeed] is [pumpApp]'s ([bundledLibrary] gives the
/// core exercises their instructions and demos).
Future<SessionHarness> pumpSession(
  WidgetTester tester, {
  Routine? routine,
  List<RoutineExercise>? items,
  bool freeform = false,
  bool firstWorkout = false,
  Map<String, Object> prefs = const {},
  Size size = phoneSize,
  Future<void> Function(Database db)? seed,
  SessionRepository Function(Database db)? sessionRepository,
  Future<void> Function(AppHarness app)? beforeStart,
  OpenedFiles? openedFiles,
  LibrarySeed librarySeed = LibrarySeed.empty,
  DemoService? demos,
  FakeLiveActivities? liveActivities,
  FakeHealthExporter? health,
}) async {
  final app = await pumpApp(tester,
      prefs: {
        if (!firstWorkout) RestStore.permissionAskedKey: true,
        ...prefs,
      },
      size: size,
      seed: seed,
      sessionRepository: sessionRepository,
      openedFiles: openedFiles,
      librarySeed: librarySeed,
      demos: demos,
      liveActivities: liveActivities,
      health: health);
  Routine? run;
  if (!freeform) {
    run = routine ?? testRoutine;
    await app.routines.save(run, items ?? testRoutineItems);
  }
  await beforeStart?.call(app);
  // Not awaited: it completes only when the session screen closes.
  unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: run));
  await tester.pumpAndSettle();

  final screen = find.byType(ActiveSessionScreen);
  expect(screen, findsOneWidget, reason: 'startWorkout should open the session screen');
  return SessionHarness._(tester, app, tester.widget<ActiveSessionScreen>(screen).controller);
}

/// Leaves the workout summary that finishing a workout opens: Done, back
/// to the tabs.
Future<void> leaveSummary(WidgetTester tester) async {
  expect(find.byType(WorkoutSummaryScreen), findsOneWidget, reason: 'finishing opens the summary');
  await tester.tap(find.text('Done'));
  await tester.pumpAndSettle();
  expect(find.byType(MainShell), findsOneWidget);
}

/// Scrolls to the end of the workout's list and taps "Discard workout"
/// (H11), then when [confirm] the sheet's "Discard workout" (a workout with
/// sets asks first, as the bar's Discard does) and lets its Undo run out,
/// so the workout is deleted. A snackbar still up (a failed discard's) goes
/// first: the end of the list sits right above the dock, where snackbars
/// show.
Future<void> discardFromList(WidgetTester tester, {bool confirm = true}) async {
  final button = find.text('Discard workout');
  await tester.scrollUntilVisible(button, 300, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(button);
  ScaffoldMessenger.maybeOf(tester.element(button))?.removeCurrentSnackBar();
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  if (!confirm) return;
  expect(find.text('Discard workout'), findsNWidgets(2), reason: "the list's and the sheet's");
  await tester.tap(find.text('Discard workout').last);
  await tester.pumpAndSettle();
  await tester.pump(kUndoDuration);
  await tester.pumpAndSettle();
}

/// The Progress tab on [segment] (History, Trends or Measures), as the
/// app's own links open it (owner, 17 Oct: History and Trends are pages of
/// the Progress tab now, and Measures is its third).
Future<void> openProgress(WidgetTester tester, ProgressSegment segment) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first), segment);
  await tester.pumpAndSettle();
}
