/// Supersets and circuits (logging.md §15, hevy-reference §2.10–2.11): two
/// or more exercises done in turn, a set of each, then rest. Pure: the
/// workout (`ActiveSessionController`) and the routine builder keep each
/// card's group id beside it, and these work out what a change does to the
/// whole list, so both keep the one rule: **a superset's members are next
/// to each other**, two or more of them (`routine_exercises.superset_group`,
/// logging.md §15.1).
///
/// Group ids are only names: equal ids next to each other are one group,
/// and what a lifter sees is the group's letter, A, B, C… in list order
/// ([SupersetTag]). A group of two is a "Superset", of three or more a
/// "Circuit" (§15.2).
library;

import 'dart:math' as math;
import '../l10n/l10n.dart';

/// How a card of a superset is shown: its group's letter (in list order),
/// how many cards the group has and which of them it is. Colour is never
/// the only sign (hevy-reference §7.5): the letter goes with it everywhere.
class SupersetTag {
  const SupersetTag({required this.group, required this.index, required this.members, required this.position});

  /// The group's id, as the list keeps it.
  final int group;

  /// The group's place among the list's groups: 0 for the first (A). Its
  /// letter and its colour (`AppPalette.supersetColor`) go by it.
  final int index;

  /// Cards in the group: 2 for a superset, 3 or more for a circuit.
  final int members;

  /// This card's place in the group, from 0.
  final int position;

  String get letter => Supersets.letter(index);

  /// "Superset" or "Circuit".
  String get kind => Supersets.kindName(members);

  /// "Superset A", "Circuit B": the group's name (what a message about
  /// the group says, and History's bracket).
  String get label => '$kind $letter';

  /// "A1", "A2": this card's place in its group, as a programme writes a
  /// superset (logging.md §15.2's labels): the pill where the line is short.
  String get code => '$letter${position + 1}';

  /// "Superset A1", "Circuit B3": the card's pill.
  String get cardLabel => '$kind $code';

  /// "Superset A, 1 of 2": what a screen reader hears.
  String get spoken => tr('{0}, {1} of {2}', [label, position + 1, members]);

  @override
  bool operator ==(Object other) =>
      other is SupersetTag &&
      other.group == group &&
      other.index == index &&
      other.members == members &&
      other.position == position;

  @override
  int get hashCode => Object.hash(group, index, members, position);

  @override
  String toString() => 'SupersetTag($label, ${position + 1}/$members, id $group)';
}

/// A list's new order and groups after a change ([Supersets.move],
/// [Supersets.pair], [Supersets.leave]): [order] holds, for each place, the
/// index the item there had before; [groups] the group of each place, as
/// [Supersets.normalize] leaves them.
class SupersetLayout {
  const SupersetLayout(this.order, this.groups);

  final List<int> order;
  final List<int?> groups;

  /// [items] (in the old order) in the new one.
  List<T> apply<T>(List<T> items) => [for (final i in order) items[i]];

  /// Whether nothing moved and no group changed from [before].
  bool sameAs(List<int?> before) {
    for (var i = 0; i < order.length; i++) {
      if (order[i] != i || groups[i] != before[i]) return false;
    }
    return order.length == before.length;
  }
}

abstract final class Supersets {
  /// "Superset" for two members, "Circuit" for three or more (logging.md
  /// §15.2).
  static String kindName(int members) => members >= 3 ? tr('Circuit') : tr('Superset');

