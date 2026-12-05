import 'package:flutter/foundation.dart';

import '../db/repositories/routine_repository.dart' show RemovedRoutines;
import '../models/routine.dart';
import '../services/routine_sections.dart';
import 'routine_sections_store.dart';
import 'routine_store.dart';

/// Moving days between programs with Undo ([moveToProgramForUndo],
/// [putBack]), and the folders days still name (hevy-reference H15): a
/// shared message's ([create], [move]), a coach's client's. A load files a
/// folder's days in a program of its name (owner, 4 Dec: folders became
/// programs), so the Programs tab has no folders of its own.
///
/// A folder is the name its routines share in `routines.folder`
/// ([RoutineStore]). Each one made or filled here is also kept in the
/// sections box ([RoutineSectionsStore.keepFolder]), so a folder never
/// vanishes because its last routine left.
///
/// A program's days show with their program whatever their folder says
/// ([RoutineStore.isOwn]). One moved to another program joins that one
/// ([moveToProgramForUndo]). The one day a running program has left stays
/// ([RoutineStore.canMove]).
class RoutineFolders {
  RoutineFolders(this.routines, this.sections);

  final RoutineStore routines;
  final RoutineSectionsStore sections;

  /// Every folder, in the lifter's order (A–Z without one): those the
  /// lifter's routines are filed in and those kept empty.
  List<String> get names =>
      FolderNames.ordered({...routines.folderNames, ...sections.keptFolders}, sections.folderOrder);

  /// Why [raw] can't name a new folder; null when it can.
  String? problem(String raw) => FolderNames.problem(raw, names);

  /// Makes folder [raw] (cleaned) and moves routines [ids] into it. It is
  /// kept even with none, so it stays until deleted. Returns its name.
  /// Throws an [ArgumentError] for a name [problem] refuses.
  Future<String> create(String raw, Iterable<String> ids) async {
    final name = _checked(raw);
    await _keep(name);
    final moving = ids.toList();
    if (moving.isNotEmpty) await move(moving, name);
    return name;
  }

  /// Files routines [ids] in [folder] (null: "My routines"), before routine
  /// [before] or at the end of it ([RoutineStore.moveToFolder]). [folder] is
  /// kept from then on, and so is a folder they leave empty.
  Future<void> move(Iterable<String> ids, String? folder, {String? before}) async {
    final moving = ids.toSet();
    final leaving = {
      for (final id in moving)
        if (routines.find(id) case final r? when routines.isOwn(r) && r.folder != folder) ?r.folder,
    };
    await _keepIfEmptied(leaving, without: moving);
    if (folder != null) await _keep(folder);
    await routines.moveToFolder(moving, folder, before: before);
  }

  /// What Undo needs to put routines [ids] back where they are now
  /// ([putBack]): each one's folder, the whole list's order, and for a
  /// program day every day of its program as numbered now (the days left
  /// close up as one goes). With [joining], a program they are about to
  /// join: they and its days are kept as they are too.
  MovedRoutines snapshot(Iterable<String> ids, {String? joining}) {
    final programs = {
      ?joining,
      for (final id in ids)
        if (routines.find(id) case final r? when !routines.isOwn(r)) r.programId!,
    };
    return MovedRoutines(
      folders: {
        for (final id in ids)
          if (routines.find(id) case final r? when routines.canMove(r)) id: r.folder,
      },
      days: {
        for (final programId in programs)
          for (final r in routines.routinesIn(programId))
            r.id: (programId: programId, day: r.programDay, folder: r.folder),
        if (joining != null)
          for (final id in ids)
            if (routines.find(id) case final r? when routines.isOwn(r))
              id: (programId: null, day: null, folder: r.folder),
      },
      order: [for (final r in routines.routines) r.id],
    );
  }

  /// [RoutineStore.moveToProgram] with what Undo needs to put it back
  /// ([putBack]): routine [id] becomes a day of program [programId],
  /// before day [before] or last. Null when it didn't move.
  Future<MovedRoutines?> moveToProgramForUndo(String id, String programId, {String? before}) async {
    final moved = snapshot([id], joining: programId);
    return await routines.moveToProgram(id, programId, before: before) ? moved : null;
  }

