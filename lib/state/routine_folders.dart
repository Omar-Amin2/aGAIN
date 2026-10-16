import 'package:flutter/foundation.dart';

import '../db/repositories/routine_repository.dart' show RemovedRoutines;
import '../models/routine.dart';
import '../services/routine_sections.dart';
import 'routine_sections_store.dart';
import 'routine_store.dart';

/// The lifter's folders on the Routines tab (hevy-reference H15, §3.1):
/// New folder, Rename, Add routine, Reorder folders, Delete and Move to
/// folder.
///
/// A folder is the name its routines share in `routines.folder`
/// ([RoutineStore]). Each one made, filled or renamed here is also kept in
/// the sections box ([RoutineSectionsStore.keepFolder]) until it is deleted,
/// so a folder never vanishes because its last routine left, whether moved
/// out here or deleted elsewhere (the routine builder's Delete). A folder
/// only routines name (a restored or synced one) is kept once this empties
/// it. The section's collapse state follows a rename and goes with a delete.
///
/// A running program's days are never filed: they show with their program
/// ([RoutineStore.isOwn]). An ended program's day filed from its ⋯ leaves
/// the program, the lifter's own from then on ([RoutineStore.isEndedDay]).
class RoutineFolders {
  RoutineFolders(this.routines, this.sections);

  final RoutineStore routines;
  final RoutineSectionsStore sections;

  /// Every folder, in the lifter's order (A–Z without one): those the
  /// lifter's routines are filed in and those kept empty.
  List<String> get names =>
      FolderNames.ordered({...routines.folderNames, ...sections.keptFolders}, sections.folderOrder);

  /// Puts the folders in [names]' order (Reorder folders); an empty list
  /// goes back to A–Z.
  Future<void> reorder(List<String> names) => sections.setFolderOrder(names);

  /// The lifter's own routines (the ones a folder can hold), in list order.
  List<Routine> get movable => [for (final r in routines.routines) if (routines.isOwn(r)) r];

  /// Why [raw] can't name a new folder, or folder [renaming] once renamed;
  /// null when it can.
  String? problem(String raw, {String? renaming}) =>
      FolderNames.problem(raw, names, renaming: renaming);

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
  /// ([putBack]): each one's folder, and the whole list's order.
  MovedRoutines snapshot(Iterable<String> ids) => MovedRoutines(
        folders: {
          for (final id in ids)
            if (routines.find(id) case final r? when routines.isOwn(r) || routines.isEndedDay(r)) id: r.folder,
        },
        days: {
          for (final id in ids)
            if (routines.find(id) case final r? when routines.isEndedDay(r))
              id: (programId: r.programId!, day: r.programDay, folder: r.folder),
        },
        order: [for (final r in routines.routines) r.id],
      );

  /// [move] with what Undo needs to put them back ([putBack]).
  Future<MovedRoutines> moveForUndo(Iterable<String> ids, String? folder, {String? before}) async {
    final moving = ids.toList();
    final moved = snapshot(moving);
    await move(moving, folder, before: before);
    return moved;
  }

