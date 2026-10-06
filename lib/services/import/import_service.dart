import 'dart:async';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../db/repositories/alias_repository.dart';
import '../../db/repositories/import_repository.dart';
import '../../db/repositories/routine_repository.dart';
import '../../models/exercise.dart';
import '../../models/import_batch.dart';
import '../../models/routine.dart';
import '../../models/routine_exercise.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../models/workout_session.dart';
import '../../utils/units.dart';
import '../export/csv_export_service.dart' show BackgroundRunner;
import 'exercise_matcher.dart';
import 'imported_workout.dart';
import 'workout_csv_parser.dart';

/// What to do with one exercise name from the file.
sealed class ExerciseChoice {
  const ExerciseChoice();
}

/// Import its sets as this library exercise.
class UseExercise extends ExerciseChoice {
  const UseExercise(this.exerciseId);
  final String exerciseId;
}

/// Create a custom exercise for it.
class CreateExercise extends ExerciseChoice {
  const CreateExercise(this.spec);
  final NewExerciseSpec spec;
}

/// One exercise of the file, as the review step lists it.
class ImportItem {
  const ImportItem({
    required this.key,
    required this.name,
    required this.sets,
    required this.match,
    this.sample,
  });

  /// [name], or our own export's exercise id.
  final String key;
  final String name;

  /// Sets of it in the workouts still to import.
  final int sets;
  final ExerciseMatch match;

  /// A set with a weight and reps, to show what was logged.
  final ImportedSet? sample;

  /// What the matcher proposes.
  ExerciseChoice get proposed => match.status == MatchStatus.create || match.exercise == null
      ? CreateExercise(match.suggestion)
      : UseExercise(match.exercise!.id);
}

/// A workout title seen often enough to become a routine.
class RoutineSuggestion {
  const RoutineSuggestion({required this.title, required this.workouts, this.existingRoutineId});

  final String title;
  final int workouts;

  /// A routine already has this name: workouts are filed under it and no
  /// new one is made.
  final String? existingRoutineId;
}

/// What a file holds, checked against this phone: what is new, what is
/// already here, and how each exercise name matches.
class ImportPreview {
  const ImportPreview({
    required this.parsed,
    required this.newWorkouts,
    required this.duplicates,
    required this.items,
    required this.routines,
    this.setsWithoutReps = 0,
    this.workoutsWithoutSets = 0,
    this.setsInWorkoutsWithoutSets = 0,
  });

  final ParsedWorkoutCsv parsed;

  /// Workouts not on this phone yet, oldest first.
  final List<ImportedWorkout> newWorkouts;

  /// Workouts already imported (or, for our own export, already here).
  final int duplicates;

  /// One per exercise in [newWorkouts] with a set that has reps, most
  /// sets first.
  final List<ImportItem> items;

  /// Timed, distance or weight-only sets in the [newWorkouts] that will be
  /// imported: v5 can't store them, so they are written into their
  /// workout's notes.
  final int setsWithoutReps;

  /// [newWorkouts] with no set this version can store (only timed or
  /// distance sets: a run, a cardio session). They are left out whole, so
  /// their [setsInWorkoutsWithoutSets] are kept nowhere.
  final int workoutsWithoutSets;
  final int setsInWorkoutsWithoutSets;

  /// The [newWorkouts] that will be written.
  int get importable => newWorkouts.length - workoutsWithoutSets;

  /// Titles of 3 or more workouts in the file.
  final List<RoutineSuggestion> routines;

  ImportSource get source => parsed.source;
  int get newSets => newWorkouts.fold(0, (n, w) => n + w.setCount);

  /// The key [ImportItem]s use for [e].
  static String keyOf(ImportedExercise e) => e.exerciseId ?? e.name;
}

/// The lifter's answers from the review step.
class ImportPlan {
  const ImportPlan({
    required this.preview,
    required this.choices,
    this.weightUnit = WeightUnit.kg,
    this.createRoutines = false,
    this.fileName,
  });

  final ImportPreview preview;

  /// By [ImportItem.key]; an item without a choice takes its proposal.
  final Map<String, ExerciseChoice> choices;

  /// For weights (and distances) the file gives no unit for: kg means km,
  /// lb means mi.
  final WeightUnit weightUnit;
  final bool createRoutines;
  final String? fileName;
}

/// Lets the lifter stop a long import between chunks.
class ImportCancellation {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// What an import did, for the report.
class ImportReport {
  ImportReport({required this.source, required this.parseSkips});

