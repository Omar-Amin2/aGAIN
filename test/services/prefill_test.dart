import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/utils/units.dart';

/// A logged set: set [n], [kg] × [reps].
SetEntry _set(
  int n,
  double kg,
  int reps, {
  SetType type = SetType.normal,
  Side? side,
  String session = 'today',
}) => SetEntry(
  id: '$session-$n-${side?.name}',
  sessionId: session,
  exerciseId: 'bench',
  actualReps: reps,
  actualWeight: kg,
  setNumber: n,
  side: side,
  setType: type,
);

/// Last time: [sets] logged in the previous workout.
PreviousSession _last(List<SetEntry> sets) => PreviousSession(
  sessionId: 'last',
  sets: [
    for (final s in sets)
      _set(
        s.setNumber,
        s.actualWeight,
        s.actualReps,
        type: s.setType,
        side: s.side,
        session: 'last',
      ),
  ],
);

SetSlot _slot(int setNumber, {SetType type = SetType.normal, int? ordinal, Side? side}) =>
    SetSlot(setNumber: setNumber, type: type, ordinal: ordinal ?? setNumber, side: side);

const _target = RoutineExercise(
  id: 'i',
  routineId: 'r',
  exerciseId: 'bench',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 100,
  orderInRoutine: 0,
);

/// One row of the table: the inputs of [PrefillPolicy.seedFor] and what it
/// should give.
class _Case {
  const _Case(
    this.name, {
    required this.slot,
    this.today = const [],
    this.previous,
    this.lastAnywhere,
    this.target,
    this.warmups = 0,
    this.unit = WeightUnit.kg,
    this.from = PrefillFrom.lastTime,
    this.edited,
    this.floorKg = 0,
    required this.reps,
    required this.kg,
    required this.source,
  });

  final String name;
  final SetSlot slot;
  final List<SetEntry> today;
  final PreviousSession? previous;
  final SetEntry? lastAnywhere;
  final RoutineExercise? target;
  final int warmups;
  final WeightUnit unit;
  final PrefillFrom from;
  final DraftSeed? edited;
  final double floorKg;

  final int reps;

  /// In the case's [unit].
  final double kg;
  final PrefillSource source;
}

