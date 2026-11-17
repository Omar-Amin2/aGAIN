import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/progress_photo.dart';
import '../../state/progress_photo_store.dart';
import 'cloud_consent.dart';
import 'photo_storage.dart';
import 'sync_models.dart';
import 'sync_remote.dart';

/// What [PhotoBackup] remembers on this phone (SharedPreferences, never in a
/// backup file: `PreferencesSection` carries only its allow-list, and "Erase
/// all data" clears it, so an erase never deletes anything in the account).
///
/// Per account (`photoBackup.<uid>`): which photos are in the account, with
/// the record as last uploaded or pulled (a fingerprint) and its `updatedAt`;
/// how far the `photos` collection was pulled; the photos that can't be
/// uploaded (not an image the rules take, too large) or whose image is
/// missing in the cloud. A photo here, with no image on the phone, is
/// downloaded.
///
/// For the phone (`photoBackup.deletes`): photos the lifter deleted whose
/// cloud copy is still to go, false while the delete's Undo shows. It
/// survives restarts, so a delete made offline reaches the account later.
///
/// `account.photoPurge` names the account whose photos are still to be
/// deleted from the cloud (the switch turned off); under `account.`, which
/// "Erase all data" keeps, like the account's other unfinished erases.
class PhotoBackupLedger {
  PhotoBackupLedger(SharedPreferences prefs) : _prefs = _SharedPrefs(prefs);

  /// In memory: each phone of a test its own.
  @visibleForTesting
  PhotoBackupLedger.memory() : _prefs = _MemoryPrefs();

  static const prefix = 'photoBackup.';
  static const kDeletes = 'photoBackup.deletes';
  static const kPurge = 'account.photoPurge';

  final _Prefs _prefs;
  final _cache = <String, _Account>{};
  Map<String, bool>? _deletes;

  static String _key(String uid) => '$prefix$uid';

  _Account _account(String uid) => _cache[uid] ??= _Account.read(_prefs.getString(_key(uid)));

  Future<void> _save(String uid) => _prefs.setString(_key(uid), jsonEncode(_account(uid).toJson()));

  /// The photos of [uid] in the account, by id.
  Map<String, LedgerEntry> entries(String uid) => _account(uid).photos;

  bool inCloud(String uid, String id) => _account(uid).photos.containsKey(id);

  /// Why [id] isn't uploaded or downloaded (`type`, `size`, `missing`), or null.
  String? skipped(String uid, String id) => _account(uid).skip[id];

  int cursor(String uid) => _account(uid).cursor;
  int? pulledHead(String uid) => _account(uid).head;

  Future<void> put(String uid, String id, LedgerEntry entry) {
    _account(uid).photos[id] = entry;
    return _save(uid);
  }

  Future<void> remove(String uid, String id) {
    final a = _account(uid);
    a.photos.remove(id);
    a.skip.remove(id);
    return _save(uid);
  }

  Future<void> skip(String uid, String id, String why) {
    _account(uid).skip[id] = why;
    return _save(uid);
  }

  Future<void> setCursor(String uid, int micros) {
    final a = _account(uid);
    a.cursor = math.max(a.cursor, micros);
    return _save(uid);
  }

  Future<void> setPulledHead(String uid, int? micros) {
    _account(uid).head = micros;
    return _save(uid);
  }

  /// Forgets what this phone knows of [uid]'s photos in the account, so the
  /// next pass reads them all again (a restore replaced the records, the
  /// switch moved, the cloud copy was erased). Nothing is deleted.
  Future<void> reset(String uid) {
    _cache.remove(uid);
    return _prefs.remove(_key(uid));
  }

  /// [reset] for every account (the records were replaced).
  Future<void> resetAll() async {
    _cache.clear();
    for (final key in _prefs.getKeys().where((k) => k.startsWith(prefix) && k != kDeletes).toList()) {
      await _prefs.remove(key);
    }
  }

  // ---- deletes --------------------------------------------------------------------

