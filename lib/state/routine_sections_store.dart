import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'hive_boxes.dart';

/// Which of the Routines tab's sections (hevy-reference H15: a program's
/// days, a folder, "My routines") the lifter collapsed or opened, in the
/// Hive box [boxName]: the section's key (`RoutineSection.key`) and `true`
/// for collapsed, `false` for open. A section with no entry follows its
/// default (an ended program starts collapsed, everything else open), so
/// only what the lifter changed is stored.
///
/// Hive, as P2's favourites: a few device-local flags with no joins, and
/// `listenable()` rebuilds the list on a toggle with no store plumbing. It
/// is a preference, so the backup file carries it and "Erase all data"
/// empties it (`AppStorage`).
class RoutineSectionsStore {
  RoutineSectionsStore(this._box);

  static const boxName = 'routine_sections';

  final Box<dynamic> _box;

  /// Opens the app's box (after `Hive.initFlutter()`). A box that can't be
  /// opened leaves the sections working for this launch only, in memory.
  static Future<RoutineSectionsStore> open() async =>
      RoutineSectionsStore((await openBoxOrMemory(boxName)).box);

  /// Notifies on every change.
  ValueListenable<Box<dynamic>> listenable() => _box.listenable();

  /// Whether section [key] is collapsed: what the lifter chose, else
  /// [byDefault].
  bool isCollapsed(String key, {bool byDefault = false}) {
    final v = _box.get(key);
    return v is bool ? v : byDefault;
  }

  /// Collapses or opens section [key]. Back to [byDefault] forgets the
  /// choice, so the section follows its default again.
  /// A key that [fits] doesn't allow isn't stored (`RoutineSection.folderKey`
  /// never makes one).
  Future<void> setCollapsed(String key, bool collapsed, {bool byDefault = false}) async {
    if (!fits(key)) return;
    await (collapsed == byDefault ? _box.delete(key) : _box.put(key, collapsed));
  }

  int get length => _box.length;

  /// Every choice as `{section key: collapsed}`: the backup file's
  /// `routine_sections` section.
  Map<String, bool> toJson() => {
        for (final k in _box.keys)
          if (k is String && _box.get(k) is bool) k: _box.get(k) as bool,
      };

  /// Checks a [toJson] value from a backup; throws a [FormatException] for
  /// anything else. A key too long for Hive ([fits]; a hand-edited file,
  /// or a build before keys were measured in bytes) is left out rather
  /// than written, as it would break the box.
  static Map<String, bool> parse(Object? json) {
    if (json is! Map) throw const FormatException('routine sections: not a map');
    final out = <String, bool>{};
    for (final MapEntry(:key, :value) in json.entries) {
      if (key is! String || key.isEmpty || value is! bool) {
        throw FormatException('routine sections: bad entry $key');
      }
      if (fits(key)) out[key] = value;
    }
    return out;
  }

  /// Whether [key] can be a Hive key: Hive writes a key's length as one
  /// byte, of its UTF-8 bytes.
  static bool fits(String key) => utf8.encode(key).length <= 255;

  /// Replaces every choice with [choices] (a backup being restored).
  Future<void> replaceAll(Map<String, bool> choices) async {
    await _box.clear();
    await _box.putAll(choices);
  }

  /// Adds the choices this phone hasn't made (a backup being merged). Returns
  /// how many it added.
  Future<int> addMissing(Map<String, bool> choices) async {
    final missing = {
      for (final e in choices.entries)
        if (!_box.containsKey(e.key)) e.key: e.value,
    };
    await _box.putAll(missing);
    return missing.length;
  }

  /// Forgets every choice ("Erase all data"). The box stays open.
  Future<void> clear() => _box.clear();

  /// Forgets the choices about sections that no longer exist (a deleted
  /// program, a folder emptied), keeping those in [known]. Returns how many
  /// it removed. A failed write is logged, not thrown: it runs at startup.
  Future<int> prune(Iterable<String> known) async {
    final keep = known.toSet();
    final stale = [for (final k in _box.keys) if (!keep.contains(k)) k];
    if (stale.isEmpty) return 0;
    try {
      await _box.deleteAll(stale);
      return stale.length;
    } catch (e) {
      debugPrint('Routine sections: could not prune ${stale.length}: $e');
      return 0;
    }
  }
}
