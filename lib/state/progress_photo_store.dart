import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/checkin.dart' show PhotoPose;
import '../models/progress_photo.dart';
import 'hive_boxes.dart';

/// What progress-photo backup (`PhotoBackupController`) hears from the
/// store: the lifter's own deletes, an Undo, and the records replaced
/// wholesale. A sync's own writes ([ProgressPhotoStore.putFromCloud],
/// [ProgressPhotoStore.deleteFromCloud]) tell it nothing.
abstract class ProgressPhotoHooks {
  /// The lifter deleted [id]: at once, or while its Undo shows ([undoable]:
  /// the cloud copy waits for [purged] or the next launch).
  void deleted(String id, {required bool undoable});

  /// The Undo of a delete brought [id] back.
  void restored(String id);

  /// [id]'s Undo is gone: its delete is final.
  void purged(String id);

  /// A restore, a merge or "Erase all data" replaced the records.
  void replaced();
}

/// The lifter's progress photos: records in the Hive box [boxName] (key a
/// uuid, value [ProgressPhoto.toMap]) and the image files under
/// `<documents>/`[folder], never in the phone's gallery.
///
/// Hive fits: each photo is a standalone document with no joins, and the
/// grid follows the box through [listenable]. The files are copied in and
/// deleted synchronously: after the picker's compression each is a few
/// hundred KB, and a record is only written once its file is in place.
class ProgressPhotoStore {
  ProgressPhotoStore(this._box, this._root, {this.canSave = true});

  static const boxName = 'progress_photos';

  /// Where the images live, inside the documents folder.
  static const folder = 'progress';

  /// Where a removed photo's image waits for its Undo ([remove]): beside
  /// [folder], not in it, so no backup carries a photo the lifter deleted,
  /// and emptied whenever the store opens, so a photo whose Undo never came
  /// (the app closed first) is still deleted.
  static const removedFolder = 'progress_removed';

  /// The most photos one pick adds (`pickMultiImage(limit:)`).
  static const batchLimit = 10;

  final Box<dynamic> _box;
  final Directory _root;

  /// Progress-photo backup's hooks, once it starts.
  ProgressPhotoHooks? hooks;

  /// False when the box couldn't be opened and an empty one stands in, in
  /// memory. A photo added then would be copied in but its record forgotten
  /// at the next launch, leaving a file the grid never shows, so [add]
  /// refuses and the screen says why instead of offering it.
  final bool canSave;

  /// Opens the app's box (after `Hive.initFlutter()`), with the files under
  /// [documents]. A damaged box opens the screen empty for this launch, with
  /// adding off ([canSave]).
  static Future<ProgressPhotoStore> open(Directory documents) async {
    final opened = await openBoxOrMemory(boxName);
    final store = ProgressPhotoStore(opened.box, documents, canSave: !opened.inMemory);
    store._emptyRemoved();
    return store;
  }

  /// Notifies on every added, edited or deleted photo ([keys]: only those).
  ValueListenable<Box<dynamic>> listenable({List<String>? keys}) => _box.listenable(keys: keys);

  /// Every photo, newest first.
  List<ProgressPhoto> get photos {
    final all = [
      for (final key in _box.keys) ?ProgressPhoto.fromEntry(key, _box.get(key)),
    ];
    // A batch shares one date; its later files come first, like later days.
    return all
      ..sort((a, b) {
        final byDate = b.takenAt.compareTo(a.takenAt);
        return byDate != 0 ? byDate : b.imagePath.compareTo(a.imagePath);
      });
  }

  int get length => _box.length;

  /// The folder the images are in ([folder] under the documents folder),
  /// which the backup file carries whole and "Erase all data" deletes.
  Directory get directory => Directory(p.join(_root.path, folder));

  /// The photo stored under [id], or null.
  ProgressPhoto? find(String id) => ProgressPhoto.fromEntry(id, _box.get(id));

  File _localFile(String relative) => File(p.joinAll([_root.path, ...relative.split(RegExp(r'[/\\]'))]));

