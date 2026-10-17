import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:uuid/uuid.dart';

import '../data/beginner_friendly.dart';
import '../db/repositories/exercise_repository.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/muscle.dart';
import '../services/exercise_search.dart';
import '../services/photo_service.dart';
import '../utils/units.dart';

/// Thrown when a custom exercise would take the name of another one the
/// lifter made (logging.md §13.1): two "Cable Fly"s can't be told apart in
/// the picker. A library exercise of that name is only a warning.
class DuplicateExerciseNameException implements Exception {
  const DuplicateExerciseNameException(this.existing);

  /// The custom exercise that already has the name.
  final Exercise existing;

  @override
  String toString() => 'DuplicateExerciseNameException(${existing.name})';
}

/// Exercise library, kept in memory (it's small) for instant search/filter.
///
/// Hidden exercises (`archived_at`) stay in [all], [byId] and [find], so
/// History, routines and charts keep showing them, but [search] (the
/// library and the exercise picker) leaves them out.
class LibraryStore extends ChangeNotifier {
  LibraryStore(this._repo, this._photos);

  final ExerciseRepository _repo;
  final PhotoService _photos;

  List<Exercise> _all = const [];
  Map<String, Exercise> _byId = const {};
  ExerciseSearch _index = ExerciseSearch(const []);
  Set<String> _beginnerFriendly = const {};

  /// What a Beginner's search lifts: [beginnerFriendlyIds] and the
  /// lifter's own exercises, which have no level to be friendly by.
  Set<String> _beginnerBoost = const {};

  List<Exercise> get all => _all;
  Map<String, Exercise> get byId => _byId;
  Exercise? find(String id) => _byId[id];

  /// The ids of the library's beginner-friendly exercises
  /// ([BeginnerFriendly.idsIn]), hidden ones included: the library's
  /// "Beginner-friendly" chip.
  Set<String> get beginnerFriendlyIds => _beginnerFriendly;

  Future<void> load() async {
    _set(await _repo.getAll());
  }

  /// The library exercises that match [query] (see [ExerciseSearch]) and
  /// every filter given: [muscleGroup], a [primaryMuscle] (whatever group
  /// the exercise is filed under), [equipment], only [ids], only the
  /// lifter's own ([customOnly]), only the [beginnerFriendlyIds]
  /// ([beginnerOnly]). Hidden (archived) exercises are left out; with
  /// [hidden], only they are searched. [usage] ranks the lifter's exercises
  /// first and orders [LibrarySort.recent]. [beginnerFirst] lifts the
  /// beginner-friendly matches, and the lifter's own exercises, above the
  /// rest that match about as well (a Beginner's search,
  /// [ExerciseSearch.boostScore]): never above a clearly better match or an
  /// exercise they have done.
  List<Exercise> search({
    String query = '',
    String? muscleGroup,
    Muscle? primaryMuscle,
    String? equipment,
    Set<String>? ids,
    bool customOnly = false,
    bool hidden = false,
    bool beginnerOnly = false,
    bool beginnerFirst = false,
    Map<String, ExerciseUsage> usage = const {},
    LibrarySort sort = LibrarySort.relevance,
  }) {
    final filtered = hidden ||
        muscleGroup != null ||
        primaryMuscle != null ||
        equipment != null ||
        ids != null ||
        customOnly ||
        beginnerOnly;
    final friendly = _beginnerFriendly;
    return _index.search(
      query: query,
      usage: usage,
      sort: sort,
      includeArchived: hidden,
      boost: beginnerFirst && !beginnerOnly ? _beginnerBoost : null,
      where: !filtered
          ? null
          : (e) =>
              (!hidden || e.isArchived) &&
              (muscleGroup == null || e.muscleGroup == muscleGroup) &&
              (primaryMuscle == null || e.primaryMuscleList.contains(primaryMuscle)) &&
              (equipment == null || e.equipmentType == equipment) &&
              (ids == null || ids.contains(e.id)) &&
              (!customOnly || e.isCustom) &&
              (!beginnerOnly || friendly.contains(e.id)),
    );
  }

