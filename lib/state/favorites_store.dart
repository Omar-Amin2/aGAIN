import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'hive_boxes.dart';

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
