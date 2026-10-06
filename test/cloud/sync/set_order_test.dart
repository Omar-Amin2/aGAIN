import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/set_order.dart';

NumberedSet s(String id, int number, int? at, {String ex = 'bench', int occurrence = 0}) =>
    NumberedSet(id: id, exerciseId: ex, setNumber: number, loggedAt: at, occurrence: occurrence);

void main() {
  test('two phones logging one workout offline: Finish numbers the sets in logging order', () {
    // The phone logged 1, 2, 3; the tablet logged its own 1, 2 in between.
    final changes = renumberSets([
      s('p1', 1, 1000),
      s('t1', 1, 1500),
      s('p2', 2, 2000),
      s('t2', 2, 2500),
      s('p3', 3, 3000),
    ]);
    expect(changes, {'t1': 2, 'p2': 3, 't2': 4, 'p3': 5});
  });

  test('numbers that are already right are left alone', () {
    expect(renumberSets([s('a', 1, 10), s('b', 2, 20), s('c', 3, 30)]), isEmpty);
  });

  test('each exercise card counts on its own, the same exercise twice included', () {
    final changes = renumberSets([
      s('b1', 2, 10),
      s('r1', 5, 20, ex: 'row'),
      s('b2', 7, 30, occurrence: 1),
      s('b3', 9, 40, occurrence: 1),
    ]);
    expect(changes, {'b1': 1, 'r1': 1, 'b2': 1, 'b3': 2});
  });

  test('ties and old sets without a time still give every phone the same order', () {
    final sets = [s('z', 2, 50), s('y', 2, 50), s('old2', 2, null), s('old1', 1, null)];
    final changes = renumberSets(sets);
    // old1, old2 (no time, by number), then y before z (same time, by id).
    expect(changes, {'y': 3, 'z': 4});
    expect(renumberSets(sets.reversed), changes, reason: 'the input order does not matter');
  });
}
