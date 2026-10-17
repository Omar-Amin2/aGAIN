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

  /// The weekly goal Home's week bar counts towards: the first
  /// [GoalType.weeklySessionCount] goal, or null.
  Goal? get weekly {
    for (final g in _goals) {
      if (g.type == GoalType.weeklySessionCount) return g;
    }
    return null;
  }

  /// Training settings' days-a-week slider moved from [from] to [to]: the
  /// weekly goal moves with it while it still equals [from] (onboarding set
  /// it from the days answer). A goal the lifter set to something else is
  /// theirs and stays. Returns whether it moved.
  ///
  /// The list changes at once and the row is written after, so each quick
  /// step of a slider compares with the step before, not with a write
  /// still on its way.
  Future<bool> followDaysPerWeek({required int from, required int to}) async {
    final goal = weekly;
    if (goal == null || from == to || goal.targetValue.round() != from) return false;
    final moved = Goal(id: goal.id, type: goal.type, targetValue: to.toDouble());
    _goals = [for (final g in _goals) g.id == goal.id ? moved : g];
    notifyListeners();
    try {
      await _repo.update(moved);
    } catch (_) {
      await load();
      rethrow;
    }
    return true;
  }

  Future<void> delete(String id) async {
    await _repo.delete(id);
    await load();
  }

  /// Puts back a goal [delete] removed (Undo): the same row, id and all.
  /// Nothing happens when it is back already. Signed in, the Undo wins over
  /// its own delete ([forgetDelete]); one already in the account comes back
  /// under a new id.
  Future<void> restore(Goal goal) async {
    if (_goals.any((g) => g.id == goal.id)) return;
    final asWas = await forgetDelete?.call(goal) ?? true;
    await _repo.insert(asWas
        ? goal
        : Goal(
            id: const Uuid().v4(),
            type: goal.type,
            targetValue: goal.targetValue,
            targetExerciseId: goal.targetExerciseId,
          ));
    await load();
  }

  /// Set by sync (`SyncController`): before [restore] puts a goal back,
  /// forgets its delete if it never left this phone, which the next push
  /// would otherwise send, taking the goal away again. False when it reached
  /// the account already (`SyncEngine.forgetUnsentDeletes`).
  Future<bool> Function(Goal goal)? forgetDelete;
}