  /// [photo]'s image, or null when the file is gone (restored from a backup
  /// without it, removed by hand): the photo still lists, and can be
  /// deleted.
  File? fileOf(ProgressPhoto photo) {
    final file = _localFile(photo.imagePath);
    return file.existsSync() ? file : null;
  }

  /// Copies the images at [sourcePaths] (the picker's temporary files) into
  /// [folder] and records them as taken at [takenAt]. Returns the new
  /// photos, in the order given, each tagged with [checkinId] and [pose]
  /// when given. Throws when ![canSave].
  Future<List<ProgressPhoto>> add(
    List<String> sourcePaths, {
    required DateTime takenAt,
    String? checkinId,
    PhotoPose? pose,
  }) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final dir = Directory(p.join(_root.path, folder));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final added = <ProgressPhoto>[];
    var stamp = clock.now().millisecondsSinceEpoch;
    for (final source in sourcePaths) {
      final ext = p.extension(source).isEmpty ? '.jpg' : p.extension(source).toLowerCase();
      // Named by when it was added, one millisecond apart within a batch.
      while (File(p.join(dir.path, '$stamp$ext')).existsSync()) {
        stamp++;
      }
      final relative = p.posix.join(folder, '$stamp$ext');
      File(source).copySync(_localFile(relative).path);
      final photo = ProgressPhoto(
        id: const Uuid().v4(),
        imagePath: relative,
        takenAt: takenAt,
        checkinId: checkinId,
        pose: pose,
      );
      try {
        await _box.put(photo.id, photo.toMap());
      } catch (_) {
        // No record for it, so no file either.
        _deleteFile(relative);
        rethrow;
      }
      added.add(photo);
      stamp++;
    }
    return added;
  }

  /// Sets [id]'s note; blank clears it. Its links stay.
  Future<void> setNote(String id, String? note) async {
    final photo = find(id);
    if (photo == null) return;
    final text = note?.trim();
    await _box.put(id, photo.copyWith(note: () => text == null || text.isEmpty ? null : text).toMap());
  }

  /// Marks the photos [ids] as shared with the coach link [linkId], or as
  /// shared with no one when it is null; an id with no photo is skipped.
  /// Photo backup never uploads this: the server and photo sharing write it.
  /// Throws when ![canSave].
  Future<void> setShared(List<String> ids, String? linkId) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final changes = <String, Map<String, Object?>>{};
    for (final id in ids) {
      final photo = find(id);
      if (photo == null || photo.sharedWith == linkId) continue;
      changes[id] = photo.copyWith(sharedWith: () => linkId).toMap();
    }
    if (changes.isNotEmpty) await _box.putAll(changes);
  }

  /// The photos shared with a coach, newest first.
  List<ProgressPhoto> get shared => [
        for (final photo in photos)
          if (photo.sharedWith != null) photo,
      ];

  /// An existing photo picked into the check-in [checkinId], showing [pose].
  /// Throws when ![canSave].
  Future<void> tag(String id, {required String checkinId, required PhotoPose pose}) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final photo = find(id);
    if (photo == null) return;
    await _box.put(id, photo.copyWith(checkinId: () => checkinId, pose: () => pose).toMap());
  }

  /// Takes [id] out of the check-in [checkinId] (its pose replaced by
  /// another photo); nothing when it isn't in it. Throws when ![canSave].
  Future<void> untag(String id, {required String checkinId}) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final photo = find(id);
    if (photo == null || photo.checkinId != checkinId) return;
    await _box.put(id, photo.copyWith(checkinId: () => null, pose: () => null).toMap());
  }

  /// Dates [id] [at], exactly as given (the caller picks midday for a past
  /// day); its file, note and links stay. Throws when ![canSave].
  Future<void> setTakenAt(String id, DateTime at) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final photo = find(id);
    if (photo == null) return;
    await _box.put(id, photo.copyWith(takenAt: at).toMap());
  }

  /// The photo the measurement [measurementId] was logged with (H21), or
  /// null. A measurement has at most one ([linkMeasurement] keeps it so).
  ProgressPhoto? photoForMeasurement(String measurementId) {
    for (final photo in photos) {
      if (photo.measurementIds.contains(measurementId)) return photo;
    }
    return null;
  }

  /// Links the measurement [measurementId] to the photo [photoId], or to no
  /// photo when it is null, taking it off any other photo first. A photo
  /// may hold several measurements (a weigh-in and a waist the same
  /// morning). Throws when ![canSave].
  Future<void> linkMeasurement(String measurementId, String? photoId) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final changes = <String, Map<String, Object?>>{};
    for (final photo in photos) {
      final has = photo.measurementIds.contains(measurementId);
      final wants = photo.id == photoId;
      if (has == wants) continue;
      changes[photo.id] = photo
          .copyWith(
            measurementIds: wants
                ? [...photo.measurementIds, measurementId]
                : [for (final id in photo.measurementIds) if (id != measurementId) id],
          )
          .toMap();
    }
    if (changes.isNotEmpty) await _box.putAll(changes);
  }

  /// Deletes [id]'s image (if it is still there) and its record.
  Future<void> delete(String id) async {
    final photo = find(id);
    if (photo != null) _deleteFile(photo.imagePath);
    await _box.delete(id);
    if (photo != null) hooks?.deleted(id, undoable: false);
  }

  /// Where [photo]'s image is, or goes once photo backup downloads it.
  File fileFor(ProgressPhoto photo) => File(p.join(_root.path, photo.imagePath));

  /// Writes a record photo backup pulled from the account: a photo from
  /// another phone (its image comes later, [fileArrived]) or its new date,
  /// note or links. One already here keeps its image path. Throws when
  /// ![canSave].
  Future<void> putFromCloud(ProgressPhoto photo) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final here = find(photo.id);
    final kept = here == null
        ? photo
        : ProgressPhoto(
            id: photo.id,
            imagePath: here.imagePath,
            takenAt: photo.takenAt,
            note: photo.note,
            measurementIds: photo.measurementIds,
            sharedWith: photo.sharedWith,
            checkinId: photo.checkinId,
            pose: photo.pose,
          );
    await _box.put(photo.id, kept.toMap());
  }

  /// Deletes [id] because it was deleted on another phone of the account:
  /// like [delete], without telling photo backup, which already knows.
  Future<void> deleteFromCloud(String id) async {
    final photo = find(id);
    if (photo != null) _deleteFile(photo.imagePath);
    await _box.delete(id);
  }

  /// Photo backup downloaded [id]'s image: the grid shows it.
  Future<void> fileArrived(String id) async {
    final value = _box.get(id);
    if (value != null) await _box.put(id, value);
  }

  /// Takes [id]'s record out at once and moves its image aside (into
  /// [removedFolder]), for Undo: the grid no longer shows it, no backup
  /// made meanwhile carries it, [restore] puts it back exactly (note and
  /// date too), and [purge] deletes the image once there is no Undo, or the
  /// next [open] does if the app closes first. Null when there is no such
  /// photo.
  Future<ProgressPhoto?> remove(String id) async {
    final photo = find(id);
    if (photo == null) return null;
    await _box.delete(id);
    hooks?.deleted(id, undoable: true);
    final file = _localFile(photo.imagePath);
    try {
      // Not a file another record still shows.
      if (file.existsSync() && !photos.any((other) => other.imagePath == photo.imagePath)) {
        final aside = _removedFile(photo)..parent.createSync(recursive: true);
        file.renameSync(aside.path);
      }
    } on FileSystemException catch (e) {
      // It stays where it was until [purge].
      debugPrint('Progress photos: could not move ${photo.imagePath} aside: $e');
    }
    return photo;
  }

  /// Puts back a photo [remove] took out: its image first, then its record,
  /// with its note, date and the measurements logged with it (H21). A
  /// measurement linked to another photo meanwhile stays there: a
  /// measurement has at most one photo ([linkMeasurement]).
  Future<void> restore(ProgressPhoto photo) async {
    final aside = _removedFile(photo);
    final target = _localFile(photo.imagePath);
    if (aside.existsSync() && !target.existsSync()) {
      target.parent.createSync(recursive: true);
      aside.renameSync(target.path);
    }
    final linkedElsewhere = {
      for (final other in photos)
        if (other.id != photo.id) ...other.measurementIds,
    };
    final back = linkedElsewhere.isEmpty || !photo.measurementIds.any(linkedElsewhere.contains)
        ? photo
        : photo.copyWith(measurementIds: [
            for (final id in photo.measurementIds)
              if (!linkedElsewhere.contains(id)) id,
          ]);
    await _box.put(photo.id, back.toMap());
    hooks?.restored(photo.id);
  }

  /// Deletes the image of a photo [remove] took out, unless it was put
  /// back (or another record uses the file).
  void purge(ProgressPhoto photo) {
    if (_box.containsKey(photo.id) || photos.any((p) => p.imagePath == photo.imagePath)) return;
    _deleteFile(p.join(removedFolder, p.basename(photo.imagePath)));
    _deleteFile(photo.imagePath);
    hooks?.purged(photo.id);
  }

  File _removedFile(ProgressPhoto photo) =>
      File(p.join(_root.path, removedFolder, p.basename(photo.imagePath)));

  /// Deletes the images of photos removed before the store opened: their
  /// Undo is gone with the app that offered it.
  void _emptyRemoved() {
    final dir = Directory(p.join(_root.path, removedFolder));
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('Progress photos: could not empty $removedFolder: $e');
    }
  }

  /// Every photo's record, oldest first, as `{'id', 'imagePath', 'takenAt',
  /// 'note'}`: the backup file's `progress_photos` section. The images go
  /// in a section of their own ([directory]).
  List<Map<String, Object?>> toJson() => [
        for (final photo in photos.reversed) {'id': photo.id, ...photo.toMap()},
      ];

  /// Checks a [toJson] value from a backup and reads it; throws a
  /// [FormatException] for a record this version can't read or an image
  /// path outside [folder].
  static List<ProgressPhoto> parse(Object? json) {
    if (json is! List) throw const FormatException('progress photos: not a list');
    final read = <ProgressPhoto>[];
    for (final entry in json) {
      final id = entry is Map ? entry['id'] : null;
      final photo = ProgressPhoto.fromEntry(id, entry);
      if (photo == null || photo.id.isEmpty) {
        throw const FormatException('progress photos: a record can\'t be read');
      }
      final parts = photo.imagePath.split('/');
      if (parts.length < 2 || parts.first != folder || parts.any((s) => s.isEmpty || s == '..') ||
          photo.imagePath.contains(r'\')) {
        throw FormatException('progress photos: ${photo.imagePath} is outside $folder/');
      }
      read.add(photo);
    }
    return read;
  }

  /// Replaces every record with [photos] (a backup being restored; its
  /// images are restored into [directory] first). Throws when ![canSave]:
  /// the records would be forgotten at the next launch.
  Future<void> replaceAll(List<ProgressPhoto> photos) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    await _box.clear();
    await _box.putAll({for (final photo in photos) photo.id: photo.toMap()});
    hooks?.replaced();
  }

  /// Adds the records in [photos] this phone lacks, by id, keeping every
  /// one it has (a backup being merged). Returns how many it added.
  Future<int> addMissing(List<ProgressPhoto> photos) async {
    if (!canSave) throw StateError('Progress photos can\'t be saved this launch');
    final missing = {
      for (final photo in photos)
        if (!_box.containsKey(photo.id)) photo.id: photo.toMap(),
    };
    await _box.putAll(missing);
    if (missing.isNotEmpty) hooks?.replaced();
    return missing.length;
  }

  /// Deletes every record and the image folder ("Erase all data"). The box
  /// stays open: the app carries on, empty, as after a fresh install.
  Future<void> clear() async {
    await _box.clear();
    final dir = directory;
    if (await dir.exists()) await dir.delete(recursive: true);
    _emptyRemoved();
    hooks?.replaced();
  }

  void _deleteFile(String relative) {
    final file = _localFile(relative);
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException catch (e) {
      // The record goes anyway; a stray file only costs space.
      debugPrint('Progress photos: could not delete $relative: $e');
    }
  }
}
