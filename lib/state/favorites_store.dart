import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'hive_boxes.dart';
import 'library_store.dart';

/// The lifter's starred exercises, in the Hive box [boxName]: the exercise
/// id as the key and `{'addedAt': epoch ms}` as the value.
///
/// Hive rather than a SQLite column: it is a device-local set of ids with
/// no joins, and `box.listenable()` lets every star (library rows, the
/// details sheet, the Favorites filter) follow a toggle without store
/// plumbing. Views listen with [listenable] in a `ValueListenableBuilder`.
class FavoritesStore {
  FavoritesStore(this._box);

  static const boxName = 'favorites';

  final Box<dynamic> _box;

  /// Opens the app's box (after `Hive.initFlutter()`). A box that can't be
  /// opened (a damaged file) leaves favorites working for this launch only,
  /// in memory, rather than stopping the app.
  static Future<FavoritesStore> open() async =>
      FavoritesStore((await openBoxOrMemory(boxName)).box);

  /// Notifies when [keys] (every key when null) are starred or unstarred.
  ValueListenable<Box<dynamic>> listenable({List<String>? keys}) => _box.listenable(keys: keys);

  bool contains(String exerciseId) => _box.containsKey(exerciseId);

  /// Every starred id.
  Set<String> get ids => {for (final k in _box.keys) if (k is String) k};

  int get length => _box.length;

  /// When [exerciseId] was starred, or null if it isn't.
  DateTime? addedAt(String exerciseId) {
    final value = _box.get(exerciseId);
    final ms = value is Map ? value['addedAt'] : null;
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }

  /// Stars [exerciseId], or unstars it if it is starred. Listeners hear of
  /// it at once; the write to disk follows.
  Future<void> toggle(String exerciseId) => contains(exerciseId)
      ? _box.delete(exerciseId)
      : _box.put(exerciseId, {'addedAt': clock.now().millisecondsSinceEpoch});

  /// Moves the star of [fromId] to [intoId] (a custom exercise merged into
  /// another): the kept exercise is starred if either was, with the earlier
  /// date. `linkFavoritesToLibrary` calls it on every merge.
  Future<void> repoint(String fromId, String intoId) async {
    if (fromId == intoId || !contains(fromId)) return;
    final from = addedAt(fromId);
    final into = addedAt(intoId);
    if (!contains(intoId) || (from != null && into != null && from.isBefore(into))) {
      await _box.put(intoId, {'addedAt': (from ?? clock.now()).millisecondsSinceEpoch});
    }
    await _box.delete(fromId);
  }

  /// Unstars [exerciseId] if it is starred (the exercise was deleted).
  Future<void> forget(String exerciseId) async {
    if (contains(exerciseId)) await _box.delete(exerciseId);
  }

  /// Every star as `{exercise id: starred at, epoch ms}`: the backup file's
  /// `favorites` section.
  Map<String, int> toJson() => {
        for (final k in _box.keys)
          if (k is String) k: addedAt(k)?.millisecondsSinceEpoch ?? 0,
      };

  /// Checks a [toJson] value from a backup; throws a [FormatException]
  /// for anything else.
  static Map<String, int> parse(Object? json) {
    if (json is! Map) throw const FormatException('favorites: not a map');
    final stars = <String, int>{};
    for (final MapEntry(:key, :value) in json.entries) {
      if (key is! String || key.isEmpty || value is! int) {
        throw FormatException('favorites: bad entry $key');
      }
      stars[key] = value;
    }
    return stars;
  }

  /// Replaces every star with [stars] (a backup being restored).
  Future<void> replaceAll(Map<String, int> stars) async {
    await _box.clear();
    await _box.putAll({for (final e in stars.entries) e.key: {'addedAt': e.value}});
  }

  /// Adds the stars in [stars] this phone lacks (a backup being merged),
  /// keeping every star it has. Returns how many it added.
  Future<int> addMissing(Map<String, int> stars) async {
    final missing = {
      for (final e in stars.entries)
        if (!contains(e.key)) e.key: {'addedAt': e.value},
    };
    await _box.putAll(missing);
    return missing.length;
  }

  /// Unstars everything ("Erase all data"). The box stays open: the app
  /// carries on, empty, as after a fresh install.
  Future<void> clear() => _box.clear();

  /// Forgets stars on exercises that no longer exist (a deleted custom
  /// exercise), keeping those in [known]. Returns how many it removed.
  /// A failed write is logged, not thrown: it runs at startup, and the next
  /// launch tries again.
  Future<int> prune(Iterable<String> known) async {
    final keep = known.toSet();
    final orphans = [for (final k in _box.keys) if (!keep.contains(k)) k];
    if (orphans.isEmpty) return 0;
    try {
      await _box.deleteAll(orphans);
      return orphans.length;
    } catch (e) {
      debugPrint('Favorites: could not prune ${orphans.length} stars: $e');
      return 0;
    }
  }
}

/// Keeps [favorites] in step with [library]'s merges and deletes of custom
/// exercises, which would otherwise leave stars on ids that are gone (the
/// startup [FavoritesStore.prune] is the fallback). `main` and the test
/// harness both call it.
void linkFavoritesToLibrary(LibraryStore library, FavoritesStore favorites) {
  library
    ..addMergeListener(favorites.repoint)
    ..addDeleteListener(favorites.forget);
}
