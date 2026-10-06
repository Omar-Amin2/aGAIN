// FavoritesStore on a real Hive box in a temporary folder (`Hive.init`,
// as `Hive.initFlutter` needs a phone).
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:workout_tracker/state/favorites_store.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wt_favorites');
    Hive.init(dir.path);
  });

  // Closing, then removing the folder, deletes every box file (a box kept
  // in memory can't be deleted from disk).
  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('a star toggles on and off, stored as the id with when it was added', () async {
    final favorites = await FavoritesStore.open();
    expect(favorites.contains('seed-back-squat'), isFalse);

    await withClock(
      Clock.fixed(DateTime(2026, 3, 2, 18, 30)),
      () => favorites.toggle('seed-back-squat'),
    );
    expect(favorites.contains('seed-back-squat'), isTrue);
    expect(favorites.ids, {'seed-back-squat'});
    expect(favorites.addedAt('seed-back-squat'), DateTime(2026, 3, 2, 18, 30));
    // The lecture's Hive shape: a Map with epoch milliseconds, no adapter.
    expect(Hive.box<dynamic>(FavoritesStore.boxName).get('seed-back-squat'), {
      'addedAt': DateTime(2026, 3, 2, 18, 30).millisecondsSinceEpoch,
    });

    await favorites.toggle('seed-back-squat');
    expect(favorites.contains('seed-back-squat'), isFalse);
    expect(favorites.addedAt('seed-back-squat'), isNull);
    expect(favorites.length, 0);
  });

  test('stars are still there after the app closes and opens again', () async {
    final favorites = await FavoritesStore.open();
    await favorites.toggle('seed-bench-press');
    await favorites.toggle('seed-leg-press');
    await Hive.close();

    final reopened = await FavoritesStore.open();
    expect(reopened.ids, {'seed-bench-press', 'seed-leg-press'});
  });

  test('listeners hear every change; a keyed listener only its own exercise', () async {
    final favorites = await FavoritesStore.open();
    var all = 0;
    var squat = 0;
    favorites.listenable().addListener(() => all++);
    favorites.listenable(keys: ['seed-back-squat']).addListener(() => squat++);

    await favorites.toggle('seed-bench-press');
    expect((all, squat), (1, 0));
    await favorites.toggle('seed-back-squat');
    expect((all, squat), (2, 1));
    await favorites.toggle('seed-back-squat');
    expect((all, squat), (3, 2));
  });

  test('pruning forgets stars on exercises that are gone and keeps the rest', () async {
    final favorites = await FavoritesStore.open();
    for (final id in ['seed-back-squat', 'custom-deleted', 'seed-leg-press', 'custom-gone']) {
      await favorites.toggle(id);
    }
    expect(await favorites.prune({'seed-back-squat', 'seed-leg-press', 'seed-bench-press'}), 2);
    expect(favorites.ids, {'seed-back-squat', 'seed-leg-press'});
    expect(await favorites.prune({'seed-back-squat', 'seed-leg-press'}), 0);

    await Hive.close();
    expect((await FavoritesStore.open()).ids, {'seed-back-squat', 'seed-leg-press'});
  });

  test("a box file that can't be opened leaves favorites working in memory", () async {
    // A folder where the box's file should be.
    Directory('${dir.path}/${FavoritesStore.boxName}.hive').createSync();
    final favorites = await FavoritesStore.open();
    await favorites.toggle('seed-back-squat');
    expect(favorites.contains('seed-back-squat'), isTrue);
  });
}