  Map<String, bool> get _deleteMap => _deletes ??= _readDeletes(_prefs.getString(kDeletes));

  static Map<String, bool> _readDeletes(String? json) {
    try {
      final v = json == null ? null : jsonDecode(json);
      if (v is Map) return {for (final e in v.entries) if (e.key is String && e.value is bool) e.key as String: e.value as bool};
    } catch (_) {}
    return {};
  }

  Future<void> _saveDeletes() => _prefs.setString(kDeletes, jsonEncode(_deleteMap));

  /// Photos whose cloud copy is to be deleted: true once due.
  Map<String, bool> get deletes => Map.unmodifiable(_deleteMap);

  bool deleteQueued(String id) => _deleteMap.containsKey(id);

  Future<void> queueDelete(String id, {required bool due}) {
    _deleteMap[id] = due;
    return _saveDeletes();
  }

  Future<void> unqueueDelete(String id) {
    if (_deleteMap.remove(id) == null) return Future.value();
    return _saveDeletes();
  }

  /// Every delete is due: the Undos that held them back ended with the
  /// last launch.
  Future<void> releaseDeletes() {
    if (_deleteMap.values.every((due) => due)) return Future.value();
    _deleteMap.updateAll((_, _) => true);
    return _saveDeletes();
  }

  // ---- the switch turned off ----------------------------------------------------------

  String? get purgeFor => _prefs.getString(kPurge);

  Future<void> setPurge(String? uid) => uid == null ? _prefs.remove(kPurge) : _prefs.setString(kPurge, uid);
}

/// The few preference calls the ledger makes.
abstract class _Prefs {
  String? getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
  Set<String> getKeys();
}

class _SharedPrefs implements _Prefs {
  _SharedPrefs(this._p);
  final SharedPreferences _p;

  @override
  String? getString(String key) => _p.getString(key);
  @override
  Future<void> setString(String key, String value) => _p.setString(key, value);
  @override
  Future<void> remove(String key) => _p.remove(key);
  @override
  Set<String> getKeys() => _p.getKeys();
}

class _MemoryPrefs implements _Prefs {
  final _values = <String, String>{};

  @override
  String? getString(String key) => _values[key];
  @override
  Future<void> setString(String key, String value) async => _values[key] = value;
  @override
  Future<void> remove(String key) async => _values.remove(key);
  @override
  Set<String> getKeys() => _values.keys.toSet();
}

/// One photo in the account, as this phone last wrote or read it.
@immutable
class LedgerEntry {
  const LedgerEntry({required this.fingerprint, required this.updatedAt});

  /// [PhotoBackup.fingerprint] of the record in the account.
  final String fingerprint;

  /// Its document's `updatedAt`: a later write must be stamped past it.
  final int updatedAt;
}

class _Account {
  _Account(this.photos, this.skip, this.cursor, this.head);

  final Map<String, LedgerEntry> photos;
  final Map<String, String> skip;
  int cursor;
  int? head;

  static _Account read(String? json) {
    try {
      final v = json == null ? null : jsonDecode(json);
      if (v is Map) {
        final photos = <String, LedgerEntry>{};
        final raw = v['photos'];
        if (raw is Map) {
          for (final e in raw.entries) {
            final entry = e.value;
            if (e.key is String && entry is Map && entry['fp'] is String && entry['at'] is int) {
              photos[e.key as String] = LedgerEntry(fingerprint: entry['fp'] as String, updatedAt: entry['at'] as int);
            }
          }
        }
        final skip = v['skip'];
        return _Account(
          photos,
          {if (skip is Map) for (final e in skip.entries) if (e.key is String && e.value is String) e.key as String: e.value as String},
          v['cursor'] is int ? v['cursor'] as int : 0,
          v['head'] is int ? v['head'] as int : null,
        );
      }
    } catch (e) {
      // Read as nothing known: the next pass reads the account again.
      debugPrint('Photo backup: ledger unreadable: $e');
    }
    return _Account({}, {}, 0, null);
  }