  /// Creates an exercise of the lifter's own. [mainMuscle], when picked,
  /// is its primary muscle (logging.md §13.2 and §19.2), so hard sets and
  /// the muscle map count it by muscle rather than by [muscleGroup].
  ///
  /// The name follows [updateCustom]'s rules (logging.md §13.1): an
  /// [ArgumentError] for a blank name or one longer than [maxNameLength],
  /// and [DuplicateExerciseNameException] when another custom exercise,
  /// hidden ones included, has it.
  Future<Exercise> addCustom({
    required String name,
    required String muscleGroup,
    required String equipmentType,
    ExerciseTracking tracking = ExerciseTracking.weightReps,
    Muscle? mainMuscle,
    bool isUnilateral = false,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError.value(name, 'name', 'must not be blank');
    if (tooLong(trimmed)) throw ArgumentError.value(name, 'name', 'must be at most $maxNameLength characters');
    if (customNamed(trimmed) case final clash?) throw DuplicateExerciseNameException(clash);
    final e = Exercise(
      id: const Uuid().v4(),
      name: trimmed,
      muscleGroup: muscleGroup,
      equipmentType: equipmentType,
      isCustom: true,
      tracking: tracking,
      isUnilateral: isUnilateral,
      primaryMuscles: [?mainMuscle?.dbName],
    );
    await _repo.insert(e);
    _set(_sorted([..._all, e]));
    return e;
  }

  static List<Exercise> _sorted(List<Exercise> list) =>
      list..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// The exercises the lifter hid, A–Z.
  List<Exercise> get hiddenExercises => [for (final e in _all) if (e.isArchived) e];

  /// The longest name a custom exercise can have.
  static const maxNameLength = 80;

  /// Whether [name] is longer than [maxNameLength], counted as the name
  /// field's limit counts: by what shows as one character (an emoji, a
  /// letter with its harakat), not UTF-16 units.
  static bool tooLong(String name) => name.trim().characters.length > maxNameLength;

  static String _nameKey(String name) => name.trim().toLowerCase();

  /// A custom exercise other than [exceptId] named [name] (trimmed, any
  /// case), which [updateCustom] refuses.
  Exercise? customNamed(String name, {String? exceptId}) {
    final key = _nameKey(name);
    for (final e in _all) {
      if (e.isCustom && e.id != exceptId && _nameKey(e.name) == key) return e;
    }
    return null;
  }

  /// A library exercise named [name] (trimmed, any case), in English or
  /// as the app shows it (its Arabic name): allowed, but the lifter is
  /// warned that the two will look alike.
  Exercise? libraryNamed(String name) {
    final key = _nameKey(name);
    for (final e in _all) {
      if (!e.isCustom && (_nameKey(e.name) == key || _nameKey(e.displayName) == key)) return e;
    }
    return null;
  }

  /// Changes an exercise the lifter created (logging.md §13.1): its name
  /// (trimmed), muscle group, equipment and main muscle; what isn't given
  /// stays. [mainMuscle] replaces its primary muscles with that one, and
  /// [clearMainMuscle] leaves it none (hard sets then count it by its
  /// muscle group, §19.2); its secondary muscles stay. Its history,
  /// routines and goals follow, since they hold its id.
  ///
  /// Throws [ArgumentError] for a library exercise (its details come with
  /// the library), a blank name, one longer than [maxNameLength], or an
  /// unknown muscle group or equipment, and
  /// [DuplicateExerciseNameException] when another custom exercise has the
  /// name. A name it already has is kept, as its muscle group and
  /// equipment are: an import's longer name, or a second "Cable Fly" made
  /// before [addCustom] refused one, doesn't stop the rest from saving.
  Future<void> updateCustom(
    String exerciseId, {
    String? name,
    String? muscleGroup,
    String? equipmentType,
    Muscle? mainMuscle,
    bool clearMainMuscle = false,
    ExerciseTracking? tracking,
  }) async {
    assert(mainMuscle == null || !clearMainMuscle, 'Pick a main muscle or clear it, not both');
    final old = _byId[exerciseId];
    if (old == null) return;
    if (!old.isCustom) {
      throw ArgumentError.value(exerciseId, 'exerciseId', 'only custom exercises can be edited');
    }
    final newName = name?.trim() ?? old.name;
    final renamed = newName != old.name;
    if (newName.isEmpty) throw ArgumentError.value(name, 'name', 'must not be blank');
    if (renamed && tooLong(newName)) {
      throw ArgumentError.value(name, 'name', 'must be at most $maxNameLength characters');
    }
    // A value it already has is kept even if the lists don't offer it.
    final group = muscleGroup ?? old.muscleGroup;
    if (group != old.muscleGroup && !MuscleGroups.all.contains(group)) {
      throw ArgumentError.value(muscleGroup, 'muscleGroup', 'unknown');
    }
    final equipment = equipmentType ?? old.equipmentType;
    if (equipment != old.equipmentType && !EquipmentTypes.all.contains(equipment)) {
      throw ArgumentError.value(equipmentType, 'equipmentType', 'unknown');
    }
    if (_nameKey(newName) != _nameKey(old.name)) {
      if (customNamed(newName, exceptId: exerciseId) case final clash?) throw DuplicateExerciseNameException(clash);
    }
    final List<String>? primary = clearMainMuscle
        ? const []
        : mainMuscle == null
            ? null
            : [mainMuscle.dbName];
    final musclesSame = primary == null || listEquals(primary, old.primaryMuscles);
    // Changing how it is logged keeps its history as it was logged
    // (logging.md §14.6): old sets show what they hold.
    final newTracking = tracking ?? old.tracking;
    if (newName == old.name &&
        group == old.muscleGroup &&
        equipment == old.equipmentType &&
        musclesSame &&
        newTracking == old.tracking) {
      return;
    }
    await _repo.updateCustom(exerciseId,
        name: newName,
        muscleGroup: group,
        equipmentType: equipment,
        tracking: newTracking == old.tracking ? null : newTracking,
        primaryMuscles: musclesSame ? null : primary);
    final updated = old.copyWith(
        name: newName,
        muscleGroup: group,
        equipmentType: equipment,
        tracking: newTracking,
        primaryMuscles: musclesSame ? null : primary);
    _set(_sorted([for (final e in _all) e.id == exerciseId ? updated : e]));
  }

  /// Hides an exercise from the library and the picker, or shows it again.
  /// Its history, routines and goals are untouched.
  Future<void> setHidden(String exerciseId, bool hidden) async {
    final old = _byId[exerciseId];
    if (old == null || old.isArchived == hidden) return;
    final at = hidden ? clock.now() : null;
    await _repo.setArchived(exerciseId, at);
    _set([for (final e in _all) e.id == exerciseId ? e.copyWith(archivedAt: () => at) : e]);
  }

  /// Where an exercise is used; any use blocks [deleteCustom].
  Future<ExerciseReferences> usage(String exerciseId) => _repo.usage(exerciseId);

  /// Deletes an exercise the lifter created, and its machine photo. Throws
  /// [ExerciseInUseException] while a workout (Recently deleted included),
  /// routine or goal uses it: hide it instead. Library exercises can't be
  /// deleted.
  Future<void> deleteCustom(String exerciseId) async {
    final old = _byId[exerciseId];
    if (old == null || !old.isCustom) return;
    if (!await _repo.deleteCustom(exerciseId)) return;
    try {
      await _photos.delete(old.machinePhotoUrl);
    } catch (e) {
      // The row is gone; a stray file is only disk space.
      debugPrint('Exercise photo not removed: $e');
    }
    _set([for (final e in _all) if (e.id != exerciseId) e]);
    for (final listener in _deleteListeners) {
      try {
        await listener(exerciseId);
      } catch (e) {
        debugPrint('Delete listener failed: $e');
      }
    }
  }

  final _deleteListeners = <Future<void> Function(String exerciseId)>[];

  /// Storage outside the database that keeps exercise ids (P2's favourites
  /// box) forgets one here when [deleteCustom] removes it. A failure is
  /// logged; the exercise is gone.
  void addDeleteListener(Future<void> Function(String exerciseId) listener) =>
      _deleteListeners.add(listener);

  /// Merges the custom exercise [fromId] into [intoId]: its sets, routine
  /// slots, goals and aliases move there, its notes and photo too when
  /// [intoId] has none, and it is deleted ([ExerciseRepository.mergeCustom]).
  /// Throws [ExerciseInWorkoutException] while the workout still open on
  /// this phone uses it. The routine, history and goal stores hold the old
  /// id until they load again.
  Future<ExerciseMergeResult> mergeCustom(String fromId, String intoId) async {
    final result = await _repo.mergeCustom(fromId, intoId);
    try {
      await _photos.delete(result.photoToDelete);
    } catch (e) {
      debugPrint('Merged exercise photo not removed: $e');
    }
    for (final listener in _mergeListeners) {
      try {
        await listener(fromId, intoId);
      } catch (e) {
        debugPrint('Merge listener failed: $e');
      }
    }
    await load();
    return result;
  }

  final _mergeListeners = <Future<void> Function(String fromId, String intoId)>[];

  /// Storage outside the database that keeps exercise ids (P2's favourites
  /// box) re-points them here when an exercise is merged. A failure is
  /// logged; the merge has happened.
  void addMergeListener(Future<void> Function(String fromId, String intoId) listener) =>
      _mergeListeners.add(listener);

  /// Saves notes / single-side settings for an exercise.
  Future<void> setDetails(
    String exerciseId, {
    String? notes,
    required bool isUnilateral,
    Side? weakerSide,
  }) async {
    final old = _byId[exerciseId];
    if (old == null) return;
    final trimmed = notes?.trim();
    final updated = old.withDetails(
      notes: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
      isUnilateral: isUnilateral,
      weakerSide: weakerSide,
    );
    await _repo.updateDetails(updated);
    _set([for (final e in _all) e.id == exerciseId ? updated : e]);
  }

  /// Single side on or off for [exerciseId] (the workout ⋮'s "Log each side
  /// separately", F210). It writes only that, from the exercise as the store
  /// holds it at the call: [setDetails] from a menu's older copy would put
  /// back a note the notes sheet just saved, on its own queue. On keeps the
  /// weaker side ([weakerSide] puts one back, for Undo); off clears it, as
  /// the How to switch does.
  Future<void> setUnilateral(String exerciseId, bool on, {Side? weakerSide}) async {
    final old = _byId[exerciseId];
    if (old == null) return;
    final side = on ? weakerSide ?? old.weakerSide : null;
    if (old.isUnilateral == on && old.weakerSide == side) return;
    await _repo.updateSides(exerciseId, isUnilateral: on, weakerSide: side);
    _set([
      for (final e in _all) e.id == exerciseId ? e.copyWith(isUnilateral: on, weakerSide: () => side) : e,
    ]);
  }

  /// "Weight is per dumbbell": [perDumbbell] counts each set's weight twice
  /// in volume (`load_count` 2, logging.md §17.3). Records and the weight
  /// logged stay per dumbbell. The lifter's setting, on library and custom
  /// exercises alike.
  Future<void> setPerDumbbell(String exerciseId, bool perDumbbell) async {
    final old = _byId[exerciseId];
    final count = perDumbbell ? 2 : 1;
    if (old == null || old.loadCount == count) return;
    await _repo.setLoadCount(exerciseId, count);
    _set([for (final e in _all) e.id == exerciseId ? e.copyWith(loadCount: count) : e]);
  }

  /// The unit [exerciseId]'s weights are entered in, or null to follow
  /// Settings (the set table's KG header, hevy-reference §2.3: a machine
  /// stacked in pounds). Weights stay stored in kg.
  Future<void> setUnitOverride(String exerciseId, WeightUnit? unit) async {
    final old = _byId[exerciseId];
    if (old == null || old.unitOverride == unit) return;
    await _repo.setUnitOverride(exerciseId, unit);
    _set([for (final e in _all) e.id == exerciseId ? e.copyWith(unitOverride: () => unit) : e]);
  }

  /// The share of the lifter's body weight one rep of a custom bodyweight
  /// or assisted exercise moves, 0 to 1 (logging.md §17.2's chips). A
  /// library exercise's share is the library's (P8 data's review), so it
  /// throws an [ArgumentError] there, as for a share outside 0–1.
  Future<void> setBodyweightFactor(String exerciseId, double factor) async {
    final old = _byId[exerciseId];
    if (old == null || old.bodyweightFactor == factor) return;
    if (!old.isCustom) {
      throw ArgumentError.value(exerciseId, 'exerciseId', "a library exercise's share is the library's");
    }
    await _repo.updateCustom(exerciseId,
        name: old.name,
        muscleGroup: old.muscleGroup,
        equipmentType: old.equipmentType,
        bodyweightFactor: factor);
    _set([for (final e in _all) e.id == exerciseId ? e.copyWith(bodyweightFactor: factor) : e]);
  }

  /// Saves (or clears, with null) an exercise's machine photo and removes the
  /// previous file from disk.
  Future<void> setPhoto(String exerciseId, String? relativePath) async {
    final old = _byId[exerciseId];
    if (old == null) return;
    await _repo.updatePhoto(exerciseId, relativePath);
    if (old.machinePhotoUrl != null && old.machinePhotoUrl != relativePath) {
      await _photos.delete(old.machinePhotoUrl);
    }
    _set([for (final e in _all) e.id == exerciseId ? e.withPhoto(relativePath) : e]);
  }

  /// Takes [exerciseId]'s machine photo off ([relativePath] null) or puts
  /// [relativePath] on in its place, keeping the old file aside for Undo
  /// (owner feedback, UX round 1: "an undo for removing anything"):
  /// returns the old photo's path, for [restorePhoto] (Undo) or
  /// [forgetPhoto] (no Undo), or null when there was none.
  Future<String?> replacePhoto(String exerciseId, String? relativePath) async {
    final old = _byId[exerciseId];
    if (old == null) return null;
    final previous = old.machinePhotoUrl;
    await _repo.updatePhoto(exerciseId, relativePath);
    _set([for (final e in _all) e.id == exerciseId ? e.withPhoto(relativePath) : e]);
    if (previous == null || previous == relativePath) return null;
    _photos.setAside(previous);
    return previous;
  }

  /// Undo of [replacePhoto], which took [previous] off for [replacedBy]
  /// (null when it was removed): [previous] is [exerciseId]'s photo again,
  /// and [replacedBy] is deleted. If the photo has changed since (another
  /// photo put on or taken off meanwhile, from the exercise's page opened
  /// again while this Undo still showed), the newer change wins: nothing
  /// is put back, and [previous] goes for good, never the newer photo.
  Future<void> restorePhoto(String exerciseId, String previous, {required String? replacedBy}) async {
    final e = _byId[exerciseId];
    if (e == null) return forgetPhoto(previous);
    final current = e.machinePhotoUrl;
    if (current != replacedBy) return forgetPhoto(previous);
    _photos.putBack(previous);
    await _repo.updatePhoto(exerciseId, previous);
    _set([for (final x in _all) x.id == exerciseId ? x.withPhoto(previous) : x]);
    if (current != null && current != previous) await _photos.delete(current);
  }

  /// [replacePhoto]'s old photo goes for good: its Undo has gone. Kept
  /// while an exercise shows it (it was put back).
  Future<void> forgetPhoto(String previous) async {
    if (_all.any((e) => e.machinePhotoUrl == previous)) return;
    await _photos.forget(previous);
  }

  void _set(List<Exercise> list) {
    _all = List.unmodifiable(list);
    _byId = {for (final e in list) e.id: e};
    _index = ExerciseSearch(list);
    _beginnerFriendly = Set.unmodifiable(BeginnerFriendly.idsIn(list));
    _beginnerBoost = Set.unmodifiable({
      ..._beginnerFriendly,
      for (final e in list)
        if (e.isCustom) e.id,
    });
    notifyListeners();
  }
}
