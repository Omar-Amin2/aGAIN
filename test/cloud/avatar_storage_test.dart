import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';

void main() {
  late Directory docs;
  late FakeAvatarStorage storage;

  File jpegOf(int bytes) => File('${docs.path}/in.jpg')..writeAsBytesSync(List.filled(bytes, 7));

  setUp(() {
    docs = Directory.systemTemp.createTempSync('avatar_test');
    storage = FakeAvatarStorage(docs);
  });
  tearDown(() => docs.deleteSync(recursive: true));

  test('second cached() call does not download again', () async {
    storage.seed('u1', 3, [1, 2, 3]);
    final first = await storage.cached('u1', 3);
    final second = await storage.cached('u1', 3);
    expect(first!.readAsBytesSync(), [1, 2, 3]);
    expect(first.path.replaceAll(r'\', '/'), endsWith('avatars/u1_3.jpg'));
    expect(second!.path, first.path);
    expect(storage.downloads, 1);
  });

  test('two concurrent cached() calls download once and share the file', () async {
    storage.seed('u1', 3, [1, 2, 3]);
    final both = await Future.wait([storage.cached('u1', 3), storage.cached('u1', 3)]);
    expect(storage.downloads, 1);
    expect(both[0], isNotNull);
    expect(both[1]!.path, both[0]!.path);
    expect(both[0]!.readAsBytesSync(), [1, 2, 3]);
    expect(File('${both[0]!.path}.part').existsSync(), isFalse);
  });

  test('cached() offline with no file returns null', () async {
    storage.seed('u1', 3, [1, 2, 3]);
    storage.offline = true;
    expect(await storage.cached('u1', 3), isNull);
    expect(await storage.cached('u1', 9), isNull);
  });

  test('cached() returns the file offline once it is cached', () async {
    storage.seed('u1', 3, [1]);
    await storage.cached('u1', 3);
    storage.offline = true;
    expect(await storage.cached('u1', 3), isNotNull);
  });

  test('upload refuses over 1 MB', () async {
    await expectLater(
      storage.upload('u1', 1, jpegOf(AvatarStorage.maxBytes)),
      throwsA(isA<PhotoStorageException>().having((e) => e.kind, 'kind', PhotoStorageErrorKind.denied)),
    );
    await expectLater(storage.upload('u1', 1, jpegOf(0)), throwsA(isA<PhotoStorageException>()));
    expect(storage.objects, isEmpty);
    await storage.upload('u1', 1, jpegOf(AvatarStorage.maxBytes - 1));
    expect(storage.objects.keys, ['users/u1/avatar/1.jpg']);
  });

  test('uploading version N deletes the versions below N, here and in the bucket', () async {
    await storage.upload('u1', 1, jpegOf(5));
    await storage.upload('u2', 1, jpegOf(5));
    await storage.upload('u1', 2, jpegOf(6));
    expect(storage.objects.keys.toSet(), {'users/u1/avatar/2.jpg', 'users/u2/avatar/1.jpg'});
    expect(storage.local('u1', 1), isNull);
    expect(storage.local('u1', 2), isNotNull);
    expect(storage.local('u2', 1), isNotNull);
    expect(storage.downloads, 0);
  });

  test('deleteAll removes the account\'s photos and cache only', () async {
    await storage.upload('u1', 1, jpegOf(5));
    await storage.upload('u2', 1, jpegOf(5));
    await storage.deleteAll('u1');
    expect(storage.objects.keys, ['users/u2/avatar/1.jpg']);
    expect(storage.local('u1', 1), isNull);
    expect(storage.local('u2', 1), isNotNull);
  });

  test('pathOf and avatarVersionOf', () {
    expect(AvatarStorage.pathOf('u', 4), 'users/u/avatar/4.jpg');
    expect(avatarVersionOf('12.jpg'), 12);
    expect(avatarVersionOf('a.jpg'), isNull);
    expect(avatarVersionOf('12.jpg.part'), isNull);
  });
}