  /// A, B … Z, then AA, AB…: the letter of the [index]-th group.
  static String letter(int index) {
    assert(index >= 0);
    var n = index;
    var out = '';
    do {
      out = String.fromCharCode(0x41 + n % 26) + out;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return out;
  }

  /// [groups] with the rule kept: each run of two or more neighbours with
  /// one id is a group, and nothing else is. A card alone in its group has
  /// none; a group whose members were parted is two groups (the later run
  /// takes an id no other run has), or none where a run is one card.
  static List<int?> normalize(List<int?> groups) {
    final out = List<int?>.filled(groups.length, null);
    final used = <int>{};
    var next = groups.fold<int>(-1, (m, g) => g == null ? m : math.max(m, g)) + 1;
    var i = 0;
    while (i < groups.length) {
      final g = groups[i];
      var end = i + 1;
      while (end < groups.length && g != null && groups[end] == g) {
        end++;
      }
      if (g != null && end - i >= 2) {
        final id = used.add(g) ? g : next++;
        used.add(id);
        for (var k = i; k < end; k++) {
          out[k] = id;
        }
      }
      i = end;
    }
    return out;
  }

  /// [groups] renumbered 0, 1, 2… in list order (as `RoutineExercise
  /// .withSupersets` saves a routine's, and a finished workout's sets
  /// keep theirs), [normalize]d first.
  static List<int?> compact(List<int?> groups) {
    final renumbered = <int, int>{};
    return [
      for (final g in normalize(groups)) g == null ? null : renumbered.putIfAbsent(g, () => renumbered.length),
    ];
  }

  /// Each place's tag, or null for a card in no group ([normalize]d
  /// groups).
  static List<SupersetTag?> tags(List<int?> groups) {
    final g = normalize(groups);
    final out = List<SupersetTag?>.filled(g.length, null);
    var index = 0;
    var i = 0;
    while (i < g.length) {
      final id = g[i];
      var end = i + 1;
      while (end < g.length && id != null && g[end] == id) {
        end++;
      }
      if (id != null) {
        for (var k = i; k < end; k++) {
          out[k] = SupersetTag(group: id, index: index, members: end - i, position: k - i);
        }
        index++;
      }
      i = end;
    }
    return out;
  }

  /// A group id no card of [groups] has.
  static int freeId(Iterable<int?> groups) =>
      groups.fold<int>(-1, (m, g) => g == null ? m : math.max(m, g)) + 1;

  /// The first and last place of group [g] in [groups] (its run); null
  /// when no card has it.
  static ({int start, int end})? runOf(List<int?> groups, int g) {
    final start = groups.indexOf(g);
    if (start < 0) return null;
    var end = start;
    while (end + 1 < groups.length && groups[end + 1] == g) {
      end++;
    }
    return (start: start, end: end);
  }

  /// The item at [from] moved to [to] (its index once moved: a drag, or a
  /// screen reader's Move), the groups kept whole (logging.md §15.2):
  ///
  /// - a member moved within its group stays in it;
  /// - a member moved away from every other member leaves its group
  ///   ("Dragging a card out of a run unlinks it"), and a group left with
  ///   one card is no group;
  /// - a card dropped between two members of another group goes past that
  ///   group, the way it was going (after it moving down, before it moving
  ///   up), never into it: joining is the menu's "Add to superset".
  static SupersetLayout move(List<int?> groups, int from, int to) {
    final n = groups.length;
    if (from < 0 || from >= n) return SupersetLayout([for (var i = 0; i < n; i++) i], normalize(groups));
    final target = to.clamp(0, n - 1);
    final order = [for (var i = 0; i < n; i++) i]..removeAt(from);
    final g = [...groups]..removeAt(from);
    order.insert(target, from);
    g.insert(target, groups[from]);
    var at = target;
    // Away from its group: it leaves it.
    final own = g[at];
    if (own != null && !(at > 0 && g[at - 1] == own) && !(at + 1 < n && g[at + 1] == own)) g[at] = null;
    // Inside another group's run: past it, the way it was going.
    final left = at > 0 ? g[at - 1] : null;
    final right = at + 1 < n ? g[at + 1] : null;
    if (left != null && left == right && left != g[at]) {
      final run = _runAround(g, at, left);
      final down = target > from;
      final item = order.removeAt(at);
      final mine = g.removeAt(at);
      // The run's last place once the item is out of it.
      final dest = down ? run.end : run.start;
      order.insert(dest, item);
      g.insert(dest, mine);
      at = dest;
    }
    return SupersetLayout(order, normalize(g));
  }

  /// The run of [g] that [at] (not a member) sits inside: its first member
  /// before [at] and its last after it.
  static ({int start, int end}) _runAround(List<int?> g, int at, int group) {
    var start = at - 1;
    while (start - 1 >= 0 && g[start - 1] == group) {
      start--;
    }
    var end = at + 1;
    while (end + 1 < g.length && g[end + 1] == group) {
      end++;
    }
    return (start: start, end: end);
  }

  /// "Superset [source] with [target]" (hevy-reference §2.11, logging.md
  /// §15.3): the two become one group, the one joining moved next to the
  /// other.
  ///
  /// - Neither in a group: a new group ([newGroup]), [target] moved right
  ///   after [source].
  /// - [target] in a group: [source] joins it, at the end of its run
  ///   (tapping any member of a group makes a circuit).
  /// - [source] in a group: [target] joins it, at the end of its run.
  /// - Both in groups: nothing changes (two groups aren't merged; the
  ///   sheet doesn't offer it).
  static SupersetLayout pair(List<int?> groups, int source, int target, {required int newGroup}) {
    final n = groups.length;
    final identity = SupersetLayout([for (var i = 0; i < n; i++) i], normalize(groups));
    if (source == target || source < 0 || target < 0 || source >= n || target >= n) return identity;
    final gs = groups[source];
    final gt = groups[target];
    if (gs != null && gt != null) return identity;
    final group = gt ?? gs ?? newGroup;
    // Who moves, and next to whom.
    final (mover, anchor) = gt != null ? (source, target) : (target, source);
    final order = [for (var i = 0; i < n; i++) i];
    final g = [...groups];
    g[anchor] = group;
    final item = order.removeAt(mover);
    g.removeAt(mover);
    // After the anchor's group's last member (the anchor alone when new).
    var last = g.lastIndexOf(group);
    if (last < 0) last = order.indexOf(anchor);
    order.insert(last + 1, item);
    g.insert(last + 1, group);
    return SupersetLayout(order, normalize(g));
  }

  /// "Remove from superset": the card at [index] leaves its group; from
  /// the middle of the group's run it goes right after the run, so the
  /// others stay together. A group left with one card is no group
  /// (logging.md §15.5).
  static SupersetLayout leave(List<int?> groups, int index) {
    final n = groups.length;
    final order = [for (var i = 0; i < n; i++) i];
    final g = [...groups];
    final group = index >= 0 && index < n ? g[index] : null;
    if (group == null) return SupersetLayout(order, normalize(g));
    final run = runOf(g, group)!;
    g[index] = null;
    if (index > run.start && index < run.end) {
      final item = order.removeAt(index);
      g.removeAt(index);
      // The run's end moved up by one with the card out of it.
      order.insert(run.end, item);
      g.insert(run.end, null);
    }
    return SupersetLayout(order, normalize(g));
  }

  /// [keys] (in the order they were done) with each group's members
  /// together, at the place of its first member: how a finished workout's
  /// cards are listed (History's bracket), repeated and saved as a routine,
  /// so a superset's cards stay next to each other even when another
  /// exercise's set was logged between their first sets.
  static List<K> inGroupOrder<K>(List<K> keys, int? Function(K key) groupOf) {
    final byGroup = <int, List<K>>{};
    for (final k in keys) {
      final g = groupOf(k);
      if (g != null) byGroup.putIfAbsent(g, () => []).add(k);
    }
    final out = <K>[];
    final placed = <int>{};
    for (final k in keys) {
      final g = groupOf(k);
      if (g == null || (byGroup[g]?.length ?? 0) < 2) {
        out.add(k);
      } else if (placed.add(g)) {
        out.addAll(byGroup[g]!);
      }
    }
    return out;
  }
}