  Map<String, Object?> toJson() => {
    'cursor': cursor,
    'head': head,
    'photos': {for (final e in photos.entries) e.key: {'fp': e.value.fingerprint, 'at': e.value.updatedAt}},
    'skip': skip,
  };
}

/// Who a pass runs for, and what it may send.
@immutable
class PhotoBackupRun {
  const PhotoBackupRun({
    required this.uid,
    required this.deviceId,
    required this.consent,
    required this.uploadNew,
    this.cancelled,
  });

  final String uid;

  /// This install's id (`SyncController.installId`), each document's
  /// `deviceId`.
  final String deviceId;

  /// This phone's agreement; [CloudConsent.includesPhotos] is the switch.
  final CloudConsent consent;

  /// Whether new photos go up: the switch is on and Pro is usable (Pro, or
  /// before sales open: `ProController.earlyAccessUsable`). Without it, the
  /// photos already in the account stay there and keep their edits, deletes
  /// still go, and downloads still come.
  final bool uploadNew;

  /// Checked between steps, and before each record goes: the pass stops
  /// when it turns true (the account left or is leaving, an erase or a
  /// restore began, [consent] is no longer the phone's).
  final bool Function()? cancelled;
}

enum PhotoBackupOutcome {
  /// Everything it could do is done.
  done,

  /// Couldn't reach the account or Cloud Storage; the rest waits for the
  /// next pass.
  offline,

  /// The account refused it (signed out on the server).
  denied,

  /// The account's agreement differs from this phone's (changed on another
  /// phone): nothing was sent; the next sync takes it, then a pass runs.
  consentChanged,

  /// Stopped by [PhotoBackupRun.cancelled].
  cancelled,
}

@immutable
class PhotoBackupReport {
  const PhotoBackupReport(
    this.outcome, {
    this.uploaded = 0,
    this.downloaded = 0,
    this.deleted = 0,
    this.pulled = 0,
  });

  final PhotoBackupOutcome outcome;
  final int uploaded;
  final int downloaded;
  final int deleted;

  /// Records pulled from the account (added, changed or deleted here).
  final int pulled;

  @override
  String toString() =>
      'PhotoBackupReport(${outcome.name}, up $uploaded, down $downloaded, deleted $deleted, pulled $pulled)';
}

class _Stop implements Exception {
  const _Stop(this.outcome);
  final PhotoBackupOutcome outcome;
}

/// Progress-photo backup (Pro, audit C1; decisions.md, 12-13 Oct): the
/// images in Cloud Storage ([PhotoStorage], `users/{uid}/photos/{id}`) and a
/// record per photo in the account's `photos` collection, written through
/// the sync engine's [SyncRemote] in its document format (`updatedAt`,
/// `serverUpdatedAt`, `deviceId`, tombstones that are final), so another
/// phone or a restore learns which photos exist and downloads them.
///
/// The engine itself syncs SQLite rows; the photos are a Hive box with files,
/// so this pass runs beside it, after each sync that went through
/// (`PhotoBackupController`), and only while the switch
/// (`consent.photosAt`) is on for uploads. One pass, in order:
/// 1. reads the account head and settles the agreement as the engine does:
///    if another phone changed it, nothing is sent until the next sync takes
///    the change;
/// 2. the switch turned off ([PhotoBackupLedger.purgeFor]): deletes every
///    image and record of the account except the photos shared with a coach
///    (`sharedWithLink` set), which stay (hard deletes, so no phone loses
///    its own copy);
/// 3. pulls the `photos` records changed since the last pull (skipped when
///    nothing was written to the account since);
/// 4. sends the lifter's deletes (image, then a tombstone);
/// 5. uploads new photos (image, then record) and changed records;
/// 6. downloads the images this phone lacks, newest first.
///
/// Conflicts: the last record to reach the account wins, except that an
/// edit not uploaded yet wins over a pulled one (it goes up next, stamped
/// past it). A delete is final, as in sync.
class PhotoBackup {
  PhotoBackup({
    required this.store,
    required this.remote,
    required this.files,
    required this.ledger,
    DateTime Function()? clock,
    this.pageSize = 300,
  }) : _clock = clock ?? DateTime.now;

