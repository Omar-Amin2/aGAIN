// The storage registry (`AppStorage`): everything the app keeps outside the
// database and the preferences is emptied by "Erase all data" and carried
// by the backup file and Android Auto Backup, or says why not. Storage a
// later branch adds fails here until it is wired, as P2's `favorites` and
// `progress_photos` boxes and its progress photo folder did until the P2
// merge.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/services/app_storage.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/memory_sync_store.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/temporary_files.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/favorites_store.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/routine_sections_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';

import '../support/harness.dart';

/// What finds a storage folder or opens a box: path_provider and Hive.
final _opensStorage = RegExp(r'\b(getApplicationDocumentsDirectory|getApplicationSupportDirectory|'
    r'getApplicationCacheDirectory|getLibraryDirectory|getTemporaryDirectory|'
    r'getExternalStorageDirectory|getExternalStorageDirectories|getExternalCacheDirectories|'
    r'getDownloadsDirectory|initFlutter|openBox|openLazyBox|openIsolatedBox|Hive\.init)\b');

/// The `lib/` files (relative to it) whose code, comments aside, opens
/// storage.
Set<String> _storageOpeners() => {
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') &&
            _opensStorage.hasMatch(f
                .readAsLinesSync()
                .where((l) => !l.trimLeft().startsWith('//'))
                .join('\n')))
          p.split(p.relative(f.path, from: 'lib')).join('/'),
    }..remove('services/app_storage.dart');

