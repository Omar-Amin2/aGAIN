// Progress-photo backup's pass (Pro, audit C1), with no network: phones made
// of a progress photo store (a Hive box in memory and a temporary folder)
// and a ledger in memory, over one FakeSyncRemote (an in-memory Firestore
// that enforces firestore.rules) and one FakePhotoStorage (Cloud Storage,
// refusing what storage.rules refuses). Uploads, retries, deletes, a new
// phone's restore, Pro ending, the switch turned off and account deletion.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_photo_storage.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/photo_backup.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';

import '../support/harness.dart' show openTestProgressPhotos;

const uid = 'user-1';

final _agreed = DateTime(2026, 10, 1);
final consentOn = CloudConsent(version: CloudConsent.currentVersion, cloudAt: _agreed, photosAt: _agreed);
final consentOff = CloudConsent(version: CloudConsent.currentVersion, cloudAt: _agreed);

/// One phone: its photos, its ledger and its pass.
class _Phone {
  _Phone._(this.name, this.dir, this.store, this.ledger, this.backup);

  static Future<_Phone> open(String name, FakeSyncRemote remote, FakePhotoStorage files) async {
    final dir = Directory.systemTemp.createTempSync('wt_photo_backup_$name');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = await openTestProgressPhotos(dir);
    final ledger = PhotoBackupLedger.memory();
    return _Phone._(name, dir, store, ledger, PhotoBackup(store: store, remote: remote, files: files, ledger: ledger));
  }

  final String name;
  final Directory dir;
  final ProgressPhotoStore store;
  final PhotoBackupLedger ledger;
  final PhotoBackup backup;
  var _n = 0;

  /// A photo as the picker hands one over: [bytes] in a file of its own.
  Future<ProgressPhoto> add({List<int> bytes = const [0xFF, 0xD8, 0xFF, 1], DateTime? at, String ext = '.jpg'}) async {
    final source = File(p.join(dir.path, 'picked_${name}_${_n++}$ext'))..writeAsBytesSync(bytes);
    return (await store.add([source.path], takenAt: at ?? DateTime(2026, 10, 5, 8))).single;
  }

  Future<PhotoBackupReport> run({CloudConsent? consent, bool uploadNew = true}) => backup.run(PhotoBackupRun(
    uid: uid,
    deviceId: 'install-$name',
    consent: consent ?? consentOn,
    uploadNew: uploadNew,
  ));
}

