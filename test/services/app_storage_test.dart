// The storage registry (`AppStorage`): everything the app keeps outside the
// database and the preferences is emptied by "Erase all data" and carried
// by the backup file and Android Auto Backup, or says why not. Storage a
// later branch adds (P2's `favorites` and `progress_photos` boxes, its
// progress photo folder) fails here until it is wired.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/services/app_storage.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/temporary_files.dart';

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
    );

    final steps = eraser.stepNames;
    final sections = {for (final s in backup.sections) s.id};
    final rules = [
      for (final name in ['data_extraction_rules.xml', 'backup_rules.xml'])
        (name, File('android/app/src/main/res/xml/$name').readAsStringSync()),
    ];
    for (final e in AppStorage.entries) {
      if (e.eraseStep == null || e.backupSection == null) {
        expect(e.why, isNotNull, reason: '${e.owner} says why it is left out');
      }
      if (e.eraseStep case final step?) expect(steps, contains(step), reason: e.owner);
      if (e.backupSection case final section?) {
        expect(sections, contains(section), reason: e.owner);
        expect(e.autoBackupPath, isNotNull, reason: '${e.owner}: Auto Backup carries it too');
        for (final (name, xml) in rules) {
          expect(xml, contains('<include domain="root" path="${e.autoBackupPath}" />'),
              reason: '${e.owner} in $name');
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
}
