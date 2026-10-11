// Supersets and circuits as lists of group ids (logging.md §15): the one
// rule (members next to each other, two or more), what a move, a pair and a
// leave do to a list, the letters, and a finished workout's cards in group
// order.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/supersets.dart';

void main() {
  /// [layout] as letters: the items (a, b, c… by their old place) in the
  /// new order, each with its group or '-'.
  List<String> read(SupersetLayout layout) => [
        for (final (i, old) in layout.order.indexed)
          '${String.fromCharCode(0x61 + old)}${layout.groups[i] ?? '-'}',
      ];

  group('normalize: two or more next to each other', () {
    test('a card alone in its group has none; a whole group stays', () {
      expect(Supersets.normalize([0, 0, null, 1]), [0, 0, null, null]);
      expect(Supersets.normalize([null, 2, 2, 2]), [null, 2, 2, 2]);
    });

    test('a group parted in two is two groups, under ids no other run has', () {
      expect(Supersets.normalize([0, 0, null, 0, 0]), [0, 0, null, 1, 1]);
      expect(Supersets.normalize([0, 0, 1, 1, 0, 0]), [0, 0, 1, 1, 2, 2]);
      expect(Supersets.normalize([0, 0, null, 0]), [0, 0, null, null]);
    });

    test('compact numbers them 0, 1, 2… in list order', () {
      expect(Supersets.compact([7, 7, null, 3, 3, 3]), [0, 0, null, 1, 1, 1]);
      expect(Supersets.compact([5, null, 5]), [null, null, null]);
    });
  });

  test('letters and names: A… Z, AA; "Superset" for two, "Circuit" for three or more', () {
    expect([for (final i in [0, 1, 25, 26, 27, 51, 52]) Supersets.letter(i)], ['A', 'B', 'Z', 'AA', 'AB', 'AZ', 'BA']);
    final tags = Supersets.tags([4, 4, null, 9, 9, 9]);
    expect(tags[2], isNull);
    expect([tags[0]!.label, tags[0]!.spoken], ['Superset A', 'Superset A, 1 of 2']);
    expect([tags[5]!.label, tags[5]!.spoken, tags[5]!.index, tags[5]!.group], ['Circuit B', 'Circuit B, 3 of 3', 1, 9]);
  });

  group('move: supersets stay together (logging.md §15.2)', () {
    test('a member moved within its group stays in it', () {
      expect(read(Supersets.move([0, 0, 0, null], 0, 2)), ['b0', 'c0', 'a0', 'd-']);
    });

    test('a member moved away from the others leaves the group, and a group of one is none', () {
      // a b in A, then c: a moved to the end.
      expect(read(Supersets.move([0, 0, null], 0, 2)), ['b-', 'c-', 'a-']);
      // A circuit of three keeps its other two.
      expect(read(Supersets.move([0, 0, 0, null], 1, 3)), ['a0', 'c0', 'd-', 'b-']);
    });

    test('a card dropped between two members goes past the group, the way it was going', () {
      // d moved up into the middle of a b c: before them.
      expect(read(Supersets.move([0, 0, 0, null], 3, 1)), ['d-', 'a0', 'b0', 'c0']);
      // x moved down into the middle of a b: after them.
      expect(read(Supersets.move([null, 0, 0, null], 0, 1)), ['b0', 'c0', 'a-', 'd-']);
    });

    test("a member dropped into another group's middle leaves its own and goes past the other", () {
      expect(read(Supersets.move([0, 0, 1, 1], 0, 2)), ['b-', 'c1', 'd1', 'a-']);
    });

    test('a straight move is a straight move', () {
      expect(read(Supersets.move([null, null, null], 2, 0)), ['c-', 'a-', 'b-']);
      expect(Supersets.move([null, null], 0, 0).sameAs([null, null]), isTrue);
    });
  });

  group('pair: "Superset Bench Press with…" (hevy-reference §2.11)', () {
    test('two straight cards: a new group, the picked one right after the first', () {
      expect(read(Supersets.pair([null, null, null, null], 0, 3, newGroup: 5)), ['a5', 'd5', 'b-', 'c-']);
      // Picked from above: it comes down to sit after the first.
      expect(read(Supersets.pair([null, null, null], 2, 0, newGroup: 0)), ['b-', 'c0', 'a0']);
    });

    test('a pick in a group: the card joins it at its end, a circuit', () {
      expect(read(Supersets.pair([0, 0, null, null], 3, 0, newGroup: 1)), ['a0', 'b0', 'd0', 'c-']);
    });

    test('a member brings a straight card into its group', () {
      expect(read(Supersets.pair([null, 0, 0, null], 1, 0, newGroup: 1)), ['b0', 'c0', 'a0', 'd-']);
    });

    test('two groups are never merged', () {
      final layout = Supersets.pair([0, 0, 1, 1], 0, 2, newGroup: 2);
      expect(layout.sameAs([0, 0, 1, 1]), isTrue);
    });
  });

  group('leave: "Remove from superset"', () {
    test('from the middle: just after the group, the others together', () {
      expect(read(Supersets.leave([0, 0, 0, null], 1)), ['a0', 'c0', 'b-', 'd-']);
    });

    test('from an end it stays where it is; a group of two is none', () {
      expect(read(Supersets.leave([0, 0, 0], 2)), ['a0', 'b0', 'c-']);
      expect(read(Supersets.leave([null, 0, 0], 1)), ['a-', 'b-', 'c-']);
    });
  });

  test("a finished workout's cards: each group's together at its first card's place", () {
    // Logged a, c, b, d with a and b a superset.
    final groups = {'a': 0, 'b': 0, 'c': null, 'd': null};
    expect(Supersets.inGroupOrder(['a', 'c', 'b', 'd'], (k) => groups[k]), ['a', 'b', 'c', 'd']);
    // A group of one is no group: it keeps its place.
    expect(Supersets.inGroupOrder(['a', 'c'], (k) => k == 'c' ? 3 : null), ['a', 'c']);
  });

  test('the builder saves contiguous ids after a reorder (logging.md §15.6)', () {
    RoutineExercise item(String id) => RoutineExercise(
        id: id, routineId: 'r', exerciseId: id, targetSets: 3, targetReps: 8, targetWeight: 20, orderInRoutine: 0);
    // Bench and Row a superset (the builder's ids 4), Squat and Lunge a
    // circuit with Calf (7); Row dragged past Squat leaves its group.
    final items = [for (final id in ['bench', 'row', 'squat', 'lunge', 'calf']) item(id)];
    final layout = Supersets.move([4, 4, 7, 7, 7], 1, 2);
    final saved = RoutineExercise.withSupersets(layout.apply(items), layout.groups);
    expect([for (final i in saved) '${i.exerciseId}:${i.supersetGroup}'],
        ['bench:null', 'squat:0', 'lunge:0', 'calf:0', 'row:null']);
  });
}
