import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/routine_repository.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';

class RoutineStore extends ChangeNotifier {
  RoutineStore(this._repo);

  final RoutineRepository _repo;

  List<Routine> _routines = const [];
  Map<String, List<RoutineExercise>> _items = const {};
  bool _loaded = false;

  List<Routine> get routines => _routines;
  bool get loaded => _loaded;
  List<RoutineExercise> itemsFor(String routineId) => _items[routineId] ?? const [];

  Routine? find(String? id) {
    if (id == null) return null;
    for (final r in _routines) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<void> load() async {
    _routines = await _repo.getAll();
    _items = await _repo.getAllItemsByRoutine();
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(Routine routine, List<RoutineExercise> items) async {
    await _repo.save(routine, items);
    await load();
  }

  Future<void> delete(String routineId) async {
    await _repo.delete(routineId);
    await load();
  }

  /// Puts the routines in the order of [ids] (`routines.position`). The
  /// list changes at once, so a dragged card doesn't jump back while the
  /// order is saved; if saving fails, it returns to the saved order and
  /// the error is rethrown.
  Future<void> reorder(List<String> ids) async {
    final byId = {for (final r in _routines) r.id: r};
    _routines = [
      for (final id in ids) ?byId.remove(id),
      ...byId.values,
    ];
    notifyListeners();
    try {
      await _repo.reorder(ids);
    } finally {
      await load();
    }
  }

  /// Saves a copy of [routine], with its exercises and targets, right
  /// after it in the list, named "[routine] (copy)". The copy is the
  /// lifter's own even when [routine] is a program day. Returns the copy.
  Future<Routine> duplicate(Routine routine, {DateTime? now}) async {
    const uuid = Uuid();
    final copy = Routine(
      id: uuid.v4(),
      name: '${routine.name} (copy)',
      createdAt: now ?? DateTime.now(),
    );
    final items = [
      for (final i in itemsFor(routine.id)) i.copyWith(id: uuid.v4(), routineId: copy.id),
    ];
    await _repo.save(copy, items);
    final order = [
      for (final r in _routines) ...[
        r.id,
        if (r.id == routine.id) copy.id,
      ],
    ];
    try {
      await _repo.reorder(order);
    } catch (e) {
      // The copy is saved, at the top of the list instead: still a copy.
      debugPrint('Duplicate of ${routine.id} not moved next to it: $e');
    }
    await load();
    return copy;
  }
}
