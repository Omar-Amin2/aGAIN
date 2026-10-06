import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/progress_photo.dart';
import 'hive_boxes.dart';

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

  /// The most photos one pick adds (`pickMultiImage(limit:)`).
  static const batchLimit = 10;

  final Box<dynamic> _box;
  final Directory _root;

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
    return ProgressPhotoStore(opened.box, documents, canSave: !opened.inMemory);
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

  /// The photo stored under [id], or null.
  ProgressPhoto? find(String id) => ProgressPhoto.fromEntry(id, _box.get(id));

  /// [photo]'s image, or null when the file is gone (restored from a backup
  /// without it, removed by hand): the photo still lists, and can be
  /// deleted.
  File? fileOf(ProgressPhoto photo) {
    final file = File(p.join(_root.path, photo.imagePath));
    return file.existsSync() ? file : null;
  }

  /// Copies the images at [sourcePaths] (the picker's temporary files) into
  /// [folder] and records them as taken at [takenAt]. Returns the new
  /// photos, in the order given. Throws when ![canSave].
  Future<List<ProgressPhoto>> add(List<String> sourcePaths, {required DateTime takenAt}) async {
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
      final relative = p.join(folder, '$stamp$ext');
      File(source).copySync(p.join(_root.path, relative));
      final photo = ProgressPhoto(id: const Uuid().v4(), imagePath: relative, takenAt: takenAt);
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

  /// Sets [id]'s note; blank clears it.
  Future<void> setNote(String id, String? note) async {
    final photo = find(id);
    if (photo == null) return;
    final text = note?.trim();
    await _box.put(
      id,
      ProgressPhoto(
        id: id,
        imagePath: photo.imagePath,
        takenAt: photo.takenAt,
        note: text == null || text.isEmpty ? null : text,
      ).toMap(),
    );
  }

  /// Deletes [id]'s image (if it is still there) and its record.
  Future<void> delete(String id) async {
    final photo = find(id);
    if (photo != null) _deleteFile(photo.imagePath);
    await _box.delete(id);
  }

  void _deleteFile(String relative) {
    final file = File(p.join(_root.path, relative));
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException catch (e) {
      // The record goes anyway; a stray file only costs space.
      debugPrint('Progress photos: could not delete $relative: $e');
    }
  }
}
