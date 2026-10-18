// Pro's periodized blocks, a week at a time (owner, 18 Oct): the first week
// installs, each next one is written once the last is finished and only
// while Pro is on; when Pro ends, what was written stays and nothing more
// comes. Written all at once, a month of Pro bought the whole block.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/block_weeks.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

void main() {
  late Map<String, Exercise> library;
  late RoutineStore store;
  late ProgramInstaller installer;
  final start = DateTime(2026, 10, 1, 9);
  final wave = StarterPrograms.strengthWave;
  final perWeek = wave.days.length ~/ ProPrograms.weeks;
  const maxes = {'seed-bench-press': 100.0, 'seed-back-squat': 140.0};

  setUp(() async {
    final db = await openTestDatabase(library: bundledLibrary);
    library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
    store = RoutineStore(RoutineRepository(db.db), programs: ProgramRepository(db.db));
    await store.load();
    installer = ProgramInstaller(routines: store, findExercise: (id) => library[id]);
  });

  /// A finished workout of [routineId], [day] days after the start.
  WorkoutSession done(String routineId, int day) => WorkoutSession(
    id: 's$day-$routineId',
    date: start.add(Duration(days: day)),
    durationSeconds: 3600,
    routineId: routineId,
    finishedAt: start.add(Duration(days: day, hours: 1)),
  );

  Future<bool> due(List<WorkoutSession> sessions, {required bool proOn}) => BlockWeeks.writeDue(
    routines: store,
    sessions: sessions,
    proOn: proOn,
    installer: installer,
    unit: WeightUnit.kg,
  );

  test('a block installs its first week only; other programs install whole', () async {
    final block = await installer.install(wave, WeightUnit.kg, now: start, trainingMaxes: maxes);
    expect(block.days, hasLength(perWeek));
    expect(block.days.map((d) => d.name), everyElement(contains('W1 ')));
    final fiveThreeOne = await installer.install(StarterPrograms.fiveThreeOne, WeightUnit.kg, now: start);
    expect(fiveThreeOne.days, hasLength(StarterPrograms.fiveThreeOne.days.length), reason: 'not a Pro block');
  });

  test('with Pro, the next week is written once the last written week is finished', () async {
    final block = await installer.install(wave, WeightUnit.kg, now: start, trainingMaxes: maxes);
    final week1 = block.days;
    final sessions = [for (var d = 0; d < perWeek - 1; d++) done(week1[d].id, d)];
    expect(await due(sessions, proOn: true), isFalse, reason: 'week 1 not finished');
    sessions.add(done(week1.last.id, perWeek));
    expect(await due(sessions, proOn: true), isTrue);
    final days = store.routinesIn(block.program.id);
    expect(days, hasLength(2 * perWeek));
    expect(days.skip(perWeek).map((d) => d.name), everyElement(contains('W2 ')));
    // Its loads from the block's training maxes, as week 1's.
    final bench = store.itemsFor(days[perWeek].id).where((i) => i.exerciseId == 'seed-bench-press');
    for (final i in bench) {
      expect(i.trainingMaxKg, 100);
    }
    expect(await due(sessions, proOn: true), isFalse, reason: 'week 2 not started');
  });

  test('when Pro ends: the weeks written stay, the next ones never come', () async {
    final block = await installer.install(wave, WeightUnit.kg, now: start, trainingMaxes: maxes);
    final sessions = [for (final (d, r) in block.days.indexed) done(r.id, d)];
    await due(sessions, proOn: true);
    final week2 = store.routinesIn(block.program.id).skip(perWeek).toList();
    sessions.addAll([for (final (d, r) in week2.indexed) done(r.id, 7 + d)]);

    // Pro ends during week 2: it was finished, but week 3 isn't written.
    expect(await due(sessions, proOn: false), isFalse);
    final kept = store.routinesIn(block.program.id);
    expect(kept, hasLength(2 * perWeek), reason: 'weeks 1 and 2 stay, as ordinary routines');
    for (final r in kept) {
      expect(store.itemsFor(r.id), isNotEmpty, reason: '${r.name}: nothing locked or emptied');
    }
    expect(store.activeProgram?.id, block.program.id, reason: 'it keeps running on what it has');

    // Back to Pro: the block carries on from there.
    expect(await due(sessions, proOn: true), isTrue);
    expect(store.routinesIn(block.program.id).skip(2 * perWeek).map((d) => d.name), everyElement(contains('W3 ')));
  });

  test('the deload is the last week: nothing after it', () async {
    final block = await installer.install(wave, WeightUnit.kg, now: start, trainingMaxes: maxes);
    final sessions = <WorkoutSession>[];
    for (var week = 0; week < ProPrograms.weeks; week++) {
      final days = store.routinesIn(block.program.id).skip(week * perWeek).toList();
      expect(days, hasLength(perWeek), reason: 'week ${week + 1}');
      sessions.addAll([for (final (d, r) in days.indexed) done(r.id, week * 7 + d)]);
      expect(await due(sessions, proOn: true), week + 1 < ProPrograms.weeks, reason: 'after week ${week + 1}');
    }
    expect(store.routinesIn(block.program.id), hasLength(wave.days.length));
  });

  test('a week two phones both write is one week: the same ids, the second left as it is', () async {
    final block = await installer.install(wave, WeightUnit.kg, now: start, trainingMaxes: maxes);
    await installer.writeWeek(block.program, wave, 1, WeightUnit.kg, trainingMaxes: maxes);
    await installer.writeWeek(block.program, wave, 1, WeightUnit.kg, trainingMaxes: maxes);
    expect(store.routinesIn(block.program.id), hasLength(2 * perWeek));
    expect(store.routinesIn(block.program.id)[perWeek].id, ProgramInstaller.blockDayId(block.program.id, perWeek));
  });

  test('a workout from before the block started counts for nothing', () async {
    final block = await installer.install(wave, WeightUnit.kg, now: start, trainingMaxes: maxes);
    final early = [for (final r in block.days) done(r.id, -3)];
    expect(await due(early, proOn: true), isFalse);
  });

  group('Pro on', () {
    late SharedPreferences prefs;
    final now = DateTime(2026, 10, 6, 12);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Future<ProController> pro({required bool onSale, bool lifetime = false}) async {
      if (lifetime) {
        await EntitlementCache(prefs).write(Entitlements(
          store: StoreEntitlement(source: ProSource.lifetime, verifiedAt: now, customerId: 'x'),
        ));
      }
      final c = ProController(
        billing: FakeBilling(countryCode: 'EG', clock: () => now, purchasesEnabled: onSale),
        cache: EntitlementCache(prefs),
        upsell: UpsellPolicy(prefs, clock: () => now),
        clock: () => now,
      );
      addTearDown(c.dispose);
      return c;
    }

    test('before Pro is on sale (early access), with Pro; not without it once it is', () async {
      expect(BlockWeeks.proOn(await pro(onSale: false)), isTrue);
      expect(BlockWeeks.proOn(await pro(onSale: true)), isFalse);
      expect(BlockWeeks.proOn(await pro(onSale: true, lifetime: true)), isTrue);
    });
  });
}