  final ProgressPhotoStore store;
  final SyncRemote remote;
  final PhotoStorage files;
  final PhotoBackupLedger ledger;
  final int pageSize;
  final DateTime Function() _clock;

  static const collection = 'photos';

  /// Pulls overlap the last one, as the engine's do (`SyncLimits.cursorOverlap`).
  static const cursorOverlap = Duration(seconds: 5);

  int get _nowMs => _clock().millisecondsSinceEpoch;

  /// What identifies a record's content: a pulled or uploaded record with
  /// another one has changed.
  ///
  /// Not the sharing mark (`sharedWithLink`): only photo sharing and the
  /// server write it, so it is never a local edit to upload. A photo with no
  /// check-in or pose has the print it had before they existed, so that
  /// update re-sends nothing.
  static String fingerprint(ProgressPhoto photo) => jsonEncode([
    photo.takenAt.millisecondsSinceEpoch,
    photo.note,
    photo.measurementIds,
    if (photo.checkinId != null || photo.pose != null) ...[photo.checkinId, photo.pose?.name],
  ]);

  /// The document fields of [photo] (its image is in Cloud Storage). Never
  /// `sharedWithLink`: a commit merges only the fields it names, so the
  /// stored mark stays; only photo sharing and the server write it.
  static Map<String, Object?> fieldsOf(ProgressPhoto photo, {int? bytes}) => {
    'takenAt': photo.takenAt.millisecondsSinceEpoch,
    'note': photo.note,
    'measurementIds': photo.measurementIds,
    'checkinId': photo.checkinId,
    'pose': photo.pose?.name,
    'ext': _extOf(photo.imagePath),
    'bytes': ?bytes,
  };

  static String _extOf(String path) {
    final dot = path.lastIndexOf('.');
    final ext = dot < 0 ? '' : path.substring(dot).toLowerCase();
    return PhotoStorage.contentTypeFor('x$ext') == null ? '.jpg' : ext;
  }

  /// A pulled live document as a record, or null when it can't be read.
  static ProgressPhoto? photoFrom(RemoteDoc doc) {
    final d = doc.data;
    final takenAt = d['takenAt'];
    if (takenAt is! int || doc.id.isEmpty || doc.id.contains('/')) return null;
    final ext = d['ext'] is String ? _extOf('x${d['ext']}') : '.jpg';
    final note = d['note'];
    final links = d['measurementIds'];
    final shared = d['sharedWithLink'];
    final checkin = d['checkinId'];
    return ProgressPhoto(
      id: doc.id,
      imagePath: '${ProgressPhotoStore.folder}/${doc.id}$ext',
      takenAt: DateTime.fromMillisecondsSinceEpoch(takenAt),
      note: note is String && note.isNotEmpty ? note : null,
      measurementIds: links is List
          ? List.unmodifiable({for (final id in links) if (id is String && id.isNotEmpty) id})
          : const [],
      sharedWith: shared is String && shared.isNotEmpty ? shared : null,
      checkinId: checkin is String && checkin.isNotEmpty ? checkin : null,
      pose: ProgressPhoto.poseNamed(d['pose']),
    );
  }