  /// Puts routines [moveForUndo] moved back in the folders they were in, at
  /// their places in the list, as [restore] does a deleted folder's: those
  /// deleted since stay gone, routines made since stay first. An ended
  /// program's day goes back into it, at its day. The folders kept on the
  /// way stay kept.
  Future<void> putBack(MovedRoutines moved) async {
    final days = {
      for (final MapEntry(key: id, value: d) in moved.days.entries)
        if (routines.find(id) case final r? when r.programId == null) id: d,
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

  /// Renames folder [from] to [raw] (cleaned): its routines, its collapse
  /// state, and whether it is kept. Returns the new name. Throws an
  /// [ArgumentError] for a name [problem] refuses.
  Future<String> rename(String from, String raw) async {
    final to = _checked(raw, renaming: from);
    if (to == from) return to;
    final ids = [for (final r in routines.routinesInFolder(from)) r.id];
    // The box first: if the routines can't be renamed, a kept folder under
    // the new name is the worst left behind, and it shows.
    await sections.moveChoice(RoutineSection.folderKey(from), RoutineSection.folderKey(to));
    await _keep(to);
    await sections.moveInOrder(from, to);
    await sections.forgetFolder(from);
    if (ids.isNotEmpty) await routines.moveToFolder(ids, to);
    return to;
  }

  /// Deletes folder [name]: its routines move to "My routines" (nothing else
  /// about them changes), and its entries in the box go. Returns how many
  /// routines moved.
  Future<int> delete(String name) async {
    final ids = [for (final r in routines.routinesInFolder(name)) r.id];
    if (ids.isNotEmpty) await routines.moveToFolder(ids, null);
    await sections.forgetFolder(name);
    await sections.setCollapsed(RoutineSection.folderKey(name), false);
    await sections.moveInOrder(name, null);
    return ids.length;
  }

  /// [delete] with what Undo needs to put the folder back exactly
  /// ([restore]): its routines and where each was in the list, its place
  /// among the folders, its collapse state, and whether it was kept.
  Future<RemovedFolder> deleteForUndo(String name) async {
    final removed = RemovedFolder(
      name: name,
      routineIds: [for (final r in routines.routinesInFolder(name)) r.id],
      order: [for (final r in routines.routines) r.id],
      folderOrder: sections.folderOrder,
      kept: sections.keptFolders.contains(name),
      collapsed: sections.isCollapsed(RoutineSection.folderKey(name)),
    );
    await delete(name);
    return removed;
  }

  /// Puts back a folder [deleteForUndo] took away: its routines filed in it
  /// again, at their places in the list (those deleted since stay gone),
  /// its place among the folders and its collapse state. A folder made
  /// with that name since gets them too.
  Future<void> restore(RemovedFolder removed) async {
    final name = removed.name;
    if (removed.kept || removed.routineIds.isEmpty) await _keep(name);
    final ids = [for (final id in removed.routineIds) if (routines.find(id) case final r? when routines.isOwn(r)) id];
    if (ids.isNotEmpty) await routines.moveToFolder(ids, name);
    if (ids.isNotEmpty) await _putBackOrder(removed.order);
    if (removed.folderOrder.isNotEmpty) {
      final order = [
        for (final f in removed.folderOrder)
          if (f == name || names.contains(f)) f,
        for (final f in sections.folderOrder)
          if (!removed.folderOrder.contains(f)) f,
      ];
      await sections.setFolderOrder(order);
    }
    if (removed.collapsed) await sections.setCollapsed(RoutineSection.folderKey(name), true);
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

  String _checked(String raw, {String? renaming}) {
    final why = problem(raw, renaming: renaming);
    if (why != null) throw ArgumentError.value(raw, 'name', why);
    return FolderNames.clean(raw);
  }
}

/// Routines [RoutineFolders.moveForUndo] moved, for Undo.
class MovedRoutines {
  const MovedRoutines({required this.folders, this.days = const {}, required this.order});

  /// Each one's folder before it moved (null: "My routines"), by id.
  final Map<String, String?> folders;

  /// The days of an ended program among them: its program, day and folder.
  final Map<String, ({String programId, int? day, String? folder})> days;

  /// The whole list of routines, in order, before they moved.
  final List<String> order;
}

/// A folder [RoutineFolders.deleteForUndo] took away, for Undo.
class RemovedFolder {
  const RemovedFolder({
    required this.name,
    required this.routineIds,
    required this.order,
    required this.folderOrder,
    required this.kept,
    required this.collapsed,
  });

  final String name;

  /// The routines filed in it.
  final List<String> routineIds;

  /// The whole list of routines, in order, before it went.
  final List<String> order;

  /// The lifter's order of folders before it went; empty for A–Z.
  final List<String> folderOrder;

  /// It was kept in the sections box (made empty, or emptied).
  final bool kept;
  final bool collapsed;
}
