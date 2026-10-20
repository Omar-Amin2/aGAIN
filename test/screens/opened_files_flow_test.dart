// A `.wtroutine` or `.wtbackup` opened from Files or a chat app (P7):
// AppGate's `OpenedFileHandler` opens a routine in "Add a shared routine"
// and a backup on Back up and restore (only once nothing covers the first
// route: never under a workout), and names anything else. The last test
// goes through `PlatformOpenedFiles` on a fake `workout_tracker/open_file`
// channel, as the native side talks to it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/opened_files.dart';
import 'package:workout_tracker/services/routine_share.dart';

import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/opened_files.dart';

const _routine = SharedRoutine(name: 'Back Day', exercises: [
  SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
      equipment: 'Cable', sets: 3, reps: 10),
]);

Future<void> _push(Database db) async {
  await db.insert('routines', {'id': 'push', 'name': 'Push', 'created_at': DateTime(2026).millisecondsSinceEpoch});
}

/// Lets real file I/O finish (fake time never does), pumping frames until
/// [done].
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue, reason: 'timed out');
  await tester.pumpAndSettle();
}

bool _previewShown() => find.text('Restore this backup?').evaluate().isNotEmpty;

/// This phone's own backup, as bytes.
Future<Uint8List> _backupOf(WidgetTester tester, AppHarness app) async {
  final backup = (await tester.runAsync(app.backup.createBackup))!;
  return (await tester.runAsync(backup.file.readAsBytes))!;
}

