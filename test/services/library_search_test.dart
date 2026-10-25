// Library search (`ExerciseSearch`) on the real bundled library: the
// queries lifters type, synonyms, stems, ranking by past use, filters and
// sorting.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/data/beginner_friendly.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/exercise_search.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/library_store.dart';

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late LibraryStore store;

  /// Names of what [query] finds, best first.
  List<String> names(
    String query, {
    Map<String, ExerciseUsage> usage = const {},
    LibrarySort sort = LibrarySort.relevance,
  }) => store.search(query: query, usage: usage, sort: sort).map((e) => e.name).toList();

  String idOf(String name) => store.all.singleWhere((e) => e.name == name).id;

  setUpAll(() async {
    // The app's library as a fresh install has it: the 10 core exercises
    // and the bundled asset, with its metadata.
    helper = await DatabaseHelper.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      library: LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync()),
    );
    store = LibraryStore(ExerciseRepository(helper.db), PhotoService.forTesting());
    await store.load();
    expect(store.all.length, greaterThan(850), reason: 'the whole bundled library');
  });

  tearDownAll(() => helper.close());

  group('what lifters type finds what they mean, first', () {
    for (final (query, expected) in [
      ('pull up', 'Pullups'),
      ('rdl', 'Romanian Deadlift'),
      ('ohp', 'Overhead Press'),
      ('pec deck', 'Butterfly'),
      ('lunges', 'Dumbbell Lunges'),
      ('push up', 'Pushups'),
      ('lat pull down', 'Lat Pulldown'),
      ('db curl', 'Dumbbell Bicep Curl'),
      ('curls', 'Dumbbell Bicep Curl'),
      ('chin up', 'Chin-Up'),
      ('ez curl', 'EZ-Bar Curl'),
      ('sldl', 'Stiff-Legged Barbell Deadlift'),
      ('squat', 'Back Squat'),
      ('Bench', 'Barbell Bench Press'),
      ("farmers walk", "Farmer's Walk"),
      // The app's own dumbbell versions and the library's names for two
      // (owner, 25 Oct: none of these found a dumbbell lift).
      ('db rdl', 'Dumbbell Romanian Deadlift'),
      ('dumbbell romanian deadlift', 'Dumbbell Romanian Deadlift'),
      ('romanian deadlift dumbbell', 'Dumbbell Romanian Deadlift'),
      ('dumbbell hip thrust', 'Dumbbell Hip Thrust'),
      ('db front squat', 'Dumbbell Front Squat'),
      ('dumbbell good morning', 'Dumbbell Good Morning'),
      ('dumbbell sumo deadlift', 'Dumbbell Sumo Deadlift'),
      ('dumbbell skull crusher', 'Lying Dumbbell Tricep Extension'),
      ('db skullcrusher', 'Lying Dumbbell Tricep Extension'),
      ('dumbbell overhead press', 'Dumbbell Shoulder Press'),
    ]) {
      test('"$query" → $expected', () => expect(names(query).first, expected));
    }
  });

  test('stems: plural and singular meet, either way round', () {
    expect(
      names('lunges'),
      containsAll(['Barbell Lunge', 'Dumbbell Lunges', 'Barbell Walking Lunge']),
    );
    expect(names('lunge'), contains('Dumbbell Lunges'));
    expect(
      names('flies'),
      containsAll(['Dumbbell Flyes', 'Incline Cable Flye', 'Cable Rear Delt Fly']),
    );
    expect(names('crunches'), contains('Cable Crunch'));
    expect(names('presses'), contains('Overhead Press'));
  });

  test('a word run together, or split, still matches', () {
    expect(names('pullups'), contains('Band Assisted Pull-Up'));
    expect(names('chinup'), contains('Chin-Up'));
    expect(names('skullcrusher'), contains('Band Skull Crusher'));
    expect(names('skull crusher'), contains('EZ-Bar Skullcrusher'));
  });

  test('shorthand is whole words only, and the typed word still counts', () {
    // "rdl" is not inside "hurdle".
    expect(names('rdl'), ['Romanian Deadlift', 'Dumbbell Romanian Deadlift', 'Romanian Deadlift from Deficit']);
    expect(
      names('db bench'),
      containsAll(['Dumbbell Bench Press', 'Hammer Grip Incline DB Bench Press']),
    );
    expect(names('kb swing'), contains('One-Arm Kettlebell Swings'));
    expect(names('bw squat'), contains('Bodyweight Squat'));
  });

  test('every word must match somewhere: name, muscle or equipment', () {
    expect(names('squat banana'), isEmpty);
    final cableRows = names('cable row');
    expect(cableRows, contains('Seated Cable Row'));
    expect(
      cableRows.every(
        (n) =>
            store.all.firstWhere((e) => e.name == n).equipmentType == 'Cable' ||
            n.toLowerCase().contains('cable'),
      ),
      isTrue,
    );
  });

  test('stretches and jumps come after the lifts that match as well', () {
    // Calf raises before calf stretches.
    final calf = names('calf');
    expect(
      calf.indexOf('Standing Calf Raises'),
      lessThan(calf.indexOf('Calf Stretch Hands Against Wall')),
    );
    expect(store.search(query: 'hamstring').first.category, isNot('stretching'));
  });

  group('ranking by past use', () {
    test('an exercise done before outranks the common lift', () {
      expect(names('squat').first, 'Back Squat');
      final usage = {
        idOf('Barbell Full Squat'): ExerciseUsage(sessions: 3, lastUsed: DateTime(2026)),
      };
      expect(names('squat', usage: usage).first, 'Barbell Full Squat');
    });

    test('done more often ranks higher; planned in a routine counts for less than done', () {
      final usage = {
        idOf('Front Barbell Squat'): ExerciseUsage(sessions: 1, lastUsed: DateTime(2026, 1, 3)),
        idOf('Goblet Squat'): ExerciseUsage(sessions: 6, lastUsed: DateTime(2026, 1, 1)),
        idOf('Hack Squat'): const ExerciseUsage(inRoutine: true),
      };
      expect(names('squat', usage: usage).take(3), [
        'Goblet Squat',
        'Front Barbell Squat',
        'Hack Squat',
      ]);
    });

    test("with no search, the lifter's exercises lead, then the common lifts", () {
      final legs = store.search(
        muscleGroup: MuscleGroups.legs,
        usage: {idOf('Goblet Squat'): ExerciseUsage(sessions: 2, lastUsed: DateTime(2026))},
      );
      expect(legs.first.name, 'Goblet Squat');
      expect(
        legs.skip(1).take(2).map((e) => e.id),
        unorderedEquals(['seed-back-squat', 'seed-leg-press']),
      );
      expect(legs.last.category, isIn(['stretching', 'plyometrics', 'cardio', 'strongman']));
    });
  });

  group('sorting', () {
    test('A–Z is by name, ignoring case', () {
      final az = names('curl', sort: LibrarySort.az);
      expect(az, [...az]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
      expect(az.toSet(), names('curl').toSet(), reason: 'the same results, reordered');
    });

    test('Recently used: last done first, then the rest by relevance', () {
      final usage = {
        idOf('Hammer Curls'): ExerciseUsage(sessions: 1, lastUsed: DateTime(2026, 1, 9)),
        idOf('Preacher Curl'): ExerciseUsage(sessions: 9, lastUsed: DateTime(2026, 1, 2)),
      };
      final recent = names('curl', usage: usage, sort: LibrarySort.recent);
      expect(recent.take(2), ['Hammer Curls', 'Preacher Curl']);
      expect(recent[2], 'Dumbbell Bicep Curl', reason: 'the best match of the rest');
    });
  });

  test('a muscle finds what works it: primary muscles are indexed, names that say it first', () {
    final hamstring = names('hamstring');
    expect(hamstring, containsAll(['Romanian Deadlift', 'Lying Leg Curls', 'Seated Leg Curl']));
    expect(hamstring.length, greaterThanOrEqualTo(79), reason: 'every exercise with hamstrings as primary');
    expect(hamstring.first.toLowerCase(), contains('hamstring'), reason: 'a name match outranks a muscle match');
    expect(names('quads'), contains('Barbell Full Squat'));
    expect(names('delts'), contains('Alternating Cable Shoulder Press'));
    expect(names('calf'), contains('Standing Calf Raises'));
    expect(names('bis'), contains('Hammer Curls'));
    // Secondary muscles stay out, or "biceps" would be every pull.
    expect(names('biceps'), isNot(contains('Pullups')));

    // The library's chips: a muscle wherever its exercise is filed.
    final triceps = store.search(primaryMuscle: Muscle.triceps);
    expect(triceps.length, store.all.where((e) => e.primaryMuscleList.contains(Muscle.triceps)).length);
    expect(triceps.map((e) => e.muscleGroup).toSet(), contains('Arms'));
  });

  test('filters combine with AND, with or without a search', () {
    final legsDumbbell = store.search(muscleGroup: MuscleGroups.legs, equipment: 'Dumbbell');
    expect(legsDumbbell, isNotEmpty);
    expect(
      legsDumbbell.every((e) => e.muscleGroup == 'Legs' && e.equipmentType == 'Dumbbell'),
      isTrue,
    );
    expect(
      legsDumbbell.length,
      store.all.where((e) => e.muscleGroup == 'Legs' && e.equipmentType == 'Dumbbell').length,
    );

    final lunges = store.search(query: 'lunge', equipment: 'Dumbbell');
    expect(lunges.map((e) => e.name), containsAll(['Dumbbell Lunges', 'Dumbbell Rear Lunge']));
    expect(lunges.map((e) => e.name), isNot(contains('Barbell Lunge')));

    final ids = {'seed-back-squat', 'seed-bench-press'};
    expect(store.search(ids: ids).map((e) => e.id).toSet(), ids);
    expect(store.search(query: 'squat', ids: ids).single.id, 'seed-back-squat');
    expect(store.search(customOnly: true), isEmpty, reason: 'the library has no custom exercises');
  });

  test('the word rule from before still holds on a small library', () {
    final small = ExerciseSearch([
      ...seedExercises,
      const Exercise(
        id: 'x',
        name: 'One-Arm Dumbbell Row',
        muscleGroup: 'Back',
        equipmentType: 'Dumbbell',
      ),
    ]);
    List<String> found(String q, [String? g]) => small
        .search(query: q, where: g == null ? null : (e) => e.muscleGroup == g)
        .map((e) => e.name)
        .toList();

    expect(found('one arm dumbbell row'), ['One-Arm Dumbbell Row']);
    expect(found('row one arm'), ['One-Arm Dumbbell Row']);
    expect(found('dumb row'), ['One-Arm Dumbbell Row'], reason: 'word prefixes match');
    expect(found('one arm row', 'Legs'), isEmpty);
    expect(found('squat'), ['Back Squat']);
    expect(found('cable'), containsAll(['Seated Cable Row', 'Tricep Pushdown']));
  });

  test('names in any script have words: Arabic and accented custom exercises are found', () {
    final custom = ExerciseSearch([
      ...seedExercises,
      const Exercise(
          id: 'ar', name: 'ضغط صدر بالدمبل', muscleGroup: 'Chest', equipmentType: 'Dumbbell', isCustom: true),
      const Exercise(
          id: 'fr', name: 'Développé Couché', muscleGroup: 'Chest', equipmentType: 'Barbell', isCustom: true),
    ]);
    List<String> found(String q) => custom.search(query: q).map((e) => e.id).toList();

    expect(ExerciseSearch.words('ضغط صدر بالدمبل'), ['ضغط', 'صدر', 'بالدمبل']);
    expect(ExerciseSearch.words('Développé Couché'), ['développé', 'couché']);
    // The library's Bench Press has an Arabic name too (P8 l10n): both match.
    expect(found('صدر'), containsAll(['ar', 'seed-bench-press']));
    expect(found('ضغط صدر بالدمبل').first, 'ar', reason: 'the exact name first');
    expect(found('بالدم'), containsAll(['ar', 'seed-bicep-curl']), reason: 'a word prefix in Arabic, as in English');
    expect(found('ضَغط'), contains('ar'), reason: 'short vowels typed or not, the word is the same');
    expect(found('développé'), ['fr']);
    expect(found('DÉVEL'), ['fr']);
    expect(found('é'), isEmpty, reason: 'no word starts with é: no match, not every exercise');
  });

  test('a query with no letters or digits matches nothing instead of browsing everything', () {
    expect(names('-'), isEmpty);
    expect(names('!!'), isEmpty);
    expect(names(' '), isNotEmpty, reason: 'only spaces is still browsing');
    expect(store.search(query: 'ـ'), isEmpty, reason: 'a tatweel alone is no letter');
  });

  test("the common lifts are found by their Arabic names, however the alef and ta marbuta are typed", () {
    List<String> ids(String q) => store.search(query: q).map((e) => e.id).toList();
    expect(ids('سكوات خلفي').first, 'seed-back-squat');
    expect(ids('ضغط فوق الراس').first, 'seed-overhead-press', reason: 'ا for أ');
    expect(ids('سمانه'), isNotEmpty, reason: 'ه for ة');
    expect(ids('Back Squat').first, 'seed-back-squat', reason: 'English still finds it, in any language');
  });

  test('archived exercises are hidden unless asked for', () {
    final search = ExerciseSearch([
      const Exercise(id: 'a', name: 'Cable Fly', muscleGroup: 'Chest', equipmentType: 'Cable'),
      Exercise(
        id: 'b',
        name: 'Old Cable Fly',
        muscleGroup: 'Chest',
        equipmentType: 'Cable',
        archivedAt: DateTime(2026),
      ),
    ]);
    expect(search.search(query: 'fly').map((e) => e.id), ['a']);
    expect(search.search(query: 'fly', includeArchived: true).map((e) => e.id), ['a', 'b']);
  });

  test('stem', () {
    for (final (word, stem) in [
      ('lunges', 'lunge'),
      ('presses', 'press'),
      ('press', 'press'),
      ('crunches', 'crunch'),
      ('flies', 'fly'),
      ('flyes', 'fly'),
      ('flye', 'fly'),
      ('biceps', 'bicep'),
      ('abs', 'abs'),
      ('squats', 'squat'),
      ('row', 'row'),
    ]) {
      expect(ExerciseSearch.stem(word), stem, reason: word);
    }
    expect(ExerciseSearch.words("Farmer's Walk - One-Arm"), ['farmers', 'walk', 'one', 'arm']);
  });

  test('usage counts finished workouts, the last time, and routines', () {
    WorkoutSession session(String id, DateTime date, {bool finished = true}) => WorkoutSession(
      id: id,
      date: date,
      durationSeconds: 600,
      finishedAt: finished ? date.add(const Duration(hours: 1)) : null,
    );
    SetEntry set(String session, String exercise, int n) => SetEntry(
      id: '$session-$exercise-$n',
      sessionId: session,
      exerciseId: exercise,
      actualReps: 5,
      actualWeight: 60,
      setNumber: n,
    );
    final usage = ExerciseUsage.from(
      finished: [
        session('mon', DateTime(2026, 1, 5)),
        session('wed', DateTime(2026, 1, 7)),
        session('open', DateTime(2026, 1, 9), finished: false),
      ],
      setsBySession: {
        'mon': [set('mon', 'squat', 1), set('mon', 'squat', 2), set('mon', 'bench', 1)],
        'wed': [set('wed', 'squat', 1)],
        'open': [set('open', 'row', 1)],
      },
      routineExerciseIds: ['bench', 'press'],
    );
    expect(usage['squat']!.sessions, 2, reason: 'sessions, not sets');
    expect(usage['squat']!.lastUsed, DateTime(2026, 1, 7));
    expect(usage['squat']!.inRoutine, isFalse);
    expect(usage['bench']!.sessions, 1);
    expect(usage['bench']!.inRoutine, isTrue);
    expect(usage['press']!.sessions, 0);
    expect(usage['press']!.lastUsed, isNull);
    expect(usage.containsKey('row'), isFalse, reason: 'an unfinished workout is not history yet');
  });

  group('beginner-friendly (roadmap §4.9)', () {
    test('the set: starter, swap and seed ids, and beginner strength exercises; nothing else',
        () {
      final ids = store.beginnerFriendlyIds;
      expect(ids, containsAll(BeginnerFriendly.starterIds), reason: 'every starter exercise ships');
      expect(ids, containsAll([for (final e in seedExercises) e.id]));
      for (final e in store.all) {
        final curated = BeginnerFriendly.starterIds.contains(e.id) ||
            BeginnerFriendly.seedIds.contains(e.id) ||
            BeginnerFriendly.swapIds.contains(e.id);
        final byData = e.level == 'beginner' && e.category == 'strength';
        expect(ids.contains(e.id), curated || byData, reason: '${e.name} (${e.level}, ${e.category})');
      }
      // The stretches stay out, but for a starter program's Superman.
      expect({
        for (final e in store.all)
          if (e.category == 'stretching' && ids.contains(e.id)) e.id,
      }, {'fedb-Superman'});
      expect(ids.length, lessThan(store.all.length ~/ 2));
      expect(BeginnerFriendly.idsIn(const [
        Exercise(id: 'mine', name: 'Mine', muscleGroup: 'Arms', equipmentType: 'Band', isCustom: true),
      ]), isEmpty, reason: 'custom exercises have no level');
    });

    // The merge of main into p8: applyMetadata writes v6's tracking, factor
    // and muscles beside the level, mechanic and category the chip reads.
    test("v6's metadata beside it changes no membership and no Beginner's ranking", () {
      expect({for (final e in store.all) e.tracking}, ExerciseTracking.values.toSet(),
          reason: 'the store holds the v6 library');
      expect(store.all.where((e) => e.primaryMuscles.isNotEmpty), hasLength(greaterThan(800)));
      final v5 = [
        for (final e in store.all)
          e.copyWith(
              tracking: ExerciseTracking.weightReps,
              bodyweightFactor: 0,
              primaryMuscles: const [],
              secondaryMuscles: const []),
      ];
      expect(BeginnerFriendly.idsIn(v5), store.beginnerFriendlyIds);
      final search = ExerciseSearch(v5);
      for (final q in ['press', 'plank', 'curl', 'superman']) {
        expect(
            search.search(query: q, boost: store.beginnerFriendlyIds).map((e) => e.id),
            store.search(query: q, beginnerFirst: true).map((e) => e.id),
            reason: q);
      }
    });

    test('beginnerOnly filters, and combines with the other filters', () {
      final chest = store.search(muscleGroup: 'Chest', beginnerOnly: true);
      expect(chest, isNotEmpty);
      expect(chest.every((e) => store.beginnerFriendlyIds.contains(e.id) && e.muscleGroup == 'Chest'),
          isTrue);
      expect(chest.length, lessThan(store.search(muscleGroup: 'Chest').length));
      expect(store.search(query: 'pec deck', beginnerOnly: true).first.name, 'Butterfly');
    });

    test('beginnerFirst lifts the beginner-friendly matches and still finds everything', () {
      final all = store.search(query: 'bench press');
      final ranked = store.search(query: 'bench press', beginnerFirst: true);
      expect(ranked.toSet(), all.toSet(), reason: 'a search finds everything');
      expect(ranked.first.name, 'Barbell Bench Press', reason: 'still best first');
      double meanIndex(List<Exercise> list, bool friendly) {
        final at = [
          for (var i = 0; i < list.length; i++)
            if (store.beginnerFriendlyIds.contains(list[i].id) == friendly) i,
        ];
        return at.reduce((a, b) => a + b) / at.length;
      }
      expect(meanIndex(ranked, true), lessThan(meanIndex(all, true)), reason: 'lifted');
      expect(meanIndex(ranked, false), greaterThan(meanIndex(all, false)));
      // A–Z is the lifter's order: no ranking.
      expect(store.search(query: 'bench press', beginnerFirst: true, sort: LibrarySort.az),
          store.search(query: 'bench press', sort: LibrarySort.az));
    });

    test("a Beginner's own exercise isn't buried under the friendly ones", () async {
      final mine = await store.addCustom(
          name: 'Cable Curl (my gym)', muscleGroup: 'Arms', equipmentType: 'Cable');
      expect(store.beginnerFriendlyIds, isNot(contains(mine.id)), reason: 'no level to go by');
      final plain = store.search(query: 'curl');
      final ranked = store.search(query: 'curl', beginnerFirst: true);
      expect(ranked.indexOf(mine), lessThanOrEqualTo(plain.indexOf(mine)),
          reason: 'lifted with the friendly ones, not pushed under them');
      // Logged 20 times: first, as it is for everyone.
      final used = {mine.id: ExerciseUsage(sessions: 20, lastUsed: DateTime(2026))};
      expect(store.search(query: 'curl', beginnerFirst: true, usage: used).first, mine);
      // A non-friendly exercise they do outranks friendly ones they don't.
      final hard = store.all.firstWhere((e) =>
          e.name.toLowerCase().contains('curl') && !store.beginnerFriendlyIds.contains(e.id));
      final usedHard = {hard.id: ExerciseUsage(sessions: 3, lastUsed: DateTime(2026))};
      expect(store.search(query: 'curl', beginnerFirst: true, usage: usedHard).first, hard);
    });

    test('ExerciseSearch boost: ahead of an equal match, never a clearly better or used one', () {
      const cable = Exercise(id: 'c', name: 'Cable Curl', muscleGroup: 'Arms', equipmentType: 'Cable');
      const dumbbell = Exercise(id: 'd', name: 'Dumbbell Curl', muscleGroup: 'Arms', equipmentType: 'Dumbbell');
      const circles = Exercise(id: 'x', name: 'Arm Circles', muscleGroup: 'Shoulders', equipmentType: 'Bodyweight');
      final search = ExerciseSearch([cable, dumbbell, circles]);
      expect(search.search(query: 'curl'), [cable, dumbbell], reason: 'a tie goes by name');
      expect(search.search(query: 'curl', boost: {'d'}), [dumbbell, cable], reason: 'boosted');
      expect(search.search(query: 'cable curl', boost: {'d'}).first, cable,
          reason: 'the exact name wins');
      expect(
          search.search(
              query: 'curl',
              boost: {'d'},
              usage: {'c': ExerciseUsage(sessions: 1, lastUsed: DateTime(2026))}).first,
          cable,
          reason: 'what the lifter does wins');
      // "arm" names Arm Circles and is only the muscle group of the curls:
      // a boost doesn't lift a muscle-only match over a name match.
      expect(search.search(query: 'arm', boost: {'c', 'd'}).first, circles);
      expect(search.search(query: 'curl', boost: {'d'}, sort: LibrarySort.az), [cable, dumbbell],
          reason: 'A–Z ignores it');
      expect(search.search(query: 'cable', boost: {'d'}), [cable], reason: 'only what matches');
    });
  });
}
