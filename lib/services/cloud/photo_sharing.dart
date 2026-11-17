import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../models/progress_photo.dart';
import '../../state/photo_backup_controller.dart';
import '../../state/progress_photo_store.dart';
import '../image_shrinker.dart';
import 'cloud_consent.dart';
import 'coach_events.dart';
import 'photo_backup.dart';
import 'photo_storage.dart';
import 'sync_models.dart';
import 'sync_remote.dart';

/// Sharing progress photos with the coach, one photo at a time (coach-4):
/// the only phone-side writer of a photo record's `sharedWithLink` (the
/// server clears it when a link ends; photo backup never names it).
///
/// Everything here runs as [PhotoBackupController.exclusive], the one writer
/// of the account's photo records and images: a switch-off purge under way
/// finishes first, so it can't delete a photo that is being shared, and the
/// next pass finds the share done.
///
/// **Sharing** a photo whose image is not in the account uploads it, and
/// every photo that goes to a coach goes through the [ImageShrinker]: a JPEG
/// of at most 1600 px with no EXIF (no location). A photo already backed up
/// is uploaded again only when the shrinker had to change it; otherwise the
/// account's copy already is the shrunk one. The records of a batch go in
/// one atomic write, with `sharedWithLink` stamped by this install, and only
/// then is anything marked shared here; a failed upload marks nothing. A
/// photo in the backup's ledger moves to the write's `updatedAt` (its
/// fingerprint excludes `sharedWithLink`), so the next pass has nothing to
/// upload for it. A photo already shared with the link is not sent again;
/// only a check-in's `checkinId` and `pose` it gained since are written to
/// its record (read first, so tags the record has cost no write).
///
/// **Unsharing** a photo that photo backup holds only takes the mark off the
/// record (the backup keeps its image); one that exists in the account only
/// because it was shared has its image deleted and its record hard-deleted.
class PhotoSharing {
  PhotoSharing({
    required this.store,
    required this.remote,
    required this.files,
    required this.backup,
    required this.shrinker,
    required this.events,
    required this.installId,
    required this.temp,
  });

  final ProgressPhotoStore store;
  final SyncRemote remote;
  final PhotoStorage files;
  final PhotoBackupController backup;
  final ImageShrinker shrinker;
  final CoachEvents events;

  /// This install's id, each record's `deviceId`.
  final String installId;

  /// Where shrunk copies are made; each is deleted once uploaded.
  final Directory temp;

  /// The most photos one share carries (the event's, and the rules').
  static const maxPerShare = 20;

  static const _collection = PhotoBackup.collection;

  PhotoBackupLedger get _ledger => backup.ledger;

  int get _nowMs => clock.now().millisecondsSinceEpoch;

  /// Shares [ids] (at most [maxPerShare]) with the coach link [linkId], the
  /// client's own active link; returns how many were newly shared. With
  /// [announce], one `photosShared` event tells the coach of the batch.
  /// Throws [PhotoStorageException] or [SyncRemoteException], having marked
  /// nothing shared.
  Future<int> share(String uid, String linkId, List<String> ids, {bool announce = true}) async {
    final unique = ids.toSet().toList();
    if (unique.length > maxPerShare) {
      throw ArgumentError.value(ids.length, 'ids', 'at most $maxPerShare photos at once');
    }
    _checkIds(unique);
    final shared = await backup.exclusive(() => _share(uid, linkId, unique), uid: uid);
    if (announce && shared.isNotEmpty) {
      try {
        await events.photosShared(uid, const Uuid().v4(), shared);
      } catch (e) {
        // The photos are shared; only the coach's push is missing.
        debugPrint('Photo sharing: the coach could not be told: $e');
      }
    }
    return shared.length;
  }

  /// Takes [ids] back from whoever they are shared with. Throws as [share]
  /// does, with the marks that were not cleared left in place.
  Future<void> unshare(String uid, List<String> ids) async {
    final unique = ids.toSet().toList();
    _checkIds(unique);
    if (unique.isEmpty) return;
    await backup.exclusive(() => _unshare(uid, unique), uid: uid);
  }

  /// Photo ids are UUIDs; the rules take at most [maxIdLength] characters.
  static const maxIdLength = 128;

  static void _checkIds(List<String> ids) {
    for (final id in ids) {
      if (id.isEmpty || id.length > maxIdLength) {
        throw ArgumentError.value(id, 'ids', 'a photo id is 1 to $maxIdLength characters');
      }
    }
  }

  /// Clears the local marks of every link but [activeLinkId] (the server
  /// already unshared them when their link ended); null clears every mark.
  Future<void> forgetOtherLinks(String? activeLinkId) async {
    if (!store.canSave) return;
    await backup.exclusive(() async {
      final stale = [
        for (final photo in store.shared)
          if (photo.sharedWith != activeLinkId) photo.id,
      ];
      if (stale.isNotEmpty) await store.setShared(stale, null);
    });
  }

