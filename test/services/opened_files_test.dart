// Files another app opens in this one (P7): what the platform's channel
// sends, telling a routine from a backup, and `PlatformOpenedFiles` on a
// fake `workout_tracker/open_file` channel.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/services/backup/backup_archive.dart';
import 'package:workout_tracker/services/backup/backup_format.dart';
import 'package:workout_tracker/services/opened_files.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/utils/units.dart';

const _routine = SharedRoutine(name: 'Back Day', exercises: [
  SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
      equipment: 'Cable', sets: 3, reps: 10),
]);

/// A real (empty) backup's bytes.
Uint8List _backupBytes(Directory dir) {
  final path = p.join(dir.path, 'b.wtbackup');
  BackupArchive.write(path, {'format': BackupFormat.id}, const []);
  return File(path).readAsBytesSync();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('wt_opened'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('what the channel sends', () {
    test('a copy, or why there is none', () {
      expect(OpenedFile.fromChannel({'name': 'Push.wtroutine', 'path': '/c/1/Push.wtroutine'}),
          const OpenedFile(name: 'Push.wtroutine', path: '/c/1/Push.wtroutine'));
      expect(OpenedFile.fromChannel({'name': 'big.wtbackup', 'error': 'too_large'}),
          const OpenedFile(name: 'big.wtbackup', error: OpenedFileError.tooLarge));
      expect(OpenedFile.fromChannel({'name': 'x', 'error': 'unreadable'})!.error, OpenedFileError.unreadable);
      expect(OpenedFile.fromChannel({'name': 'x', 'error': 'something new'})!.error,
          OpenedFileError.unreadable, reason: 'an error this build doesn\'t know is still an error');
    });

    test('a missing name comes from the path; junk is nothing', () {
      expect(OpenedFile.fromChannel({'path': '/c/1/Legs.wtroutine'})!.name, 'Legs.wtroutine');
      expect(OpenedFile.fromChannel({'name': '  ', 'path': '/c/1/a.wtbackup'})!.name, 'a.wtbackup');
      expect(OpenedFile.fromChannel({'error': 'unreadable'})!.name, 'the file');
      expect(OpenedFile.fromChannel(null), isNull);
      expect(OpenedFile.fromChannel('a string'), isNull);
      expect(OpenedFile.fromChannel({'name': 'a'}), isNull, reason: 'no path and no error');
      expect(OpenedFile.fromChannel({'name': 'a', 'path': ''}), isNull);
    });
  });

  group('what an opened file is', () {
    test('by its name first, in any case', () {
      expect(OpenedFileKind.of('Push.wtroutine', Uint8List(0)), OpenedFileKind.routine);
      expect(OpenedFileKind.of('PUSH.WTROUTINE', Uint8List(0)), OpenedFileKind.routine);
      expect(OpenedFileKind.of('phone.wtbackup', Uint8List(0)), OpenedFileKind.backup);
    });

    test('else by its content: chat apps rename files or drop the name', () {
      final backup = _backupBytes(dir);
      expect(OpenedFileKind.of('document', backup), OpenedFileKind.backup);
      expect(OpenedFileKind.of('IMG-2026-WA0001.zip', backup), OpenedFileKind.backup);
      expect(OpenedFileKind.of('1234', Uint8List.fromList(_routine.encodeFile())), OpenedFileKind.routine);
      expect(OpenedFileKind.of('message.txt', Uint8List.fromList(utf8.encode(_routine.encodeText(WeightUnit.kg)))),
          OpenedFileKind.routine, reason: 'the message, saved as text');
    });

    test('a routine by its content only when the whole file was read', () {
      final text = Uint8List.fromList(_routine.encodeFile());
      expect(OpenedFileKind.of('1234', text, size: text.length), OpenedFileKind.routine);
      expect(OpenedFileKind.of('1234', text, size: text.length + 1), OpenedFileKind.other,
          reason: 'only its start: bigger than any routine');
      // A backup is told by its start whatever its size.
      expect(OpenedFileKind.of('document', _backupBytes(dir), size: 1 << 30), OpenedFileKind.backup);
    });

    test('a Strong, Hevy or own export by its header, whatever its name; another CSV is other', () {
      Uint8List text(String s) => Uint8List.fromList(utf8.encode(s));
      for (final (name, header) in [
        ('strong.csv', 'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps\n2024-01-15 07:05:12,'),
        ('workout_data.csv', '"title","start_time","end_time","exercise_title","set_type","weight_kg","reps"\n'),
        ('aGAIN.csv', '\uFEFFworkout_id,workout_name,start_time,exercise_id,exercise_name\n'),
        ('1234', 'Date;Workout Name;Exercise Name;Set Order;Weight;Reps\r\n'),
      ]) {
        expect(OpenedFileKind.of(name, text(header)), OpenedFileKind.workoutCsv, reason: name);
      }
      // A cut of a large export is told by its first line.
      expect(OpenedFileKind.of('big.csv', text('Date,Exercise Name,Set Order\n2024'), size: 1 << 30),
          OpenedFileKind.workoutCsv);
      expect(OpenedFileKind.of('bank.csv', text('Date,Description,Amount\n2024-01-15,Coffee,-3.50\n')),
          OpenedFileKind.other);
    });

    test('anything else is neither', () {
      expect(OpenedFileKind.of('photo.jpg', Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0])), OpenedFileKind.other);
      expect(OpenedFileKind.of('data.json', Uint8List.fromList(utf8.encode('{"a": 1}'))), OpenedFileKind.other);
      expect(OpenedFileKind.of('other.zip', Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 0, 0])),
          OpenedFileKind.other);
      expect(OpenedFileKind.of('', Uint8List(0)), OpenedFileKind.other);
    });
  });

  group('PlatformOpenedFiles on the channel', () {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = PlatformOpenedFiles.channel;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    /// Sends `openFile` with [arguments] from the platform's side.
    Future<ByteData?> fromPlatform(String method, Object? arguments) {
      final done = Completer<ByteData?>();
      messenger.handlePlatformMessage(
          channel.name, const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)), done.complete);
      return done.future;
    }

    test('the file the app was opened with, asked for once; later ones come as they open', () async {
      final asked = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked.add(call.method);
        return {'name': 'Push.wtroutine', 'path': '/c/1/Push.wtroutine'};
      });
      final files = PlatformOpenedFiles(temporary: () async => dir);
      addTearDown(files.dispose);
      final later = <OpenedFile>[];
      files.opened.listen(later.add);

      expect(await files.takeInitial(), const OpenedFile(name: 'Push.wtroutine', path: '/c/1/Push.wtroutine'));
      expect(asked, [PlatformOpenedFiles.takeMethod]);

      await fromPlatform(PlatformOpenedFiles.openMethod, {'name': 'b.wtbackup', 'path': '/c/2/b.wtbackup'});
      await fromPlatform(PlatformOpenedFiles.openMethod, {'name': 'huge.wtbackup', 'error': 'too_large'});
      // Junk from the platform is dropped, not delivered.
      await fromPlatform(PlatformOpenedFiles.openMethod, 'junk');
      await pumpEventQueue();
      expect(later, const [
        OpenedFile(name: 'b.wtbackup', path: '/c/2/b.wtbackup'),
        OpenedFile(name: 'huge.wtbackup', error: OpenedFileError.tooLarge),
      ]);

      // A method this side doesn't know is answered as not implemented (no
      // reply), and delivers nothing.
      expect(await fromPlatform('somethingElse', {'name': 'c.wtroutine', 'path': '/c/3/c.wtroutine'}),
          isNull);
      await pumpEventQueue();
      expect(later, hasLength(2));
    });

    test('no file at launch, or no channel on this platform: nothing', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      expect(await PlatformOpenedFiles(temporary: () async => dir).takeInitial(), isNull);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await PlatformOpenedFiles(temporary: () async => dir).takeInitial(), isNull,
          reason: 'MissingPluginException is no file');
      messenger.setMockMethodCallHandler(channel, (call) async => throw PlatformException(code: 'x'));
      expect(await PlatformOpenedFiles(temporary: () async => dir).takeInitial(), isNull);
    });

    test("reading a file deletes the platform's copy in the temporary folder, and nothing else", () async {
      final files = PlatformOpenedFiles(temporary: () async => dir);
      final copy = File(p.join(dir.path, 'opened_files', 'abc', 'Push.wtroutine'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(_routine.encodeFile());
      final doc = await files.read(OpenedFile(name: 'Push.wtroutine', path: copy.path));
      expect(doc.name, 'Push.wtroutine');
      expect(SharedRoutine.decode(utf8.decode(doc.bytes)).name, 'Back Day');
      expect(copy.existsSync(), isFalse);
      expect(Directory(p.join(dir.path, 'opened_files', 'abc')).existsSync(), isFalse,
          reason: 'its folder too, once empty');

      // A path outside the temporary folder is read but left alone.
      final elsewhere = Directory.systemTemp.createTempSync('wt_elsewhere');
      addTearDown(() => elsewhere.deleteSync(recursive: true));
      final mine = File(p.join(elsewhere.path, 'mine.wtroutine'))..writeAsBytesSync([1, 2, 3]);
      expect((await files.read(OpenedFile(name: 'mine.wtroutine', path: mine.path))).bytes, [1, 2, 3]);
      expect(mine.existsSync(), isTrue);

      // Its start only, for a large file; discarded unread.
      final large = File(p.join(dir.path, 'opened_files', 'big', 'holiday.zip'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(Uint8List(3 * OpenedFileKind.sniffBytes));
      final file = OpenedFile(name: 'holiday.zip', path: large.path);
      final head = await files.peek(file);
      expect(head.size, 3 * OpenedFileKind.sniffBytes);
      expect(head.bytes.length, OpenedFileKind.sniffBytes);
      expect(large.existsSync(), isTrue, reason: 'a peek leaves it');
      await files.discard(file);
      expect(large.existsSync(), isFalse);
      final small = File(p.join(dir.path, 'opened_files', 'small', 'Push.wtroutine'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      final whole = await files.peek(OpenedFile(name: 'Push.wtroutine', path: small.path));
      expect([whole.bytes, whole.size], [
        [1, 2, 3],
        3,
      ]);

      // Gone, or never handed over: it throws.
      await expectLater(files.read(OpenedFile(name: 'x', path: p.join(dir.path, 'nope'))),
          throwsA(isA<FileSystemException>()));
      await expectLater(files.read(const OpenedFile(name: 'x', error: OpenedFileError.unreadable)),
          throwsA(isA<FileSystemException>()));
    });
  });
}