  /// Puts routines [moveToProgramForUndo] moved back in the folders they
  /// were in, at their places in the list: those deleted since stay gone,
  /// routines made since stay first. A program day goes back into its program at its
  /// day, the program's other days at theirs, and one that joined a
  /// program leaves it. The folders kept on the way stay kept.
  Future<void> putBack(MovedRoutines moved) async {
    final days = {
      for (final MapEntry(key: id, value: d) in moved.days.entries)
        if (routines.find(id) case final r?
            when r.programId != d.programId || r.programDay != d.day || r.folder != d.folder)
          id: d,
    };
    if (days.isNotEmpty) await routines.rejoinPrograms(days);
    final back = <String?, List<String>>{};
    for (final MapEntry(key: id, value: folder) in moved.folders.entries) {
      if (moved.days.containsKey(id)) continue;
      if (routines.find(id) case final r? when routines.isOwn(r) && r.folder != folder) {
        (back[folder] ??= []).add(id);
      }
    }
    for (final MapEntry(key: folder, value: ids) in back.entries) {
      await routines.moveToFolder(ids, folder);
    }
    if (moved.folders.isNotEmpty) await _putBackOrder(moved.order);
  }

  /// Deletes routine [routine] ([RoutineStore.delete]), keeping its folder
  /// if it was the last one in it, and returns what went (for Undo). The
  /// routine leaves the list before anything here waits, as a card swiped
  /// away must.
  Future<RemovedRoutines> deleteRoutine(Routine routine) async {
    final folder = routine.folder;
    final emptied = routines.isOwn(routine) &&
        folder != null &&
        routines.routinesInFolder(folder).every((r) => r.id == routine.id);
    // Both start now, so the folder is kept by the time the list shows it
    // empty; waited on together, so neither one's error goes unheard.
    final work = <Future<Object?>>[if (emptied) _keep(folder), routines.delete(routine.id)];
    return (await Future.wait(work)).last as RemovedRoutines;
  }

  /// The list as [order] had it, with routines made since first, where a
  /// new routine goes (a plain reorder would send them to the end).
  Future<void> _putBackOrder(List<String> order) async {
    final before = {for (final (i, id) in order.indexed) id: i};
    final now = [for (final r in routines.routines) r.id];
    if (listEquals(now, order)) return;
    final back = [for (final id in order) if (now.contains(id)) id];
    final added = [for (final id in now) if (!before.containsKey(id)) id];
    final next = [...added, ...back];
    if (!listEquals(next, now)) await routines.reorder(next);
  }

  /// Keeps each of [folders] that has no routine left once [without] are
  /// gone from it.
  Future<void> _keepIfEmptied(Set<String> folders, {required Set<String> without}) async {
    for (final f in folders) {
      final left = routines.routinesInFolder(f).where((r) => !without.contains(r.id));
      if (left.isEmpty) await _keep(f);
    }
  }

  Future<void> _keep(String folder) async {
    if (!await sections.keepFolder(folder)) {
      debugPrint('Folder not kept (name too long for the box): it goes once empty');
    }
  }

  String _checked(String raw) {
    final why = problem(raw);
    if (why != null) throw ArgumentError.value(raw, 'name', why);
    return FolderNames.clean(raw);
  }
}

/// Routines [RoutineFolders.moveToProgramForUndo] moved, for Undo.
class MovedRoutines {
  const MovedRoutines({required this.folders, this.days = const {}, required this.order});

  /// Each one's folder before it moved (null: "My routines"), by id.
  final Map<String, String?> folders;

  /// Where program days were, by id: their program, day and folder. Every
  /// day of a program one of them left or joined, and one that joined a
  /// program from none (`programId` null).
  final Map<String, ({String? programId, int? day, String? folder})> days;

  /// The whole list of routines, in order, before they moved.
  final List<String> order;
}