void main() {
  late FakeSyncRemote remote;
  late FakePhotoStorage files;

  setUp(() {
    remote = FakeSyncRemote();
    files = FakePhotoStorage();
  });

  Map<String, Map<String, Object?>> docs() => remote.docs(uid, PhotoBackup.collection);

  group('uploads', () {
    test('new photos go up: the image to Cloud Storage, then a record in photos', () async {
      final a = await _Phone.open('A', remote, files);
      final first = await a.add(at: DateTime(2026, 10, 1, 9));
      final second = await a.add(bytes: [0xFF, 0xD8, 2, 3, 4], at: DateTime(2026, 10, 3, 9));
      await a.store.setNote(second.id, 'End of cut');

      final report = await a.run();
      expect(report.outcome, PhotoBackupOutcome.done);
      expect(report.uploaded, 2);
      expect(files.imagesOf(uid).keys, unorderedEquals([first.id, second.id]));
      expect(files.imagesOf(uid)[second.id], [0xFF, 0xD8, 2, 3, 4]);
      expect(files.objects[PhotoStorage.pathOf(uid, first.id)]!.contentType, 'image/jpeg');
      final doc = docs()[second.id]!;
      expect(doc['takenAt'], DateTime(2026, 10, 3, 9).millisecondsSinceEpoch);
      expect(doc['note'], 'End of cut');
      expect(doc['ext'], '.jpg');
      expect(doc['bytes'], 5);
      expect(doc['deleted'], false);
      expect(doc['deviceId'], 'install-A');
      expect(remote.headData(uid)!['consent'], consentOn.toFirestore(), reason: 'the head carries the agreement');
      expect(a.ledger.inCloud(uid, first.id), isTrue);

      // The queue is empty: a second pass sends nothing.
      final writes = remote.writes;
      expect((await a.run()).uploaded, 0);
      expect(files.uploads, 2);
      expect(remote.writes, writes);
    });

    test('a new date, note or links send the record only', () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      await a.run();
      final before = docs()[photo.id]!['updatedAt'] as int;
      await a.store.setNote(photo.id, 'Morning');
      await a.store.linkMeasurement('m1', photo.id);

      expect((await a.run()).uploaded, 0);
      expect(files.uploads, 1, reason: 'the image went up once');
      final doc = docs()[photo.id]!;
      expect(doc['note'], 'Morning');
      expect(doc['measurementIds'], ['m1']);
      expect(doc['updatedAt'] as int, greaterThan(before));
    });

    test('a file the rules would refuse is never sent, and is counted aside', () async {
      final a = await _Phone.open('A', remote, files);
      final odd = await a.add(ext: '.bmp');
      final ok = await a.add();
      await a.run();
      expect(files.imagesOf(uid).keys, [ok.id]);
      expect(a.ledger.skipped(uid, odd.id), 'type');
      expect(PhotoStorage.contentTypeFor('x.HEIC'), 'image/heic');
      expect(PhotoStorage.contentTypeFor('x.bmp'), isNull);
    });
  });

  group('retry', () {
    test('offline, nothing is lost: the next pass sends what waited', () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      files.offline = true;
      expect((await a.run()).outcome, PhotoBackupOutcome.offline);
      expect(a.ledger.inCloud(uid, photo.id), isFalse);
      expect(docs(), isEmpty);

      files.offline = false;
      final report = await a.run();
      expect(report.outcome, PhotoBackupOutcome.done);
      expect(report.uploaded, 1);
      expect(docs().keys, [photo.id]);
    });

    test('an image up whose record failed goes up whole again', () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      remote.failNextCommit(SyncErrorKind.network);
      expect((await a.run()).outcome, PhotoBackupOutcome.offline);
      expect(files.imagesOf(uid).keys, [photo.id], reason: 'the image went first');
      expect(docs(), isEmpty);

      expect((await a.run()).uploaded, 1);
      expect(docs().keys, [photo.id]);
    });

    test('the queue survives a restart: a ledger read again from the preferences finds the same work', () async {
      // What waits is the difference between the photos and the ledger, and
      // the deletes it keeps: both in the preferences.
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = await _Phone.open('A', remote, files);
      PhotoBackup launch() => PhotoBackup(store: a.store, remote: remote, files: files, ledger: PhotoBackupLedger(prefs));
      PhotoBackupRun run() => PhotoBackupRun(uid: uid, deviceId: 'install-A', consent: consentOn, uploadNew: true);
      final kept = await a.add();
      final gone = await a.add();
      await launch().run(run());
      final first = launch();
      a.store.hooks = _QueueDeletes(first.ledger);
      await a.store.delete(gone.id);
      final fresh = await a.add();
      files.offline = true;
      expect((await first.run(run())).outcome, PhotoBackupOutcome.offline);
      files.offline = false;

      final relaunched = launch();
      expect(relaunched.ledger.deletes, {gone.id: true});
      final report = await relaunched.run(run());
      expect(report.uploaded, 1);
      expect(report.deleted, 1);
      expect(files.imagesOf(uid).keys, unorderedEquals([kept.id, fresh.id]));
    });

    test('a pass sends nothing while the account holds a newer agreement from another phone', () async {
      final a = await _Phone.open('A', remote, files);
      await a.add();
      // Another phone turned photo backup off later.
      remote.seedHead(uid, {
        'consent': CloudConsent(
          version: CloudConsent.currentVersion,
          cloudAt: _agreed,
          changedAt: _agreed.add(const Duration(days: 2)),
        ).toFirestore(),
      });
      final report = await a.run(
        consent: CloudConsent(
          version: CloudConsent.currentVersion,
          cloudAt: _agreed,
          photosAt: _agreed,
          changedAt: _agreed.add(const Duration(days: 1)),
        ),
      );
      expect(report.outcome, PhotoBackupOutcome.consentChanged);
      expect(files.uploads, 0);
      expect(docs(), isEmpty);
    });
  });

  group('deletes', () {
    test("a deleted photo's image and record leave the account", () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      await a.run();
      a.store.hooks = _QueueDeletes(a.ledger);
      await a.store.delete(photo.id);

      final report = await a.run();
      expect(report.deleted, 1);
      expect(files.imagesOf(uid), isEmpty);
      expect(docs()[photo.id], {'updatedAt': isA<int>(), 'deviceId': 'install-A', 'deleted': true, 'serverUpdatedAt': isA<int>()},
          reason: 'a tombstone, so other phones delete it too');
      expect(a.ledger.deletes, isEmpty);
    });

    test('an image up whose record failed goes with its photo; with the switch off nothing asks Storage', () async {
      final a = await _Phone.open('A', remote, files);
      a.store.hooks = _QueueDeletes(a.ledger);
      final photo = await a.add();
      remote.failNextCommit(SyncErrorKind.network);
      expect((await a.run()).outcome, PhotoBackupOutcome.offline);
      expect(files.imagesOf(uid).keys, [photo.id]);
      await a.store.delete(photo.id);

      expect((await a.run()).outcome, PhotoBackupOutcome.done);
      expect(files.imagesOf(uid), isEmpty, reason: 'deleted, though its record never reached the account');
      expect(a.ledger.deletes, isEmpty);
      expect(docs(), isEmpty);

      // A free lifter's photo was never sent: its delete needs no Storage call.
      final never = await a.add();
      await a.store.delete(never.id);
      files.offline = true;
      expect((await a.run(consent: consentOff)).outcome, PhotoBackupOutcome.done);
      expect(a.ledger.deletes, isEmpty);
    });

    test('while its Undo shows, the cloud copy waits; Undo keeps it, the end of Undo deletes it', () async {
      final a = await _Phone.open('A', remote, files);
      a.store.hooks = _QueueDeletes(a.ledger);
      final kept = await a.add();
      final gone = await a.add();
      await a.run();

      final removed = (await a.store.remove(kept.id))!;
      await a.run();
      expect(files.imagesOf(uid).keys, contains(kept.id), reason: 'Undo still shows');
      await a.store.restore(removed);
      await a.run();
      expect(files.imagesOf(uid).keys, contains(kept.id));
      expect(a.store.find(kept.id), isNotNull);

      final second = (await a.store.remove(gone.id))!;
      a.store.purge(second);
      await a.run();
      expect(files.imagesOf(uid).keys, [kept.id]);
      expect(docs()[gone.id]!['deleted'], true);
    });

    test('a delete made offline goes later; one on another phone deletes it here', () async {
      final a = await _Phone.open('A', remote, files);
      final b = await _Phone.open('B', remote, files);
      a.store.hooks = _QueueDeletes(a.ledger);
      final photo = await a.add();
      await a.run();
      await b.run();
      expect(b.store.find(photo.id), isNotNull);
      expect(b.store.fileOf(b.store.find(photo.id)!), isNotNull, reason: 'downloaded');

      await a.store.delete(photo.id);
      files.offline = true;
      await a.run();
      expect(docs()[photo.id]!['deleted'], false);
      files.offline = false;
      await a.run();
      expect(docs()[photo.id]!['deleted'], true);

      final report = await b.run();
      expect(report.pulled, 1);
      expect(b.store.find(photo.id), isNull);
      expect(Directory(p.join(b.dir.path, ProgressPhotoStore.folder)).listSync(), isEmpty, reason: 'its file too');
    });
  });

  group('another phone and a restore', () {
    test('a new phone signed in to the account gets every photo: the records, then the images', () async {
      final a = await _Phone.open('A', remote, files);
      final one = await a.add(bytes: [0xFF, 0xD8, 9], at: DateTime(2026, 9, 1, 12));
      final two = await a.add(bytes: [0xFF, 0xD8, 8], at: DateTime(2026, 10, 1, 12));
      await a.store.setNote(one.id, 'Start');
      await a.store.linkMeasurement('m7', two.id);
      await a.run();

      final b = await _Phone.open('B', remote, files);
      final report = await b.run(uploadNew: false);
      expect(report.pulled, 2);
      expect(report.downloaded, 2);
      expect(b.store.photos.map((x) => x.id), [two.id, one.id]);
      expect(b.store.find(one.id)!.note, 'Start');
      expect(b.store.find(one.id)!.takenAt, DateTime(2026, 9, 1, 12));
      expect(b.store.find(two.id)!.measurementIds, ['m7']);
      expect(b.store.fileOf(b.store.find(one.id)!)!.readAsBytesSync(), [0xFF, 0xD8, 9]);
      expect(b.ledger.inCloud(uid, two.id), isTrue);
    });

    test('an image that fails to download is downloaded by a later pass; the record shows meanwhile', () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      await a.run();

      final b = await _Phone.open('B', remote, files);
      final realDownload = files.downloads;
      files.failNext(PhotoStorageErrorKind.network);
      // The head read and the pull go to Firestore; the download fails.
      expect((await b.run()).outcome, PhotoBackupOutcome.offline);
      expect(b.store.find(photo.id), isNotNull);
      expect(b.store.fileOf(b.store.find(photo.id)!), isNull);
      expect(files.downloads, realDownload);

      expect((await b.run()).downloaded, 1);
      expect(b.store.fileOf(b.store.find(photo.id)!), isNotNull);
    });

    test('an edit on one phone reaches the other; an unsent edit here wins over it', () async {
      final a = await _Phone.open('A', remote, files);
      final b = await _Phone.open('B', remote, files);
      final photo = await a.add();
      await a.run();
      await b.run();

      await a.store.setNote(photo.id, 'From A');
      await a.run();
      await b.run();
      expect(b.store.find(photo.id)!.note, 'From A');

      await b.store.setNote(photo.id, 'From B');
      await a.store.setNote(photo.id, 'A again');
      await a.run();
      await b.run();
      expect(b.store.find(photo.id)!.note, 'From B', reason: "B's edit wasn't sent yet");
      expect(docs()[photo.id]!['note'], 'From B');
      await a.run();
      expect(a.store.find(photo.id)!.note, 'From B', reason: 'the last to reach the account');
    });

    test('a restore from a file reads the account again: nothing is uploaded twice or lost', () async {
      final a = await _Phone.open('A', remote, files);
      final hooks = _QueueDeletes(a.ledger);
      a.store.hooks = hooks;
      final photo = await a.add();
      await a.run();
      await a.store.replaceAll([]);
      expect(hooks.replacedCount, 1);
      expect(a.ledger.inCloud(uid, photo.id), isFalse, reason: 'the ledger was read afresh');

      await a.run();
      expect(a.store.find(photo.id), isNotNull, reason: 'back from the account, not deleted from it');
      expect(files.uploads, 1);
      expect(docs()[photo.id]!['deleted'], false);
    });
  });

  group('Pro ends', () {
    test('new photos stay on the phone; the backed-up ones stay, keep their edits and download elsewhere', () async {
      final a = await _Phone.open('A', remote, files);
      final old = await a.add();
      await a.run();

      final fresh = await a.add();
      await a.store.setNote(old.id, 'Edited after Pro');
      final report = await a.run(uploadNew: false);
      expect(report.uploaded, 0);
      expect(files.imagesOf(uid).keys, [old.id], reason: 'nothing new goes up');
      expect(docs().keys, [old.id]);
      expect(docs()[old.id]!['note'], 'Edited after Pro', reason: 'an edit of a photo already there still goes');

      final b = await _Phone.open('B', remote, files);
      await b.run(uploadNew: false);
      expect(b.store.photos.map((x) => x.id), [old.id], reason: 'still downloadable');
      expect(b.store.fileOf(b.store.find(old.id)!), isNotNull);

      // Pro again: the photo that waited goes up.
      expect((await a.run()).uploaded, 1);
      expect(files.imagesOf(uid).keys, unorderedEquals([old.id, fresh.id]));
    });
  });

  group('the switch', () {
    test('off (the default): nothing is uploaded', () async {
      final a = await _Phone.open('A', remote, files);
      await a.add();
      final report = await a.run(consent: consentOff);
      expect(report.outcome, PhotoBackupOutcome.done);
      expect(files.uploads, 0);
      expect(docs(), isEmpty);
    });

    test('turned off: every copy in the account is deleted, the photos on the phones stay', () async {
      final a = await _Phone.open('A', remote, files);
      final b = await _Phone.open('B', remote, files);
      final photo = await a.add();
      await a.run();
      await b.run();

      await a.ledger.setPurge(uid);
      final report = await a.run(consent: consentOff);
      expect(report.outcome, PhotoBackupOutcome.done);
      expect(files.imagesOf(uid), isEmpty);
      expect(docs(), isEmpty, reason: 'hard deletes, not tombstones');
      expect(a.ledger.purgeFor, isNull);
      expect(a.ledger.entries(uid), isEmpty);
      expect(a.store.find(photo.id), isNotNull);

      await b.ledger.setPurge(uid);
      await b.run(consent: consentOff);
      expect(b.store.find(photo.id), isNotNull, reason: "the other phone's copy stays too");
      expect(b.store.fileOf(b.store.find(photo.id)!), isNotNull);
    });
  });

  /// What the server does to a record: sets (or, with null, clears) its
  /// `sharedWithLink` and moves the head, as the coach functions do.
  void serverMarks(String id, String? link) {
    final record = {...docs()[id]!}..remove('serverUpdatedAt');
    remote.seed(uid, PhotoBackup.collection, id, {...record, 'sharedWithLink': link});
    remote.seedHead(uid, {...remote.headData(uid)!, 'lastWriteAt': remote.nowMicros});
  }

  group('sharing with a coach', () {
    test("an untagged photo's fingerprint is what it was before check-ins (ledgers don't re-upload)", () {
      final photo = ProgressPhoto(
        id: 'a',
        imagePath: 'progress/1.jpg',
        takenAt: DateTime(2026, 10, 3, 7, 45),
        note: 'Morning',
        measurementIds: const ['m1'],
        sharedWith: 'coach_me',
      );
      expect(PhotoBackup.fingerprint(photo), '[${DateTime(2026, 10, 3, 7, 45).millisecondsSinceEpoch},"Morning",["m1"]]');
      expect(PhotoBackup.fingerprint(photo.copyWith(pose: () => PhotoPose.front)), isNot(PhotoBackup.fingerprint(photo)));
    });

    test('an upload never names sharedWithLink', () async {
      final a = await _Phone.open('A', remote, files);
      final shared = await a.add();
      final plain = await a.add();
      await a.store.setShared([shared.id], 'coach_$uid');
      await a.store.tag(shared.id, checkinId: 'c1', pose: PhotoPose.front);

      await a.run();

      expect(docs()[shared.id], isNot(contains('sharedWithLink')));
      expect(docs()[shared.id], containsPair('pose', 'front'));
      expect(docs()[shared.id], containsPair('checkinId', 'c1'));
      expect(docs()[plain.id], containsPair('pose', null));
      expect(docs()[plain.id], containsPair('checkinId', null));
      expect(PhotoBackup.fieldsOf(a.store.find(shared.id)!), isNot(contains('sharedWithLink')));
    });

    test('a record the server marked keeps its mark through an edit upload', () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      await a.run();
      serverMarks(photo.id, 'coach_$uid');
      await a.store.setNote(photo.id, 'Edit');
      await a.run();

      expect(docs()[photo.id], containsPair('note', 'Edit'));
      expect(docs()[photo.id], containsPair('sharedWithLink', 'coach_$uid'), reason: 'merged fields only');
    });

    test('a pulled record with sharedWithLink marks the photo shared', () async {
      final a = await _Phone.open('A', remote, files);
      final b = await _Phone.open('B', remote, files);
      final photo = await a.add();
      await a.run();
      await b.run();
      expect(b.store.find(photo.id)!.sharedWith, isNull);

      serverMarks(photo.id, 'coach_$uid');
      await b.run();

      expect(b.store.find(photo.id)!.sharedWith, 'coach_$uid');
      expect(b.store.shared.single.id, photo.id);
    });

    test('a pulled sharedWithLink: null clears a local mark even while a local note edit is pending, '
        "and that edit's upload names no sharedWithLink", () async {
      final a = await _Phone.open('A', remote, files);
      final photo = await a.add();
      await a.run();
      serverMarks(photo.id, 'coach_$uid');
      await a.run();
      expect(a.store.find(photo.id)!.sharedWith, 'coach_$uid');
      await a.store.setNote(photo.id, 'Pending');
      serverMarks(photo.id, null);

      await a.run();

      expect(a.store.find(photo.id)!.sharedWith, isNull);
      expect(a.store.find(photo.id)!.note, 'Pending');
      expect(docs()[photo.id], containsPair('note', 'Pending'));
      expect(docs()[photo.id]!['sharedWithLink'], isNull);
    });

    test("turning backup off keeps shared photos' images and records and deletes the rest", () async {
      final a = await _Phone.open('A', remote, files);
      final keep = await a.add(bytes: [0xFF, 0xD8, 9]);
      final drop = await a.add();
      await a.run();
      serverMarks(keep.id, 'coach_$uid');

      await a.ledger.setPurge(uid);
      final report = await a.run(consent: consentOff);

      expect(report.outcome, PhotoBackupOutcome.done);
      expect(files.imagesOf(uid).keys, [keep.id]);
      expect(docs().keys, [keep.id]);
      expect(docs()[keep.id], containsPair('sharedWithLink', 'coach_$uid'));
      expect(a.ledger.purgeFor, isNull);
      expect(a.store.find(drop.id), isNotNull, reason: 'the phone keeps its own');

      // Switched on again: the photo that went is sent again, the kept one is not.
      final uploads = files.uploads;
      await a.run();
      expect(files.uploads, uploads + 1);
      expect(files.imagesOf(uid).keys, unorderedEquals([keep.id, drop.id]));
    });
  });

  group("the switch is the account's (consent.photosAt)", () {
    final v = CloudConsent.currentVersion;
    DateTime day(int d) => DateTime(2026, 10, d);

    test('the later decision wins, the same on every phone; a tie switches it off', () {
      final on = CloudConsent(version: v, cloudAt: _agreed, photosAt: day(2), changedAt: day(2));
      final off = CloudConsent(version: v, cloudAt: _agreed, changedAt: day(3));
      expect(CloudConsent.merge(on, off).includesPhotos, isFalse);
      expect(CloudConsent.merge(off, on).includesPhotos, isFalse);
      final onAgain = CloudConsent(version: v, cloudAt: _agreed, photosAt: day(4), changedAt: day(4));
      expect(CloudConsent.merge(off, onAgain).photosAt, day(4));
      final tie = CloudConsent(version: v, cloudAt: _agreed, photosAt: day(3), changedAt: day(3));
      expect(CloudConsent.merge(tie, off).includesPhotos, isFalse);
      expect(reconcileConsent(onAgain, AccountConsent.given(off)), isA<KeepConsent>());
      expect(reconcileConsent(on, AccountConsent.given(off)), isA<AdoptConsent>());
      expect(on.sameTermsAs(CloudConsent(version: v, cloudAt: _agreed, changedAt: day(2))), isFalse);
    });

    test('kept on the phone and in the account, and read back from both', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final on = CloudConsent(version: v, cloudAt: _agreed, photosAt: day(2), changedAt: day(2));
      await CloudConsentStore(prefs).save(on);
      expect(CloudConsentStore(prefs).read(), on);
      expect(AccountConsent.fromFirestore(on.toFirestore())!.consent, on);
      expect(on.toFirestore()['photosAt'], day(2).millisecondsSinceEpoch);
      // Off, only the keys the rules before photo backup take (a build ahead of them still syncs).
      final off = CloudConsent(version: v, cloudAt: _agreed, changedAt: day(3));
      const before = ['cloudAt', 'bodyDataAt', 'version', 'changedAt', 'withdrawnAt'];
      expect(off.toFirestore().keys, everyElement(isIn(before)));
      expect(AccountConsent.fromFirestore(off.toFirestore())!.consent, off);
      await CloudConsentStore(prefs).clear();
      expect(prefs.getKeys(), isEmpty);
    });
  });

  test('deleting the account deletes every image and record with the rest of the account', () async {
    final a = await _Phone.open('A', remote, files);
    await a.add();
    await a.add();
    await a.run();
    files.seed('someone-else', 'p1', [1, 2, 3]);

    final eraser = FirestoreDataEraser(documents: remote, photoFiles: files);
    var progress = 0;
    await eraser.eraseUserData(uid, onProgress: (n) => progress = n);
    expect(files.imagesOf(uid), isEmpty);
    expect(docs(), isEmpty);
    expect(remote.headData(uid), isNull);
    expect(progress, greaterThanOrEqualTo(4), reason: 'two images and two records');
    expect(files.imagesOf('someone-else').keys, ['p1'], reason: 'only this account');
    expect(FirestoreDataEraser.collections, contains(PhotoBackup.collection));
  });

  test('an erase offline fails as the network and can be finished later', () async {
    final a = await _Phone.open('A', remote, files);
    await a.add();
    await a.run();
    files.offline = true;
    final eraser = FirestoreDataEraser(documents: remote, photoFiles: files);
    await expectLater(eraser.eraseUserData(uid), throwsA(isA<Object>()));
    expect(docs(), isNotEmpty, reason: 'nothing deleted before the images');
    files.offline = false;
    await eraser.eraseUserData(uid);
    expect(files.imagesOf(uid), isEmpty);
    expect(docs(), isEmpty);
  });
}

/// What the app's controller does with the store's hooks, alone: the
/// deletes go in the ledger's queue, a replace resets it.
class _QueueDeletes implements ProgressPhotoHooks {
  _QueueDeletes(this.ledger);
  final PhotoBackupLedger ledger;
  var replacedCount = 0;

  @override
  void deleted(String id, {required bool undoable}) => ledger.queueDelete(id, due: !undoable);
  @override
  void restored(String id) => ledger.unqueueDelete(id);
  @override
  void purged(String id) => ledger.queueDelete(id, due: true);
  @override
  void replaced() {
    replacedCount++;
    ledger.resetAll();
  }
}