  /// One pass ([PhotoBackup]). Never throws; the report says how it ended.
  Future<PhotoBackupReport> run(PhotoBackupRun run) async {
    var uploaded = 0, downloaded = 0, deleted = 0, pulled = 0;
    PhotoBackupReport report(PhotoBackupOutcome o) =>
        PhotoBackupReport(o, uploaded: uploaded, downloaded: downloaded, deleted: deleted, pulled: pulled);
    void check() {
      if (run.cancelled?.call() ?? false) throw const _Stop(PhotoBackupOutcome.cancelled);
    }

    if (!store.canSave) return report(PhotoBackupOutcome.done);
    final uid = run.uid;
    try {
      final head = await remote.head(uid);
      if (reconcileConsent(run.consent, head?.consent) is! KeepConsent) {
        return report(PhotoBackupOutcome.consentChanged);
      }
      check();
      final headUpdate = HeadUpdate(deviceId: run.deviceId, consent: run.consent.toFirestore());
      if (ledger.purgeFor == uid) {
        await _purge(uid, check);
        check();
      }
      final headAt = head?.lastWriteMicros;
      final pulledHead = ledger.pulledHead(uid);
      if (headAt != null && (pulledHead == null || headAt > pulledHead)) {
        pulled = await _pull(uid, check);
        await ledger.setPulledHead(uid, headAt);
      }
      check();
      deleted = await _sendDeletes(uid, headUpdate, check, photosOn: run.consent.includesPhotos);
      if (run.consent.includesPhotos) uploaded = await _upload(run, headUpdate, check);
      downloaded = await _download(uid, check);
      return report(PhotoBackupOutcome.done);
    } on _Stop catch (s) {
      return report(s.outcome);
    } on SyncRemoteException catch (e) {
      debugPrint('Photo backup: $e');
      return report(e.isTransient ? PhotoBackupOutcome.offline : PhotoBackupOutcome.denied);
    } on PhotoStorageException catch (e) {
      debugPrint('Photo backup: $e');
      return report(e.isTransient ? PhotoBackupOutcome.offline : PhotoBackupOutcome.denied);
    } catch (e, st) {
      debugPrint('Photo backup failed: $e\n$st');
      return report(PhotoBackupOutcome.offline);
    }
  }

  /// The switch turned off: every image, then every record, hard-deleted
  /// (a tombstone would delete the photos on the account's other phones),
  /// except a photo shared with a coach: its record and image stay, as the
  /// coach is looking at them. Images go one by one (not `deleteAll`, which
  /// would take the shared ones): those of the account's records and of this
  /// phone's photos, which may have an image with no record yet.
  Future<void> _purge(String uid, void Function() check) async {
    PageToken? after;
    final ids = <String>[];
    final keptIds = <String>{};
    do {
      final page = await remote.changedSince(uid, collection, sinceMicros: 0, after: after, limit: pageSize);
      for (final doc in page.docs) {
        final shared = doc.data['sharedWithLink'];
        if (!doc.deleted && shared is String && shared.isNotEmpty) {
          keptIds.add(doc.id);
        } else {
          ids.add(doc.id);
        }
      }
      after = page.next;
    } while (after != null);
    // An image whose record never went up (the pass was cut short between
    // the two) is this phone's own photo with no record to list.
    final images = {
      ...ids,
      for (final photo in store.photos)
        if (!keptIds.contains(photo.id) && ledger.skipped(uid, photo.id) == null) photo.id,
    };
    for (final id in images) {
      check();
      await files.delete(uid, id);
    }
    check();
    for (var i = 0; i < ids.length; i += 400) {
      await remote.hardDelete(uid, [for (final id in ids.skip(i).take(400)) (collection, id)]);
    }
    // What the phone knows of the kept ones stays, so they are not sent again.
    final kept = <String, LedgerEntry>{};
    for (final id in keptIds) {
      final entry = ledger.entries(uid)[id];
      if (entry != null) kept[id] = entry;
    }
    await ledger.reset(uid);
    for (final MapEntry(key: id, value: entry) in kept.entries) {
      await ledger.put(uid, id, entry);
    }
    if (ledger.purgeFor == uid) await ledger.setPurge(null);
  }

