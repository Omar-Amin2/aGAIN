import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/exercise_repository.dart';
import '../models/exercise.dart';
import '../services/exercise_search.dart';
import '../services/photo_service.dart';

/// Exercise library, kept in memory (it's small) for instant search/filter.
class LibraryStore extends ChangeNotifier {
  LibraryStore(this._repo, this._photos);

  final ExerciseRepository _repo;
  final PhotoService _photos;

  List<Exercise> _all = const [];
  Map<String, Exercise> _byId = const {};
  ExerciseSearch _index = ExerciseSearch(const []);

  List<Exercise> get all => _all;
  Map<String, Exercise> get byId => _byId;
  Exercise? find(String id) => _byId[id];

  Future<void> load() async {
    _set(await _repo.getAll());
  }

  /// The library exercises that match [query] (see [ExerciseSearch]) and
  /// every filter given: [muscleGroup], [equipment], only [ids], only the
  /// lifter's own ([customOnly]). Archived exercises are hidden. [usage]
  /// ranks the lifter's exercises first and orders [LibrarySort.recent].
  List<Exercise> search({
    String query = '',
    String? muscleGroup,
    String? equipment,
    Set<String>? ids,
    bool customOnly = false,
    Map<String, ExerciseUsage> usage = const {},
    LibrarySort sort = LibrarySort.relevance,
  }) {
    final filtered = muscleGroup != null || equipment != null || ids != null || customOnly;
    return _index.search(
      query: query,
      usage: usage,
      sort: sort,
      where: !filtered
          ? null
          : (e) =>
              (muscleGroup == null || e.muscleGroup == muscleGroup) &&
              (equipment == null || e.equipmentType == equipment) &&
              (ids == null || ids.contains(e.id)) &&
              (!customOnly || e.isCustom),
    );
  }

  Future<Exercise> addCustom({
    required String name,
    required String muscleGroup,
    required String equipmentType,
  }) async {
    final e = Exercise(
      id: const Uuid().v4(),
      name: name.trim(),
      muscleGroup: muscleGroup,
      equipmentType: equipmentType,
      isCustom: true,
    );
    await _repo.insert(e);
    _set([..._all, e]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
    return e;
  }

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

  void _set(List<Exercise> list) {
    _all = List.unmodifiable(list);
    _byId = {for (final e in list) e.id: e};
    _index = ExerciseSearch(list);
    notifyListeners();
  }
}
