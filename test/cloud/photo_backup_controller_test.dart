// Progress-photo backup on a phone wired as `main` wires it (Pro, audit
// C1): SyncPhone's account, sync engine and SyncController over one
// FakeSyncRemote, a progress photo store, FakePhotoStorage for Cloud
// Storage, and the PhotoBackupController following them. The switch (off by
// default, the account's), a pass after each sync, Pro (or the time before
// sales open) for new photos, and the switch turned off on another phone.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/services/cloud/fake_photo_storage.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/photo_backup.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/photo_backup_controller.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/widgets/photo_backup_tile.dart';

import '../support/harness.dart' show openTestProgressPhotos;
import '../support/sync_phone.dart';

/// Pro as the controller reads it ([PhotoBackupController.proUsable]).
class _Pro extends ChangeNotifier {
  bool usable = true;
  void set(bool value) {
    usable = value;
    notifyListeners();
  }
}

class _PhotoPhone {
  _PhotoPhone(this.phone, this.store, this.backup, this.dir);

  final SyncPhone phone;
  final ProgressPhotoStore store;
  final PhotoBackupController backup;
  final Directory dir;
  var _n = 0;

  static Future<_PhotoPhone> open(
    String name, {
    required FakeSyncRemote remote,
    required FakePhotoStorage files,
    required _Pro pro,
    SharedPreferences? prefs,
  }) async {
    late final PhotoBackupController backup;
    final phone = await SyncPhone.open(name,
        remote: remote, prefs: prefs, photoFiles: files, alsoStop: () => backup.idle());
    final dir = Directory.systemTemp.createTempSync('wt_photo_phone_$name');
    final store = await openTestProgressPhotos(dir);
    backup = PhotoBackupController(
      backup: PhotoBackup(store: store, remote: remote, files: files, ledger: PhotoBackupLedger.memory()),
      account: phone.account,
      sync: phone.sync,
      proUsable: () => pro.usable,
      proChanges: pro,
    )..start();
    return _PhotoPhone(phone, store, backup, dir);
  }