  final ImportSource source;

  /// Null when nothing was written.
  String? batchId;
  int workouts = 0;
  int sets = 0;

  /// Already on this phone, so left alone.
  int duplicates = 0;

  /// Workouts with nothing this app can store yet (only timed or distance
  /// sets), left out whole with their [setsInWorkoutsWithoutSets].
  int workoutsWithoutSets = 0;
  int setsInWorkoutsWithoutSets = 0;
  int exercisesCreated = 0;
  int aliasesLearned = 0;
  int routinesCreated = 0;

  /// Routines that already existed and got the matching workouts.
  int routinesLinked = 0;

  /// Timed, distance or weight-only sets of the workouts written: v5
  /// stores reps and weight, so they are kept in the workout's notes
  /// instead (not left out).
  int setsWithoutReps = 0;

  /// More than 999 reps or 2000 kg.
  int setsOutOfRange = 0;

  /// RPEs outside 1–10, dropped from their sets.
  int rpeDropped = 0;
  final ParseSkips parseSkips;
  bool cancelled = false;

  /// File rows that were left out: neither a set here nor kept in a note.
  int get skippedRows => parseSkips.total + setsOutOfRange + setsInWorkoutsWithoutSets;
}

/// Strong, Hevy and our own CSV import (`docs/plan/design/logging.md` §11).
///
/// [read] parses the file off the UI thread; [preview] checks it against
/// this phone; [run] writes it as one import batch, 100 workouts per
/// transaction; [undo] takes a batch back. Re-importing a file adds
/// nothing: each workout's `import_key` is unique per source.
class ImportService {
  ImportService(this._db, {BackgroundRunner? runInBackground})
      : _run = runInBackground ?? Isolate.run,
        _imports = ImportRepository(_db),
        _aliases = AliasRepository(_db);

  final Database _db;
  final BackgroundRunner _run;
  final ImportRepository _imports;
  final AliasRepository _aliases;
  static const _uuid = Uuid();

  /// Workouts per transaction (and per progress step).
  static const chunkSize = 100;

  /// A workout title needs this many workouts to become a routine.
  static const routineMinWorkouts = 3;

  /// Limits beyond which a set is taken for a typo and skipped.
  static const maxReps = 999;
  static const maxWeightKg = 2000.0;

  /// Default titles that say when, not what: never made into routines.
  static final _genericTitle = RegExp(
      r'^((early |late )?(morning|afternoon|evening|night|midday|lunch|noon|weekend) )?'
      r'(workout|session|training|quick workout|empty workout|freeform workout)$',
      caseSensitive: false);

  /// Reads a file's bytes ([WorkoutCsvParser], in the background). Throws
  /// [WorkoutCsvException] for a file that isn't an export.
  Future<ParsedWorkoutCsv> read(List<int> bytes) => _parseInBackground(_run, bytes);

  /// Static, so the closure sent to the isolate holds only the bytes.
  static Future<ParsedWorkoutCsv> _parseInBackground(BackgroundRunner run, List<int> bytes) =>
      run(() => WorkoutCsvParser.parseBytes(bytes));

