import 'package:flutter/foundation.dart';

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
}