Future<void> _addRoutine(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Add routine'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add routine'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opened with a routine: Add a shared routine shows it, and adds it on Add', (tester) async {
    final files = FakeOpenedFiles();
    files.initial = files.at('Back Day.wtroutine', _routine.encodeFile());
    final app = await pumpApp(tester, openedFiles: files);
    await tester.pumpAndSettle();
    expect(files.takes, 1, reason: 'asked once, after the first frame');
    expect(find.text('Back Day'), findsOneWidget);
    expect(find.text('1 exercise · on this phone'), findsNothing, reason: 'nothing added yet');
    expect(app.routines.routines, isEmpty);

    await _addRoutine(tester);
    expect(find.text('Added Back Day to your routines.'), findsOneWidget);
    expect(app.routines.routines.single.name, 'Back Day');
  });

  testWidgets('while running: a routine sent as a message and saved as text, under another name',
      (tester) async {
    final files = FakeOpenedFiles();
    final app = await pumpApp(tester, openedFiles: files);
    files.open(files.at('1234', utf8.encode(_routine.encodeText(app.settings.unit))));
    await tester.pumpAndSettle();
    expect(find.text('Back Day'), findsOneWidget);
    await _addRoutine(tester);
    expect(app.routines.routines.single.name, 'Back Day');
  });

  testWidgets('a backup opens Back up and restore on it, checked, with nothing changed yet',
      (tester) async {
    final files = FakeOpenedFiles();
    final app = await pumpApp(tester, openedFiles: files, seed: _push);
    final bytes = await _backupOf(tester, app);
    // Saved by a chat app under its own name: told by its content.
    files.open(files.at('DOC-20261010-WA0003', bytes));
    await _pumpUntil(tester, _previewShown);
    expect(find.byType(BackupScreen), findsOneWidget);
    expect(find.textContaining('DOC-20261010-WA0003'), findsOneWidget);
    expect((await tester.runAsync(app.backup.safetyCopies))!, isEmpty, reason: 'nothing restored');

    // Back to the screen's start, and back again: the tabs, as they were.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Choose a backup file'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.routines.routines.single.name, 'Push');
  });

  testWidgets('during a workout a backup waits until the workout is minimised', (tester) async {
    final files = FakeOpenedFiles();
    final s = await pumpSession(tester, openedFiles: files);
    final bytes = await _backupOf(tester, s.app);
    await tester.tap(find.text('Log set 1')); // a set, so History has the workout too
    await tester.pumpAndSettle();
    files.open(files.at('phone.wtbackup', bytes));
    await tester.pumpAndSettle();
    expect(find.text('The backup opens once you finish or minimise this workout.'), findsOneWidget);
    expect(find.byType(BackupScreen), findsNothing);
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'the workout stays in front');

    await tester.tap(find.byTooltip('Minimise workout'));
    await _pumpUntil(tester, _previewShown);
    expect(find.byType(BackupScreen), findsOneWidget);
    expect(find.text('The workout you haven\'t finished on this phone will be replaced too.',
        skipOffstage: false), findsOneWidget, reason: 'the minimised workout, as from Settings');
  });

  testWidgets('over another screen, a backup opens once back on the tabs; a newer one wins',
      (tester) async {
    final files = FakeOpenedFiles();
    final app = await pumpApp(tester, openedFiles: files, seed: _push);
    final bytes = await _backupOf(tester, app);
    await openSettings(tester);
    files.open(files.at('old.wtbackup', bytes));
    await tester.pumpAndSettle();
    expect(find.text('The backup opens when you go back.'), findsOneWidget);
    files.open(files.at('new.wtbackup', bytes));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byType(BackupScreen), findsNothing);

    await tester.pageBack();
    await _pumpUntil(tester, _previewShown);
    expect(find.textContaining('new.wtbackup'), findsOneWidget);
    expect(find.byType(BackupScreen), findsOneWidget, reason: 'one screen, for the newer file');
  });

  testWidgets('on Welcome, a backup restores and the app opens on the tabs', (tester) async {
    final files = FakeOpenedFiles();
    // Seeded data would make this an install from before levels, which
    // skips Welcome: the routine is added once Welcome shows.
    final app = await pumpApp(tester, openedFiles: files, onboarded: false);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await _push(app.db.db);
    final bytes = await _backupOf(tester, app);
    await app.db.db.delete('routines');
    await app.routines.load();
    files.open(files.at('phone.wtbackup', bytes));
    await _pumpUntil(tester, _previewShown);
    // An empty phone: no Replace | Merge and nothing to confirm.
    await tester.tap(find.text('Restore'));
    await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(app.training.isOnboarded, isTrue);
    expect(app.routines.routines.single.name, 'Push');
  });

  testWidgets('anything else, and a file that can\'t be read, is named and changes nothing',
      (tester) async {
    final files = FakeOpenedFiles();
    final app = await pumpApp(tester, openedFiles: files);
    Future<void> expectSaid(OpenedFile file, String text) async {
      files.open(file);
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    }

    await expectSaid(files.at('photo.jpg', [0xff, 0xd8, 0xff, 0xe0]),
        'AGAIN opens shared routines (.wtroutine), backups (.wtbackup) and Strong or Hevy exports (.csv). '
        'photo.jpg is none of these.');
    await expectSaid(const OpenedFile(name: 'huge.wtbackup', error: OpenedFileError.tooLarge),
        'huge.wtbackup is too big to open.');
    await expectSaid(const OpenedFile(name: 'a.wtroutine', error: OpenedFileError.unreadable),
        'Couldn\'t open a.wtroutine. Save it to Files, then try again.');
    files.readError = const FileSystemException('gone');
    await expectSaid(files.at('b.wtroutine', _routine.encodeFile()),
        'Couldn\'t open b.wtroutine. Save it to Files, then try again.');
    // A file named as a routine that isn't one: the sheet says so.
    files.readError = null;
    files.open(files.at('c.wtroutine', utf8.encode('not a routine')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Add a shared routine'), findsWidgets);
    expect(find.text('Add routine'), findsOneWidget);
    expect(app.routines.routines, isEmpty);
    expect(find.byType(BackupScreen), findsNothing);
  });

  /// A Hevy export, as its share sheet hands it over.
  final hevy = utf8.encode('title,start_time,end_time,exercise_title,set_type,weight_kg,reps\n'
      'Upper,"15 Jan 2024, 07:05","15 Jan 2024, 08:00",Bench Press (Barbell),normal,80,5\n');

  testWidgets('a Strong or Hevy export opens the import on its review', (tester) async {
    final files = FakeOpenedFiles();
    files.initial = files.at('workout_data.csv', hevy);
    final app = await pumpApp(tester, openedFiles: files);
    await _pumpUntil(tester, () => find.text('Hevy export').evaluate().isNotEmpty);
    expect(find.byType(WorkoutImportScreen), findsOneWidget);
    expect(find.text('Import 1 workout'), findsOneWidget);
    expect(app.history.sessions, isEmpty, reason: 'nothing imported until asked');
    // Back from the review is the start page, as for a chosen file.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Choose CSV file'), findsOneWidget);
  });

  testWidgets('during a workout an export waits until the workout is minimised', (tester) async {
    final files = FakeOpenedFiles();
    await pumpSession(tester, openedFiles: files);
    files.open(files.at('workout_data.csv', hevy));
    await tester.pumpAndSettle();
    expect(find.text('The import opens once you finish or minimise this workout.'), findsOneWidget);
    expect(find.byType(WorkoutImportScreen), findsNothing);
    await tester.tap(find.byTooltip('Minimise workout'));
    await _pumpUntil(tester, () => find.text('Hevy export').evaluate().isNotEmpty);
  });

  testWidgets("a CSV that isn't a workout export is named and left alone", (tester) async {
    final files = FakeOpenedFiles();
    await pumpApp(tester, openedFiles: files);
    final bank = files.at('statement.csv', utf8.encode('Date,Description,Amount\n2024-01-15,Coffee,-3.50\n'));
    files.open(bank);
    await tester.pumpAndSettle();
    expect(find.textContaining('statement.csv is none of these.'), findsOneWidget);
    expect(files.discarded, [bank]);
    expect(find.byType(WorkoutImportScreen), findsNothing);
  });

  testWidgets("a large file that isn't ours is told by its start, never read whole", (tester) async {
    final files = FakeOpenedFiles();
    await pumpApp(tester, openedFiles: files);
    // A zip that isn't a backup (its first entry isn't our marker), 800 MB.
    final zip = files.at('holiday photos.zip', [0x50, 0x4b, 0x03, 0x04, ...List.filled(60, 0)]);
    files.sizes[zip.path!] = 800 * 1024 * 1024;
    files.open(zip);
    await tester.pumpAndSettle();
    expect(find.textContaining('holiday photos.zip is none of these.'), findsOneWidget);
    expect(files.peeks, [zip]);
    expect(files.reads, isEmpty, reason: 'never into memory whole');
    expect(files.discarded, [zip], reason: "the platform's copy is deleted unread");
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    // Named as a routine but far bigger than one can be.
    final big = files.at('Push.wtroutine', _routine.encodeFile());
    files.sizes[big.path!] = 50 * 1024 * 1024;
    files.open(big);
    await tester.pumpAndSettle();
    expect(find.text('Push.wtroutine is too big to open.'), findsOneWidget);
    expect(files.reads, isEmpty);
    expect(files.discarded, [zip, big]);
    expect(find.text('Add routine'), findsNothing);
  });

  testWidgets('through the platform channel: the launch file, then one sent while running',
      (tester) async {
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('wt_open')))!;
    addTearDown(() => temp.deleteSync(recursive: true));
    File copy(String name, List<int> bytes) =>
        File(p.join(temp.path, 'opened_files', name.hashCode.toString(), name))
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
    final routine = copy('Back Day.wtroutine', _routine.encodeFile());

    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = PlatformOpenedFiles.channel;
    final asked = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.method);
      return {'name': 'Back Day.wtroutine', 'path': routine.path};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final app = await pumpApp(tester, openedFiles: PlatformOpenedFiles(temporary: () async => temp));
    await _pumpUntil(tester, () => find.text('Back Day').evaluate().isNotEmpty);
    expect(asked, [PlatformOpenedFiles.takeMethod]);
    expect(routine.existsSync(), isFalse, reason: "the platform's copy is deleted once read");
    await _addRoutine(tester);
    expect(app.routines.routines.single.name, 'Back Day');

    // Then the platform sends a backup while the app runs.
    final backup = copy('phone.wtbackup', await _backupOf(tester, app));
    await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(
            PlatformOpenedFiles.openMethod, {'name': 'phone.wtbackup', 'path': backup.path})),
        (_) {});
    await _pumpUntil(tester, _previewShown);
    expect(find.byType(BackupScreen), findsOneWidget);
    expect(find.textContaining('phone.wtbackup'), findsOneWidget);
    expect(backup.existsSync(), isFalse);
    expect(asked, hasLength(1), reason: 'the launch file is asked for once');
  });
}
