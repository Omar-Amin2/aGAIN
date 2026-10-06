import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/goal_repository.dart';
import '../models/goal.dart';

class GoalStore extends ChangeNotifier {
  GoalStore(this._repo);

  final GoalRepository _repo;
  List<Goal> _goals = const [];

  List<Goal> get goals => _goals;

  Future<void> load() async {
    _goals = await _repo.getAll();
    notifyListeners();
  }

  Future<void> add({
    required GoalType type,
    required double targetValue,
    String? exerciseId,
  }) async {
    await _repo.insert(Goal(
      id: const Uuid().v4(),
      type: type,
      targetValue: targetValue,
      targetExerciseId: type == GoalType.targetOneRepMax ? exerciseId : null,
    ));
    await load();
  }

  /// Saves an edited goal. A weekly goal never keeps an exercise.
  Future<void> update(Goal goal) async {
    await _repo.update(Goal(
      id: goal.id,
      type: goal.type,
      targetValue: goal.targetValue,
      targetExerciseId: goal.type == GoalType.targetOneRepMax ? goal.targetExerciseId : null,
    ));
    await load();
  }

  Future<void> delete(String id) async {
    await _repo.delete(id);
    await load();
  }
}
