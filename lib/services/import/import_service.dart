import 'dart:async';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../config/timed_sets.dart';
import '../../db/repositories/alias_repository.dart';
import '../../db/repositories/import_repository.dart';
import '../../db/repositories/routine_repository.dart';
import '../../models/exercise.dart';
import '../cloud/sync_schema.dart';
import '../../models/exercise_tracking.dart';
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

  /// Sets of it in the workouts still to import, and to add to workouts
  /// already here ([ImportPreview.updates]).
  final int sets;

  /// Its suggestion carries the tracking the file's sets show (a hold's
  /// times, a run's distances), for an exercise created for it.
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

/// A workout of the file imported before (found by its `import_key`) that
/// the file has more for than this phone kept: the timed and distance sets
/// a v5 import could only write into the workout's notes, and the time or
/// distance it left off sets it stored.
class ImportUpdate {
  ImportUpdate({
    required this.workout,
    required this.sessionId,
    required this.unit,
    this.keptNote,
    this.keptNoteAfter,
    this.added = const [],
    this.fills = const [],
  });

  final ImportedWorkout workout;
  final String sessionId;

  /// The unit the earlier import read the file's unitless weights (and
  /// distances) in, as its note shows.
  final WeightUnit unit;

  /// The paragraph of the workout's notes the earlier import wrote [added]
  /// into, and what replaces it: the sets still kept there (weight only),
  /// or null.
  final String? keptNote;
  final String? keptNoteAfter;

  /// The sets to add, per card of [workout].
  final List<(ImportedExercise, List<ImportedSet>)> added;

  /// Stored sets that gain a time or distance.
  final List<ImportedSetFill> fills;

  int get addedSets => added.fold(0, (n, e) => n + e.$2.length);

