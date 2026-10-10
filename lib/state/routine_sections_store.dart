import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../services/routine_sections.dart';
import 'hive_boxes.dart';

/// Which of the Routines tab's sections (hevy-reference H15: a program's
/// days, a folder, "My routines") the lifter collapsed or opened, in the
/// Hive box [boxName]: the section's key (`RoutineSection.key`) and `true`
/// for collapsed, `false` for open. A section with no entry follows its
/// default (an ended program starts collapsed, everything else open), so
/// only what the lifter changed is stored.
///
/// It also keeps the folders the lifter made or emptied (P7, H15's "New
/// folder"): a folder is otherwise only a name its routines share
/// (`routines.folder`), so one with no routines in it would be gone. Each is
/// an entry `keptFolder:<name>` → `true` ([keptFolders]), kept until the
/// folder is renamed or deleted, whether routines are in it or not. Bool
/// values like the rest, so the backup section's format is unchanged (a
/// build before folders keeps them in a restored box and prunes them).
///
/// And the order the lifter put the folders in ("Reorder folders", Hevy's
/// folder ⋯): `folderAt:<place>:<name>` → `true` ([folderOrder]). Without
/// one the folders go A–Z.
///
/// Hive, as P2's favourites: a few device-local flags with no joins, and
/// `listenable()` rebuilds the list on a toggle with no store plumbing. It
/// is a preference, so the backup file carries it and "Erase all data"
/// empties it (`AppStorage`).
class RoutineSectionsStore {
  RoutineSectionsStore(this._box);

  static const boxName = 'routine_sections';

  /// The key prefix of a kept folder's entry.
  static const keptFolderPrefix = 'keptFolder:';

  /// The key prefix of a folder's place in the lifter's order.
  static const folderOrderPrefix = 'folderAt:';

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

  /// The folders the lifter keeps, with or without routines in them: what
  /// `RoutineSection.group` shows as a section even when empty.
  Set<String> get keptFolders => {
        for (final k in _box.keys)
          if (k is String && k.startsWith(keptFolderPrefix))
            if (k.substring(keptFolderPrefix.length).trim() case final name when name.isNotEmpty)
              name,
      };

  /// Keeps folder [name] (made with no routines, or emptied), until
  /// [forgetFolder]. Returns false for a name whose entry wouldn't fit a
  /// Hive key ([fits]; the folder sheets never make one): that folder goes
  /// once it is empty, as before folders were kept.
  Future<bool> keepFolder(String name) async {
    final key = '$keptFolderPrefix$name';
    if (!fits(key)) return false;
    if (_box.get(key) != true) await _box.put(key, true);
    return true;
  }

  /// Stops keeping folder [name] (deleted or renamed).
  Future<void> forgetFolder(String name) => _box.deleteAll([
        for (final k in _box.keys)
          if (k is String &&
              k.startsWith(keptFolderPrefix) &&
              k.substring(keptFolderPrefix.length).trim() == name)
            k,
      ]);

  /// The folders in the order the lifter put them in, first first; empty
  /// when they never did (the tab goes A–Z). A folder named twice (a merged
  /// backup's order) keeps its first place.
  List<String> get folderOrder {
    final placed = <(int, String)>[];
    for (final k in _box.keys) {
      if (k is! String) continue;
      if (_ordered(k) case final place?) placed.add(place);
    }
    placed.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final seen = <String>{};
    return [
      for (final (_, name) in placed)
        if (seen.add(name)) name,
    ];
  }

  /// Puts the folders in [names]' order; an empty list goes back to A–Z. A
  /// name whose entry wouldn't fit a Hive key ([fits]; the folder sheets
  /// never make one) is left out: it goes after the others.
  Future<void> setFolderOrder(List<String> names) async {
    final next = <String, bool>{
      for (final (i, name) in names.indexed)
        if ('$folderOrderPrefix$i:$name' case final key when fits(key)) key: true,
    };
    // The new places first: cut short, the old ones still give an order.
    await _box.putAll(next);
    await _box.deleteAll([
      for (final k in _box.keys)
        if (k is String && k.startsWith(folderOrderPrefix) && !next.containsKey(k)) k,
    ]);
  }

  /// Folder [from]'s place in the order goes to [to] (renamed), or with
  /// [to] null it leaves the order (deleted). Nothing changes without an
  /// order or a place.
  Future<void> moveInOrder(String from, String? to) async {
    final order = folderOrder;
    final at = order.indexOf(from);
    if (at < 0) return;
    if (to == null) {
      order.removeAt(at);
    } else {
      order[at] = to;
    }
    await setFolderOrder(order);
  }

  /// A [folderOrderPrefix] key's place and folder; null for any other key.
  static (int, String)? _ordered(String key) {
    if (!key.startsWith(folderOrderPrefix)) return null;
    final rest = key.substring(folderOrderPrefix.length);
    final colon = rest.indexOf(':');
    if (colon < 0) return null;
    final at = int.tryParse(rest.substring(0, colon));
    final name = rest.substring(colon + 1);
    return at == null || name.trim().isEmpty ? null : (at, name);
  }

  /// Moves the choice stored under [from] to [to] (a renamed folder's
  /// section keeps its collapse state), replacing any choice [to] had.
  Future<void> moveChoice(String from, String to) async {
    if (from == to) return;
    final v = _box.get(from);
    await _box.delete(from);
    if (v is bool && fits(to)) await _box.put(to, v);
  }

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
  /// how many it added. The folders' order is one choice: a phone with one
  /// keeps it whole.
  Future<int> addMissing(Map<String, bool> choices) async {
    final ordered = _box.keys.any((k) => k is String && k.startsWith(folderOrderPrefix));
    final missing = {
      for (final e in choices.entries)
        if (!_box.containsKey(e.key) && !(ordered && e.key.startsWith(folderOrderPrefix)))
          e.key: e.value,
    };
    await _box.putAll(missing);
    return missing.length;
  }

  /// Forgets every choice ("Erase all data"). The box stays open.
  Future<void> clear() => _box.clear();

  /// Forgets the choices about sections that no longer exist (a deleted
  /// program, a folder emptied), keeping those in [known]. Kept folders stay,
  /// with their sections' choices and their places in the order: only
  /// deleting the folder forgets them. Returns how many it removed. A failed
  /// write is logged, not thrown: it runs at startup.
  Future<int> prune(Iterable<String> known) async {
    final keep = {
      ...known,
      for (final name in keptFolders) RoutineSection.folderKey(name),
    };
    bool stays(Object? k) {
      if (keep.contains(k)) return true;
      if (k is! String) return false;
      if (k.startsWith(keptFolderPrefix)) return true;
      // A place in the order lasts as long as its folder.
      if (_ordered(k) case (_, final name)) return keep.contains(RoutineSection.folderKey(name));
      return false;
    }

    final stale = [
      for (final k in _box.keys)
        if (!stays(k)) k,
    ];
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
