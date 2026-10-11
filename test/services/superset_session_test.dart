// Supersets and circuits in the workout (P7, logging.md §15, hevy-reference
// §2.8, §2.10–2.11): the round's rotation and its rest (§15.4), what pairs,
// leaves and moves do to the cards (members always next to each other), the
// sets that follow a card's group, a resume that rebuilds the groups, the
// finish's numbering, the change set's superset change, and Repeat and
// "Save as routine" keeping them.
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/rest_resolver.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';

import '../support/harness.dart';

const _bench = 'seed-bench-press';
const _row = 'seed-seated-cable-row';
const _push = 'seed-tricep-pushdown';
const _curl = 'seed-bicep-curl';
const _squat = 'seed-back-squat';

void main() {
  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  late SessionLayoutStore layouts;
  late RestStore rests;
  final routine = Routine(id: 'push', name: 'Push', createdAt: DateTime(2026));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    layouts = SessionLayoutStore(prefs);
    rests = RestStore(prefs);
    helper = await openTestDatabase();
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  /// Bench Press and Seated Cable Row as Superset A, then Tricep Pushdown.
  RoutineExercise item(String id, String exercise, int order,
          {int sets = 3, int reps = 8, double kg = 50, int rest = 90, int? group, int warmups = 0}) =>
      RoutineExercise(
          id: id,
          routineId: 'push',
          exerciseId: exercise,
          targetSets: sets,
          targetReps: reps,
          targetWeight: kg,
          orderInRoutine: order,
          restSeconds: rest,
          supersetGroup: group,
          warmupSets: warmups);
  final bench = item('i-bench', _bench, 0, reps: 5, kg: 100, rest: 120, group: 0);
  final row = item('i-row', _row, 1, reps: 10, kg: 60, rest: 90, group: 0);
  final push = item('i-push', _push, 2, reps: 12, kg: 25, rest: 60);

  Future<ActiveSessionController> start(List<RoutineExercise> items) => ActiveSessionController.start(
      repo: repo, routine: routine, items: items, library: library, layouts: layouts, rests: rests);

  Future<ActiveSessionController> freeform() =>
      ActiveSessionController.start(repo: repo, library: library, layouts: layouts, rests: rests);

  var minute = 0;

  /// Logs [e]'s current row as it shows (or [row] of it), a minute after
  /// the last log, and waits for the write.
  Future<LogOutcome> log(ActiveSessionController c, SessionExercise e, {SetRowKey? row}) async {
    final out = withClock(Clock.fixed(DateTime(2026, 10, 11, 9).add(Duration(minutes: minute++))),
        () => row == null ? c.logNext(e)! : c.logRow(e, row)!);
    expect(await out.saved, isNull);
    return out;
  }

  /// The workout as `resumeWorkout` rebuilds it after the app was closed.
  Future<ActiveSessionController> reopen(ActiveSessionController c,
      {List<RoutineExercise> items = const [], bool withTables = true}) async {
    await c.idle;
    final id = c.session.id;
    return ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession(id))!,
      sets: [for (final s in await repo.getAllSets()) if (s.sessionId == id) s],
      routine: items.isEmpty ? null : routine,
      items: items,
      library: library,
      layout: withTables ? layouts.load(id) : null,
      layouts: layouts,
      rests: rests,
    );
  }

  SetRowKey at(int n, [Side? side]) => (setNumber: n, side: side);
  String? labelOf(ActiveSessionController c, SessionExercise e) => c.supersetOf(e)?.label;
  List<String> names(ActiveSessionController c) => [for (final e in c.exercises) e.exercise.id];

  Future<Map<String, int?>> storedGroups() async =>
      {for (final s in await repo.getAllSets()) '${s.exerciseId}#${s.setNumber}${s.side?.name ?? ''}': s.supersetGroup};

  group('the round (logging.md §15.4, §15.6)', () {
    test('A then B, then rest: no rest between members, the member logged last rests its own at the '
        "round's end, and the focus goes round", () async {
      final c = await start([bench, row, push]);
      final [b, r, p] = c.exercises;
      expect([labelOf(c, b), labelOf(c, r), labelOf(c, p)], ['Superset A', 'Superset A', null]);
      expect(c.focusedExercise, b);
      expect(c.previewRest(b).source, RestSource.supersetNext, reason: 'the chip and the bar say the same');

      for (var round = 1; round <= 3; round++) {
        final first = await log(c, b);
        expect(first.decision!.source, RestSource.supersetNext, reason: 'round $round: on to the row');
        expect(first.restSeconds, isNull);
        expect(c.focusedExercise, r);
        final second = await log(c, r);
        expect(second.decision!.seconds, 90, reason: "round $round: the row's own rest");
        expect(c.focusedExercise, round < 3 ? b : p, reason: 'back to the bench, then on past the superset');
      }
      final last = await log(c, p);
      expect(last.decision!.source, RestSource.exerciseDefault, reason: 'a straight exercise rests as ever');
      expect((await log(c, p)).decision!.seconds, 60);
      final stored = await storedGroups();
      expect([for (final n in [1, 2, 3]) stored['$_bench#$n']], [0, 0, 0], reason: 'set_entries.superset_group');
      expect([for (final n in [1, 2, 3]) stored['$_row#$n']], [0, 0, 0]);
      expect(stored['$_push#1'], isNull);
    });

    test('unequal targets: once B has met its target, A rests its own after each set', () async {
      final c = await start([bench.copyWith(targetSets: 4), row.copyWith(targetSets: 2), push]);
      final [b, r, p] = c.exercises;
      for (var round = 1; round <= 2; round++) {
        expect((await log(c, b)).decision!.source, RestSource.supersetNext);
        await log(c, r);
      }
      expect(c.focusedExercise, b, reason: 'the bench still has work');
      final third = await log(c, b);
      expect((third.decision!.seconds, third.decision!.source), (120, RestSource.exerciseDefault));
      expect(c.focusedExercise, b);
      final fourth = await log(c, b);
      expect(fourth.decision!.source, RestSource.beforeNext);
      expect(c.focusedExercise, p);
    });

    test('a single-side member counts once both sides are in', () async {
      library[_row] = library[_row]!.withDetails(notes: null, isUnilateral: true);
      final c = await start([bench, row, push]);
      final [b, r, _] = c.exercises;
      await log(c, b);
      expect(c.focusedExercise, r);
      expect(c.currentRowOf(r), at(1, Side.left));
      expect(c.previewRest(r).seconds, 90, reason: 'after both sides, the round\'s end');
      final left = await log(c, r);
      expect(left.decision!.source, RestSource.firstSide, reason: 'the other side straight after');
      expect(c.focusedExercise, r);
      expect(c.currentRowOf(r), at(1, Side.right));
      final right = await log(c, r);
      expect(right.decision!.seconds, 90);
      expect(c.focusedExercise, b);
    });

    test("warm-ups don't rotate: they rest the warm-up rest on their own card", () async {
      final c = await start([bench.copyWith(warmupSets: 2), row.copyWith(warmupSets: 1), push]);
      final [b, r, _] = c.exercises;
      for (var w = 1; w <= 2; w++) {
        final warmup = await log(c, b);
        expect((warmup.decision!.seconds, warmup.decision!.source), (60, RestSource.warmup));
        expect(c.focusedExercise, b, reason: 'warm-up $w stays on the bench');
      }
      expect((await log(c, b)).decision!.source, RestSource.supersetNext, reason: 'the first working set does');
      expect(c.focusedExercise, r);
      expect(r.typeOf(c.currentRowOf(r).setNumber), SetType.warmup, reason: "the row's own warm-up comes first");
      expect((await log(c, r)).decision!.source, RestSource.warmup);
      expect(c.focusedExercise, r);
      expect((await log(c, r)).decision!.seconds, 90);
      expect(c.focusedExercise, b);
    });

    test('a drop set is done on its own card; the round goes on once it is in', () async {
      final c = await start([bench, row, push]);
      final [b, r, _] = c.exercises;
      await c.setSetType(b, 2, SetType.drop);
      final parent = await log(c, b);
      expect(parent.decision!.source, RestSource.dropNext, reason: 'H8: the drop straight after');
      expect(c.focusedExercise, b);
      final drop = await log(c, b);
      expect(drop.entry!.setType, SetType.drop);
      expect(drop.decision!.source, RestSource.supersetNext, reason: 'then on to the row');
      expect(c.focusedExercise, r);
    });

    test('logging out of order is allowed: the round is worked out again after every set', () async {
      final c = await start([bench, row, push]);
      final [b, r, _] = c.exercises;
      final first = await log(c, r, row: at(1));
      expect(first.decision!.source, RestSource.supersetNext, reason: 'the bench has a set to do this round');
      expect(c.focusedExercise, b);
      final second = await log(c, b);
      expect(second.decision!.seconds, 120, reason: "the round's end, after the bench: its own rest");
      expect(c.focusedExercise, b, reason: 'a new round starts on the first member');
    });

    test("a freeform circuit's rounds go on as long as the lifter does", () async {
      final c = await freeform();
      final b = c.addExercise(library[_bench]!);
      final r = c.addExercise(library[_row]!);
      final p = c.addExercise(library[_push]!);
      expect(c.pairSuperset(b, r), isNull);
      expect(c.pairSuperset(p, b), isNull);
      expect([labelOf(c, b), labelOf(c, r), labelOf(c, p)], everyElement('Circuit A'));
      for (var round = 1; round <= 4; round++) {
        expect((await log(c, b)).decision!.source, RestSource.supersetNext);
        expect((await log(c, r)).decision!.source, RestSource.supersetNext);
        expect((await log(c, p)).decision!.startsTimer, isTrue, reason: 'round $round ends on the pushdown');
        expect(c.focusedExercise, b);
      }
      expect(c.currentRowOf(b), at(5), reason: 'past its three rows: a new set');
    });
  });

  group('pairing, leaving and moving keep a group together', () {
    test('"Superset Bench Press with…": the picked one moves next to it; tapping a member makes a circuit',
        () async {
      final c = await freeform();
      final b = c.addExercise(library[_bench]!);
      final s = c.addExercise(library[_squat]!);
      final r = c.addExercise(library[_row]!);
      expect(c.supersetCandidates(b), [s, r]);
      expect(c.pairSuperset(b, r), isNull);
      expect(names(c), [_bench, _row, _squat]);
      expect(c.supersetOf(b)!.spoken, 'Superset A, 1 of 2');
      expect(c.supersetOf(r)!.spoken, 'Superset A, 2 of 2');
      // A member is offered the cards in none, to bring in.
      expect(c.supersetCandidates(r), [s]);
      expect(c.pairSuperset(s, r), isNull, reason: 'the squat joins at the end of the group');
      expect(names(c), [_bench, _row, _squat]);
      expect(c.supersetOf(s)!.label, 'Circuit A');
      // Two groups are never merged.
      final p = c.addExercise(library[_push]!);
      final cu = c.addExercise(library[_curl]!);
      expect(c.pairSuperset(p, cu), isNull);
      expect(c.supersetOf(cu)!.label, 'Superset B');
      expect(c.pairSuperset(p, b), contains('another superset'));
    });

    test('Remove from superset: from the middle it goes after the group, and Undo puts it back', () async {
      final c = await start([bench, row, push]);
      final [b, r, p] = c.exercises;
      expect(c.pairSuperset(p, b), isNull);
      expect([for (final e in c.exercises) labelOf(c, e)], everyElement('Circuit A'));
      await log(c, b);
      await log(c, r);
      final change = c.leaveSuperset(r)!;
      expect(change.message, 'Seated Cable Row left Circuit A.');
      expect(names(c), [_bench, _push, _row]);
      expect([labelOf(c, b), labelOf(c, p), labelOf(c, r)], ['Superset A', 'Superset A', null]);
      await c.idle;
      expect((await storedGroups())['$_row#1'], isNull, reason: 'its sets follow');
      expect(c.restoreSupersets(change), isNull);
      expect(names(c), [_bench, _row, _push]);
      expect([for (final e in c.exercises) labelOf(c, e)], everyElement('Circuit A'));
      await c.idle;
      expect((await storedGroups())['$_row#1'], 0);

      // Once something moved since, Undo says so instead.
      final again = c.leaveSuperset(p)!;
      c.moveExercise(0, 2);
      expect(c.restoreSupersets(again), contains('changed since'));
    });

    test('a member dragged away leaves its group (with an Undo); a card dropped inside goes past it', () async {
      final c = await start([bench, row, push]);
      final [b, r, p] = c.exercises;
      final left = c.moveExercise(1, 2);
      expect(left, isNotNull);
      expect(left!.message, 'Seated Cable Row left Superset A.');
      expect(names(c), [_bench, _push, _row]);
      expect([labelOf(c, b), labelOf(c, r)], [null, null], reason: 'a group of one is none');
      expect(c.restoreSupersets(left), isNull);
      expect(names(c), [_bench, _row, _push]);
      expect(c.moveExercise(2, 1), isNull, reason: 'the pushdown dropped between them: before the group');
      expect(names(c), [_push, _bench, _row]);
      expect([labelOf(c, b), labelOf(c, r), labelOf(c, p)], ['Superset A', 'Superset A', null]);
      expect(c.moveExercise(2, 1), isNull, reason: 'a member moved within its group stays in it');
      expect(names(c), [_push, _row, _bench]);
      expect(labelOf(c, b), 'Superset A');
    });

    test('Remove exercise leaves a superset of one, none; its Undo puts the group back (§15.5)', () async {
      final c = await start([bench, row, push]);
      final [b, r, _] = c.exercises;
      final removed = c.takeOutExercise(r)!;
      expect(labelOf(c, b), isNull);
      expect(await c.restoreExercise(removed), isNull);
      expect(names(c), [_bench, _row, _push]);
      expect([labelOf(c, b), labelOf(c, r)], ['Superset A', 'Superset A']);
    });

    test('"Add exercise below" a member goes below its group; Replace exercise keeps the card in it', () async {
      final c = await start([bench, row, push]);
      final [b, r, _] = c.exercises;
      final added = c.addExercise(library[_curl]!, after: b);
      expect(names(c), [_bench, _row, _curl, _push]);
      expect(labelOf(c, added), isNull);
      // Before its first set the new exercise takes the card, group and all.
      expect(c.switchExercise(r, library[_squat]!), isNull);
      final squat = c.exercises[1];
      expect((squat.exercise.id, labelOf(c, squat)), (_squat, 'Superset A'));
      // After sets, the one that takes over goes below in the group, and
      // the round goes on with it.
      await log(c, b);
      await log(c, squat);
      expect(c.switchExercise(squat, library[_row]!), isNull);
      final taken = c.exercises[2];
      expect((taken.exercise.id, labelOf(c, taken)), (_row, 'Circuit A'));
      expect((await log(c, b)).decision!.source, RestSource.supersetNext);
      expect(c.focusedExercise, taken, reason: 'the closed card has nothing left to do');
    });
  });

  group('kept, reopened and finished', () {
    test('a freeform group survives a resume, with the tables and from the sets alone (§15.6)', () async {
      final c = await freeform();
      final b = c.addExercise(library[_bench]!);
      final s = c.addExercise(library[_squat]!);
      final r = c.addExercise(library[_row]!);
      expect(c.pairSuperset(b, r), isNull);
      await log(c, s);
      await log(c, b);
      await log(c, r);
      expect(labelOf(c, s), isNull);

      final reopened = [await reopen(c), await reopen(c, withTables: false)];
      for (final (i, back) in reopened.indexed) {
        final withTables = i == 0;
        final bb = back.exercises.firstWhere((e) => e.exercise.id == _bench);
        final rr = back.exercises.firstWhere((e) => e.exercise.id == _row);
        final ss = back.exercises.firstWhere((e) => e.exercise.id == _squat);
        expect([labelOf(back, bb), labelOf(back, rr), labelOf(back, ss)], ['Superset A', 'Superset A', null],
            reason: withTables ? 'the tables' : 'the sets\' superset_group');
        expect(back.membersOf(bb), [bb, rr], reason: 'next to each other');
        expect(back.previewRest(bb).source, RestSource.supersetNext, reason: 'the round goes on');
      }
      final back = reopened.first;
      expect(back.focusedExercise!.exercise.id, _bench, reason: 'the round after the row starts on the bench');
      expect((await log(back, back.focusedExercise!)).decision!.source, RestSource.supersetNext);
      expect(back.focusedExercise!.exercise.id, _row);
    });

    test('a card taken out of its superset stays out, its sets saying so without the tables', () async {
      final c = await start([bench, row, push]);
      final [b, r, _] = c.exercises;
      c.leaveSuperset(r);
      await log(c, b);
      await log(c, r);
      final back = await reopen(c, items: [bench, row, push], withTables: false);
      expect([for (final e in back.exercises) labelOf(back, e)], [null, null, null]);
    });

    test('the finish numbers the groups 0, 1, 2… in card order; Save as routine and Repeat keep them', () async {
      final c = await freeform();
      final sq = c.addExercise(library[_squat]!);
      final b = c.addExercise(library[_bench]!);
      final cu = c.addExercise(library[_curl]!);
      final r = c.addExercise(library[_row]!);
      // A first group made, then dissolved: the bench and row's is the second id.
      expect(c.pairSuperset(sq, cu), isNull);
      expect(c.pairSuperset(b, r), isNull);
      c.leaveSuperset(sq);
      expect(b.supersetGroup, isNot(0));
      await log(c, b);
      await log(c, sq); // between the superset's first sets
      await log(c, r);
      await c.idle;
      expect((await storedGroups())['$_bench#1'], b.supersetGroup, reason: 'written as logged');
      expect(await c.finish(), isTrue);
      final sets = [for (final s in await repo.getAllSets()) if (s.sessionId == c.session.id) s];
      expect({for (final s in sets) s.exerciseId: s.supersetGroup}, {_bench: 0, _row: 0, _squat: null});

      // History's order, Repeat's and the routine's: the superset together.
      final cards = RoutineChangeSet.cardsInGroupOrder(sets);
      expect([for (final card in cards) card.exerciseId], [_bench, _row, _squat]);
      final items = RoutineFromSession.items(routineId: 'new', sets: sets, restFor: (_) => 90);
      expect([for (final i in items) (i.exerciseId, i.supersetGroup, i.orderInRoutine)],
          [(_bench, 0, 0), (_row, 0, 1), (_squat, null, 2)]);
      final groups = RoutineChangeSet.supersetsByCard(sets);
      final again = await ActiveSessionController.start(
        repo: repo,
        library: library,
        freeExercises: [for (final card in cards) card.exerciseId],
        freeGroups: [for (final card in cards) groups[card]],
      );
      expect([for (final e in again.exercises) labelOf(again, e)], ['Superset A', 'Superset A', null]);
    });

    test('the tables keep a card\'s superset as "ss", only when it has one', () {
      const planned = PlannedExercise(exerciseId: _bench, rows: [SetType.normal], restSeconds: 90, supersetGroup: 2);
      expect(planned.toJson()['ss'], 2);
      expect(PlannedExercise.fromJson(planned.toJson())!.supersetGroup, 2);
      const straight = PlannedExercise(exerciseId: _bench, rows: [SetType.normal], restSeconds: 90);
      expect(straight.toJson().containsKey('ss'), isFalse);
      // One a newer build wrote differently is no superset, the card kept.
      expect(PlannedExercise.fromJson({...planned.toJson(), 'ss': 'A'})!.supersetGroup, isNull);
    });
  });

  group("the change set's superset change", () {
    Future<RoutineChangeSet> finish(ActiveSessionController c, List<RoutineExercise> items) async {
      final plan = c.finalPlan;
      expect(await c.finish(), isTrue);
      final sets = [for (final s in await repo.getAllSets()) if (s.sessionId == c.session.id) s];
      return RoutineChangeSet.compute(routine: routine, items: items, sets: sets, plan: plan, restFor: (_) => 90);
    }

    Future<void> logAll(ActiveSessionController c) async {
      for (final e in [...c.exercises]) {
        while (!e.targetMet) {
          await log(c, e);
        }
      }
    }

    test('a circuit made in the workout is offered, ticked, and saved with its members together', () async {
      final items = [bench, row, push];
      final c = await start(items);
      final [b, _, p] = c.exercises;
      expect(c.pairSuperset(p, b), isNull);
      await logAll(c);
      final changes = await finish(c, items);
      final superset = changes.changes.singleWhere((x) => x.kind == RoutineChangeKind.superset);
      expect(superset.explicit, isTrue);
      expect(superset.toSupersets, [
        [_bench, _row, _push]
      ]);
      expect(superset.fromSupersets, [
        [_bench, _row]
      ]);
      final saved = changes.apply(items, {superset.id});
      expect([for (final i in saved) (i.exerciseId, i.supersetGroup)], [(_bench, 0), (_row, 0), (_push, 0)]);
    });

    test('ticked without the order change, a superset still brings its members together', () async {
      final items = [bench.copyWith(supersetGroup: () => null), push.copyWith(orderInRoutine: 1), row.copyWith(supersetGroup: () => null, orderInRoutine: 2)];
      final c = await start(items);
      final [b, _, r] = c.exercises;
      expect(c.pairSuperset(b, r), isNull);
      await logAll(c);
      final changes = await finish(c, items);
      final kinds = {for (final x in changes.changes) x.kind};
      expect(kinds, containsAll([RoutineChangeKind.order, RoutineChangeKind.superset]));
      final superset = changes.changes.firstWhere((x) => x.kind == RoutineChangeKind.superset);
      final saved = changes.apply(items, {superset.id});
      expect([for (final i in saved) (i.exerciseId, i.supersetGroup, i.orderInRoutine)],
          [(_bench, 0, 0), (_row, 0, 1), (_push, null, 2)]);
      // The order alone keeps the routine without one.
      final order = changes.changes.firstWhere((x) => x.kind == RoutineChangeKind.order);
      expect([for (final i in changes.apply(items, {order.id})) (i.exerciseId, i.supersetGroup)],
          [(_bench, null), (_row, null), (_push, null)]);
    });

    test("a superset made in the workout never merges with one of the routine's it happens to share an id with",
        () async {
      // Bench and Row straight, then Pushdown + Curl as the routine's
      // superset 0; both taken out of the workout, where Bench + Row become
      // its own first group (also id 0).
      final straightBench = bench.copyWith(supersetGroup: () => null);
      final straightRow = row.copyWith(supersetGroup: () => null);
      final pushdown = item('i-push', _push, 2, group: 0);
      final curl = item('i-curl', _curl, 3, group: 0);
      final items = [straightBench, straightRow, pushdown, curl];
      final c = await start(items);
      final [b, r, p, cu] = c.exercises;
      expect(await c.removeExercise(p), isNull);
      expect(await c.removeExercise(cu), isNull);
      expect(c.pairSuperset(b, r), isNull);
      expect(b.supersetGroup, 0, reason: 'the id the routine\'s superset has');
      await logAll(c);
      final changes = await finish(c, items);
      final superset = changes.changes.singleWhere((x) => x.kind == RoutineChangeKind.superset);
      expect(superset.toSupersets, [
        [_bench, _row]
      ]);
      final saved = changes.apply(items, changes.defaultSelection);
      expect([for (final i in saved) (i.exerciseId, i.supersetGroup)],
          [(_bench, 0), (_row, 0), (_push, 1), (_curl, 1)],
          reason: 'two supersets: the pushdown and the curl keep theirs');
    });

    test('a superset the workout kept keeps a member left out of it, beside a new one made there', () async {
      // A circuit of three, the row left out of the workout; a squat and a
      // curl made a superset of their own there.
      final items = [
        bench,
        row,
        push.copyWith(supersetGroup: () => 0),
        item('i-squat', _squat, 3),
        item('i-curl', _curl, 4),
      ];
      final c = await start(items);
      final [_, r, _, sq, cu] = c.exercises;
      expect(await c.removeExercise(r), isNull);
      expect(c.pairSuperset(sq, cu), isNull);
      await logAll(c);
      final changes = await finish(c, items);
      final superset = changes.changes.singleWhere((x) => x.kind == RoutineChangeKind.superset);
      final saved = changes.apply(items, {superset.id});
      expect([for (final i in saved) (i.exerciseId, i.supersetGroup)],
          [(_bench, 0), (_row, 0), (_push, 0), (_squat, 1), (_curl, 1)],
          reason: 'the circuit as it was, the row in it; the new superset on its own');
    });

    test('a superset taken apart is offered; an exercise left out of the workout leaves its own alone', () async {
      final items = [bench, row, push];
      final apart = await start(items);
      apart.leaveSuperset(apart.exercises[0]);
      await logAll(apart);
      final changes = await finish(apart, items);
      final superset = changes.changes.singleWhere((x) => x.kind == RoutineChangeKind.superset);
      expect(superset.toSupersets, isEmpty);
      expect([for (final i in changes.apply(items, {superset.id})) i.supersetGroup], [null, null, null]);

      final without = await start(items);
      await without.removeExercise(without.exercises[1]);
      await logAll(without);
      final kept = await finish(without, items);
      expect(kept.changes.where((x) => x.kind == RoutineChangeKind.superset), isEmpty,
          reason: 'a skipped exercise keeps its place in its superset');
    });
  });
}
