// Sharing progress photos with the coach (coach-4 T6), on a phone wired as
// `main` wires it: SyncPhone's account and sync over one FakeSyncRemote, a
// progress photo store, FakePhotoStorage for Cloud Storage, the
// PhotoBackupController and PhotoSharing on top. Every photo that goes up
// for a coach is shrunk first; a share runs under photo backup's lock (a
// switch-off purge can't delete a photo being shared); a restore clears the
// marks it carried; PhotoShareLinks drops the marks that no longer hold.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/fake_photo_storage.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/photo_backup.dart';
import 'package:workout_tracker/services/cloud/photo_sharing.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';
import 'package:workout_tracker/services/image_shrinker.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/coach_streams.dart';
import 'package:workout_tracker/state/photo_backup_controller.dart';
import 'package:workout_tracker/state/photo_share_links.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';

import '../support/harness.dart' show openTestProgressPhotos;
import '../support/sync_phone.dart';

/// Pro as the controller reads it.
class _Pro extends ChangeNotifier {
  bool usable = true;
}

/// What the real shrinker does to a big photo with a location: a smaller
/// file of its own, in the folder it is given.
class _Shrinker implements ImageShrinker {
  static const shrunkBytes = [0xFF, 0xD8, 0x53, 0x4D];
  final sources = <String>[];
  Object? failWith;

  /// A photo that needs no change: given back as it is.
  bool identity = false;

  @override
  Future<File> jpegAtMost(File source, Directory into, {int longest = 1600}) async {
    sources.add(source.path);
    if (failWith != null) throw failWith!;
    if (identity) return source;
    into.createSync(recursive: true);
    return File(p.join(into.path, 'small_${sources.length}.jpg'))..writeAsBytesSync(shrunkBytes);
  }
}

class _Phone {
  _Phone(this.phone, this.store, this.backup, this.sharing, this.shrinker, this.events, this.dir);

  final SyncPhone phone;
  final ProgressPhotoStore store;
  final PhotoBackupController backup;
  final PhotoSharing sharing;
  final _Shrinker shrinker;
  final FakeCoachEvents events;
  final Directory dir;
  var _n = 0;

  String get uid => phone.account.user!.uid;
  String get link => 'coach-1_$uid';

  static Future<_Phone> open(
    FakeSyncRemote remote,
    FakePhotoStorage files,
    _Pro pro,
    SharedPreferences prefs, {
    ImageShrinker Function(_Shrinker)? shrinkerOf,
  }) async {
    late final PhotoBackupController backup;
    final phone = await SyncPhone.open('A', remote: remote, prefs: prefs, photoFiles: files, alsoStop: () => backup.idle());
    final dir = Directory.systemTemp.createTempSync('wt_photo_sharing');
    final store = await openTestProgressPhotos(dir);
    backup = PhotoBackupController(
      backup: PhotoBackup(store: store, remote: remote, files: files, ledger: PhotoBackupLedger.memory()),
      account: phone.account,
      sync: phone.sync,
      proUsable: () => pro.usable,
      proChanges: pro,
    )..start();
    final shrinker = _Shrinker();
    final events = FakeCoachEvents();
    final sharing = PhotoSharing(
      store: store,
      remote: remote,
      files: files,
      backup: backup,
      shrinker: shrinkerOf?.call(shrinker) ?? shrinker,
      events: events,
      installId: phone.installId,
      temp: Directory(p.join(dir.path, 'shared')),
    );
    return _Phone(phone, store, backup, sharing, shrinker, events, dir);
  }

