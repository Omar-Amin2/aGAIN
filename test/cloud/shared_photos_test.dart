// The photos a client shares with the coach (coach-4 T8): the live list, the
// memory cache of images, and what the rules refuse.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/shared_photos.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';

const _link = 'coach-1_mona';

CoachLink _coachLink({bool active = true}) => CoachLink(
  id: _link,
  coachUid: 'coach-1',
  clientUid: 'mona',
  active: active,
  shareBody: false,
  createdAt: DateTime(2026, 11, 1),
);

SharedPhoto _photo(String id, {DateTime? at, PhotoPose? pose}) =>
    SharedPhoto(id: id, takenAt: at ?? DateTime(2026, 11, 3), pose: pose);

void main() {
  late FakeCoachLinks links;
  late FakeSharedPhotos photos;
  var coach = 'coach-1';

  setUp(() {
    coach = 'coach-1';
    links = FakeCoachLinks()..put(_coachLink());
    photos = FakeSharedPhotos(links: links, coachUid: () => coach);
  });

  group('FakeSharedPhotos', () {
    test('streams the link\'s photos newest first, and each change', () async {
      photos
        ..share('mona', _photo('a', at: DateTime(2026, 11, 2)), linkId: _link)
        ..share('mona', _photo('b', at: DateTime(2026, 11, 3)), linkId: _link)
        ..share('mona', _photo('other', at: DateTime(2026, 11, 4)), linkId: 'coach-2_mona')
        ..share('lina', _photo('lina'), linkId: 'coach-1_lina');
      final seen = <List<String>>[];
      final sub = photos.watch('mona', _link).listen((l) => seen.add([for (final p in l) p.id]));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(seen.last, ['b', 'a']);

      photos.unshare('b');
      await pumpEventQueue();
      expect(seen.last, ['a']);
    });

    test('refuses a coach whose link isn\'t active, or who isn\'t the coach', () async {
      photos.share('mona', _photo('a'), linkId: _link);
      links.put(_coachLink(active: false));
      await expectLater(photos.watch('mona', _link), emitsError(isA<SyncRemoteException>()));
      await expectLater(photos.image('mona', 'a'), throwsA(isA<SyncRemoteException>()));

      links.put(_coachLink());
      coach = 'someone-else';
      await expectLater(photos.watch('mona', _link), emitsError(isA<SyncRemoteException>()));
    });

    test('the cache serves a second read without a fetch', () async {
      photos.share('mona', _photo('a'), linkId: _link, bytes: [1, 2, 3]);
      expect(await photos.image('mona', 'a'), Uint8List.fromList([1, 2, 3]));
      expect(await photos.image('mona', 'a'), Uint8List.fromList([1, 2, 3]));
      expect(photos.fetches, 1);
    });

    test('an id that leaves the list is dropped from the cache', () async {
      photos
        ..share('mona', _photo('a'), linkId: _link)
        ..share('mona', _photo('b'), linkId: _link);
      final sub = photos.watch('mona', _link).listen((_) {});
      addTearDown(sub.cancel);
      await photos.image('mona', 'a');
      await photos.image('mona', 'b');
      expect(photos.cached, 2);

      photos.unshare('a');
      await pumpEventQueue();
      expect(photos.cached, 1);
      // Shared again, it is read again rather than served from memory.
      photos.share('mona', _photo('a'), linkId: _link);
      await photos.image('mona', 'a');
      expect(photos.fetches, 3);
    });
  });

  group('SharedImageCache', () {
    test('keeps the last 50 images', () async {
      final cache = SharedImageCache();
      var fetches = 0;
      Future<Uint8List> fetch() async => Uint8List(1)..[0] = ++fetches;
      for (var i = 0; i < 51; i++) {
        await cache.read('mona', 'p$i', fetch);
      }
      expect(cache.length, 50);
      // p0, the oldest, went; p1 is still there.
      await cache.read('mona', 'p1', fetch);
      expect(fetches, 51);
      await cache.read('mona', 'p0', fetch);
      expect(fetches, 52);
    });

    test('an image whose fetch ends after its id left the list is not kept', () async {
      final cache = SharedImageCache()..keepOnly('mona', {'a'});
      final gate = Completer<Uint8List>();
      final read = cache.read('mona', 'a', () => gate.future);
      cache.keepOnly('mona', {}); // unshared while the image was on its way
      gate.complete(Uint8List(3));
      expect(await read, hasLength(3));
      expect(cache.length, 0);
      // Still shared at the end: kept.
      cache.keepOnly('mona', {'b'});
      await cache.read('mona', 'b', () async => Uint8List(1));
      expect(cache.length, 1);
    });

    test('a read makes an image the newest, and keepOnly only touches that client', () async {
      final cache = SharedImageCache(capacity: 2);
      var fetches = 0;
      Future<Uint8List> fetch() async => Uint8List(++fetches);
      await cache.read('mona', 'a', fetch);
      await cache.read('mona', 'b', fetch);
      await cache.read('mona', 'a', fetch); // a is newest now
      await cache.read('mona', 'c', fetch); // b goes
      expect(fetches, 3);
      await cache.read('mona', 'a', fetch);
      expect(fetches, 3);

      await cache.read('lina', 'a', fetch);
      cache.keepOnly('mona', {});
      expect(cache.length, 1, reason: 'lina\'s image stays');
    });
  });

  group('FirestoreSharedPhotos.parse', () {
    test('reads live records, newest first; skips deleted and odd ones', () {
      final out = FirestoreSharedPhotos.parse([
        ('a', {'takenAt': DateTime(2026, 11, 2).millisecondsSinceEpoch, 'pose': 'front'}),
        ('b', {'takenAt': DateTime(2026, 11, 3).millisecondsSinceEpoch, 'checkinId': 'c1', 'pose': 'sideways'}),
        ('gone', {'takenAt': 1, 'deleted': true}),
        ('odd', {'takenAt': 'yesterday'}),
        ('nodate', <String, Object?>{}),
      ]);
      expect([for (final p in out) p.id], ['b', 'a']);
      expect(out.first.checkinId, 'c1');
      expect(out.first.pose, isNull);
      expect(out.last.pose, PhotoPose.front);
    });
  });
}
