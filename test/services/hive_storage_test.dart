// P2's Hive stores (the favourites and the progress photos, with their
// image folder) as the P2 merge wired them through `AppStorage.register`:
// "Erase all data" empties them, the backup file carries them and restores
// or merges them, and a merge or delete of a custom exercise moves or drops
// its star.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/services/app_storage.dart';
import 'package:workout_tracker/services/backup/backup_archive.dart';
import 'package:workout_tracker/services/backup/backup_format.dart';
import 'package:workout_tracker/services/backup/backup_section.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/temporary_files.dart';
import 'package:workout_tracker/state/favorites_store.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/state/routine_sections_store.dart';

import '../support/harness.dart';

/// One phone: its own database file, documents folder and Hive boxes, with
/// the eraser and the backup registered as `main` registers them.
class _Phone {
  _Phone._(this.db, this.docs, this.favorites, this.photos, this.sections, this.eraser, this.backup);

  final Database db;
  final Directory docs;
  final FavoritesStore favorites;
  final ProgressPhotoStore photos;
  final RoutineSectionsStore sections;
  final DataEraser eraser;
  final BackupService backup;

  /// [photoBoxOpens] false starts the progress photos as a damaged box
  /// leaves them: in memory, saving off.
  static Future<_Phone> open(String name, {bool photoBoxOpens = true}) async {
    sqfliteFfiInit();
    final docs = await Directory.systemTemp.createTemp('wt_hive_$name');
    addTearDown(() => docs.delete(recursive: true));
    // A file each: in-memory databases are shared within a test.
    final helper = await DatabaseHelper.open(
        factory: databaseFactoryFfiNoIsolate, path: p.join(docs.path, DatabaseHelper.fileName));
    addTearDown(helper.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Future<Directory> sub(String folder) async => Directory(p.join(docs.path, folder));
    final machinePhotos = PhotoService.forTesting(docs);
    final backup = BackupService.standard(
      db: helper.db,
      prefs: prefs,
      machinePhotos: () async => machinePhotos.directory,
      shareDirectory: () => sub('share'),
      safetyDirectory: () => sub(BackupService.folder),
      runInBackground: runInPlace,
    );
    final eraser = DataEraser(
        db: helper.db, prefs: prefs, photos: machinePhotos, loadLibrary: () async => LibrarySeed.empty);
    final favorites = await openTestFavorites();
    final photos = await openTestProgressPhotos(docs, canSave: photoBoxOpens);
    final sections = await openTestRoutineSections();
    AppStorage.register(
      eraser: eraser,
      backup: backup,
      exports: CsvExportService(helper.db, directory: () => sub('exports')),
      routineFiles: RoutineShareFiles(directory: () => sub('routines')),
      temporaryFiles: TemporaryFiles(directory: () => sub('temporary')),
      favorites: favorites,
      progressPhotos: photos,
      routineSections: sections,
    );
    return _Phone._(helper.db, docs, favorites, photos, sections, eraser, backup);
  }

  /// Adds a progress photo whose image holds [content], taken on [day].
  Future<String> addPhoto(String content, DateTime day) async {
    final source = File(p.join(docs.path, 'picked-${content.hashCode}.jpg'))
      ..writeAsStringSync(content);
    final added = await photos.add([source.path], takenAt: day);
    source.deleteSync();
    return added.single.id;
  }

  /// Each photo's note and image content, by id.
  Map<String, (String?, String?)> get photoContents => {
        for (final photo in photos.photos)
          photo.id: (photo.note, photos.fileOf(photo)?.readAsStringSync()),
      };
}

Future<BackupPreview> _backupOf(_Phone phone) async {
  final file = await phone.backup.createBackup();
  return phone.backup.inspect(await file.file.readAsBytes());
}

void main() {
  test('Erase all data unstars everything and deletes every progress photo and image', () async {
    final phone = await _Phone.open('erase');
    await phone.favorites.toggle('seed-back-squat');
    await phone.favorites.toggle('seed-bench-press');
    final id = await phone.addPhoto('front', DateTime(2026, 9, 1));
    await phone.photos.setNote(id, 'Week 1');
    expect(phone.photos.directory.listSync(), hasLength(1));

    await phone.eraser.eraseAll();

    expect(phone.favorites.ids, isEmpty);
    expect(phone.photos.photos, isEmpty);
    expect(phone.photos.directory.existsSync(), isFalse, reason: 'the image folder is gone');
    expect(phone.eraser.stepNames,
        containsAll([AppStorage.favoritesStep, AppStorage.progressPhotosStep]));
    // The app carries on after an erase: the boxes are still open and work.
    await phone.favorites.toggle('seed-back-squat');
    await phone.addPhoto('after', DateTime(2026, 10, 1));
    expect((phone.favorites.length, phone.photos.length), (1, 1));
  });

  test('a backup carries the stars and the progress photos, and restoring it replaces '
      "this phone's", () async {
    final a = await _Phone.open('a');
    await a.favorites.toggle('seed-back-squat');
    await a.favorites.toggle('seed-bench-press');
    final front = await a.addPhoto('front', DateTime(2026, 9, 1, 12));
    await a.photos.setNote(front, 'Week 1');
    final side = await a.addPhoto('side', DateTime(2026, 9, 8, 12));
    final starred = {for (final id in a.favorites.ids) id: a.favorites.addedAt(id)};
    final backup = await _backupOf(a);
    expect(backup.backupCount(FavoritesStore.boxName), 2);
    expect(backup.backupCount(ProgressPhotoStore.boxName), 2);
    expect(backup.backupCount(AppStorage.progressPhotoFilesSection), 2);

    final b = await _Phone.open('b');
    await b.favorites.toggle('seed-leg-press');
    await b.addPhoto('mine', DateTime(2026, 10, 1));
    final preview = await b.backup.inspect(await (await a.backup.createBackup()).file.readAsBytes());
    expect(preview.currentCount(FavoritesStore.boxName), 1);
    expect(preview.currentCount(ProgressPhotoStore.boxName), 1);
    await b.backup.restore(preview);

    expect({for (final id in b.favorites.ids) id: b.favorites.addedAt(id)}, starred);
    expect(b.photoContents, {front: ('Week 1', 'front'), side: (null, 'side')});
    expect(b.photos.photos.map((ph) => ph.takenAt), [DateTime(2026, 9, 8, 12), DateTime(2026, 9, 1, 12)]);
    expect(b.photos.directory.listSync(), hasLength(2), reason: "b's own image is replaced too");
  });

  test("merging a backup adds the stars and photos this phone lacks and keeps its own", () async {
    final a = await _Phone.open('a');
    await a.favorites.toggle('seed-back-squat');
    final front = await a.addPhoto('front', DateTime(2026, 9, 1));
    final bytes = await (await a.backup.createBackup()).file.readAsBytes();

    final b = await _Phone.open('b');
    await b.favorites.toggle('seed-leg-press');
    final mine = await b.addPhoto('mine', DateTime(2026, 10, 1));
    final result = await b.backup.merge(await b.backup.inspect(bytes));
    expect(b.favorites.ids, {'seed-back-squat', 'seed-leg-press'});
    expect(b.photoContents, {mine: (null, 'mine'), front: (null, 'front')});
    expect((result.count(FavoritesStore.boxName), result.count(ProgressPhotoStore.boxName)), (1, 1));
    expect(result.count(AppStorage.progressPhotoFilesSection), 1);

    // Merging the same backup again adds nothing.
    final again = await b.backup.merge(await b.backup.inspect(bytes));
    expect(again.count(ProgressPhotoStore.boxName), 0);
    expect(again.count(AppStorage.progressPhotoFilesSection), 0);
    expect(b.photos.length, 2);
  });

  test("with the photo box in memory, a restore leaves this phone's images alone", () async {
    // The records of these images are in the .hive file that didn't open;
    // swapping the folder now would leave them pointing at nothing at the
    // next launch, and the backup's images without records.
    final a = await _Phone.open('a');
    await a.favorites.toggle('seed-back-squat');
    await a.addPhoto('front', DateTime(2026, 9, 1));
    final bytes = await (await a.backup.createBackup()).file.readAsBytes();

    final b = await _Phone.open('b', photoBoxOpens: false);
    final mine = File(p.join(b.photos.directory.path, '1.jpg'))
      ..createSync(recursive: true)
      ..writeAsStringSync('mine');
    for (final merge in [false, true]) {
      final preview = await b.backup.inspect(bytes);
      final restoring = merge ? b.backup.merge(preview) : b.backup.restore(preview);
      await expectLater(
          restoring,
          throwsA(isA<RestoreIncompleteException>().having((e) => e.failedSteps, 'failed',
              containsAll(['Progress photo images', 'Progress photos']))),
          reason: merge ? 'merge' : 'replace');
      expect(b.photos.directory.listSync().map((f) => p.basename(f.path)), ['1.jpg']);
      expect(mine.readAsStringSync(), 'mine');
      expect(Directory('${b.photos.directory.path}.restoring').existsSync(), isFalse);
    }
    expect(b.favorites.ids, {'seed-back-squat'}, reason: 'the rest restores as usual');
  });

  test('a progress photo record pointing outside its folder is refused before anything changes',
      () async {
    expect(() => ProgressPhotoStore.parse([
          {'id': 'x', 'imagePath': '../secrets.jpg', 'takenAt': 1},
        ]), throwsFormatException);
    expect(() => ProgressPhotoStore.parse([
          {'id': 'x', 'imagePath': 'progress/../../x.jpg', 'takenAt': 1},
        ]), throwsFormatException);
    expect(() => ProgressPhotoStore.parse([{'imagePath': 'progress/1.jpg', 'takenAt': 1}]),
        throwsFormatException, reason: 'no id');
    expect(ProgressPhotoStore.parse([
      {'id': 'x', 'imagePath': 'progress/1.jpg', 'takenAt': 1, 'note': null},
    ]).single.imagePath, 'progress/1.jpg');
    expect(() => FavoritesStore.parse({'a': 'yesterday'}), throwsFormatException);

    final phone = await _Phone.open('bad');
    final section = phone.backup.sections.firstWhere((s) => s.id == ProgressPhotoStore.boxName);
    BackupReader holding(Object? records) => BackupReader(BackupContents(
        manifest: const {}, json: {'${ProgressPhotoStore.boxName}.json': {'value': records}}, files: const {}));
    // The dry run refuses it, before the safety copy or any change.
    await expectLater(
        section.prepare(holding([{'id': 'x', 'imagePath': '/etc/passwd', 'takenAt': 1}]), version: 1),
        throwsA(isA<BackupDamagedException>()));
    final ready = await section.prepare(
        holding([{'id': 'x', 'imagePath': 'progress/1.jpg', 'takenAt': 1}]), version: 1);
    expect(ready.counts.single.value, 1);
    expect(phone.photos.photos, isEmpty, reason: 'prepare changes nothing');
  });

  group('stars follow the library', () {
    late LibraryStore library;
    late FavoritesStore favorites;

    setUp(() async {
      final db = (await openTestDatabase()).db;
      for (final id in ['row', 'row-2', 'band']) {
        await db.insert('exercises', {
          'id': id, 'name': 'Custom $id', 'muscle_group': 'Back', 'equipment_type': 'Cable',
          'is_custom': 1,
        });
      }
      library = LibraryStore(ExerciseRepository(db), PhotoService.forTesting());
      await library.load();
      favorites = await openTestFavorites();
      linkFavoritesToLibrary(library, favorites);
    });

    test('a merged exercise passes its star to the one it merged into', () async {
      await favorites.toggle('row');
      await library.mergeCustom('row', 'seed-seated-cable-row');
      expect(favorites.ids, {'seed-seated-cable-row'});
    });

    test('when both were starred, the earlier date is kept', () async {
      await favorites.toggle('row-2');
      final first = favorites.addedAt('row-2')!;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await favorites.toggle('row');
      await library.mergeCustom('row', 'row-2');
      expect(favorites.ids, {'row-2'});
      expect(favorites.addedAt('row-2'), first);
    });

    test('a deleted exercise loses its star', () async {
      await favorites.toggle('band');
      await favorites.toggle('seed-back-squat');
      await library.deleteCustom('band');
      expect(favorites.ids, {'seed-back-squat'});
    });
  });

  group("P5's routine sections box (a preference: erased, backed up)", () {
    test('Erase all data opens every section again', () async {
      final phone = await _Phone.open('sections-erase');
      await phone.sections.setCollapsed('mine', true);
      await phone.sections.setCollapsed('program:old', false, byDefault: true);
      expect(phone.sections.length, 2);
      await phone.eraser.eraseAll();
      expect(phone.sections.toJson(), isEmpty);
      expect(phone.eraser.stepNames, contains(AppStorage.routineSectionsStep));
      await phone.sections.setCollapsed('mine', true);
      expect(phone.sections.isCollapsed('mine'), isTrue, reason: 'the box still works');
    });

    test('a backup carries it; restoring replaces, merging adds what the phone lacks', () async {
      final a = await _Phone.open('sections-a');
      await a.sections.setCollapsed('mine', true);
      await a.sections.setCollapsed('folder:Summer', true);
      final bytes = await (await a.backup.createBackup()).file.readAsBytes();
      final preview = await a.backup.inspect(bytes);
      expect(preview.backupCount(RoutineSectionsStore.boxName), 2);

      final b = await _Phone.open('sections-b');
      await b.sections.setCollapsed('mine', false, byDefault: true);
      await b.sections.setCollapsed('program:p', true);
      await b.backup.merge(await b.backup.inspect(bytes));
      expect(b.sections.toJson(), {'mine': false, 'program:p': true, 'folder:Summer': true},
          reason: "the phone's own choice wins a merge");

      await b.backup.restore(await b.backup.inspect(bytes));
      expect(b.sections.toJson(), {'mine': true, 'folder:Summer': true});
    });

    test('parse refuses what it cannot write; prune forgets sections that are gone', () async {
      expect(() => RoutineSectionsStore.parse([1]), throwsFormatException);
      expect(() => RoutineSectionsStore.parse({'mine': 'yes'}), throwsFormatException);
      expect(() => RoutineSectionsStore.parse({'': true}), throwsFormatException);
      expect(RoutineSectionsStore.parse({'mine': true}), {'mine': true});

      final sections = await openTestRoutineSections();
      await sections.setCollapsed('mine', true);
      await sections.setCollapsed('program:gone', true);
      expect(await sections.prune({'mine', 'program:here'}), 1);
      expect(sections.toJson(), {'mine': true});
      expect(await sections.prune({'mine'}), 0);
    });
  });
}
