// ProgressPhotoStore on a real Hive box and real files in a temporary
// folder (`Hive.init`, as `Hive.initFlutter` needs a phone).
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';

void main() {
  late Directory dir;
  late Directory documents;
  late Directory picker;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wt_progress_photos');
    Hive.init(p.join(dir.path, 'hive'));
    documents = Directory(p.join(dir.path, 'documents'))..createSync();
    picker = Directory(p.join(dir.path, 'picker'))..createSync();
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// A file as the picker leaves it, in its own temporary folder.
  String picked(String name, [String content = 'jpeg bytes']) =>
      (File(p.join(picker.path, name))..writeAsStringSync(content)).path;

  test('a photo is copied into progress/ and stored by its relative path', () async {
    final store = await ProgressPhotoStore.open(documents);
    final takenAt = DateTime(2026, 10, 3, 7, 45);
    final source = picked('image_picker_123.JPG', 'front camera');

    final photo = await withClock(Clock.fixed(DateTime(2026, 10, 3, 7, 46)),
        () async => (await store.add([source], takenAt: takenAt)).single);

    expect(photo.imagePath, 'progress/${DateTime(2026, 10, 3, 7, 46).millisecondsSinceEpoch}.jpg');
    expect(p.isRelative(photo.imagePath), isTrue);
    expect(File(p.join(documents.path, photo.imagePath)).readAsStringSync(), 'front camera');
    expect(File(source).existsSync(), isTrue, reason: 'the picker owns its own file');
    expect(store.fileOf(photo)!.path, p.join(documents.path, photo.imagePath));

    // The lecture's Hive shape: a plain Map with epoch milliseconds.
    expect(Hive.box<dynamic>(ProgressPhotoStore.boxName).get(photo.id), {
      'imagePath': photo.imagePath,
      'takenAt': takenAt.millisecondsSinceEpoch,
      'note': null,
    });
    expect(store.photos.single.takenAt, takenAt);
  });

  test('a batch gets one file each; the grid lists newest first', () async {
    final store = await ProgressPhotoStore.open(documents);
    final august = await store.add([picked('a.jpg')], takenAt: DateTime(2026, 8, 1, 12));
    final batch = await withClock(Clock.fixed(DateTime(2026, 10, 3)),
        () => store.add([picked('b.jpg'), picked('c.png'), picked('d')], takenAt: DateTime(2026, 9, 20, 12)));
    final october = await store.add([picked('e.jpg')], takenAt: DateTime(2026, 10, 1, 9));

    expect({for (final ph in batch) ph.imagePath}, hasLength(3), reason: 'no file overwrites another');
    expect([for (final ph in batch) p.extension(ph.imagePath)], ['.jpg', '.png', '.jpg']);
    expect(Directory(p.join(documents.path, ProgressPhotoStore.folder)).listSync(), hasLength(5));
    expect([for (final ph in store.photos) ph.id], [
      october.single.id,
      // One date for the batch: its later files first.
      ...[for (final ph in batch.reversed) ph.id],
      august.single.id,
    ]);
  });

  test('deleting removes the file and the record', () async {
    final store = await ProgressPhotoStore.open(documents);
    final [keep, drop] = await store.add([picked('a.jpg'), picked('b.jpg')], takenAt: DateTime(2026, 9, 1));
    final dropFile = store.fileOf(drop)!;

    await store.delete(drop.id);
    expect(dropFile.existsSync(), isFalse);
    expect([for (final ph in store.photos) ph.id], [keep.id]);
    expect(store.fileOf(keep)!.existsSync(), isTrue);

    await Hive.close();
    final reopened = await ProgressPhotoStore.open(documents);
    expect([for (final ph in reopened.photos) ph.id], [keep.id]);
  });

  test('Undo of a delete (UX round 1): remove moves the file aside, restore puts it and the record back, '
      'purge deletes the file only once nothing uses it', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg', 'front')], takenAt: DateTime(2026, 9, 1))).single;
    await store.setNote(photo.id, 'Start of the cut');
    final file = store.fileOf(photo)!;
    final aside = File(p.join(documents.path, ProgressPhotoStore.removedFolder, p.basename(file.path)));

    final removed = (await store.remove(photo.id))!;
    expect(store.photos, isEmpty);
    expect(file.existsSync(), isFalse, reason: 'out of the folder a backup carries');
    expect(aside.readAsStringSync(), 'front', reason: 'kept aside for Undo');
    await store.restore(removed);
    expect(store.photos.single.note, 'Start of the cut');
    expect(store.photos.single.takenAt, DateTime(2026, 9, 1));
    expect(file.readAsStringSync(), 'front');
    expect(aside.existsSync(), isFalse);
    store.purge(removed);
    expect(file.existsSync(), isTrue, reason: 'it was put back: its file stays');

    await store.remove(photo.id);
    store.purge(removed);
    expect(file.existsSync(), isFalse);
    expect(aside.existsSync(), isFalse);
    expect(await store.remove('not-there'), isNull);
  });

  test('a photo removed and never committed (the app closed during its Undo): the next open deletes '
      'its file (UX round 1 review)', () async {
    final store = await ProgressPhotoStore.open(documents);
    final [keep, drop] = await store.add([picked('a.jpg'), picked('b.jpg')], takenAt: DateTime(2026, 9, 1));
    final keepFile = store.fileOf(keep)!;
    final dropFile = store.fileOf(drop)!;
    await store.remove(drop.id);
    // No purge: the snackbar never closed.
    await Hive.close();

    final reopened = await ProgressPhotoStore.open(documents);
    expect([for (final ph in reopened.photos) ph.id], [keep.id]);
    expect(keepFile.existsSync(), isTrue);
    expect(dropFile.existsSync(), isFalse);
    expect(Directory(p.join(documents.path, ProgressPhotoStore.removedFolder)).existsSync(), isFalse);
    expect(Directory(p.join(documents.path, ProgressPhotoStore.folder)).listSync(), hasLength(1),
        reason: 'the folder a backup carries has only the photo kept');
  });

  test('a file two records share stays where it is while one of them is removed', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    await store.addMissing([ProgressPhoto(id: 'copy', imagePath: photo.imagePath, takenAt: photo.takenAt)]);
    final removed = (await store.remove(photo.id))!;
    expect(store.fileOf(store.find('copy')!), isNotNull, reason: 'the other still shows it');
    store.purge(removed);
    expect(store.fileOf(store.find('copy')!), isNotNull);
  });

  test('a missing file is tolerated: the photo still lists and can be deleted', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    File(p.join(documents.path, photo.imagePath)).deleteSync();

    expect(store.fileOf(photo), isNull);
    expect(store.photos.single.id, photo.id);
    await store.delete(photo.id);
    expect(store.photos, isEmpty);
    await store.delete('not-there');
  });

  test('stored paths are relative, so photos survive the documents folder moving', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg', 'me')], takenAt: DateTime(2026, 9, 1))).single;
    await Hive.close();

    // iOS gives a reinstalled or updated app a new container path.
    final moved = documents.renameSync(p.join(dir.path, 'new-container'));
    final reopened = await ProgressPhotoStore.open(moved);
    expect(reopened.fileOf(reopened.photos.single)!.readAsStringSync(), 'me');
    expect(reopened.photos.single.imagePath, photo.imagePath);
  });

  test('a note is trimmed, and a blank one clears it', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    await store.setNote(photo.id, '  End of cut  ');
    expect(store.find(photo.id)!.note, 'End of cut');
    await store.setNote(photo.id, '   ');
    expect(store.find(photo.id)!.note, isNull);
    expect(store.find(photo.id)!.imagePath, photo.imagePath);
  });

  test('records this version can\'t read are skipped, not fatal', () async {
    final store = await ProgressPhotoStore.open(documents);
    final box = Hive.box<dynamic>(ProgressPhotoStore.boxName);
    await box.put('no-path', {'takenAt': 1});
    await box.put('bad-date', {'imagePath': 'progress/1.jpg', 'takenAt': 'yesterday'});
    await box.put('not-a-map', 42);
    final good = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    expect([for (final ph in store.photos) ph.id], [good.id]);
  });

  test('a listener hears every add, note and delete', () async {
    final store = await ProgressPhotoStore.open(documents);
    var heard = 0;
    store.listenable().addListener(() => heard++);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    await store.setNote(photo.id, 'Front');
    await store.delete(photo.id);
    expect(heard, 3);
  });

  test("a box file that can't be opened opens empty, with adding off so no photo is lost",
      () async {
    final ok = await ProgressPhotoStore.open(documents);
    expect(ok.canSave, isTrue);
    await Hive.close();
    // A folder where the box's file should be.
    final boxFile = p.join(dir.path, 'hive', '${ProgressPhotoStore.boxName}.hive');
    File(boxFile).deleteSync();
    Directory(boxFile).createSync(recursive: true);

    final store = await ProgressPhotoStore.open(documents);
    expect(store.canSave, isFalse, reason: 'a record kept in memory is gone at the next launch');
    expect(store.photos, isEmpty);
    await expectLater(store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1)), throwsStateError);
    expect(Directory(p.join(documents.path, ProgressPhotoStore.folder)).existsSync(), isFalse,
        reason: 'no file copied in for a record that would be forgotten');
  });
}