void main() {
  test('every file that finds a storage folder or opens a Hive box is listed', () {
    final owners = {for (final e in AppStorage.entries) e.owner};
    final openers = _storageOpeners();
    expect(openers, isNotEmpty, reason: 'the scan reads lib/');
    expect(openers.difference(owners), isEmpty,
        reason: 'list each in AppStorage.entries, with its erase step and backup section '
            '(or why not), and register them in AppStorage.register');
    expect(owners.difference(openers), isEmpty,
        reason: 'an entry whose file no longer opens storage');
  });

  test('each entry is erased and backed up, or says why not, and the app registers both',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = (await openTestDatabase()).db;
    final dir = Directory.systemTemp.createTempSync('wt_storage');
    addTearDown(() => dir.deleteSync(recursive: true));
    Future<Directory> sub(String name) async => Directory(p.join(dir.path, name));
    final photos = PhotoService.forTesting(dir);
    final backup = BackupService.standard(
        db: db, prefs: prefs, machinePhotos: () async => photos.directory);
    final eraser = DataEraser(
        db: db, prefs: prefs, photos: photos, loadLibrary: () async => LibrarySeed.empty);
    AppStorage.register(
      eraser: eraser,
      backup: backup,
      exports: CsvExportService(db, directory: () => sub('exports')),
      routineFiles: RoutineShareFiles(directory: () => sub('routines')),
      temporaryFiles: TemporaryFiles(directory: () => sub('temporary')),
      favorites: await openTestFavorites(),
      progressPhotos: await openTestProgressPhotos(dir),
      routineSections: await openTestRoutineSections(),
    );

    final steps = eraser.stepNames;
    final sections = {for (final s in backup.sections) s.id};
    String rules(String name) => File('android/app/src/main/res/xml/$name').readAsStringSync();
    // Android 12+'s two lists, and the one list of Android 11 and below.
    final extraction = rules('data_extraction_rules.xml');
    String part(String tag) =>
        RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(extraction)!.group(1)!;
    final lists = {
      'Drive backup (API 31+)': part('cloud-backup'),
      'device transfer (API 31+)': part('device-transfer'),
      'backup_rules.xml (API 30 and below)': rules('backup_rules.xml'),
    };
    for (final e in AppStorage.entries) {
      if (e.eraseStep == null ||
          e.backupSection == null ||
          e.autoBackup != AutoBackupScope.all) {
        expect(e.why, isNotNull, reason: '${e.owner} says why it is left out');
      }
      if (e.eraseStep case final step?) expect(steps, contains(step), reason: e.owner);
      if (e.backupSection case final section?) {
        expect(sections, contains(section), reason: e.owner);
        expect(e.autoBackupPath, isNotNull, reason: '${e.owner}: Auto Backup carries it too');
        final include = '<include domain="root" path="${e.autoBackupPath}" />';
        for (final MapEntry(key: list, value: xml) in lists.entries) {
          final carried = e.autoBackup == AutoBackupScope.all || list.startsWith('device');
          expect(xml.contains(include), carried,
              reason: '${e.autoBackupPath} ${carried ? 'in' : 'left out of'} $list');
        }
      }
    }
    // Nothing registered that no entry explains.
    final named = {for (final e in AppStorage.entries) ?e.eraseStep};
    expect(steps.toSet().difference({...named, DataEraser.preferencesStep}), isEmpty);
    expect(sections.difference({'database', 'preferences', ...{
      for (final e in AppStorage.entries) ?e.backupSection,
    }}), isEmpty);
  });

  test('each Hive box is a file of its own name in the documents folder, and stays on the '
      'phone as far as sync goes', () {
    final boxes = [for (final e in AppStorage.entries) if (e.hiveBox != null) e];
    expect({for (final e in boxes) e.hiveBox},
        {FavoritesStore.boxName, ProgressPhotoStore.boxName, RoutineSectionsStore.boxName});
    for (final e in boxes) {
      // Hive.initFlutter's home is path_provider's documents folder.
      if (e.autoBackupPath != null) expect(e.autoBackupPath, 'app_flutter/${e.hiveBox}.hive');
      expect(SyncSchema.localOnlyStores, contains(e.hiveBox),
          reason: 'sync only reads SQLite: say why ${e.hiveBox} stays local, or sync it');
    }
    expect(SyncSchema.localOnlyStores.keys.toSet(), {for (final e in boxes) e.hiveBox},
        reason: 'a local-only store no entry lists');
  });

  test('the progress photo folder entry is where the store keeps its images', () async {
    final dir = Directory.systemTemp.createTempSync('wt_storage');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = await openTestProgressPhotos(dir);
    expect(store.directory.path, p.join(dir.path, ProgressPhotoStore.folder));
    final folder = AppStorage.entries
        .firstWhere((e) => e.backupSection == AppStorage.progressPhotoFilesSection);
    expect(folder.autoBackupPath, 'app_flutter/${ProgressPhotoStore.folder}');
    expect(folder.eraseStep, AppStorage.progressPhotosStep);
  });

  group('the cloud merge', () {
    Future<(DataEraser, SharedPreferences)> registered({SyncEngine? sync}) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = (await openTestDatabase()).db;
      final dir = Directory.systemTemp.createTempSync('wt_storage');
      addTearDown(() => dir.deleteSync(recursive: true));
      Future<Directory> sub(String name) async => Directory(p.join(dir.path, name));
      final photos = PhotoService.forTesting(dir);
      final eraser = DataEraser(
          db: db, prefs: prefs, photos: photos, loadLibrary: () async => LibrarySeed.empty);
      AppStorage.register(
        eraser: eraser,
        backup: BackupService.standard(
            db: db, prefs: prefs, machinePhotos: () async => photos.directory,
            shareDirectory: () => sub('share'), safetyDirectory: () => sub('backups')),
        exports: CsvExportService(db, directory: () => sub('exports')),
        routineFiles: RoutineShareFiles(directory: () => sub('routines')),
        temporaryFiles: TemporaryFiles(directory: () => sub('temporary')),
        favorites: await openTestFavorites(),
        progressPhotos: await openTestProgressPhotos(dir),
        routineSections: await openTestRoutineSections(),
        sync: sync,
      );
      return (eraser, prefs);
    }

    test("the erase keeps the account's, the consent's and Pro's preferences, and only those",
        () async {
      final (eraser, prefs) = await registered();
      await prefs.setString(AccountController.kAccountUid, 'u1');
      await prefs.setString(AccountController.kCloudErasePending, 'u1');
      await prefs.setString(AccountController.kDeletePending, 'u1');
      await CloudConsentStore(prefs).save(CloudConsent(
          version: CloudConsent.currentVersion, cloudAt: DateTime(2026, 10), bodyDataAt: DateTime(2026, 10)));
      await prefs.setString(EntitlementCache.kStore, '{}');
      await prefs.setInt(EntitlementCache.kPreviewStartedAt, 1);
      final kept = prefs.getKeys();
      await prefs.setInt(UpsellPolicy.kLaunches, 4);
      await prefs.setString('settings.unit', 'lb');
      await prefs.setString('profile.displayName', 'Mona');
      // P3's: its settings, the plates drawing, an open workout's tables and
      // the nudge bookkeeping all go with the workouts.
      await prefs.setString('settings.prefillFrom', 'routineTarget');
      await prefs.setString('settings.effortScale', 'rir');
      await prefs.setBool('session.platesExpanded', true);
      await prefs.setString(SessionLayoutStore.keyFor('open'), '{}');
      await prefs.setString(NudgeQueue.kLastShownDay, '2026-10-06');
      // P4's: its switches, the rest under way, a workout's rest edits, the
      // permission flow's flags and a nudge waiting for a screen.
      await prefs.setBool('settings.restTimersEnabled', false);
      await prefs.setBool('settings.restLockScreen', false);
      await prefs.setBool('settings.keepScreenAwake', false);
      await prefs.setBool('settings.compactRestBar', true);
      await prefs.setString(RestStore.activeKey, '{}');
      await prefs.setString(RestStore.sessionPlanKey('open'), '{}');
      await prefs.setBool(RestStore.permissionAskedKey, true);
      await prefs.setBool(RestStore.exactAskedKey, true);
      await prefs.setBool(RestStore.lateAlertSeenKey, true);
      await prefs.setBool(RestStore.permissionDeclinedKey, true);
      await prefs.setStringList(NudgeQueue.kRequested, ['lateRestAlerts']);
      // P7's: the rest-over sound and vibration, the lock screen's kept
      // taps and the rest generation.
      await prefs.setString('settings.restSound', 'bell');
      await prefs.setBool('settings.restVibrate', false);
      await prefs.setStringList(RestStore.actionQueueKey, ['{}']);
      await prefs.setInt(RestStore.generationKey, 3);
      // P5a's (main into p7): the level, onboarding's answers, a step, a flag
      // set by hand and the level-up prompt's state go with the lifter.
      await prefs.setString('training.level', 'beginner');
      await prefs.setInt('training.onboardedAt', 1);
      await prefs.setInt('training.daysPerWeek', 4);
      await prefs.setString('training.equipment', 'dumbbells');
      await prefs.setDouble('training.dumbbellStepKg', 2.0);
      await prefs.setBool('training.flag.restControls', true);
      await prefs.setString('training.effortScale', 'rir');
      await prefs.setInt('training.levelUp.snoozedUntil', 5);
      // P5b's (main into p5b): the suggestions answer, asked, and the cards
      // shown at a level and the last switch down.
      await prefs.setBool('training.suggestOwnRoutines', true);
      await prefs.setBool('training.suggestOwnRoutinesAsked', true);
      await prefs.setInt('training.levelUp.count.beginner', 1);
      await prefs.setInt('training.levelUp.switchedDownAt', 7);

      await eraser.eraseAll();

      expect(prefs.getKeys(), kept, reason: AppStorage.keptPreferences.values.join('; '));
      expect(CloudConsentStore(prefs).read()?.isCurrent, isTrue);
    });

    test('with a sync engine, sync is stopped before the database and named', () async {
      final engine = SyncEngine(
          store: MemorySyncStore(), remote: FakeSyncRemote(), installIds: MemoryInstallIdStore('i'));
      final (eraser, _) = await registered(sync: engine);
      expect(eraser.stepNames.first, AppStorage.syncStep);
      final (without, _) = await registered();
      expect(without.stepNames, isNot(contains(AppStorage.syncStep)), reason: 'main has no engine yet');
    });
  });
}