  Future<ProgressPhoto> add({DateTime? at}) async {
    final source = File(p.join(dir.path, 'picked_${_n++}.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF, _n, _n, _n]);
    return (await store.add([source.path], takenAt: at ?? DateTime(2026, 10, 5, 8, _n))).single;
  }

  Future<void> close() async {
    backup.dispose();
    await phone.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

void main() {
  late FakeSyncRemote remote;
  late FakePhotoStorage files;
  late _Pro pro;
  late SharedPreferences prefs;
  _Phone? phone;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    remote = testRemote();
    files = FakePhotoStorage();
    pro = _Pro();
  });

  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  Future<_Phone> open(WidgetTester tester) async {
    final a = phone = await _Phone.open(remote, files, pro, prefs);
    await a.phone.signIn(tester);
    await settle(tester);
    return a;
  }

  /// A test that ends by closing the phone: its timers must be gone before
  /// the test body ends.
  void t(String name, Future<void> Function(WidgetTester tester) body) => testWidgets(name, (tester) async {
    await body(tester);
    await phone?.close();
    phone = null;
  });

  Map<String, Map<String, Object?>> docs(_Phone a) => remote.docs(a.uid, PhotoBackup.collection);

  /// What [future] throws, or null.
  Future<Object?> failure(WidgetTester tester, Future<Object?> future) async {
    try {
      await drive(tester, future);
    } catch (e) {
      return e;
    }
    return null;
  }

  /// Photo backup on and the pass after it done: what [add]ed so far is in the account.
  Future<void> backupOn(WidgetTester tester, _Phone a) async {
    await drive(tester, a.backup.setOn(true));
    await settle(tester);
  }

  group('sharing', () {
    t('backup off: sharing uploads a shrunk JPEG and a record with sharedWithLink', (tester) async {
      final a = await open(tester);
      final photo = await a.add();

      expect(await drive(tester, a.sharing.share(a.uid, a.link, [photo.id])), 1);

      expect(a.shrinker.sources, [a.store.fileOf(photo)!.path], reason: 'the original went through the shrinker');
      expect(files.imagesOf(a.uid)[photo.id], _Shrinker.shrunkBytes, reason: 'what goes up is the shrunk copy');
      expect(files.objects[PhotoStorage.pathOf(a.uid, photo.id)]!.contentType, 'image/jpeg');
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link));
      expect(docs(a)[photo.id]!['deviceId'], a.phone.installId);
      expect(a.store.find(photo.id)!.sharedWith, a.link);
      expect(a.store.fileOf(photo)!.readAsBytesSync(), [0xFF, 0xD8, 0xFF, 1, 1, 1], reason: 'the phone keeps its own');
      expect(Directory(p.join(a.dir.path, 'shared')).listSync(), isEmpty, reason: 'the scratch copy is gone');
    });

    t('backup on and backed up: only the record changes, no upload', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      expect(a.backup.inCloud(a.store.find(photo.id)!), isTrue);
      a.shrinker.identity = true; // already small, with no location
      final before = files.uploads;

      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));

      expect(files.uploads, before, reason: 'the account already has this exact image');
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link));
      expect(a.store.find(photo.id)!.sharedWith, a.link);
    });

    t('one event for a batch of three', (tester) async {
      final a = await open(tester);
      final three = [await a.add(), await a.add(), await a.add()];

      expect(await drive(tester, a.sharing.share(a.uid, a.link, [for (final x in three) x.id])), 3);

      expect(a.events.photoEvents, hasLength(1));
      final event = a.events.photoEvents.single;
      expect(event.uid, a.uid);
      expect(event.eventId, isNotEmpty);
      expect(event.photoIds, unorderedEquals([for (final x in three) x.id]));
    });

    t('announce false writes no event', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id], announce: false));
      expect(a.events.photoEvents, isEmpty);
      expect(a.events.calls, 0);
      expect(a.store.find(photo.id)!.sharedWith, a.link);
    });

    t('a photo already shared with the link is not written or announced again', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      final uploads = files.uploads;

      expect(await drive(tester, a.sharing.share(a.uid, a.link, [photo.id])), 0);
      expect(files.uploads, uploads);
      expect(a.events.photoEvents, hasLength(1));
    });

    // Coach-4 final review M2: link ids repeat across generations. With
    // backup off the server hard-deletes an unshared record, and a phone
    // that went from one generation straight to the next keeps its mark.
    t('a mark that outlived its record (same link id, made again) is shared again', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      // The link ended: the server took the record and the image away.
      await remote.hardDelete(a.uid, [(PhotoBackup.collection, photo.id)]);
      files.objects.remove(PhotoStorage.pathOf(a.uid, photo.id));
      expect(a.store.find(photo.id)!.sharedWith, a.link, reason: "this phone never heard of it");

      expect(await drive(tester, a.sharing.share(a.uid, a.link, [photo.id])), 1);
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link));
      expect(files.imagesOf(a.uid)[photo.id], _Shrinker.shrunkBytes);
    });

    t('a mark whose record was unshared (backup on keeps it) is shared again', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      a.shrinker.identity = true;
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      final record = remote.doc(a.uid, PhotoBackup.collection, photo.id)!;
      remote.seed(a.uid, PhotoBackup.collection, photo.id, {...record, 'sharedWithLink': null});

      expect(await drive(tester, a.sharing.share(a.uid, a.link, [photo.id])), 1);
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link));
    });

    t('a shared photo picked into a check-in has its checkinId and pose written, not its image', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      final uploads = files.uploads;
      final shrunk = a.shrinker.sources.length;
      await a.store.tag(photo.id, checkinId: 'ck-1', pose: PhotoPose.side);

      expect(await drive(tester, a.sharing.share(a.uid, a.link, [photo.id], announce: false)), 0,
          reason: 'not newly shared');

      expect(docs(a)[photo.id], containsPair('checkinId', 'ck-1'));
      expect(docs(a)[photo.id], containsPair('pose', 'side'));
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link));
      expect(files.uploads, uploads, reason: 'the image is not sent again');
      expect(a.shrinker.sources, hasLength(shrunk));
      expect(a.events.photoEvents, hasLength(1), reason: 'only the first share was announced');
    });

    t('a shared photo whose tags the record already has is not written again', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await a.store.tag(photo.id, checkinId: 'ck-1', pose: PhotoPose.front);
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      final written = docs(a)[photo.id]!['serverUpdatedAt'];

      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));

      expect(docs(a)[photo.id]!['serverUpdatedAt'], written);
      expect(docs(a)[photo.id], containsPair('pose', 'front'));
    });

    t('a failed upload marks nothing shared', (tester) async {
      final a = await open(tester);
      final first = await a.add();
      final second = await a.add();
      files.failNext(PhotoStorageErrorKind.network);

      expect(await failure(tester, a.sharing.share(a.uid, a.link, [first.id, second.id])), isA<PhotoStorageException>());

      expect(a.store.shared, isEmpty);
      expect(docs(a), isEmpty);
      expect(files.imagesOf(a.uid), isEmpty);
      expect(a.events.photoEvents, isEmpty);
    });

    t('a failed record write marks nothing shared and leaves no image behind', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      remote.offline = true;
      expect(await failure(tester, a.sharing.share(a.uid, a.link, [photo.id])), isA<Object>());
      remote.offline = false;
      expect(a.store.shared, isEmpty);
      expect(files.imagesOf(a.uid), isEmpty, reason: 'no record names the uploaded image');
    });

    t('a file that is no picture marks nothing shared', (tester) async {
      final a = await open(tester);
      a.shrinker.failWith = const FormatException('Not a picture');
      final photo = await a.add();
      expect(await failure(tester, a.sharing.share(a.uid, a.link, [photo.id])), isA<PhotoStorageException>());
      expect(a.store.shared, isEmpty);
      expect(files.uploads, 0);
    });

    t('21 ids → ArgumentError', (tester) async {
      final a = await open(tester);
      final ids = [for (var i = 0; i < 21; i++) 'photo-$i'];
      await expectLater(a.sharing.share(a.uid, a.link, ids), throwsArgumentError);
      expect(a.events.photoEvents, isEmpty);
    });

    t('sharing a backed-up photo leaves the next backup pass with nothing to upload', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      final uploads = files.uploads;

      await drive(tester, a.phone.sync.syncNow());
      await settle(tester);
      await drive(tester, a.backup.runNow());

      expect(files.uploads, uploads);
      expect(a.backup.ledger.entries(a.uid)[photo.id]!.updatedAt, docs(a)[photo.id]!['updatedAt'],
          reason: 'the ledger knows the share write, so the pass sees nothing changed');
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link), reason: 'the pass did not touch the mark');
    });

    t("a photo shared before its first backup: the pass doesn't send the original over the shrunk copy",
        (tester) async {
      final a = await open(tester);
      await backupOn(tester, a);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      final uploads = files.uploads;

      await drive(tester, a.phone.sync.syncNow());
      await settle(tester);
      await drive(tester, a.backup.runNow());

      expect(files.uploads, uploads, reason: 'an unshrunk copy still has its location');
      expect(files.imagesOf(a.uid)[photo.id], _Shrinker.shrunkBytes);
    });

    t('a newer record in the account: the share goes once more, stamped past it', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      // The server's own write (a link that ended), newer than the ledger's.
      remote.seed(a.uid, PhotoBackup.collection, photo.id, {
        ...docs(a)[photo.id]!,
        'sharedWithLink': null,
        'updatedAt': DateTime.now().millisecondsSinceEpoch + 60000,
      });

      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));

      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link));
    });
  });

  test('only PhotoSharing writes sharedWithLink from the phone', () {
    // A document field set to a value: `'sharedWithLink': …`. Reading one
    // (`d['sharedWithLink']`) is not a write.
    final writers = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.readAsStringSync().contains("'sharedWithLink':"))
          f.path.replaceAll(r'\', '/'),
    ];
    expect(writers, ['lib/services/cloud/photo_sharing.dart']);
  });

  group('the lock and the images', () {
    t('a backed-up photo whose image is not on the phone is downloaded, shrunk and sent over the original',
        (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      // The original, location and all, is what backup holds.
      files.seed(a.uid, photo.id, [0xFF, 0xD8, 0x47, 0x50, 0x53], contentType: 'image/jpeg');
      a.store.fileOf(photo)!.deleteSync();
      final uploads = files.uploads;

      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));

      expect(files.imagesOf(a.uid)[photo.id], _Shrinker.shrunkBytes, reason: 'the shared object is the stripped one');
      expect(files.uploads, uploads + 1);
      expect(Directory(p.join(a.dir.path, 'shared')).listSync(), isEmpty);
      await drive(tester, a.phone.sync.syncNow());
      await settle(tester);
      await drive(tester, a.backup.runNow());
      expect(files.imagesOf(a.uid)[photo.id], _Shrinker.shrunkBytes, reason: 'backup does not send an original');
    });

    t('offline, that download refuses the share with the offline error and marks nothing', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      a.store.fileOf(photo)!.deleteSync();
      files.failNext(PhotoStorageErrorKind.network);

      final e = await failure(tester, a.sharing.share(a.uid, a.link, [photo.id]));

      expect(e, isA<PhotoStorageException>());
      expect((e! as PhotoStorageException).kind, PhotoStorageErrorKind.network);
      expect(a.store.shared, isEmpty);
      expect(docs(a)[photo.id], isNot(contains('sharedWithLink')));
    });

    t('signing out while a share waits: the share does nothing', (tester) async {
      final a = await open(tester);
      final uid = a.uid;
      final photo = await a.add();
      final hold = Completer<void>();
      final holder = a.backup.exclusive(() => hold.future);
      var outcome = 'pending';
      final share = a.sharing.share(a.uid, a.link, [photo.id]).then<void>((_) {
        outcome = 'shared';
      }, onError: (Object e) {
        outcome = e is SyncRemoteException ? 'refused' : 'other';
      });
      await settle(tester);
      expect(outcome, 'pending');

      // The account leaves while it waits (the sign-out's own stop would wait for the lock).
      await drive(tester, a.phone.auth.signOut());
      await settle(tester);
      expect(a.phone.account.isSignedIn, isFalse);
      hold.complete();
      await holder;
      await drive(tester, share);

      expect(outcome, 'refused');
      expect(a.store.shared, isEmpty);
      expect(files.uploads, 0);
      expect(remote.docs(uid, PhotoBackup.collection), isEmpty);
    });

    t('exclusive inside exclusive is refused, not a deadlock', (tester) async {
      final a = await open(tester);
      Object? caught;
      await a.backup.exclusive(() async {
        try {
          await a.backup.exclusive(() async {});
        } catch (e) {
          caught = e;
        }
      });
      expect(caught, isA<StateError>());
    });

    t('a restore during a pass waits for it before clearing marks', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      await a.store.setShared([photo.id], a.link);
      final reached = Completer<void>();
      final release = Completer<void>();
      files.beforeDelete = (_) async {
        if (!reached.isCompleted) reached.complete();
        await release.future;
      };
      unawaited(a.backup.setOn(false));
      await settle(tester);
      expect(reached.isCompleted, isTrue);

      await a.store.replaceAll([
        ProgressPhoto(id: photo.id, imagePath: photo.imagePath, takenAt: photo.takenAt, sharedWith: a.link),
      ]);
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, a.link, reason: 'not while the pass runs');

      files.beforeDelete = null;
      release.complete();
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, isNull);
    });

    t('an id over 128 characters is refused', (tester) async {
      final a = await open(tester);
      await expectLater(a.sharing.share(a.uid, a.link, ['x' * 129]), throwsArgumentError);
      await expectLater(a.sharing.unshare(a.uid, ['x' * 129]), throwsArgumentError);
    });
  });

  group('unsharing', () {
    t('unshare with backup off deletes image and record', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      expect(files.imagesOf(a.uid), isNotEmpty);

      await drive(tester, a.sharing.unshare(a.uid, [photo.id]));

      expect(files.imagesOf(a.uid), isEmpty);
      expect(docs(a), isEmpty);
      expect(a.store.find(photo.id)!.sharedWith, isNull);
      expect(a.store.find(photo.id), isNotNull, reason: 'the photo itself stays on the phone');
      expect(a.store.fileOf(photo), isNotNull);
    });

    t('unshare with backup on keeps the image and writes sharedWithLink: null', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));

      await drive(tester, a.sharing.unshare(a.uid, [photo.id]));

      expect(files.imagesOf(a.uid), contains(photo.id));
      expect(docs(a)[photo.id], containsPair('sharedWithLink', null));
      expect(a.store.find(photo.id)!.sharedWith, isNull);
      final uploads = files.uploads;
      await drive(tester, a.backup.runNow());
      expect(files.uploads, uploads, reason: 'the ledger follows the write');
    });

    t('a failed unshare keeps the mark', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      files.failNext(PhotoStorageErrorKind.network);

      expect(await failure(tester, a.sharing.unshare(a.uid, [photo.id])), isA<PhotoStorageException>());

      expect(a.store.find(photo.id)!.sharedWith, a.link);
    });
  });

  group('the pass lock (R6a)', () {
    t('a share during a switch-off purge keeps the shared photo, its image and its record', (tester) async {
      final a = await open(tester);
      final keep = await a.add();
      final other = await a.add();
      await backupOn(tester, a);
      expect(files.imagesOf(a.uid).keys, unorderedEquals([keep.id, other.id]));

      // The purge has listed both records as unshared and is about to delete.
      final reached = Completer<void>();
      final release = Completer<void>();
      files.beforeDelete = (_) async {
        if (!reached.isCompleted) reached.complete();
        await release.future;
      };
      unawaited(a.backup.setOn(false));
      await settle(tester);
      expect(reached.isCompleted, isTrue, reason: 'the purge pass is running');

      var done = false;
      final sharing = a.sharing.share(a.uid, a.link, [keep.id]).whenComplete(() => done = true);
      await settle(tester);
      expect(done, isFalse, reason: 'the share waits for the pass');
      expect(a.store.find(keep.id)!.sharedWith, isNull);

      files.beforeDelete = null;
      release.complete();
      await settle(tester);
      expect(await drive(tester, sharing), 1);
      await settle(tester);

      expect(files.imagesOf(a.uid).keys, [keep.id], reason: 'the purge took the other one only');
      expect(docs(a).keys, [keep.id]);
      expect(docs(a)[keep.id], containsPair('sharedWithLink', a.link));
      expect(a.store.find(keep.id)!.sharedWith, a.link);
    });

    t('a pass asked for during a share runs after it', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      final hold = Completer<void>();
      files.beforeUpload = (_) => hold.future;
      final extra = await a.add();
      final sharing = a.sharing.share(a.uid, a.link, [extra.id]);
      await settle(tester);
      // A photo added meanwhile asks for a pass; none starts under the lock.
      final third = await a.add();
      await tester.pump(const Duration(seconds: 3));
      expect(a.backup.busy, isFalse);
      expect(files.imagesOf(a.uid), isNot(contains(third.id)));

      files.beforeUpload = null;
      hold.complete();
      expect(await drive(tester, sharing), 1);
      await settle(tester);
      expect(files.imagesOf(a.uid), contains(photo.id));
      expect(files.imagesOf(a.uid), contains(third.id), reason: 'the pass ran once the share was done');
    });
  });

  group('a restore (R6b)', () {
    t("clears the marks the file carried, and the next pull brings back the account's", (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await backupOn(tester, a);
      await drive(tester, a.sharing.share(a.uid, a.link, [photo.id]));
      await drive(tester, a.phone.sync.syncNow());
      await settle(tester);
      await drive(tester, a.backup.runNow());
      expect(a.backup.ledger.cursor(a.uid), greaterThan(0), reason: 'a pull has run');

      // A backup file made when the photo was shared with someone else.
      final fromFile = ProgressPhoto(
        id: photo.id,
        imagePath: photo.imagePath,
        takenAt: photo.takenAt,
        sharedWith: 'coach-9_${a.uid}',
      );
      // Offline, so the pass that follows can't bring the mark back yet.
      remote.offline = true;
      await a.store.replaceAll([fromFile]);
      await settle(tester);

      expect(a.store.find(photo.id)!.sharedWith, isNull, reason: 'a file is not the account');
      expect(a.backup.ledger.cursor(a.uid), 0, reason: 'the pull starts over');
      expect(a.backup.ledger.pulledHead(a.uid), isNull);

      remote.offline = false;
      await drive(tester, a.phone.sync.syncNow());
      await settle(tester);
      await drive(tester, a.backup.runNow());
      expect(a.store.find(photo.id)!.sharedWith, a.link, reason: "the account's real mark");
      expect(docs(a)[photo.id], containsPair('sharedWithLink', a.link), reason: 'the file never reached the account');
    });

    t('a merge that adds records clears the marks too', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await a.store.setShared([photo.id], a.link);
      await a.store.addMissing([
        ProgressPhoto(id: 'new-1', imagePath: 'progress/new-1.jpg', takenAt: DateTime(2026, 9, 1)),
      ]);
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, isNull);
    });
  });

  group('PhotoShareLinks', () {
    late FakeCoachAccessSource source;
    late CoachGate gate;
    late PhotoShareLinks links;

    CoachLink linkOf(String id) => CoachLink(
      id: id,
      coachUid: id.split('_').first,
      clientUid: id.split('_').last,
      active: true,
      shareBody: false,
      createdAt: DateTime(2026, 11, 1),
    );

    /// A signed-in phone with [marks] (photo → link), and PhotoShareLinks on a
    /// gate that is [gateOn].
    Future<(_Phone, Map<String, ProgressPhoto>)> rig(
      WidgetTester tester,
      Map<String, String> marks, {
      bool gateOn = true,
    }) async {
      final a = await open(tester);
      final byName = <String, ProgressPhoto>{};
      for (final MapEntry(key: name, value: link) in marks.entries) {
        final photo = await a.add();
        await a.store.setShared([photo.id], link.replaceAll('<uid>', a.uid));
        byName[name] = photo;
      }
      source = FakeCoachAccessSource()
        ..fleet = gateOn
        ..allowed.add(a.uid);
      gate = CoachGate(account: a.phone.account, source: source);
      await gate.refresh();
      await settle(tester);
      links = PhotoShareLinks(account: a.phone.account, gate: gate, sharing: a.sharing);
      addTearDown(() {
        links.dispose();
        gate.dispose();
      });
      return (a, byName);
    }

    t("a link change clears the old link's marks", (tester) async {
      final (a, p) = await rig(tester, {'old': 'coach-1_<uid>', 'now': 'coach-2_<uid>'});
      expect(gate.settled && gate.enabled, isTrue);

      links.follow(HasCoach(linkOf('coach-2_${a.uid}'), null));
      await settle(tester);

      expect(a.store.find(p['old']!.id)!.sharedWith, isNull);
      expect(a.store.find(p['now']!.id)!.sharedWith, 'coach-2_${a.uid}');
    });

    t('MyCoachLoading, MyCoachError and the gate off clear nothing', (tester) async {
      final (a, p) = await rig(tester, {'one': 'coach-1_<uid>'});
      links.follow(const MyCoachLoading());
      links.follow(MyCoachError(StateError('offline')));
      await settle(tester);
      expect(a.store.find(p['one']!.id)!.sharedWith, isNotNull);

      // Gate off (the fleet switch): NoCoach is not an answer to act on.
      source.fleet = false;
      await gate.refresh();
      await settle(tester);
      expect(gate.enabled, isFalse);
      links.follow(const NoCoach());
      await settle(tester);
      expect(a.store.find(p['one']!.id)!.sharedWith, isNotNull);
    });

    t('an unsettled gate (an offline start) clears nothing, and nothing from before it settles', (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await a.store.setShared([photo.id], a.link);
      source = FakeCoachAccessSource()..fails = true;
      gate = CoachGate(account: a.phone.account, source: source);
      await gate.refresh();
      await settle(tester);
      expect(gate.settled, isFalse);
      links = PhotoShareLinks(account: a.phone.account, gate: gate, sharing: a.sharing);
      addTearDown(() {
        links.dispose();
        gate.dispose();
      });

      // What the stream says before it follows anyone.
      links.follow(const NoCoach());
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, a.link);

      // The check answers. That NoCoach was a placeholder, not an answer.
      source
        ..fails = false
        ..fleet = true
        ..allowed.add(a.uid);
      await gate.refresh();
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, a.link, reason: 'no fresh answer yet');

      links.follow(const NoCoach());
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, isNull, reason: 'a fresh answer');
    });

    t('a link of another account is a stale answer', (tester) async {
      final (a, p) = await rig(tester, {'one': 'coach-1_<uid>'});
      links.follow(HasCoach(linkOf('coach-2_someone-else'), null));
      await settle(tester);
      expect(a.store.find(p['one']!.id)!.sharedWith, isNotNull);
    });

    t('the real myCoachStream across a cold start and a gate flip keeps the marks the server holds',
        (tester) async {
      final a = await open(tester);
      final photo = await a.add();
      await a.store.setShared([photo.id], a.link);
      final coachLinks = FakeCoachLinks()
        ..put(CoachLink(
          id: a.link,
          coachUid: 'coach-1',
          clientUid: a.uid,
          active: true,
          shareBody: false,
          createdAt: DateTime(2026, 11, 1),
        ));
      source = FakeCoachAccessSource()
        ..fleet = true
        ..allowed.add(a.uid);
      // Cold start: the gate is closed and unsettled, and the stream's first
      // word is NoCoach, as it follows no one yet.
      gate = CoachGate(account: a.phone.account, source: source);
      links = PhotoShareLinks(
        account: a.phone.account,
        gate: gate,
        sharing: a.sharing,
        coach: myCoachStream(
          account: a.phone.account,
          gate: gate,
          links: coachLinks,
          profiles: FakePublicProfiles(),
        ),
      );
      addTearDown(() {
        links.dispose();
        gate.dispose();
      });
      await settle(tester);
      await gate.refresh();
      await settle(tester);
      expect(gate.enabled && gate.settled, isTrue);
      expect(a.store.find(photo.id)!.sharedWith, a.link, reason: 'cold start');

      source.fleet = false;
      await gate.refresh();
      await settle(tester);
      source.fleet = true;
      await gate.refresh();
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, a.link, reason: 'off, then on again');

      // The link really ends: that answer is acted on.
      await coachLinks.endAsClient(a.link);
      await settle(tester);
      expect(a.store.find(photo.id)!.sharedWith, isNull);
    });

    t('NoCoach on a settled gate clears every mark', (tester) async {
      final (a, p) = await rig(tester, {'one': 'coach-1_<uid>', 'two': 'coach-2_<uid>'});
      links.follow(const NoCoach());
      await settle(tester);
      expect(a.store.shared, isEmpty);
      expect(a.store.find(p['one']!.id), isNotNull);
    });

    t('Back up & sync off clears every mark', (tester) async {
      final (a, p) = await rig(tester, {'one': 'coach-1_<uid>'});
      links.follow(HasCoach(linkOf('coach-1_${a.uid}'), null));
      await settle(tester);
      expect(a.store.find(p['one']!.id)!.sharedWith, isNotNull, reason: "the link's own mark stays");

      expect(await drive(tester, a.phone.account.withdrawConsent()), isTrue);
      await settle(tester);

      expect(a.store.shared, isEmpty);
    });

    t('signing out is not Back up & sync off: the marks stay', (tester) async {
      final (a, p) = await rig(tester, {'one': 'coach-1_<uid>'});
      links.follow(HasCoach(linkOf('coach-1_${a.uid}'), null));
      await settle(tester);

      expect(await drive(tester, a.phone.account.signOut()), isTrue);
      await settle(tester);

      expect(a.store.find(p['one']!.id)!.sharedWith, isNotNull, reason: 'the records are still in the account');
    });
  });
}