  /// What [parsed] would add to this phone, and how its exercises match
  /// [library] (the saved aliases included).
  Future<ImportPreview> preview(ParsedWorkoutCsv parsed, List<Exercise> library) async {
    final source = parsed.source.dbName;
    final taken = await _imports.existingKeys(source, parsed.workouts.map((w) => w.key));
    final takenIds = await _imports.existingSessionIds([
      for (final w in parsed.workouts)
        if (w.workoutId != null) w.workoutId!,
    ]);
    final fresh = [
      for (final w in parsed.workouts)
        if (!taken.contains(w.key) && !takenIds.contains(w.workoutId)) w,
    ];

    final matcher = ExerciseMatcher(library,
        aliases: parsed.source == ImportSource.workoutTracker
            ? const {}
            : await _aliases.lookupFor(source));
    final byKey = <String, ({ImportedExercise first, int sets, ImportedSet? sample})>{};
    var withoutReps = 0, emptyWorkouts = 0, setsOfEmpty = 0;
    for (final w in fresh) {
      // Nothing to store (a run): left out whole.
      if (!w.exercises.any((e) => e.sets.any(_hasReps))) {
        emptyWorkouts++;
        setsOfEmpty += w.setCount;
        continue;
      }
      for (final e in w.exercises) {
        withoutReps += e.sets.where((s) => s.reps == null).length;
        // Only timed or distance sets: they go into the notes, so there is
        // nothing to match.
        if (!e.sets.any(_hasReps)) continue;
        final key = ImportPreview.keyOf(e);
        final sample = e.sets.where((s) => s.weight != null && s.reps != null).firstOrNull;
        final seen = byKey[key];
        byKey[key] = (
          first: seen?.first ?? e,
          sets: (seen?.sets ?? 0) + e.sets.length,
          sample: seen?.sample ?? sample,
        );
      }
    }
    final items = [
      for (final MapEntry(:key, :value) in byKey.entries)
        ImportItem(
          key: key,
          name: value.first.name,
          sets: value.sets,
          sample: value.sample,
          match: matcher.match(value.first.name,
              exerciseId: value.first.exerciseId,
              muscleGroup: value.first.muscleGroup,
              equipment: value.first.equipment),
        ),
    ]..sort((a, b) {
        final bySets = b.sets.compareTo(a.sets);
        return bySets != 0 ? bySets : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return ImportPreview(
      parsed: parsed,
      newWorkouts: fresh,
      duplicates: parsed.workouts.length - fresh.length,
      items: items,
      routines: await _routineSuggestions(parsed.workouts),
      setsWithoutReps: withoutReps,
      workoutsWithoutSets: emptyWorkouts,
      setsInWorkoutsWithoutSets: setsOfEmpty,
    );
  }

  /// Reps this version can store (weights are checked once the unit is
  /// known).
  static bool _hasReps(ImportedSet s) => s.reps != null && s.reps! >= 1 && s.reps! <= maxReps;

  Future<List<RoutineSuggestion>> _routineSuggestions(List<ImportedWorkout> workouts) async {
    final counts = <String, int>{};
    for (final w in workouts) {
      final title = w.name?.trim();
      if (title == null || title.isEmpty || _genericTitle.hasMatch(title)) continue;
      counts[title] = (counts[title] ?? 0) + 1;
    }
    final existing = {
      for (final r in await _db.query('routines', columns: ['id', 'name']))
        (r['name'] as String).trim().toLowerCase(): r['id'] as String,
    };
    return [
      for (final MapEntry(key: title, value: n) in counts.entries)
        if (n >= routineMinWorkouts)
          RoutineSuggestion(
              title: title, workouts: n, existingRoutineId: existing[title.toLowerCase()]),
    ]..sort((a, b) => b.workouts.compareTo(a.workouts));
  }

  /// Writes [plan] as one batch. [library] is every exercise by id, for
  /// building routines; [restFor] gives a new routine item its rest.
  /// [onProgress] hears (workouts done, workouts to do) after each chunk,
  /// and the next chunk waits for what it returns; [cancellation] stops the
  /// import after the current chunk, keeping what was written (Undo
  /// removes it).
  Future<ImportReport> run(
    ImportPlan plan, {
    Map<String, Exercise> library = const {},
    int Function(Exercise? exercise)? restFor,
    FutureOr<void> Function(int done, int total)? onProgress,
    ImportCancellation? cancellation,
  }) async {
    final preview = plan.preview;
    final source = preview.source;
    final report = ImportReport(source: source, parseSkips: preview.parsed.skipped)
      ..duplicates = preview.duplicates;
    final todo = preview.newWorkouts;
    if (todo.isEmpty) return report;

    final batch = ImportBatch(
      id: _uuid.v4(),
      source: source.dbName,
      importedAt: clock.now(),
      fileName: plan.fileName,
    );
    await _imports.insertBatch(batch);
    report.batchId = batch.id;

    // Exercises first: custom ones for the names nothing matched, then the
    // names as aliases, so the next file from this app matches by itself.
    // A name whose sets can't be stored (only timed ones) creates nothing.
    final needed = {
      for (final w in todo)
        for (final e in w.exercises)
          if (e.sets.any((s) => _storable(s, plan.weightUnit))) ImportPreview.keyOf(e),
    };
    final exerciseIds = <String, String>{};
    final created = <Exercise>[];
    final existingIds = {for (final r in await _db.query('exercises', columns: ['id'])) r['id']};
    for (final item in preview.items) {
      final choice = plan.choices[item.key] ?? item.proposed;
      if (!needed.contains(item.key) && choice is CreateExercise) continue;
      switch (choice) {
        case UseExercise(:final exerciseId) when existingIds.contains(exerciseId):
          exerciseIds[item.key] = exerciseId;
        case UseExercise():
        case CreateExercise():
          final spec = choice is CreateExercise ? choice.spec : item.match.suggestion;
          // Our own export's custom exercise keeps its id across phones.
          final keepId = spec.id != null &&
              !existingIds.contains(spec.id) &&
              !spec.id!.startsWith('seed-') &&
              !spec.id!.startsWith('fedb-');
          final e = Exercise(
            id: keepId ? spec.id! : _uuid.v4(),
            name: spec.name.trim().isEmpty ? item.name : spec.name.trim(),
            muscleGroup:
                MuscleGroups.all.contains(spec.muscleGroup) ? spec.muscleGroup : MuscleGroups.chest,
            equipmentType: EquipmentTypes.all.contains(spec.equipment) ? spec.equipment : 'Other',
            isCustom: true,
          );
          existingIds.add(e.id);
          created.add(e);
          exerciseIds[item.key] = e.id;
      }
    }
    // A name that matches by itself (the same name, or an alias already
    // saved) needs no alias; every other choice is remembered.
    bool remembered(ImportItem item) =>
        const {MatchReason.exact, MatchReason.alias, MatchReason.id}.contains(item.match.reason) &&
        item.match.exercise?.id == exerciseIds[item.key];
    final aliases = [
      if (source != ImportSource.workoutTracker)
        for (final item in preview.items)
          if (exerciseIds[item.key] != null && !remembered(item))
            ExerciseAlias(
                source: source.dbName, externalName: item.name, exerciseId: exerciseIds[item.key]!),
    ];
    final learned = await _db.transaction((txn) async {
      final b = txn.batch();
      for (final e in created) {
        b.insert('exercises', e.toMap());
      }
      await b.commit(noResult: true);
      final repo = AliasRepository(txn);
      // What each name meant before, so Undo can put it back.
      final before = await repo.find(aliases);
      await repo.saveAll(aliases);
      return [
        for (final a in aliases)
          LearnedAlias(
            source: a.source,
            externalName: a.externalName,
            exerciseId: a.exerciseId,
            previousExerciseId: before[a.externalName.toLowerCase()],
          ),
      ];
    });
    report
      ..exercisesCreated = created.length
      ..aliasesLearned = aliases.length;
    var recorded = batch.copyWith(
        createdExerciseIds: [for (final e in created) e.id], learnedAliases: learned);
    await _imports.updateBatch(recorded);

    // Then the workouts, a chunk per transaction.
    final written = <ImportedWorkout>[];
    for (var i = 0; i < todo.length; i += chunkSize) {
      if (cancellation?.isCancelled ?? false) {
        report.cancelled = true;
        break;
      }
      final chunk = todo.sublist(i, i + chunkSize > todo.length ? todo.length : i + chunkSize);
      final rows = <ImportedSessionRows>[];
      final byId = <String, ImportedWorkout>{};
      for (final w in chunk) {
        final built = _build(w, plan, batch.id, exerciseIds, report);
        if (built == null) continue;
        rows.add(built);
        byId[built.session.id] = w;
      }
      final inserted = await _imports.insertWorkouts(rows);
      report
        ..workouts += inserted.length
        ..sets += inserted.fold(0, (n, r) => n + r.sets.length)
        ..duplicates += rows.length - inserted.length;
      written.addAll([for (final r in inserted) byId[r.session.id]!]);
      await onProgress?.call(i + chunk.length, todo.length);
    }

    if (plan.createRoutines && !report.cancelled && written.isNotEmpty) {
      final routineIds = await _createRoutines(
          preview.routines, written, batch.id, exerciseIds, plan, library, created, restFor, report);
      recorded = recorded.copyWith(createdRoutineIds: routineIds);
      await _imports.updateBatch(recorded);
    }

    // Nothing written (every workout was already here, or had only timed
    // sets): take back what was made for it, and keep no batch.
    if (report.workouts == 0) {
      await _imports.undo(batch.id);
      report
        ..batchId = null
        ..exercisesCreated = 0;
    }
    return report;
  }

  /// Whether [s] can be stored in v5: it has reps, within the limits.
  static bool _storable(ImportedSet s, WeightUnit fallback) =>
      _hasReps(s) &&
      (s.weight == null || (s.weightUnit ?? fallback).toKg(s.weight!) <= maxWeightKg);

  /// [w] as rows, or null when none of its sets can be stored. Sets
  /// without reps go into the notes; impossible ones are skipped.
  ImportedSessionRows? _build(ImportedWorkout w, ImportPlan plan, String batchId,
      Map<String, String> exerciseIds, ImportReport report) {
    final source = plan.preview.source;
    final sessionId = w.workoutId ?? _uuid.v4();
    final groups = <String, int>{};
    final sets = <SetEntry>[];
    final noReps = <String>[];
    // Counted into the report only if the workout is written.
    var withoutReps = 0, outOfRange = 0, rpeDropped = 0;
    for (final e in w.exercises) {
      // Only missing when none of its sets can be stored.
      final exerciseId = exerciseIds[ImportPreview.keyOf(e)];
      final group = e.supersetKey == null ? null : groups.putIfAbsent(e.supersetKey!, () => groups.length);
      final described = <String>[];
      var number = 0;
      Side? lastSide;
      for (final s in e.sets) {
        if (s.reps == null) {
          withoutReps++;
          described.add(_describe(s, plan.weightUnit));
          continue;
        }
        if (exerciseId == null || !_storable(s, plan.weightUnit)) {
          outOfRange++;
          continue;
        }
        final kg = s.weight == null ? 0.0 : (s.weightUnit ?? plan.weightUnit).toKg(s.weight!);
        var rpe = s.rpe;
        if (rpe != null && (rpe < 1 || rpe > 10)) {
          rpeDropped++;
          rpe = null;
        }
        // The two sides of a single-side set share its number.
        final int setNumber;
        if (s.setNumber != null) {
          setNumber = s.setNumber!;
          number = setNumber;
        } else if (s.side == Side.right && lastSide == Side.left) {
          setNumber = number;
        } else {
          setNumber = ++number;
        }
        lastSide = s.side;
        sets.add(SetEntry(
          id: _uuid.v4(),
          sessionId: sessionId,
          exerciseId: exerciseId,
          actualReps: s.reps!,
          actualWeight: kg,
          setNumber: setNumber,
          rpe: rpe,
          side: s.side,
          setType: s.type,
          effort: rpe == null ? s.effort : null,
          loggedAt: s.loggedAt ?? w.startedAt,
          occurrence: e.occurrence,
          supersetGroup: group,
        ));
      }
      if (described.isNotEmpty) noReps.add('${e.name}: ${described.join(' · ')}');
    }
    if (sets.isEmpty) {
      // Nothing is written for it, its notes included.
      report
        ..workoutsWithoutSets += 1
        ..setsInWorkoutsWithoutSets += w.setCount;
      return null;
    }
    report
      ..setsWithoutReps += withoutReps
      ..setsOutOfRange += outOfRange
      ..rpeDropped += rpeDropped;

    final notes = [
      ?w.notes,
      [
        for (final e in w.exercises)
          if (e.notes != null) '${e.name}: ${e.notes}',
      ].join('\n'),
      if (noReps.isNotEmpty) 'Sets without reps, kept as a note:\n${noReps.join('\n')}',
    ].where((s) => s.trim().isNotEmpty).join('\n\n');
    // An end before the start (a clock change mid-workout) is ignored.
    final ended = w.endedAt == null || w.endedAt!.isBefore(w.startedAt) ? null : w.endedAt;
    final duration = (w.durationSeconds ??
            (ended == null ? 0 : ended.difference(w.startedAt).inSeconds))
        .clamp(0, 7 * 24 * 3600);
    final finishedAt = ended ?? w.startedAt.add(Duration(seconds: duration));
    return ImportedSessionRows(
      WorkoutSession(
        id: sessionId,
        date: w.startedAt,
        durationSeconds: duration,
        finishedAt: finishedAt,
        lastActiveAt: finishedAt,
        name: w.name,
        notes: notes.isEmpty ? null : notes,
        importSource: source.dbName,
        importKey: w.key,
        importBatch: batchId,
      ),
      sets,
    );
  }

  /// "60 s", "5 km, 30:00", "20 kg": a set without reps, for the notes.
  static String _describe(ImportedSet s, WeightUnit fallback) {
    final weightUnit = s.weightUnit ?? fallback;
    final distanceUnit =
        s.distanceUnit ?? (fallback == WeightUnit.kg ? DistanceUnit.km : DistanceUnit.mi);
    final seconds = s.durationSeconds;
    return [
      if (s.weight != null) '${formatNumber(s.weight!)} ${weightUnit.label}',
      if (s.distance != null) '${formatNumber(s.distance!)} ${distanceUnit.name}',
      if (seconds != null) seconds < 60 ? '$seconds s' : formatDuration(seconds),
    ].join(', ');
  }

  /// Makes a routine of each suggested title from its latest imported
  /// workout (or files the workouts under a routine of that name), and
  /// returns the new routines' ids.
  Future<List<String>> _createRoutines(
    List<RoutineSuggestion> suggestions,
    List<ImportedWorkout> written,
    String batchId,
    Map<String, String> exerciseIds,
    ImportPlan plan,
    Map<String, Exercise> library,
    List<Exercise> created,
    int Function(Exercise? exercise)? restFor,
    ImportReport report,
  ) async {
    final exercises = {...library, for (final e in created) e.id: e};
    final routines = RoutineRepository(_db);
    final ids = <String>[];
    // The most frequent last, so it ends up first in the list.
    for (final s in suggestions.reversed) {
      final latest = written.where((w) => w.name?.trim() == s.title).lastOrNull;
      if (latest == null) continue;
      var routineId = s.existingRoutineId;
      if (routineId == null) {
        final id = _uuid.v4();
        final items = _routineItems(latest, id, exerciseIds, exercises, restFor, plan.weightUnit);
        if (items.isEmpty) continue;
        await routines.save(Routine(id: id, name: s.title, createdAt: clock.now()), items);
        ids.add(id);
        report.routinesCreated++;
        routineId = id;
      } else {
        report.routinesLinked++;
      }
      await _imports.linkRoutine(batchId, latest.name!, routineId);
    }
    return ids;
  }

  /// A routine's items from a workout: its exercises in order, each with
  /// the working sets it had and their most frequent weight × reps (the
  /// heavier on a tie), and its warm-up count.
  static List<RoutineExercise> _routineItems(
    ImportedWorkout w,
    String routineId,
    Map<String, String> exerciseIds,
    Map<String, Exercise> exercises,
    int Function(Exercise? exercise)? restFor,
    WeightUnit fallback,
  ) {
    final items = <RoutineExercise>[];
    final groupOf = <int, int?>{};
    final groups = <String, int>{};
    for (final e in w.exercises) {
      final exerciseId = exerciseIds[ImportPreview.keyOf(e)];
      if (exerciseId == null) continue;
      final usable = [for (final s in e.sets) if (_storable(s, fallback)) s];
      final working = [
        for (final s in usable)
          if (s.type.countsTowardTarget && s.side != Side.right) s,
      ];
      if (working.isEmpty) continue;
      final counts = <(double, int), int>{};
      for (final s in working) {
        final kg = s.weight == null ? 0.0 : (s.weightUnit ?? fallback).toKg(s.weight!);
        final k = (kg, s.reps!);
        counts[k] = (counts[k] ?? 0) + 1;
      }
      final target = (counts.entries.toList()
            ..sort((a, b) {
              final byCount = b.value.compareTo(a.value);
              return byCount != 0 ? byCount : b.key.$1.compareTo(a.key.$1);
            }))
          .first
          .key;
      final exercise = exercises[exerciseId];
      final warmups = usable.where((s) => s.type == SetType.warmup && s.side != Side.right).length;
      final order = items.length;
      if (e.supersetKey != null) groupOf[order] = groups.putIfAbsent(e.supersetKey!, () => groups.length);
      items.add(RoutineExercise(
        id: _uuid.v4(),
        routineId: routineId,
        exerciseId: exerciseId,
        targetSets: working.length,
        targetReps: target.$2,
        targetWeight: target.$1,
        orderInRoutine: order,
        restSeconds: (restFor?.call(exercise) ?? RoutineExercise.defaultRestSeconds).clamp(0, 900),
        warmupSets: warmups.clamp(0, 10),
      ));
    }
    // A superset needs 2 or more members next to each other; groups are
    // renumbered 0, 1, 2… in routine order.
    final renumbered = <int, int>{};
    return [
      for (var i = 0; i < items.length; i++)
        if (groupOf[i] case final g?
            when (i > 0 && groupOf[i - 1] == g) || (i + 1 < items.length && groupOf[i + 1] == g))
          items[i].copyWith(supersetGroup: () => renumbered.putIfAbsent(g, () => renumbered.length))
        else
          items[i],
    ];
  }

  Future<ImportUndoResult> undo(String batchId) => _imports.undo(batchId);

  Future<List<ImportBatchSummary>> batches() => _imports.summaries();
}
