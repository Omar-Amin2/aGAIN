// ProgressPhotoStore on a real Hive box and real files in a temporary
// folder (`Hive.init`, as `Hive.initFlutter` needs a phone).
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/models/checkin.dart';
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
    expect(store.fileOf(photo)!.path, p.normalize(p.join(documents.path, photo.imagePath)));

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

  // H21: a measurement logged with a photo. The link lives on the photo's
  // record, so the measurements table needs no column for it.
  test('a measurement links to one photo; a photo holds several; a note keeps them', () async {
    final store = await ProgressPhotoStore.open(documents);
    final [a, b] = await store.add([picked('a.jpg'), picked('b.jpg')], takenAt: DateTime(2026, 9, 1));
    expect(store.photoForMeasurement('weigh-in'), isNull);

    await store.linkMeasurement('weigh-in', a.id);
    await store.linkMeasurement('waist', a.id);
    expect(store.find(a.id)!.measurementIds, ['weigh-in', 'waist']);
    expect(store.photoForMeasurement('weigh-in')!.id, a.id);

    // Moving it takes it off the first photo.
    await store.linkMeasurement('weigh-in', b.id);
    expect(store.find(a.id)!.measurementIds, ['waist']);
    expect(store.find(b.id)!.measurementIds, ['weigh-in']);

    await store.setNote(b.id, 'Front');
    expect(store.find(b.id)!.measurementIds, ['weigh-in'], reason: 'a note keeps the links');
    await store.linkMeasurement('weigh-in', null);
    expect(store.photoForMeasurement('weigh-in'), isNull);
    // A photo with no links is stored as before links existed.
    expect(Hive.box<dynamic>(ProgressPhotoStore.boxName).get(b.id),
        {'imagePath': b.imagePath, 'takenAt': b.takenAt.millisecondsSinceEpoch, 'note': 'Front'});
    expect(Hive.box<dynamic>(ProgressPhotoStore.boxName).get(a.id)['measurementIds'], ['waist']);
  });

  test("a deleted photo's Undo brings its measurement links back, but not one moved to another photo "
      'meanwhile (the merge of main into ux1)', () async {
    final store = await ProgressPhotoStore.open(documents);
    final [a, b] = await store.add([picked('a.jpg'), picked('b.jpg')], takenAt: DateTime(2026, 9, 1));
    await store.linkMeasurement('weigh-in', a.id);
    await store.linkMeasurement('waist', a.id);

    var removed = (await store.remove(a.id))!;
    expect(store.photoForMeasurement('weigh-in'), isNull, reason: 'its links go with it');
    await store.restore(removed);
    expect(store.find(a.id)!.measurementIds, ['weigh-in', 'waist'], reason: 'and come back with Undo');

    removed = (await store.remove(a.id))!;
    // The weigh-in is linked to the other photo while the Undo shows.
    await store.linkMeasurement('weigh-in', b.id);
    await store.restore(removed);
    expect(store.find(a.id)!.measurementIds, ['waist']);
    expect(store.photoForMeasurement('weigh-in')!.id, b.id, reason: 'a measurement has one photo');
  });

  test('links travel in the backup records, and a damaged list reads as none', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    await store.linkMeasurement('weigh-in', photo.id);
    final json = store.toJson();
    expect(json.single['measurementIds'], ['weigh-in']);
    expect(ProgressPhotoStore.parse(json).single.measurementIds, ['weigh-in']);

    final box = Hive.box<dynamic>(ProgressPhotoStore.boxName);
    await box.put('odd', {'imagePath': 'progress/2.jpg', 'takenAt': 1, 'measurementIds': 'weigh-in'});
    await box.put('mixed', {'imagePath': 'progress/3.jpg', 'takenAt': 2, 'measurementIds': [7, 'm', '', 'm']});
    expect(store.find('odd')!.measurementIds, isEmpty);
    expect(store.find('mixed')!.measurementIds, ['m']);
  });

  test('a new date is stored exactly; the file, note and links stay, and the map keeps its shape', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 10, 3, 7, 42))).single;
    await store.setNote(photo.id, 'End of cut');
    await store.linkMeasurement('m1', photo.id);
    await store.setTakenAt(photo.id, DateTime(2026, 9, 1, 12));
    final moved = store.find(photo.id)!;
    expect((moved.takenAt, moved.imagePath, moved.note), (DateTime(2026, 9, 1, 12), photo.imagePath, 'End of cut'));
    expect(moved.measurementIds, ['m1']);
    // Back to the old moment to the millisecond, as an Undo would.
    await store.setTakenAt(photo.id, DateTime(2026, 10, 3, 7, 42));
    expect(Hive.box<dynamic>(ProgressPhotoStore.boxName).get(photo.id), {
      'imagePath': photo.imagePath,
      'takenAt': DateTime(2026, 10, 3, 7, 42).millisecondsSinceEpoch,
      'note': 'End of cut',
      'measurementIds': ['m1'],
    });
  });

  test('tag sets checkinId and pose on an existing photo', () async {
    final store = await ProgressPhotoStore.open(documents);
    final photo = (await store.add([picked('a.jpg')], takenAt: DateTime(2026, 9, 1))).single;
    await store.setNote(photo.id, 'Morning');

    await store.tag(photo.id, checkinId: 'c1', pose: PhotoPose.front);

    final tagged = store.find(photo.id)!;
    expect((tagged.checkinId, tagged.pose, tagged.note), ('c1', PhotoPose.front, 'Morning'));
    expect(Hive.box<dynamic>(ProgressPhotoStore.boxName).get(photo.id), containsPair('pose', 'front'));
  });

  test('add can tag a batch; setShared marks and unmarks, shared lists the marked', () async {
    final store = await ProgressPhotoStore.open(documents);
    final added = await store.add([picked('a.jpg'), picked('b.jpg')],
        takenAt: DateTime(2026, 9, 1), checkinId: 'c9', pose: PhotoPose.back);
    expect(added.map((p) => (p.checkinId, p.pose)), everyElement(('c9', PhotoPose.back)));
    expect(store.find(added.first.id)!.pose, PhotoPose.back);

    await store.setShared([added.first.id, 'gone'], 'coach_me');
    expect(store.shared.map((p) => p.id), [added.first.id]);
    expect(store.find(added.first.id)!.sharedWith, 'coach_me');
    await store.setShared([added.first.id], null);
    expect(store.shared, isEmpty);
  });

  test('tag and setShared throw when nothing can be saved', () async {
    final store = ProgressPhotoStore(await Hive.openBox<dynamic>('nosave', bytes: Uint8List(0)), documents,
        canSave: false);
    await expectLater(store.tag('a', checkinId: 'c', pose: PhotoPose.side), throwsStateError);
    await expectLater(store.setShared(['a'], 'l'), throwsStateError);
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
    await expectLater(store.setTakenAt('any', DateTime(2026, 9, 1)), throwsStateError);
  });
}