  Future<int> _pull(String uid, void Function() check) async {
    var cursor = ledger.cursor(uid);
    final since = math.max(0, cursor - cursorOverlap.inMicroseconds);
    var applied = 0;
    PageToken? after;
    do {
      final page = await remote.changedSince(uid, collection, sinceMicros: since, after: after, limit: pageSize);
      check();
      for (final doc in page.docs) {
        if (await _apply(uid, doc)) applied++;
        cursor = math.max(cursor, doc.serverMicros);
      }
      await ledger.setCursor(uid, cursor);
      after = page.next;
    } while (after != null);
    return applied;
  }

  /// Applies one pulled record; whether it changed anything here.
  Future<bool> _apply(String uid, RemoteDoc doc) async {
    final known = ledger.entries(uid)[doc.id];
    if (doc.deleted) {
      await ledger.unqueueDelete(doc.id);
      final here = store.find(doc.id) != null;
      if (here) await store.deleteFromCloud(doc.id);
      if (known != null || ledger.skipped(uid, doc.id) != null) await ledger.remove(uid, doc.id);
      return here;
    }
    final remote = photoFrom(doc);
    if (remote == null) return false;
    final print = fingerprint(remote);
    // Deleted here, its delete still to go: it isn't brought back.
    if (ledger.deleteQueued(doc.id)) {
      await ledger.put(uid, doc.id, LedgerEntry(fingerprint: print, updatedAt: doc.updatedAt));
      return false;
    }
    final local = store.find(doc.id);
    final shareChanges = local != null && local.sharedWith != remote.sharedWith;
    if (local != null && known != null && fingerprint(local) != known.fingerprint) {
      // An edit made here not uploaded yet wins; it goes up stamped past this
      // one. The sharing mark is not an edit of this phone's: the account's
      // always stands.
      if (shareChanges) await store.setShared([doc.id], remote.sharedWith);
      await ledger.put(
        uid,
        doc.id,
        LedgerEntry(fingerprint: known.fingerprint, updatedAt: math.max(known.updatedAt, doc.updatedAt)),
      );
      return shareChanges;
    }
    final changes = local == null || fingerprint(local) != print;
    if (changes) {
      await store.putFromCloud(remote);
    } else if (shareChanges) {
      await store.setShared([doc.id], remote.sharedWith);
    }
    await ledger.put(uid, doc.id, LedgerEntry(fingerprint: print, updatedAt: doc.updatedAt));
    return changes || shareChanges;
  }

  Future<int> _sendDeletes(String uid, HeadUpdate head, void Function() check, {required bool photosOn}) async {
    var sent = 0;
    for (final MapEntry(key: id, value: due) in ledger.deletes.entries) {
      if (!due) continue;
      check();
      final entry = ledger.entries(uid)[id];
      if (entry == null) {
        // Never in this account, but its image may be: its record failed to
        // go up after it. With the switch off, the purge deletes every image.
        if (photosOn) await files.delete(uid, id);
        await ledger.unqueueDelete(id);
        continue;
      }
      await files.delete(uid, id);
      check();
      final write = RemoteWrite.tombstone(
        collection: collection,
        id: id,
        updatedAt: math.max(_nowMs, entry.updatedAt + 1),
        deviceId: head.deviceId,
      );
      try {
        await remote.commit(uid, [write], head);
      } on SyncRemoteException catch (e) {
        // Already a tombstone, or a newer edit that a delete still beats:
        // look, then try again stamped past it.
        if (e.kind != SyncErrorKind.permissionDenied) rethrow;
        final current = await remote.fetch(uid, collection, id);
        if (current != null && !current.deleted) {
          await ledger.put(uid, id, LedgerEntry(fingerprint: entry.fingerprint, updatedAt: current.updatedAt));
          continue;
        }
      }
      await ledger.remove(uid, id);
      await ledger.unqueueDelete(id);
      sent++;
    }
    return sent;
  }

