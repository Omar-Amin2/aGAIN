// The iOS backup exclusions: the folders main keeps out of iCloud, through
// the `workout_tracker/backup_exclusion` channel (AppDelegate.swift).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/services/backup/backup_exclusion.dart';
import 'package:workout_tracker/services/demo_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory docs;
  final calls = <MethodCall>[];
  Object? failWith;

  setUp(() {
    docs = Directory.systemTemp.createTempSync('wt_exclusion');
    addTearDown(() => docs.deleteSync(recursive: true));
    calls.clear();
    failWith = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformBackupExclusion.channel, (call) async {
      calls.add(call);
      if (failWith != null) throw failWith!;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformBackupExclusion.channel, null));
  });

  List<Directory> folders() => PlatformBackupExclusion.appFolders(
      demos: DemoService(Directory(p.join(docs.path, DemoService.folder))).directory,
      copies: Directory(p.join(docs.path, 'backups')));

  test('on iOS the demo cache and the backup copies are excluded, created first', () async {
    await const PlatformBackupExclusion(ios: true).excludeAll(folders());
    expect([for (final c in calls) (c.method, c.arguments)], [
      ('exclude', p.join(docs.path, DemoService.folder)),
      ('exclude', p.join(docs.path, 'backups')),
    ]);
    expect(Directory(p.join(docs.path, 'backups')).existsSync(), isTrue,
        reason: 'a folder must exist to carry the flag');
  });

  test('a failing channel is logged, never thrown, and the next folder still goes', () async {
    failWith = PlatformException(code: 'denied');
    await expectLater(const PlatformBackupExclusion(ios: true).excludeAll(folders()), completes);
    expect(calls, hasLength(2));
  });

  test('elsewhere nothing is called: Android lists its rules in res/xml', () async {
    await const PlatformBackupExclusion(ios: false).excludeAll(folders());
    expect(calls, isEmpty);
  });
}