  /// Writes [writes] (stamped [at], by photo id) in one batch. Refused
  /// because a newer record is there (the server's, or another phone's), it
  /// goes once more stamped past it; a tombstone stays final.
  Future<void> _commit(
    String uid,
    HeadUpdate head,
    Map<String, int> at,
    List<RemoteWrite> Function() writes,
  ) async {
    try {
      await remote.commit(uid, writes(), head);
    } on SyncRemoteException catch (e) {
      if (e.kind != SyncErrorKind.permissionDenied) rethrow;
      var newer = false;
      for (final id in at.keys.toList()) {
        final current = await remote.fetch(uid, _collection, id);
        if (current == null) continue;
        if (current.deleted) rethrow;
        at[id] = math.max(at[id]!, current.updatedAt + 1);
        newer = true;
      }
      if (!newer) rethrow;
      await remote.commit(uid, writes(), head);
    }
  }

  // ---- share ------------------------------------------------------------------------

  /// Whether the account may be written for [uid] from this phone now.
  CloudConsent _consentFor(String uid) {
    final account = backup.account;
    final consent = account.consent;
    if (consent == null || !account.backupEnabled || account.user?.uid != uid) {
      throw const SyncRemoteException(SyncErrorKind.unauthenticated, 'Back up & sync is off');
    }
    return consent;
  }

  Future<HeadUpdate> _headUpdate(String uid) async {
    final consent = _consentFor(uid);
    // As a backup pass does: another phone's newer agreement is taken by the
    // next sync first, never overwritten by this write.
    final head = await remote.head(uid);
    if (reconcileConsent(consent, head?.consent) is! KeepConsent) {
      throw const SyncRemoteException(SyncErrorKind.other, 'the agreement changed on another phone');
    }
    return HeadUpdate(deviceId: installId, consent: consent.toFirestore());
  }

  Future<List<String>> _share(String uid, String linkId, List<String> ids) async {
    if (!store.canSave) throw StateError('Progress photos can\'t be saved this launch');
    final photos = <ProgressPhoto>[];
    // Already marked shared with this link: only a check-in's tags may be
    // new, unless the mark outlived the share. Link ids repeat when the same
    // coach is linked again, and with backup off the server hard-deletes the
    // record it unshares, so no pull clears the mark here (coach-4 M2): the
    // record says whether it still holds.
    final retag = <ProgressPhoto, RemoteDoc>{};
    for (final id in ids) {
      final photo = store.find(id);
      if (photo == null) continue;
      if (photo.sharedWith != linkId) {
        photos.add(photo);
        continue;
      }
      final record = await remote.fetch(uid, _collection, photo.id);
      if (record == null || record.deleted || record.data['sharedWithLink'] != linkId) {
        // The mark outlived its share: share it as new.
        photos.add(photo);
      } else if (record.data['checkinId'] != photo.checkinId || record.data['pose'] != photo.pose?.name) {
        retag[photo] = record;
      }
    }
    if (photos.isEmpty && retag.isEmpty) return const [];
    final head = await _headUpdate(uid);

    // The images first. None is marked until the records are written.
    final bytesOf = <String, int>{};
    final uploadedNew = <String>[];
    final scratch = <File>[];
    // Backed up, with its image there: only its record changes.
    bool recordOnly(ProgressPhoto photo) =>
        _ledger.inCloud(uid, photo.id) && _ledger.skipped(uid, photo.id) != 'missing';
    try {
      for (final photo in photos) {
        var file = store.fileOf(photo);
        if (file == null) {
          if (!recordOnly(photo)) {
            throw const PhotoStorageException(PhotoStorageErrorKind.notFound, 'the image is not on this phone');
          }
          // Backup keeps the original, location and all, and its image is not
          // on this phone: bring it down to shrink it, then it goes up over
          // the same object, so the coach never reads the original. A failed
          // download (offline) refuses the share.
          temp.createSync(recursive: true);
          file = File(p.join(temp.path, 'download_${photo.id}.jpg'));
          scratch.add(file);
          await files.download(uid, photo.id, file);
        }
        final File small;
        try {
          small = await shrinker.jpegAtMost(file, temp);
        } on FormatException catch (e) {
          throw PhotoStorageException(PhotoStorageErrorKind.denied, '$e');
        }
        final changed = small.path != file.path;
        if (changed) scratch.add(small);
        if (recordOnly(photo) && !changed) continue;
        final bytes = small.lengthSync();
        if (bytes == 0 || bytes >= PhotoStorage.maxBytes) {
          throw PhotoStorageException(PhotoStorageErrorKind.denied, '$bytes bytes');
        }
        await files.upload(uid, photo.id, small, contentType: 'image/jpeg');
        bytesOf[photo.id] = bytes;
        if (!_ledger.inCloud(uid, photo.id)) uploadedNew.add(photo.id);
      }
      final at = {
        for (final photo in photos) photo.id: math.max(_nowMs, (_ledger.entries(uid)[photo.id]?.updatedAt ?? 0) + 1),
        for (final MapEntry(key: photo, value: record) in retag.entries)
          photo.id: math.max(_nowMs, math.max(_ledger.entries(uid)[photo.id]?.updatedAt ?? 0, record.updatedAt) + 1),
      };
      List<RemoteWrite> writes() => [
        for (final photo in photos)
          RemoteWrite.put(
            collection: _collection,
            id: photo.id,
            fields: recordOnly(photo)
                ? {'sharedWithLink': linkId, 'bytes': ?bytesOf[photo.id]}
                : {...PhotoBackup.fieldsOf(photo, bytes: bytesOf[photo.id]), 'sharedWithLink': linkId},
            updatedAt: at[photo.id]!,
            deviceId: installId,
          ),
        // The two tags only: the image and the other fields stay as they are.
        for (final photo in retag.keys)
          RemoteWrite.put(
            collection: _collection,
            id: photo.id,
            fields: {'checkinId': photo.checkinId, 'pose': photo.pose?.name},
            updatedAt: at[photo.id]!,
            deviceId: installId,
          ),
      ];
      await _commit(uid, head, at, writes);
      // A backed-up photo's ledger moves past the write (its fingerprint
      // stays: photo backup sends the rest of the record if it differs).
      for (final photo in retag.keys) {
        final known = _ledger.entries(uid)[photo.id];
        if (known != null) {
          await _ledger.put(uid, photo.id, LedgerEntry(fingerprint: known.fingerprint, updatedAt: at[photo.id]!));
        }
      }

      await store.setShared([for (final photo in photos) photo.id], linkId);
      for (final photo in photos) {
        final known = _ledger.entries(uid)[photo.id];
        if (known == null && !backup.on) continue;
        // Its image was missing in the account, and is there now.
        if (_ledger.skipped(uid, photo.id) == 'missing') await _ledger.remove(uid, photo.id);
        await _ledger.put(
          uid,
          photo.id,
          LedgerEntry(fingerprint: known?.fingerprint ?? PhotoBackup.fingerprint(photo), updatedAt: at[photo.id]!),
        );
      }
      return [for (final photo in photos) photo.id];
    } catch (_) {
      // Images that went up for nothing: no record names them.
      for (final id in uploadedNew) {
        try {
          await files.delete(uid, id);
        } catch (e) {
          debugPrint('Photo sharing: could not remove the image of $id: $e');
        }
      }
      rethrow;
    } finally {
      for (final file in scratch) {
        try {
          if (file.existsSync()) file.deleteSync();
        } on FileSystemException catch (e) {
          debugPrint('Photo sharing: could not delete ${file.path}: $e');
        }
      }
    }
  }