  /// Every set it adds or completes.
  int get sets => addedSets + fills.length;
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
    this.updates = const [],
    this.setsKeptInNotes = 0,
    this.workoutsWithoutSets = 0,
    this.setsInWorkoutsWithoutSets = 0,
  });

  final ParsedWorkoutCsv parsed;

  /// Workouts not on this phone yet, oldest first.
  final List<ImportedWorkout> newWorkouts;

  /// Workouts already imported (or, for our own export, already here).
  final int duplicates;

  /// Of the [duplicates], those the file has sets for that this phone
  /// lacks (an import from before v6 kept timed and distance sets in the
  /// notes): running the import adds them, once. Always empty while
  /// [TimedSets] is off.
  final List<ImportUpdate> updates;

  /// One per exercise with a set to import (in [newWorkouts] or [updates]),
  /// most sets first.
  final List<ImportItem> items;

  /// Sets in the [newWorkouts] that will be imported that a set row can't
  /// hold, so they are written into their workout's notes: those without
  /// reps while [TimedSets] is off (holds, runs, weights on their own), else
  /// those with only a weight.
  final int setsKeptInNotes;

  /// [newWorkouts] with no set a set row can hold (only timed or distance
  /// sets while [TimedSets] is off, else only weights). They are left out
  /// whole, so their [setsInWorkoutsWithoutSets] are kept nowhere.
  final int workoutsWithoutSets;
  final int setsInWorkoutsWithoutSets;

  /// The [newWorkouts] that will be written.
  int get importable => newWorkouts.length - workoutsWithoutSets;

  /// Sets [updates] add to workouts already here, or complete.
  int get updateSets => updates.fold(0, (n, u) => n + u.sets);

  /// Whether running the import changes anything.
  bool get hasWork => importable > 0 || updates.isNotEmpty;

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

  /// Workouts with nothing a set row can hold ([ImportPreview.workoutsWithoutSets]),
  /// left out whole with their [setsInWorkoutsWithoutSets].
  int workoutsWithoutSets = 0;
  int setsInWorkoutsWithoutSets = 0;
  int exercisesCreated = 0;
  int aliasesLearned = 0;
  int routinesCreated = 0;

  /// Routines that already existed and got the matching workouts.
  int routinesLinked = 0;

  /// Sets of the workouts written that a set row can't hold
  /// ([ImportPreview.setsKeptInNotes]), kept in the workout's notes instead
  /// (not left out).
  int setsKeptInNotes = 0;

  /// Workouts already here that got sets the file had and they lacked
  /// ([ImportPreview.updates]): [setsAdded] new ones, and [setsFilled] that
  /// gained a time or distance.
  int workoutsUpdated = 0;
  int setsAdded = 0;
  int setsFilled = 0;

  /// More than 999 reps, 2000 kg, a day or 1,000 km.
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
/// transaction; [undo] takes a batch back. Re-importing a file adds no
/// workout twice: each workout's `import_key` is unique per source.
///
/// Sets are stored as the file has them: reps and weight, with the time or
/// distance a set with reps has. While [TimedSets] is off (until the
/// tracking UI lands), a set without reps (a hold, a run, a weight on its
/// own) goes into its workout's notes, exactly as v5 wrote it. With it on,
/// a hold is stored by its time (`duration_seconds`, reps 0) and a cardio
/// set by its distance (`distance_m`) and time; only a set with nothing but
/// a weight goes into the notes; and a workout imported while it was off,
/// whose timed and distance sets went into its notes, gets those sets the
/// next time the file is imported, once ([ImportPreview.updates]).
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
  static const maxDurationSeconds = ExerciseTracking.maxDurationSeconds;
  static const maxDistanceM = ExerciseTracking.maxDistanceM;

  /// The heading of the notes paragraph for sets a set row can't hold.
  static const keptNoteTitle = 'Sets without reps, time or distance, kept as a note:';

  /// The heading v5 wrote for every set without reps, timed and distance
  /// ones included ([v5KeptNote]).
  static const v5KeptNoteTitle = 'Sets without reps, kept as a note:';

  /// Default titles that say when, not what: never made into routines.
  static final _genericTitle = RegExp(
      r'^((early |late )?(morning|afternoon|evening|night|midday|lunch|noon|weekend) )?'
      r'(workout|session|training|quick workout|empty workout|freeform workout)$',
      caseSensitive: false);

  /// Reads a file's bytes ([WorkoutCsvParser], in the background). Throws
  /// [WorkoutCsvException] for a file that isn't an export.
  Future<ParsedWorkoutCsv> read(List<int> bytes) => _parseInBackground(_run, bytes);

  /// The names the lifter matched by hand for [source], another source's
  /// filling in ([AliasRepository.lookupFor]): what a shared or pasted
  /// routine matches with (F70), as [preview] does for a file.
  Future<Map<String, String>> aliasesFor(String source) => _aliases.lookupFor(source);

  /// Remembers [exerciseIds] (each name as [source] gave it → the exercise
  /// the lifter chose), replacing what a name meant before, so the next
  /// one matches by itself (F70: a shared routine's picks).
  Future<void> rememberAliases(String source, Map<String, String> exerciseIds) => _aliases.saveAll([
        for (final MapEntry(key: name, value: id) in exerciseIds.entries)
          ExerciseAlias(source: source, externalName: name, exerciseId: id),
      ]);

  /// Static, so the closure sent to the isolate holds only the bytes.
  static Future<ParsedWorkoutCsv> _parseInBackground(BackgroundRunner run, List<int> bytes) =>
      run(() => WorkoutCsvParser.parseBytes(bytes));

  /// What [parsed] would add to this phone, and how its exercises match
  /// [library] (the saved aliases included).
  Future<ImportPreview> preview(ParsedWorkoutCsv parsed, List<Exercise> library) async {
    final source = parsed.source.dbName;
    final imported = await _imports.importedSessions(source, parsed.workouts.map((w) => w.key));
    final takenIds = await _imports.existingSessionIds([
      for (final w in parsed.workouts)
        if (w.workoutId != null) w.workoutId!,
    ]);
    final fresh = [
      for (final w in parsed.workouts)
        if (!imported.containsKey(w.key) && !takenIds.contains(w.workoutId)) w,
    ];

    final matcher = ExerciseMatcher(library,
        aliases: parsed.source == ImportSource.workoutTracker
            ? const {}
            : await _aliases.lookupFor(source));
    final byKey = <String, _ItemSets>{};
    void collect(ImportedExercise e, Iterable<ImportedSet> sets, {required int count}) {
      final seen = byKey.putIfAbsent(ImportPreview.keyOf(e), () => _ItemSets(e));
      seen.count += count;
      for (final s in sets) {
        seen.sample ??= s.weight != null && s.reps != null ? s : null;
        seen.reps |= s.reps != null;
        seen.time |= s.durationSeconds != null;
        seen.distance |= s.distance != null;
      }
    }

    var keptInNotes = 0, emptyWorkouts = 0, setsOfEmpty = 0;
    for (final w in fresh) {
      // Nothing a set row can hold: left out whole.
      if (!w.exercises.any((e) => e.sets.any(_hasMetric))) {
        emptyWorkouts++;
        setsOfEmpty += w.setCount;
        continue;
      }
      for (final e in w.exercises) {
        keptInNotes += e.sets.where(_keptInNotes).length;
        // Only sets for the notes: there is nothing to match.
        if (!e.sets.any(_hasMetric)) continue;
        collect(e, e.sets, count: e.sets.length);
      }
    }

    // Workouts imported before that the file has more for: only once a set
    // row can hold what their notes kept.
    final updates = <ImportUpdate>[];
    for (final w in TimedSets.enabled ? parsed.workouts : const <ImportedWorkout>[]) {
      final existing = imported[w.key];
      if (existing == null) continue;
      final update = await _updateFor(w, existing, matcher);
      if (update == null) continue;
      updates.add(update);
      for (final (e, sets) in update.added) {
        collect(e, sets, count: sets.length);
      }
    }

    ImportItem item(String key, _ItemSets value) {
      final first = value.first;
      final match = matcher.match(first.name,
          exerciseId: first.exerciseId, muscleGroup: first.muscleGroup, equipment: first.equipment);
      return ImportItem(
        key: key,
        name: first.name,
        sets: value.count,
        sample: value.sample,
        match: match.withSuggestion(
            match.suggestion.copyWith(tracking: value.tracking(assisted: match.isAssisted))),
      );
    }

    final items = [
      for (final MapEntry(:key, :value) in byKey.entries) item(key, value),
    ]..sort((a, b) {
        final bySets = b.sets.compareTo(a.sets);
        return bySets != 0 ? bySets : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return ImportPreview(
      parsed: parsed,
      newWorkouts: fresh,
      duplicates: parsed.workouts.length - fresh.length,
      updates: updates,
      items: items,
      routines: await _routineSuggestions(parsed.workouts),
      setsKeptInNotes: keptInNotes,
      workoutsWithoutSets: emptyWorkouts,
      setsInWorkoutsWithoutSets: setsOfEmpty,
    );
  }

  /// Reps, a time or a distance a set row can hold (weights and distances
  /// are checked once the unit is known, [_storable]). Reps only while
  /// [TimedSets] is off.
  static bool _hasMetric(ImportedSet s) =>
      (TimedSets.enabled ? s.isMeasured : s.reps != null) &&
      (s.reps == null || s.reps! <= maxReps) &&
      (s.durationSeconds == null || s.durationSeconds! <= maxDurationSeconds);

  /// A set that goes into its workout's notes rather than a set row: one
  /// with only a weight, or (while [TimedSets] is off) any without reps.
  static bool _keptInNotes(ImportedSet s) => TimedSets.enabled ? !s.isMeasured : s.reps == null;

  /// What [w], imported before as [existing], gets from the file now; null
  /// when nothing:
  /// - the sets a v5 import kept in its notes (no reps: a hold, a run),
  ///   found by the exact paragraph it wrote ([v5KeptNote]), in whichever
  ///   unit it read the file; a lifter who has edited that paragraph keeps
  ///   it, and no set is added twice, since adding them takes it out;
  /// - the time or distance of a set with reps it stored without them, on
  ///   the same exercise (one the file's name matches without asking), card,
  ///   number, side, type, reps and weight.
  Future<ImportUpdate?> _updateFor(
      ImportedWorkout w, ImportedSessionInfo existing, ExerciseMatcher matcher) async {
    WeightUnit? unit;
    String? note;
    final notes = existing.notes;
    if (notes != null) {
      for (final u in WeightUnit.values) {
        final p = v5KeptNote(w, u);
        if (p != null && ImportRepository.paragraphAt(notes, p) >= 0) {
          (unit, note) = (u, p);
          break;
        }
      }
    }
    final added = <(ImportedExercise, List<ImportedSet>)>[];
    if (unit != null) {
      for (final e in w.exercises) {
        final sets = [
          for (final s in e.sets)
            if (s.reps == null && s.isMeasured && _storable(s, unit)) s,
        ];
        if (sets.isNotEmpty) added.add((e, sets));
      }
    }

    final fills = <ImportedSetFill>[];
    final timedReps = [
      for (final e in w.exercises)
        if (e.sets.any((s) => s.reps != null && (s.durationSeconds != null || s.distance != null))) e,
    ];
    if (timedReps.isNotEmpty) {
      final rows = await _imports.setsOf(existing.id);
      // Without a note to tell, unitless weights may have been either.
      final units = unit == null ? WeightUnit.values : [unit];
      final read = units.first;
      final used = <String>{};
      for (final e in timedReps) {
        final match = matcher.match(e.name,
            exerciseId: e.exerciseId, muscleGroup: e.muscleGroup, equipment: e.equipment);
        final exerciseId = match.status == MatchStatus.matched ? match.exercise?.id : null;
        if (exerciseId == null) continue;
        // v5's numbering: only the sets it stored (with reps, in range).
        final numbering = _Numbering();
        for (final s in e.sets) {
          if (s.reps == null || !_storable(s, read)) continue;
          final number = numbering.next(s);
          for (final u in units) {
            final meters = _meters(s, u);
            final kg = _kg(s, u);
            final row = rows.where((r) =>
                !used.contains(r.id) &&
                r.exerciseId == exerciseId &&
                r.occurrence == e.occurrence &&
                r.setNumber == number &&
                r.side == s.side &&
                r.setType == s.type &&
                r.actualReps == s.reps &&
                (r.actualWeight - kg).abs() < 1e-6 &&
                ((s.durationSeconds != null && r.durationSeconds == null) ||
                    (meters != null && r.distanceM == null))).firstOrNull;
            if (row == null) continue;
            used.add(row.id);
            fills.add((setId: row.id, durationSeconds: s.durationSeconds, distanceM: meters));
            break;
          }
        }
      }
    }
    if (added.isEmpty && fills.isEmpty) return null;
    return ImportUpdate(
      workout: w,
      sessionId: existing.id,
      unit: unit ?? WeightUnit.kg,
      keptNote: added.isEmpty ? null : note,
      keptNoteAfter: added.isEmpty ? null : _keptNote(w, unit!),
      added: added,
      fills: fills,
    );
  }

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
    if (todo.isEmpty && preview.updates.isEmpty) return report;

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
    // A name whose sets can't be stored (they all go into the notes)
    // creates nothing.
    final needed = {
      for (final w in todo)
        for (final e in w.exercises)
          if (e.sets.any((s) => _storable(s, plan.weightUnit))) ImportPreview.keyOf(e),
      for (final u in preview.updates)
        for (final (e, _) in u.added) ImportPreview.keyOf(e),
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
              !SyncSchema.isLibraryExerciseId(spec.id!);
          final e = Exercise(
            id: keepId ? spec.id! : _uuid.v4(),
            name: spec.name.trim().isEmpty ? item.name : spec.name.trim(),
            muscleGroup:
                MuscleGroups.all.contains(spec.muscleGroup) ? spec.muscleGroup : MuscleGroups.chest,
            equipmentType: EquipmentTypes.all.contains(spec.equipment) ? spec.equipment : 'Other',
            isCustom: true,
            tracking: spec.tracking,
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

    // Then the workouts already here: the sets the file has that they lack.
    if (!report.cancelled && preview.updates.isNotEmpty) {
      final counts = await _imports.updateWorkouts([
        for (final u in preview.updates) ?_updateRows(u, exerciseIds, report),
      ]);
      report
        ..workoutsUpdated = counts.workouts
        ..setsAdded = counts.added
        ..setsFilled = counts.filled;
      // So this run's Undo takes those changes back too.
      if (!counts.log.isEmpty) {
        recorded = recorded.copyWith(updateLog: counts.log);
        await _imports.updateBatch(recorded);
      }
    }

    if (plan.createRoutines && !report.cancelled && written.isNotEmpty) {
      final routineIds = await _createRoutines(
          preview.routines, written, batch.id, exerciseIds, plan, library, created, restFor, report);
      recorded = recorded.copyWith(createdRoutineIds: routineIds);
      await _imports.updateBatch(recorded);
    }

    // Nothing written: take back what was made for it, and keep no batch.
    // A run that only added sets to workouts imported before keeps its
    // batch, with what it changed (its update log), so its own Undo takes
    // them back, and the exercises it created for them with them.
    final updated = report.setsAdded + report.setsFilled > 0;
    if (report.workouts == 0 && !updated) {
      await _imports.undo(batch.id);
      report
        ..exercisesCreated = 0
        ..batchId = null;
    }
    return report;
  }

  /// [s]'s weight in kg; unitless weights are [fallback].
  static double _kg(ImportedSet s, WeightUnit fallback) =>
      s.weight == null ? 0.0 : (s.weightUnit ?? fallback).toKg(s.weight!);

  /// [s]'s distance in meters; a unitless one is in km for a kg file and
  /// miles for a lb one.
  static double? _meters(ImportedSet s, WeightUnit fallback) => s.distance == null
      ? null
      : (s.distanceUnit ?? _distanceUnit(fallback)).toMeters(s.distance!);

  static DistanceUnit _distanceUnit(WeightUnit unit) =>
      unit == WeightUnit.kg ? DistanceUnit.km : DistanceUnit.mi;

  /// Whether a set row can hold [s]: reps, a time or a distance, and every
  /// value within the limits.
  static bool _storable(ImportedSet s, WeightUnit fallback) {
    if (!_hasMetric(s)) return false;
    final meters = _meters(s, fallback);
    if (meters != null && meters > maxDistanceM) return false;
    return _kg(s, fallback) <= maxWeightKg;
  }

  /// [s] as a row of [sessionId]. An RPE outside 1–10 is left out
  /// ([onRpeDropped]).
  static SetEntry _entry(ImportedSet s,
      {required String sessionId,
      required String exerciseId,
      required int setNumber,
      required WeightUnit unit,
      required DateTime startedAt,
      required int occurrence,
      required int? group,
      required void Function() onRpeDropped}) {
    var rpe = s.rpe;
    if (rpe != null && (rpe < 1 || rpe > 10)) {
      onRpeDropped();
      rpe = null;
    }
    return SetEntry(
      id: _uuid.v4(),
      sessionId: sessionId,
      exerciseId: exerciseId,
      actualReps: s.reps ?? 0,
      actualWeight: _kg(s, unit),
      durationSeconds: s.durationSeconds,
      distanceM: _meters(s, unit),
      setNumber: setNumber,
      rpe: rpe,
      side: s.side,
      setType: s.type,
      effort: rpe == null ? s.effort : null,
      loggedAt: s.loggedAt ?? startedAt,
      occurrence: occurrence,
      supersetGroup: group,
    );
  }

  /// Each card's superset group in [w]: the file's keys numbered 0, 1, 2…
  /// in card order (as v5 numbered them).
  static List<int?> _groups(ImportedWorkout w) {
    final groups = <String, int>{};
    return [
      for (final e in w.exercises)
        e.supersetKey == null ? null : groups.putIfAbsent(e.supersetKey!, () => groups.length),
    ];
  }

  /// [u]'s rows: its added sets numbered 1, 2… in each card (the repository
  /// puts them after the card's sets already there), as stored values.
  /// Null when there is nothing to write.
  ImportedSessionUpdate? _updateRows(
      ImportUpdate u, Map<String, String> exerciseIds, ImportReport report) {
    final w = u.workout;
    final groups = _groups(w);
    final sets = <SetEntry>[];
    for (final (e, added) in u.added) {
      final exerciseId = exerciseIds[ImportPreview.keyOf(e)];
      if (exerciseId == null) continue;
      final numbering = _Numbering(fileNumbers: false);
      for (final s in added) {
        sets.add(_entry(s,
            sessionId: u.sessionId,
            exerciseId: exerciseId,
            setNumber: numbering.next(s),
            unit: u.unit,
            startedAt: w.startedAt,
            occurrence: e.occurrence,
            group: groups[w.exercises.indexOf(e)],
            onRpeDropped: () => report.rpeDropped++));
      }
    }
    if (sets.isEmpty && u.fills.isEmpty) return null;
    return ImportedSessionUpdate(
      sessionId: u.sessionId,
      keptNote: u.keptNote,
      keptNoteAfter: u.keptNoteAfter,
      sets: sets,
      fills: u.fills,
    );
  }

  /// [w] as rows, or null when none of its sets can be stored. Sets with
  /// only a weight go into the notes; impossible ones are skipped.
  ImportedSessionRows? _build(ImportedWorkout w, ImportPlan plan, String batchId,
      Map<String, String> exerciseIds, ImportReport report) {
    final source = plan.preview.source;
    final sessionId = w.workoutId ?? _uuid.v4();
    final groups = _groups(w);
    final sets = <SetEntry>[];
    // Counted into the report only if the workout is written.
    var keptInNotes = 0, outOfRange = 0, rpeDropped = 0;
    for (final (i, e) in w.exercises.indexed) {
      // Only missing when none of its sets can be stored.
      final exerciseId = exerciseIds[ImportPreview.keyOf(e)];
      final numbering = _Numbering();
      for (final s in e.sets) {
        if (_keptInNotes(s)) {
          keptInNotes++;
          continue;
        }
        if (exerciseId == null || !_storable(s, plan.weightUnit)) {
          outOfRange++;
          continue;
        }
        sets.add(_entry(s,
            sessionId: sessionId,
            exerciseId: exerciseId,
            setNumber: numbering.next(s),
            unit: plan.weightUnit,
            startedAt: w.startedAt,
            occurrence: e.occurrence,
            group: groups[i],
            onRpeDropped: () => rpeDropped++));
      }
    }
    if (sets.isEmpty) {
      // Nothing is written for it, its notes included.
      report
        ..workoutsWithoutSets += 1
        ..setsInWorkoutsWithoutSets += w.setCount;
      return null;
    }
    report
      ..setsKeptInNotes += keptInNotes
      ..setsOutOfRange += outOfRange
      ..rpeDropped += rpeDropped;

    final notes = [
      ?w.notes,
      [
        for (final e in w.exercises)
          if (e.notes != null) '${e.name}: ${e.notes}',
      ].join('\n'),
      ?_keptNote(w, plan.weightUnit),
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

  /// The paragraph of [w]'s notes for the sets a set row can't hold (only a
  /// weight), with unitless weights in [unit]; null when there are none.
  /// While [TimedSets] is off, v5's paragraph for every set without reps
  /// ([v5KeptNote]), word for word, so a re-import once it is on finds it.
  static String? _keptNote(ImportedWorkout w, WeightUnit unit) {
    if (!TimedSets.enabled) return v5KeptNote(w, unit);
    final lines = [
      for (final e in w.exercises)
        if ([for (final s in e.sets) if (!s.isMeasured) _describe(s, unit)] case final d
            when d.isNotEmpty)
          '${e.name}: ${d.join(' · ')}',
    ];
    return lines.isEmpty ? null : '$keptNoteTitle\n${lines.join('\n')}';
  }

  /// The paragraph a v5 import (or this one while [TimedSets] is off) wrote
  /// into [w]'s notes for every set without reps (a hold, a run, a weight on
  /// its own), with unitless weights and distances read as [unit]; null when
  /// it wrote none. A re-import finds the sets v5 couldn't store by it
  /// ([ImportPreview.updates]), so it must stay exactly as v5 wrote it.
  @visibleForTesting
  static String? v5KeptNote(ImportedWorkout w, WeightUnit unit) {
    final lines = [
      for (final e in w.exercises)
        if ([for (final s in e.sets) if (s.reps == null) _describe(s, unit)] case final d
            when d.isNotEmpty)
          '${e.name}: ${d.join(' · ')}',
    ];
    return lines.isEmpty ? null : '$v5KeptNoteTitle\n${lines.join('\n')}';
  }

  /// "60 s", "5 km, 30:00", "20 kg": a set for the notes. v5 wrote its
  /// notes with it ([v5KeptNote]): don't change the format.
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
      // Reps when any working set has them; otherwise a hold's time or a
      // run's distance and time (only with [TimedSets] on: off, every
      // stored set has reps).
      final withReps = [for (final s in working) if (s.reps != null) s];
      final counts = <(double, int, int, int), int>{};
      for (final s in withReps.isEmpty ? working : withReps) {
        final k = withReps.isEmpty
            ? (_kg(s, fallback), 0, s.durationSeconds ?? 0, ((_meters(s, fallback) ?? 0) * 100).round())
            : (_kg(s, fallback), s.reps!, 0, 0);
        counts[k] = (counts[k] ?? 0) + 1;
      }
      final target = (counts.entries.toList()
            ..sort((a, b) {
              final byCount = b.value.compareTo(a.value);
              if (byCount != 0) return byCount;
              final byWeight = b.key.$1.compareTo(a.key.$1);
              if (byWeight != 0) return byWeight;
              final byDistance = b.key.$4.compareTo(a.key.$4);
              return byDistance != 0 ? byDistance : b.key.$3.compareTo(a.key.$3);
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
        targetDurationSeconds: target.$3 > 0 ? target.$3 : null,
        targetDistanceM: target.$4 > 0 ? target.$4 / 100 : null,
        orderInRoutine: order,
        restSeconds: (restFor?.call(exercise) ?? RoutineExercise.defaultRestSeconds).clamp(0, 900),
        warmupSets: warmups.clamp(0, 10),
      ));
    }
    // A superset needs 2 or more members next to each other; groups are
    // renumbered 0, 1, 2… in routine order.
    return RoutineExercise.withSupersets(items, [for (var i = 0; i < items.length; i++) groupOf[i]]);
  }

  /// Takes back the import [batchId] ([ImportRepository.undo]), keeping a
  /// created exercise that [keepExercise] says an open workout still has.
  Future<ImportUndoResult> undo(String batchId, {bool Function(String exerciseId)? keepExercise}) =>
      _imports.undo(batchId, keepExercise: keepExercise);

  Future<List<ImportBatchSummary>> batches() => _imports.summaries();
}

/// One exercise name of a file, as the preview collects it: the first card
/// with it, how many sets it has to import, a weight × reps to show, and
/// what its sets record.
class _ItemSets {
  _ItemSets(this.first);

  final ImportedExercise first;
  int count = 0;
  ImportedSet? sample;
  bool reps = false;
  bool time = false;
  bool distance = false;

  /// How an exercise created for it is logged: our own export says; else a
  /// distance makes it cardio, times without reps a hold, "(Assisted)"
  /// assisted reps, and anything else weight × reps. Times and distances
  /// count only while [TimedSets] is on: otherwise only its sets with reps
  /// are stored.
  ExerciseTracking tracking({required bool assisted}) =>
      first.tracking ??
      (TimedSets.enabled && distance
          ? ExerciseTracking.cardio
          : TimedSets.enabled && time && !reps
              ? ExerciseTracking.duration
              : assisted
                  ? ExerciseTracking.assisted
                  : ExerciseTracking.weightReps);
}

/// Numbers one card's sets in file order: the file's own number (our
/// format, unless [fileNumbers] is false), else the next one, the two sides
/// of a single-side set sharing one.
class _Numbering {
  _Numbering({this.fileNumbers = true});

  final bool fileNumbers;
  int _last = 0;
  Side? _lastSide;

  int next(ImportedSet s) {
    final own = fileNumbers ? s.setNumber : null;
    final n = own ?? (s.side == Side.right && _lastSide == Side.left ? _last : _last + 1);
    _last = n;
    _lastSide = s.side;
    return n;
  }
}
