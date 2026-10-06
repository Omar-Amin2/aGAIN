// What plugins leave in the temporary folder: share_plus's copies of shared
// files and the file picker's copies of picked ones. "Erase all data"
// empties the folder, and a picked file's copy goes once it is read.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/temporary_files.dart';

void main() {
  late Directory root;
  late Directory temporary;

  setUp(() {
    root = Directory.systemTemp.createTempSync('wt_tmp');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    temporary = Directory(p.join(root.path, 'cache'))..createSync();
  });

  File write(String path, [String text = 'x']) =>
      File(p.join(path))..createSync(recursive: true)..writeAsStringSync(text);

  group('TemporaryFiles.clear', () {
    test('empties the folder, plugin copies and the app\'s own folders alike', () async {
      write(p.join(temporary.path, 'share_plus', 'backup.wtbackup'));
      write(p.join(temporary.path, '0b1c', 'strong.csv'));
      write(p.join(temporary.path, 'exports', 'workouts.csv'));
      write(p.join(temporary.path, 'loose.txt'));
      await TemporaryFiles(directory: () async => temporary).clear();
      expect(temporary.existsSync(), isTrue, reason: 'the folder itself is the platform\'s');
      expect(temporary.listSync(), isEmpty);
    });

    test('a missing folder is nothing to do', () async {
      final gone = Directory(p.join(root.path, 'never'));
      await expectLater(TemporaryFiles(directory: () async => gone).clear(), completes);
    });

    test('leaves what is outside the folder', () async {
      final kept = write(p.join(root.path, 'documents', 'machine_photos', 'a.jpg'));
      write(p.join(temporary.path, 'share_plus', 'a.csv'));
      await TemporaryFiles(directory: () async => temporary).clear();
      expect(kept.existsSync(), isTrue);
    });
  });

  group('SystemDocumentPicker.deleteTemporaryCopy', () {
    test('deletes the picker\'s copy and its emptied folder', () async {
      final copy = write(p.join(temporary.path, '7f3a-uuid', 'backup.wtbackup'));
      expect(await SystemDocumentPicker.deleteTemporaryCopy(copy.path, temporary), isTrue);
      expect(copy.existsSync(), isFalse);
      expect(Directory(p.join(temporary.path, '7f3a-uuid')).existsSync(), isFalse);
      expect(temporary.existsSync(), isTrue, reason: 'never the temporary folder itself');
    });

    test('keeps a folder that still holds something else', () async {
      final copy = write(p.join(temporary.path, 'picks', 'a.csv'));
      final other = write(p.join(temporary.path, 'picks', 'b.csv'));
      expect(await SystemDocumentPicker.deleteTemporaryCopy(copy.path, temporary), isTrue);
      expect(other.existsSync(), isTrue);
    });

    test('a copy straight in the folder goes, the folder stays', () async {
      final copy = write(p.join(temporary.path, 'a.csv'));
      expect(await SystemDocumentPicker.deleteTemporaryCopy(copy.path, temporary), isTrue);
      expect(copy.existsSync(), isFalse);
      expect(temporary.existsSync(), isTrue);
    });

    test('never touches the lifter\'s own file elsewhere (iOS Files, a path outside)', () async {
      final own = write(p.join(root.path, 'Documents', 'strong.csv'));
      expect(await SystemDocumentPicker.deleteTemporaryCopy(own.path, temporary), isFalse);
      expect(own.existsSync(), isTrue);
      // A path that only starts like the folder's.
      final lookalike = write('${temporary.path}-other${p.separator}a.csv');
      expect(await SystemDocumentPicker.deleteTemporaryCopy(lookalike.path, temporary), isFalse);
      expect(lookalike.existsSync(), isTrue);
    });

    test('an empty or missing path does nothing', () async {
      expect(await SystemDocumentPicker.deleteTemporaryCopy('', temporary), isFalse);
      expect(
          await SystemDocumentPicker.deleteTemporaryCopy(
              p.join(temporary.path, 'gone.csv'), temporary),
          isFalse);
    });
  });
}