  // ---- unshare ----------------------------------------------------------------------

  Future<void> _unshare(String uid, List<String> ids) async {
    if (!store.canSave) throw StateError('Progress photos can\'t be saved this launch');
    if (backup.account.user?.uid != uid) {
      throw const SyncRemoteException(SyncErrorKind.unauthenticated, 'signed in as someone else');
    }
    final photos = [
      for (final id in ids)
        if (store.find(id) case final photo? when photo.sharedWith != null) photo,
    ];
    if (photos.isEmpty) return;
    // Backed up: the backup keeps the photo, only the mark goes. Otherwise
    // the account holds it only because it was shared, and none of it stays.
    final keep = backup.on ? [for (final p in photos) if (_ledger.inCloud(uid, p.id)) p] : <ProgressPhoto>[];
    final drop = [for (final p in photos) if (!keep.contains(p)) p];

    if (keep.isNotEmpty) {
      final head = await _headUpdate(uid);
      final at = {
        for (final photo in keep) photo.id: math.max(_nowMs, _ledger.entries(uid)[photo.id]!.updatedAt + 1),
      };
      List<RemoteWrite> writes() => [
        for (final photo in keep)
          RemoteWrite.put(
            collection: _collection,
            id: photo.id,
            fields: const {'sharedWithLink': null},
            updatedAt: at[photo.id]!,
            deviceId: installId,
          ),
      ];
      await _commit(uid, head, at, writes);
      for (final photo in keep) {
        final known = _ledger.entries(uid)[photo.id]!;
        await _ledger.put(uid, photo.id, LedgerEntry(fingerprint: known.fingerprint, updatedAt: at[photo.id]!));
      }
    }

    if (drop.isNotEmpty) {
      // Image first: if the record delete then fails, the marks stay and a
      // retry finds the image gone (a delete of nothing counts as done) and
      // finishes the record.
      for (final photo in drop) {
        await files.delete(uid, photo.id);
      }
      await remote.hardDelete(uid, [for (final photo in drop) (_collection, photo.id)]);
      for (final photo in drop) {
        await _ledger.remove(uid, photo.id);
      }
    }
    await store.setShared([for (final photo in photos) photo.id], null);
  }
}