  Future<ProgressPhoto> add() async {
    final source = File(p.join(dir.path, 'picked_${_n++}.jpg'))..writeAsBytesSync([0xFF, 0xD8, _n]);
    return (await store.add([source.path], takenAt: DateTime(2026, 10, 5, 8, _n))).single;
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
  final phones = <_PhotoPhone>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    remote = testRemote();
    files = FakePhotoStorage();
    pro = _Pro();
  });

  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  Future<_PhotoPhone> open(WidgetTester tester, String name, {bool signIn = true}) async {
    final phone = await _PhotoPhone.open(name, remote: remote, files: files, pro: pro, prefs: phones.isEmpty ? prefs : null);
    phones.add(phone);
    if (signIn) {
      await phone.phone.signIn(tester);
      await settle(tester);
    }
    return phone;
  }

  Future<void> closeAll() async {
    for (final phone in phones) {
      await phone.close();
    }
    phones.clear();
  }

  String uid(_PhotoPhone p) => p.phone.account.user!.uid;

  /// The switch moved, then the sync and the pass after it.
  Future<void> turn(WidgetTester tester, _PhotoPhone p, bool on) async {
    await drive(tester, p.backup.setOn(on));
    await settle(tester);
  }

  /// "Back up now" on [p], then the pass after it.
  Future<void> syncNow(WidgetTester tester, _PhotoPhone p) async {
    await drive(tester, p.phone.sync.syncNow());
    await settle(tester);
  }

  testWidgets('off by default: photos stay on the phone, and the line says so', (tester) async {
    final a = await open(tester, 'A');
    await a.add();
    await tester.pump(const Duration(seconds: 3));
    await syncNow(tester, a);
    expect(a.backup.on, isFalse);
    expect(files.uploads, 0);
    expect(remote.docs(uid(a), PhotoBackup.collection), isEmpty);
    expect(photoBackupLine(a.backup), 'Off. Body photos stay on this phone unless you turn this on.');
    await closeAll();
  });

  testWidgets('without Back up & sync the switch says it needs it, and stays off', (tester) async {
    final a = await open(tester, 'A', signIn: false);
    await a.add();
    expect(a.backup.backupOn, isFalse);
    await drive(tester, a.backup.setOn(true));
    expect(a.backup.on, isFalse);
    expect(photoBackupLine(a.backup), startsWith('Off. Needs Back up & sync.'));
    await closeAll();
  });

  testWidgets('turned on: the photos go up after the sync, and a new one a moment after it is added', (tester) async {
    final a = await open(tester, 'A');
    final first = await a.add();
    await turn(tester, a, true);
    expect(a.backup.on, isTrue);
    expect(a.phone.account.consent!.includesPhotos, isTrue);
    expect(remote.headData(uid(a))!['consent'], containsPair('photosAt', isA<int>()),
        reason: 'the account holds the switch, for its other phones');
    expect(files.imagesOf(uid(a)).keys, [first.id]);
    expect(a.backup.backedUp, 1);
    expect(photoBackupLine(a.backup), 'On. Kept in your account in the EU; only you can see them.');

    final second = await a.add();
    expect(a.backup.waiting, 1);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(files.imagesOf(uid(a)).keys, unorderedEquals([first.id, second.id]));
    await closeAll();
  });

  testWidgets('offline: a new photo waits, and goes once a sync goes through', (tester) async {
    final a = await open(tester, 'A');
    await turn(tester, a, true);
    files.offline = true;
    final photo = await a.add();
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(a.backup.lastOutcome, PhotoBackupOutcome.offline);
    expect(photoBackupLine(a.backup), 'On. 1 photo waiting for the network.');

    files.offline = false;
    await syncNow(tester, a);
    expect(files.imagesOf(uid(a)).keys, [photo.id]);
    await closeAll();
  });

  testWidgets('once Pro is on sale, turning it on needs Pro; when Pro ends new photos wait, the rest stays', (tester) async {
    final a = await open(tester, 'A');
    pro.set(false);
    await turn(tester, a, true);
    expect(a.backup.on, isFalse, reason: 'the screens open Pro instead');

    pro.set(true);
    final old = await a.add();
    await turn(tester, a, true);
    expect(files.imagesOf(uid(a)).keys, [old.id]);

    pro.set(false);
    final fresh = await a.add();
    await tester.pump(const Duration(seconds: 3));
    await syncNow(tester, a);
    expect(files.imagesOf(uid(a)).keys, [old.id], reason: 'nothing new goes up without Pro');
    expect(a.backup.on, isTrue, reason: 'the switch stays as it was');
    expect(a.backup.waiting, 1);
    expect(photoBackupLine(a.backup),
        'New photos stay on this phone without Pro. Your account keeps 1 photo.');

    pro.set(true);
    await settle(tester);
    expect(files.imagesOf(uid(a)).keys, unorderedEquals([old.id, fresh.id]), reason: 'Pro again: it goes');
    await closeAll();
  });

  testWidgets('turned off: every copy in the account is deleted, the photos stay', (tester) async {
    final a = await open(tester, 'A');
    final photo = await a.add();
    await turn(tester, a, true);
    expect(files.imagesOf(uid(a)), isNotEmpty);

    await turn(tester, a, false);
    expect(a.backup.on, isFalse);
    expect(files.imagesOf(uid(a)), isEmpty);
    expect(remote.docs(uid(a), PhotoBackup.collection), isEmpty);
    expect(a.store.find(photo.id), isNotNull);
    expect(a.store.fileOf(a.store.find(photo.id)!), isNotNull);
    await closeAll();
  });

  testWidgets('a new phone gets the photos after it signs in, and with Pro ended too', (tester) async {
    final a = await open(tester, 'A');
    final photo = await a.add();
    await a.store.setNote(photo.id, 'Week 1');
    await turn(tester, a, true);

    pro.set(false);
    final b = await open(tester, 'B');
    await settle(tester);
    expect(b.backup.on, isTrue, reason: "the account's switch");
    final there = b.store.find(photo.id);
    expect(there?.note, 'Week 1');
    expect(b.store.fileOf(there!), isNotNull, reason: 'downloaded without Pro');
    expect(b.backup.toDownload, 0);
    await closeAll();
  });

  testWidgets('an image missing in the account shows as missing, not as downloading', (tester) async {
    final a = await open(tester, 'A');
    final photo = await a.add();
    await turn(tester, a, true);
    // Deleted in the console, its record still there.
    files.objects.remove(PhotoStorage.pathOf(uid(a), photo.id));
    final b = await open(tester, 'B');
    await settle(tester);
    final there = b.store.find(photo.id)!;
    expect(b.store.fileOf(there), isNull);
    expect(b.backup.inCloud(there), isTrue);
    expect(b.backup.downloads(there), isFalse, reason: 'no pass tries it again');
    expect(b.backup.toDownload, 0);
    expect(photoBackupLine(b.backup), 'On. Kept in your account in the EU; only you can see them.');

    files.offline = true;
    await b.add();
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(photoBackupLine(b.backup), 'On. 1 photo waiting for the network.');
    await closeAll();
  });

  testWidgets('a photo deleted on one phone goes from the account and the other phone', (tester) async {
    final a = await open(tester, 'A');
    final photo = await a.add();
    await turn(tester, a, true);
    final b = await open(tester, 'B');
    expect(b.store.find(photo.id), isNotNull);

    await a.store.delete(photo.id);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(files.imagesOf(uid(a)), isEmpty);

    await syncNow(tester, b);
    expect(b.store.find(photo.id), isNull);
    await closeAll();
  });

  testWidgets('turned off on one phone: the other stops too, and keeps its photos', (tester) async {
    final a = await open(tester, 'A');
    final b = await open(tester, 'B');
    final fromA = await a.add();
    await turn(tester, a, true);
    await syncNow(tester, b);
    expect(b.backup.on, isTrue);
    expect(b.store.find(fromA.id), isNotNull);

    await turn(tester, a, false);
    await syncNow(tester, b);
    expect(b.backup.on, isFalse, reason: "the account's switch moved");
    final fromB = await b.add();
    await tester.pump(const Duration(seconds: 3));
    await syncNow(tester, b);
    expect(files.imagesOf(uid(a)), isEmpty, reason: 'nothing goes up again');
    expect(b.store.find(fromA.id), isNotNull);
    expect(b.store.find(fromB.id), isNotNull);
    await closeAll();
  });

  group('a pass under way', () {
    /// A backed-up account with two new photos, its pass held in the first
    /// one's upload; complete the result to let it go on.
    Future<(_PhotoPhone, Completer<void>)> uploading(WidgetTester tester) async {
      final a = await open(tester, 'A');
      await a.add();
      await turn(tester, a, true);
      final held = Completer<void>();
      final next = await a.add();
      await a.add();
      files.beforeUpload = (id) => id == next.id ? held.future : Future.value();
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(a.backup.busy, isTrue);
      expect(files.uploads, 1);
      return (a, held);
    }

    testWidgets('the switch turned off: it stops, and the account keeps the switch off', (tester) async {
      final (a, held) = await uploading(tester);
      await turn(tester, a, false);
      expect(remote.headData(uid(a))!['consent'], isNot(contains('photosAt')));
      held.complete();
      await settle(tester);
      expect(a.backup.busy, isFalse);
      expect(remote.headData(uid(a))!['consent'], isNot(contains('photosAt')),
          reason: "the pass didn't write its 'on' back over it");
      expect(files.uploads, 2, reason: 'the upload in flight ended; nothing more went');
      expect(files.imagesOf(uid(a)), isEmpty, reason: 'the switch-off deleted every copy');
      expect(remote.docs(uid(a), PhotoBackup.collection), isEmpty);
      await closeAll();
    });

    testWidgets('Back up & sync turned off: the erase waits for it, and no image or record is left', (tester) async {
      final (a, held) = await uploading(tester);
      final withdrawn = a.phone.account.withdrawConsent();
      await settle(tester);
      held.complete();
      expect(await drive(tester, withdrawn), isTrue);
      await settle(tester);
      expect(files.uploads, 2);
      expect(files.imagesOf(uid(a)), isEmpty, reason: 'the image that was in flight too');
      expect(remote.docs(uid(a), PhotoBackup.collection), isEmpty);
      expect(remote.headData(uid(a))!['consent'], containsPair('withdrawnAt', isA<int>()),
          reason: 'the withdrawal stays, for the other phones');
      await closeAll();
    });

    testWidgets('the account deleted: it stops, and the erase waits for it', (tester) async {
      final (a, held) = await uploading(tester);
      final user = uid(a);
      final deleting = a.phone.account.deleteAccount();
      await settle(tester);
      held.complete();
      expect(await drive(tester, deleting), DeleteResult.deleted);
      await settle(tester);
      expect(files.uploads, 2, reason: 'nothing more goes up once deletion began');
      expect(files.imagesOf(user), isEmpty);
      expect(remote.docs(user, PhotoBackup.collection), isEmpty);
      expect(remote.headData(user), isNull);
      await closeAll();
    });
  });
}