void main() {
  final straight = _last([_set(1, 100, 5), _set(2, 100, 5), _set(3, 100, 5)]);
  final pyramid = _last([_set(1, 100, 8), _set(2, 110, 6), _set(3, 120, 4)]);
  final warmedUp = _last([
    _set(1, 40, 10, type: SetType.warmup),
    _set(2, 70, 4, type: SetType.warmup),
    _set(3, 100, 5),
    _set(4, 102.5, 5),
  ]);
  const lb = WeightUnit.lb;
  double lbKg(double pounds) => lb.toKg(pounds);

  final cases = <_Case>[
    // Rule 1.
    _Case(
      'a dirty draft is never overwritten',
      slot: _slot(2),
      today: [_set(1, 102.5, 5)],
      previous: straight,
      target: _target,
      edited: const DraftSeed(reps: 3, weightKg: 110, source: PrefillSource.today),
      reps: 3,
      kg: 110,
      source: PrefillSource.userEdit,
    ),
    _Case(
      'a dirty draft wins even in target mode',
      slot: _slot(1),
      target: _target,
      from: PrefillFrom.routineTarget,
      edited: const DraftSeed(reps: 8, weightKg: 60, source: PrefillSource.target),
      reps: 8,
      kg: 60,
      source: PrefillSource.userEdit,
    ),

    // Rule 2.
    _Case(
      'target mode uses the target over last time',
      slot: _slot(2),
      today: [_set(1, 102.5, 5)],
      previous: straight,
      target: _target,
      from: PrefillFrom.routineTarget,
      reps: 5,
      kg: 100,
      source: PrefillSource.target,
    ),
    _Case(
      'target mode ramps warm-ups from the target',
      slot: _slot(1, type: SetType.warmup),
      previous: warmedUp,
      target: _target,
      warmups: 3,
      from: PrefillFrom.routineTarget,
      reps: 10,
      kg: 40,
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'target mode without a target falls back to last time',
      slot: _slot(1),
      previous: straight,
      from: PrefillFrom.routineTarget,
      reps: 5,
      kg: 100,
      source: PrefillSource.previous,
    ),

    // Rule 3.
    _Case(
      'set 1 copies last time',
      slot: _slot(1),
      previous: straight,
      target: _target,
      reps: 5,
      kg: 100,
      source: PrefillSource.previous,
    ),
    _Case(
      'straight sets: today\'s change on set 1 carries to set 2',
      slot: _slot(2),
      today: [_set(1, 102.5, 5)],
      previous: straight,
      reps: 5,
      kg: 102.5,
      source: PrefillSource.previousPlusDelta,
    ),
    _Case(
      'straight sets: an unchanged set 1 leaves set 2 as last time',
      slot: _slot(2),
      today: [_set(1, 100, 5)],
      previous: straight,
      reps: 5,
      kg: 100,
      source: PrefillSource.previous,
    ),
    _Case(
      'pyramid: set 2 follows last time\'s step up',
      slot: _slot(2),
      today: [_set(1, 100, 8)],
      previous: pyramid,
      reps: 6,
      kg: 110,
      source: PrefillSource.previous,
    ),
    _Case(
      'pyramid: a heavier set 2 today moves set 3 by the same',
      slot: _slot(3),
      today: [_set(1, 100, 8), _set(2, 115, 6)],
      previous: pyramid,
      reps: 4,
      kg: 125,
      source: PrefillSource.previousPlusDelta,
    ),
    _Case(
      'Δ never takes the weight below 0',
      slot: _slot(2),
      today: [_set(1, 0, 12)],
      previous: _last([_set(1, 20, 10), _set(2, 10, 12)]),
      reps: 12,
      kg: 0,
      source: PrefillSource.previousPlusDelta,
    ),
    _Case(
      'warm-ups don\'t shift working ordinals',
      slot: _slot(2, ordinal: 1),
      today: [_set(1, 50, 10, type: SetType.warmup)],
      previous: warmedUp,
      reps: 5,
      kg: 100,
      source: PrefillSource.previous,
    ),
    _Case(
      'last time\'s warm-up, moved by today\'s first warm-up',
      slot: _slot(2, type: SetType.warmup, ordinal: 2),
      today: [_set(1, 45, 10, type: SetType.warmup)],
      previous: warmedUp,
      warmups: 2,
      reps: 4,
      kg: 75,
      source: PrefillSource.previousPlusDelta,
    ),
    _Case(
      'a drop set lines up with last time\'s drop',
      slot: _slot(4, type: SetType.drop, ordinal: 1),
      today: [_set(1, 100, 5), _set(2, 100, 5), _set(3, 100, 5)],
      previous: _last([_set(1, 100, 5), _set(2, 100, 5), _set(3, 80, 8, type: SetType.drop)]),
      reps: 8,
      kg: 80,
      source: PrefillSource.previous,
    ),

    // Rule 4.
    _Case(
      'an extra set copies today\'s last working set',
      slot: _slot(3),
      today: [_set(1, 100, 5), _set(2, 102.5, 4)],
      previous: _last([_set(1, 100, 5), _set(2, 100, 5)]),
      target: _target,
      reps: 4,
      kg: 102.5,
      source: PrefillSource.today,
    ),
    _Case(
      'without history, set 2 carries on from today\'s set 1 over the target',
      slot: _slot(2),
      today: [_set(1, 95, 6)],
      target: _target,
      reps: 6,
      kg: 95,
      source: PrefillSource.today,
    ),

    // Rule 5.
    _Case(
      'no history: the target',
      slot: _slot(1),
      target: _target,
      lastAnywhere: _set(1, 60, 12, session: 'elsewhere'),
      reps: 5,
      kg: 100,
      source: PrefillSource.target,
    ),
    _Case(
      'warm-up ramp: 40% × 10 of the first working set',
      slot: _slot(1, type: SetType.warmup),
      target: _target,
      warmups: 3,
      reps: 10,
      kg: 40,
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'warm-up ramp: 60% × 5',
      slot: _slot(2, type: SetType.warmup, ordinal: 2),
      today: [_set(1, 40, 10, type: SetType.warmup)],
      target: _target,
      warmups: 3,
      reps: 5,
      kg: 60,
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'warm-up ramp: 80% × 3, never a copy of the warm-up before',
      slot: _slot(3, type: SetType.warmup, ordinal: 3),
      today: [
        _set(1, 40, 10, type: SetType.warmup),
        _set(2, 60, 5, type: SetType.warmup),
      ],
      target: _target,
      warmups: 3,
      reps: 3,
      kg: 80,
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'the ramp follows last time\'s working weight when it has no warm-ups',
      slot: _slot(1, type: SetType.warmup),
      previous: _last([_set(1, 120, 5)]),
      target: _target,
      warmups: 1,
      reps: 5,
      kg: 72.5, // 60% of 120, to the nearest 2.5
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'a ramp step snaps to 2.5 kg',
      slot: _slot(1, type: SetType.warmup),
      target: _target.copyWith(targetWeight: 102.5),
      warmups: 3,
      reps: 10,
      kg: 40,
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'a barbell warm-up never goes below the empty bar',
      slot: _slot(1, type: SetType.warmup),
      target: _target.copyWith(targetWeight: 40),
      warmups: 3,
      floorKg: 20,
      reps: 10,
      kg: 20,
      source: PrefillSource.warmupRamp,
    ),

    // Rules 6 and 7.
    _Case(
      'no history and no target: the last value anywhere',
      slot: _slot(1),
      lastAnywhere: _set(2, 62.5, 8, session: 'elsewhere'),
      reps: 8,
      kg: 62.5,
      source: PrefillSource.lastAnywhere,
    ),
    _Case(
      'a drop set with nothing to line up with: the last value anywhere',
      slot: _slot(4, type: SetType.drop, ordinal: 1),
      target: _target,
      lastAnywhere: _set(3, 100, 5, session: 'elsewhere'),
      reps: 5,
      kg: 100,
      source: PrefillSource.lastAnywhere,
    ),
    _Case(
      'nothing at all: 10 reps at 0',
      slot: _slot(1),
      reps: 10,
      kg: 0,
      source: PrefillSource.defaults,
    ),
    _Case(
      'a warm-up with nothing at all ramps from 0',
      slot: _slot(1, type: SetType.warmup),
      warmups: 2,
      reps: 10,
      kg: 0,
      source: PrefillSource.warmupRamp,
    ),

    // Rule 8.
    _Case(
      'the second side copies the first side just logged',
      slot: _slot(1, side: Side.right),
      today: [_set(1, 22.5, 8, side: Side.left)],
      previous: _last([_set(1, 20, 10, side: Side.left), _set(1, 20, 9, side: Side.right)]),
      reps: 8,
      kg: 22.5,
      source: PrefillSource.otherSide,
    ),
    _Case(
      'the first side of a single-side set lines up by side',
      slot: _slot(2, side: Side.left),
      today: [
        _set(1, 20, 10, side: Side.left),
        _set(1, 20, 9, side: Side.right),
      ],
      previous: _last([
        _set(1, 20, 10, side: Side.left),
        _set(1, 20, 9, side: Side.right),
        _set(2, 22.5, 7, side: Side.left),
        _set(2, 22.5, 6, side: Side.right),
      ]),
      reps: 7,
      kg: 22.5,
      source: PrefillSource.previous,
    ),

    // Pounds.
    _Case(
      'lb: a Δ-moved weight snaps to 5 lb',
      slot: _slot(2),
      today: [_set(1, lbKg(227), 5)],
      previous: _last([_set(1, lbKg(225), 5), _set(2, lbKg(225), 5)]),
      unit: lb,
      reps: 5,
      kg: 225,
      source: PrefillSource.previousPlusDelta,
    ),
    _Case(
      'lb: a ramp step snaps to 5 lb',
      slot: _slot(1, type: SetType.warmup),
      target: _target, // 100 kg = 220.5 lb; 40% = 88.2 lb
      warmups: 3,
      unit: lb,
      reps: 10,
      kg: 90,
      source: PrefillSource.warmupRamp,
    ),
    _Case(
      'lb: a copied weight is never moved off what was lifted',
      slot: _slot(1),
      target: _target,
      unit: lb,
      reps: 5,
      kg: 220.462,
      source: PrefillSource.target,
    ),
    _Case(
      'lb: the empty bar is 45 lb',
      slot: _slot(1, type: SetType.warmup),
      target: _target.copyWith(targetWeight: lbKg(95)),
      warmups: 3,
      unit: lb,
      floorKg: lbKg(45),
      reps: 10,
      kg: 45,
      source: PrefillSource.warmupRamp,
    ),
  ];

  group('seedFor', () {
    for (final c in cases) {
      test(c.name, () {
        final seed = PrefillPolicy.seedFor(
          slot: c.slot,
          today: c.today,
          previous: c.previous,
          lastAnywhere: c.lastAnywhere,
          target: c.target,
          plannedWarmups: c.warmups,
          unit: c.unit,
          prefillFrom: c.from,
          edited: c.edited,
          floorKg: c.floorKg,
        );
        expect(seed.source, c.source);
        expect(seed.reps, c.reps);
        expect(c.unit.fromKg(seed.weightKg), closeTo(c.kg, 0.001));
      });
    }
  });

  test('the warm-up ramp spans 40–80% of the working weight', () {
    String percents(int n) => PrefillPolicy.warmupRamp(n).map((s) => (s * 100).round()).join('/');
    expect(percents(0), '');
    expect(percents(1), '60');
    expect(percents(2), '40/80');
    expect(percents(3), '40/60/80');
    expect(percents(5), '40/50/60/70/80');
    expect(PrefillPolicy.warmupRamp(10), hasLength(10));
    expect([for (final s in PrefillPolicy.warmupRamp(3)) PrefillPolicy.warmupReps(s)], [10, 5, 3]);
  });

  test('prefillFrom reads unknown stored values as last time', () {
    expect(PrefillFrom.fromName('routineTarget'), PrefillFrom.routineTarget);
    expect(PrefillFrom.fromName(null), PrefillFrom.lastTime);
    expect(PrefillFrom.fromName('suggested'), PrefillFrom.lastTime);
  });
}
