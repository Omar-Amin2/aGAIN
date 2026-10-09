import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/program_repository.dart';
import '../db/repositories/routine_repository.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';

/// The lifter's routines with their items, and the programs whose days some
/// of them are. One store for both, since a program's days are routines: a
/// change to either reloads the list Home and the Routines tab show.
class RoutineStore extends ChangeNotifier {
  /// [programs] defaults to the one on [_repo]'s database.
  RoutineStore(this._repo, {ProgramRepository? programs}) : _programRepo = programs ?? _repo.programs;

  final RoutineRepository _repo;
  final ProgramRepository _programRepo;

  List<Routine> _routines = const [];
  Map<String, List<RoutineExercise>> _items = const {};
  List<Program> _programs = const [];
  bool _loaded = false;

  List<Routine> get routines => _routines;
  bool get loaded => _loaded;
  List<RoutineExercise> itemsFor(String routineId) => _items[routineId] ?? const [];

  /// Every program enrolled in, the newest first.
  List<Program> get programs => _programs;

  /// The program running now; null when none is.
  Program? get activeProgram {
    for (final p in _programs) {
      if (p.isActive) return p;
    }
    return null;
  }

  Program? findProgram(String? id) {
    if (id == null) return null;
    for (final p in _programs) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// The days of program [programId] that are left, in day order.
  List<Routine> routinesIn(String programId) =>
      [for (final r in _routines) if (r.programId == programId) r]
        ..sort((a, b) => (a.programDay ?? 0).compareTo(b.programDay ?? 0));

  Routine? find(String? id) {
    if (id == null) return null;
    for (final r in _routines) {
      if (r.id == id) return r;
    }
    return null;
  }

  /// Reads the routines and programs again. A second running program (a
  /// merged backup's, another device's) ends first, so Home, the Routines
  /// tab and Training settings all see the one [activeProgram] is
  /// ([ProgramRepository.endAllButNewest]).
  Future<void> load() async {
    try {
      final ended = await _programRepo.endAllButNewest();
      if (ended > 0) debugPrint('Ended $ended program(s) running beside a newer one');
    } catch (e) {
      // The newest still leads Up next; the others read as running until
      // the next load.
      debugPrint('Programs not tidied: $e');
    }
    _routines = await _repo.getAll();
    _items = await _repo.getAllItemsByRoutine();
    _programs = await _programRepo.getAll();
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(Routine routine, List<RoutineExercise> items) async {
    await _repo.save(routine, items);
    await load();
  }

  /// Deletes the routine. A program left with no days ends (roadmap §4.11).
  Future<void> delete(String routineId) async {
    final programId = find(routineId)?.programId;
    await _repo.delete(routineId);
    if (programId != null) {
      try {
        await _programRepo.endEmpty();
      } catch (e) {
        // The routine is gone either way; the program ends next time.
        debugPrint('Program $programId not ended: $e');
      }
    }
    await load();
  }

  /// Starts [program] with [days] as its routines (day 0 first), ending the
  /// one running now, all in one transaction ([ProgramRepository.enroll]).
  /// On a failure nothing changed, and the error is rethrown.
  Future<void> enroll(Program program, List<ProgramDay> days) async {
    await _programRepo.enroll(program, days);
    await load();
  }

  /// Ends program [id]; its routines stay, still its days.
  Future<void> endProgram(String id, {DateTime? at}) async {
    await _programRepo.end(id, at: at);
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

  /// Puts program [programId]'s days in the order of [ids]
  /// (`routines.program_day`): the rotation on Home follows it. The list
  /// changes at once, as in [reorder]; if saving fails, it returns to the
  /// saved order and the error is rethrown.
  Future<void> reorderProgram(String programId, List<String> ids) async {
    // As the repository orders them: the listed days, then the others.
    final current = routinesIn(programId);
    final byId = {for (final r in current) r.id: r};
    final ordered = [
      for (final id in {
        for (final id in ids)
          if (byId.containsKey(id)) id,
        ...byId.keys,
      })
        byId[id]!,
    ];
    // The days keep their slots in the list, in their new order.
    final days = [
      for (var day = 0; day < ordered.length; day++) ordered[day].copyWith(programDay: () => day),
    ];
    var next = 0;
    _routines = [
      for (final r in _routines) r.programId == programId ? days[next++] : r,
    ];
    notifyListeners();
    try {
      await _repo.reorderProgramDays(programId, ids);
    } finally {
      await load();
    }
  }

  /// Saves a copy of [routine], with its exercises and targets, right
  /// after it in the list, named "[routine] (copy)", in the same folder.
  /// The copy is the lifter's own even when [routine] is a program day (and
  /// then in no folder). Returns the copy.
  Future<Routine> duplicate(Routine routine, {DateTime? now}) async {
    const uuid = Uuid();
    final copy = Routine(
      id: uuid.v4(),
      name: '${routine.name} (copy)',
      createdAt: now ?? DateTime.now(),
      folder: routine.programId == null ? routine.folder : null,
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
