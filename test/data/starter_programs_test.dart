// The starter programs (roadmap §4.6, §4.13): every id is in the bundled
// library, ranges are valid, no exercise twice in a day, main lifts first,
// recommend() answers every input, and every program installs. Also the
// bundled demo frames that let the beginner path work offline.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/data/bundled_demos.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

void main() {
  late Map<String, Exercise> library;
  late RoutineStore store;

  setUp(() async {
    final db = await openTestDatabase(library: bundledLibrary);
    library = {for (final e in await ExerciseRepository(db.db).getAll()) e.id: e};
    store = RoutineStore(RoutineRepository(db.db));
    await store.load();
  });

  const programs = StarterPrograms.all;
  Iterable<(ProgramTemplate, RoutineTemplate, ItemTemplate)> rows() sync* {
    for (final t in programs) {
      for (final d in t.days) {
        for (final i in d.items) {
          yield (t, d, i);
        }
      }
    }
  }

  test('the eight programs of §4.6, with stable, distinct ids', () {
    expect(programs.map((t) => t.code), ['B1', 'B2', 'B3', 'B4', 'I1', 'I2', 'I3', 'A1']);
    expect(programs.map((t) => t.id), [
      'beg_full_body',
      'beg_dumbbell',
      'beg_bodyweight',
      'beg_barbell',
      'int_upper_lower',
      'int_ppl',
      'int_db_upper_lower',
      'adv_phul',
    ]);
    expect(programs.map((t) => t.id).toSet(), hasLength(programs.length));
    expect(programs.map((t) => t.name).toSet(), hasLength(programs.length));
    for (final t in programs) {
      expect(StarterPrograms.byId(t.id), same(t));
      expect(t.days.map((d) => d.name).toSet(), hasLength(t.days.length), reason: t.id);
      expect(t.days, isNotEmpty, reason: t.id);
    }
    expect(StarterPrograms.byId('adv_strength_wave'), isNull, reason: 'A2 is P9');
    expect(programs.map((t) => t.days.length), [2, 2, 1, 2, 4, 3, 2, 4]);
  });

  test('every exercise id (and every harder variant) is in the bundled library', () {
    final ids = {
      for (final (_, _, i) in rows()) i.exerciseId,
      ...StarterPrograms.harderVariant.keys,
      ...StarterPrograms.harderVariant.values,
    };
    expect(ids.where((id) => !library.containsKey(id)), isEmpty);
    expect(ids, hasLength(greaterThan(40)), reason: 'the ~45 exercises of the docs');
  });

  test('ranges are valid: sets, reps and ranges, weights, rest, RPE', () {
    for (final (t, d, i) in rows()) {
      final where = '${t.code} ${d.name} ${i.exerciseId}';
      expect(i.sets, inInclusiveRange(1, 10), reason: where);
      expect(i.reps, inInclusiveRange(1, 30), reason: where);
      if (i.repsMax != null) expect(i.repsMax!, greaterThan(i.reps), reason: where);
      if (i.startKg != null) expect(i.startKg!, greaterThan(0), reason: where);
      final rest = t.restOf(i);
      expect(RestLimits.clamp(rest), rest, reason: '$where rest $rest');
      expect(rest, greaterThan(0), reason: where);
      final rule = t.ruleOf(i);
      expect(rule, isNot(ProgressionRule.topSet), reason: 'top_set is P9');
      if (rule == ProgressionRule.rpe) {
        expect(i.targetRpe, isNotNull, reason: where);
      }
      if (i.targetRpe != null) {
        expect(i.targetRpe!, inInclusiveRange(5, 10), reason: where);
        expect(rule, ProgressionRule.rpe, reason: where);
      }
    }
  });

  test('no exercise twice in a day', () {
    for (final t in programs) {
      for (final d in t.days) {
        final ids = d.items.map((i) => i.exerciseId).toList();
        expect(ids.toSet(), hasLength(ids.length), reason: '${t.code} ${d.name}');
      }
    }
  });

  test('main lifts first: no barbell compound after accessory work, in the data and installed',
      () {
    void check(String where, List<Exercise> day) {
      final accessory = day.indexWhere((e) => !e.isBigLift);
      if (accessory < 0) return;
      final afterAccessory = day.skip(accessory).where(ProgramInstaller.isMainLift);
      expect(afterAccessory.map((e) => e.id), isEmpty, reason: where);
    }

    var mainLifts = 0;
    for (final t in programs) {
      for (final d in t.days) {
        final exercises = [for (final i in d.items) library[i.exerciseId]!];
        mainLifts += exercises.where(ProgramInstaller.isMainLift).length;
        check('${t.code} ${d.name}', exercises);
      }
      for (final d in ProgramInstaller.plan(t, unit: WeightUnit.kg, findExercise: (id) => library[id])) {
        check('${t.code} ${d.name} installed', [for (final i in d.items) i.exercise]);
      }
    }
    expect(mainLifts, greaterThan(10), reason: 'the rule has something to check');
    expect(ProgramInstaller.isMainLift(library['seed-back-squat']!), isTrue);
    expect(ProgramInstaller.isMainLift(library['fedb-Barbell_Curl']!), isFalse, reason: 'isolation');
    expect(ProgramInstaller.isMainLift(library['seed-leg-press']!), isFalse, reason: 'a machine');
  });

  test('each program uses only what its lifter has', () {
    const bodyweight = {'Bodyweight', 'Other'};
    const dumbbells = {...bodyweight, 'Dumbbell', 'Kettlebell'};
    for (final t in programs) {
      final allowed = switch (t.equipment) {
        EquipmentAccess.none => bodyweight,
        EquipmentAccess.dumbbells => dumbbells,
        EquipmentAccess.gym => null,
      };
      if (allowed == null) continue;
      for (final id in t.exerciseIds) {
        expect(allowed, contains(library[id]!.equipmentType), reason: '${t.code} $id');
      }
    }
  });

  test('start weights: Beginners have them on every loaded row, Intermediates and Advanced none',
      () {
    for (final (t, d, i) in rows()) {
      final e = library[i.exerciseId]!;
      final loaded = e.equipmentType != 'Bodyweight' && e.equipmentType != 'Other';
      final where = '${t.code} ${d.name} ${i.exerciseId}';
      if (t.level == ExperienceLevel.beginner) {
        expect(i.startKg != null, loaded, reason: where);
      } else {
        expect(i.startKg, isNull, reason: '$where: prefill comes from history');
      }
    }
  });

  test('§4.6 as written: B1 A, B4 B, and PHUL\'s rules', () {
    final a = StarterPrograms.starterFullBody.days.first;
    expect(a.name, 'Full Body A');
    expect(
        a.items.map((i) => (i.exerciseId, i.sets, i.repsLabel, i.startKg, StarterPrograms.starterFullBody.restOf(i))),
        [
          ('seed-leg-press', 3, '8–12', 40.0, 90),
          ('seed-chest-press-machine', 3, '8–12', 15.0, 90),
          ('seed-lat-pulldown', 3, '8–12', 25.0, 90),
          ('fedb-Dumbbell_Shoulder_Press', 2, '8–12', 5.0, 90),
          ('seed-cable-crunch', 2, '10–15', 10.0, 60),
        ]);
    final b4 = StarterPrograms.barbellBasics;
    expect(b4.days[1].items.map((i) => (i.exerciseId, i.sets, i.repsLabel, i.startKg, b4.ruleOf(i))), [
      ('seed-back-squat', 3, '5', 20.0, ProgressionRule.linear),
      ('seed-overhead-press', 3, '5', 20.0, ProgressionRule.linear),
      ('fedb-Barbell_Deadlift', 1, '5', 40.0, ProgressionRule.linear),
      ('seed-cable-crunch', 2, '10–15', 10.0, ProgressionRule.doubleProgression),
    ]);
    expect(StarterPrograms.noEquipment.restSeconds, 60);
    final phul = StarterPrograms.phul;
    for (final d in phul.days) {
      for (final i in d.items) {
        final e = library[i.exerciseId]!;
        final barbellCompound = e.equipmentType == 'Barbell' && e.isCompound;
        expect(phul.ruleOf(i), barbellCompound ? ProgressionRule.rpe : ProgressionRule.doubleProgression,
            reason: '${d.name} ${e.name}');
        expect(i.targetRpe, barbellCompound ? 8 : null);
      }
    }
  });

  group('recommend', () {
    test('answers every input: 3 levels × 5 day counts × 3 places', () {
      var inputs = 0;
      for (final level in ExperienceLevel.values) {
        for (var days = 2; days <= 6; days++) {
          for (final place in EquipmentAccess.values) {
            inputs++;
            final picks = StarterPrograms.recommend(level, days, place);
            expect(picks, isNotEmpty, reason: '$level $days $place');
            expect(picks.toSet(), hasLength(picks.length), reason: 'no plan twice');
            for (final t in picks) {
              final fits = switch (place) {
                EquipmentAccess.gym => true,
                EquipmentAccess.dumbbells => t.equipment != EquipmentAccess.gym,
                EquipmentAccess.none => t.equipment == EquipmentAccess.none,
              };
              expect(fits, isTrue, reason: '${t.code} for $place');
            }
          }
        }
      }
      expect(inputs, 45);
    });

    test('the table', () {
      String first(ExperienceLevel l, int d, EquipmentAccess e) =>
          StarterPrograms.recommend(l, d, e).first.code;
      const b = ExperienceLevel.beginner, i = ExperienceLevel.intermediate, a = ExperienceLevel.advanced;
      const gym = EquipmentAccess.gym, db = EquipmentAccess.dumbbells, none = EquipmentAccess.none;
      expect(StarterPrograms.recommend(b, 3, gym).map((t) => t.code), ['B1', 'B4']);
      expect([for (var d = 2; d <= 6; d++) first(b, d, gym)], ['B1', 'B1', 'B1', 'B1', 'B1']);
      expect(first(b, 3, db), 'B2');
      expect(first(b, 3, none), 'B3');
      expect([for (var d = 2; d <= 6; d++) first(i, d, gym)], ['I1', 'I2', 'I1', 'I2', 'I2']);
      expect(first(i, 4, db), 'I3');
      expect(first(i, 4, none), 'B3');
      expect(StarterPrograms.recommend(a, 4, gym).map((t) => t.code), ['A1', 'I2']);
      expect(first(a, 3, gym), 'I2');
      expect(StarterPrograms.recommend(a, 3, gym).map((t) => t.code), contains('A1'), reason: 'A1 offered');
      expect(first(a, 5, db), 'I3');
      expect(first(a, 5, none), 'B3');
    });
  });

  test('every program installs, nothing skipped, through one enroll each', () async {
    for (final t in programs) {
      final installer = ProgramInstaller(routines: store, findExercise: (id) => library[id]);
      final installed = await installer.install(t, WeightUnit.kg);
      expect(installed.reused, isFalse);
      expect(installed.program.templateId, t.id);
      expect(installed.days, hasLength(t.days.length), reason: t.id);
      for (var d = 0; d < t.days.length; d++) {
        final items = store.itemsFor(installed.days[d].id);
        expect(items, hasLength(t.days[d].items.length), reason: '${t.id} ${t.days[d].name}');
        expect(items.every((i) => i.progression != null), isTrue, reason: 'rules written out');
      }
    }
    expect(store.programs, hasLength(programs.length));
    expect(store.programs.where((p) => p.isActive), hasLength(1), reason: 'each ended the last');
    expect(store.activeProgram?.templateId, programs.last.id);
  });

  test('harder variants step up within bodyweight work', () {
    for (final MapEntry(key: from, value: to) in StarterPrograms.harderVariant.entries) {
      expect(library[from]!.equipmentType, 'Bodyweight');
      expect(library[to]!.equipmentType, 'Bodyweight');
      expect(library[to]!.muscleGroup, library[from]!.muscleGroup);
    }
  });

  group('bundled demo frames', () {
    test('every starter-program exercise ships both frames, and each asset is there', () {
      final ids = {for (final (_, _, i) in rows()) i.exerciseId};
      final demos = DemoService(Directory.systemTemp);
      for (final id in ids) {
        final e = library[id]!;
        expect(e.demoImages, hasLength(2), reason: id);
        expect(demos.bundledAssets(e), isNotNull, reason: '$id ships its frames');
        expect(demos.isCached(e), isTrue, reason: '$id is on the phone from the start');
      }
      var bytes = 0;
      final assets = <String>{};
      for (final path in kBundledDemoFrames) {
        final asset = DemoService.assetFor(path);
        expect(assets.add(asset), isTrue, reason: 'one asset per frame: $asset');
        final file = File(asset);
        expect(file.existsSync(), isTrue, reason: asset);
        bytes += file.lengthSync();
      }
      expect(bytes, lessThan(4 * 1024 * 1024), reason: 'about 1.3 MB; keep the app small');
      final onDisk = Directory('assets/demos').listSync().whereType<File>().map((f) => f.path).toSet();
      expect(onDisk, assets, reason: 'no frame on disk that nothing lists');
    });

    test('assetFor flattens the dataset path', () {
      expect(DemoService.assetFor('Barbell_Squat/0.jpg'), 'assets/demos/Barbell_Squat_0.webp');
      expect(DemoService.assetFor('Triceps_Pushdown_-_Rope_Attachment/1.jpg'),
          'assets/demos/Triceps_Pushdown_-_Rope_Attachment_1.webp');
    });

    test('pubspec lists the folder', () {
      expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/demos/'));
    });
  });
}