  Future<int> _upload(PhotoBackupRun run, HeadUpdate head, void Function() check) async {
    final uid = run.uid;
    var sent = 0;
    // Oldest first, so an interrupted backup has the start of the series.
    for (final photo in store.photos.reversed) {
      check();
      if (ledger.deleteQueued(photo.id)) continue;
      final entry = ledger.entries(uid)[photo.id];
      final print = fingerprint(photo);
      if (entry != null) {
        if (entry.fingerprint == print) continue;
        // A new date, note or links: the record only.
        final at = math.max(_nowMs, entry.updatedAt + 1);
        if (await _put(uid, photo, head, at)) {
          await ledger.put(uid, photo.id, LedgerEntry(fingerprint: print, updatedAt: at));
        }
        continue;
      }
      if (!run.uploadNew || ledger.skipped(uid, photo.id) != null) continue;
      final file = store.fileOf(photo);
      if (file == null) continue;
      final type = PhotoStorage.contentTypeFor(photo.imagePath);
      final bytes = file.lengthSync();
      if (type == null || bytes == 0 || bytes >= PhotoStorage.maxBytes) {
        await ledger.skip(uid, photo.id, type == null ? 'type' : 'size');
        continue;
      }
      // A refusal stops the pass and is tried again by the next: what the
      // rules check (an image, its size) was checked above, so it is the
      // account (signed out) or rules not deployed yet, not this photo.
      await files.upload(uid, photo.id, file, contentType: type);
      // The upload can take a while: its record, and the agreement the head
      // carries with it, go only if the pass may still send.
      check();
      final at = _nowMs;
      if (await _put(uid, photo, head, at, bytes: bytes)) {
        await ledger.put(uid, photo.id, LedgerEntry(fingerprint: print, updatedAt: at));
        sent++;
      }
    }
    return sent;
  }

  /// Writes [photo]'s record; false when the account holds a newer one or
  /// its tombstone (which wins here: the photo was deleted on another phone).
  Future<bool> _put(String uid, ProgressPhoto photo, HeadUpdate head, int at, {int? bytes}) async {
    final write = RemoteWrite.put(
      collection: collection,
      id: photo.id,
      fields: fieldsOf(photo, bytes: bytes),
      updatedAt: at,
      deviceId: head.deviceId,
    );
    try {
      await remote.commit(uid, [write], head);
      return true;
    } on SyncRemoteException catch (e) {
      if (e.kind != SyncErrorKind.permissionDenied) rethrow;
      final current = await remote.fetch(uid, collection, photo.id);
      if (current == null) rethrow;
      if (current.deleted) {
        await files.delete(uid, photo.id);
        await store.deleteFromCloud(photo.id);
        await ledger.remove(uid, photo.id);
      } else {
        // Newer there: the next pass sends this edit stamped past it.
        final known = ledger.entries(uid)[photo.id];
        await ledger.put(
          uid,
          photo.id,
          LedgerEntry(fingerprint: known?.fingerprint ?? '', updatedAt: current.updatedAt),
        );
      }
      return false;
    }
  }

  Future<int> _download(String uid, void Function() check) async {
    var got = 0;
    final inCloud = ledger.entries(uid);
    for (final photo in store.photos) {
      if (!inCloud.containsKey(photo.id) || ledger.skipped(uid, photo.id) != null) continue;
      if (store.fileOf(photo) != null) continue;
      check();
      final target = store.fileFor(photo);
      final part = File('${target.path}.part');
      try {
        target.parent.createSync(recursive: true);
        await files.download(uid, photo.id, part);
        part.renameSync(target.path);
      } on PhotoStorageException catch (e) {
        if (part.existsSync()) part.deleteSync();
        if (e.kind != PhotoStorageErrorKind.notFound) rethrow;
        await ledger.skip(uid, photo.id, 'missing');
        continue;
      } on FileSystemException catch (e) {
        if (part.existsSync()) part.deleteSync();
        debugPrint('Photo backup: could not save ${photo.imagePath}: $e');
        continue;
      }
      await store.fileArrived(photo.id);
      got++;
    }
    return got;
  }
}
