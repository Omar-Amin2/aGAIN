import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/widgets/profile_avatar.dart';

// A 1x1 PNG; Image.file sniffs the bytes, not the name.
const _png = [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xf8, 0xff, 0xff, 0x3f,
  0x00, 0x05, 0xfe, 0x02, 0xfe, 0xa7, 0x35, 0x81, 0x84, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e,
  0x44, 0xae, 0x42, 0x60, 0x82,
];

void main() {
  late Directory docs;
  late FakeAvatarStorage storage;

  setUp(() {
    docs = Directory.systemTemp.createTempSync('avatar_widget');
    storage = FakeAvatarStorage(docs);
  });
  tearDown(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    try {
      if (docs.existsSync()) docs.deleteSync(recursive: true);
    } on FileSystemException {
      // On Windows, Image.file's async codec can still hold a temp file open briefly.
    }
  });

  Widget app(Widget child) => Provider<AvatarStorage>.value(
    value: storage,
    child: MaterialApp(home: Scaffold(body: Center(child: child))),
  );

  testWidgets('ProfileAvatar shows the initial without a version', (tester) async {
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', name: 'omar')));
    expect(find.text('O'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.getSize(find.byType(ProfileAvatar)), const Size(40, 40));
  });

  testWidgets('ProfileAvatar shows a placeholder for an empty name', (tester) async {
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', name: ' ')));
    expect(find.text('?'), findsOneWidget);
  });

  testWidgets('ProfileAvatar shows the image when cached', (tester) async {
    storage.seed('u1', 2, _png);
    await tester.runAsync(() async => storage.cached('u1', 2));
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', version: 2, name: 'Omar', size: 56)));
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.fit, BoxFit.cover);
    expect(find.text('O'), findsNothing);
  });

  testWidgets('ProfileAvatar downloads a missing version, initial meanwhile', (tester) async {
    storage.seed('u1', 2, _png);
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', version: 2, name: 'Omar')));
    expect(find.text('O'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('ProfileAvatar keeps the initial offline with nothing cached', (tester) async {
    storage.offline = true;
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', version: 2, name: 'Omar')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('O'), findsOneWidget);
  });

  testWidgets('ProfileAvatar tries once more a few seconds after a failed download', (tester) async {
    storage
      ..seed('u1', 2, _png)
      ..offline = true;
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', version: 2, name: 'Omar')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('O'), findsOneWidget);

    storage.offline = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('ProfileAvatar gives up after the one retry and leaves no timer behind', (tester) async {
    storage
      ..seed('u1', 2, _png)
      ..offline = true;
    await tester.pumpWidget(app(const ProfileAvatar(uid: 'u1', version: 2, name: 'Omar')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    storage.offline = false;
    await tester.pump(const Duration(seconds: 30));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.text('O'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}
