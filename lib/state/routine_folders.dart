import 'package:flutter/foundation.dart';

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
/// Program days are never filed: they show with their program
/// ([RoutineStore.isOwn]).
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

  /// Deletes routine [routine] ([RoutineStore.delete]), keeping its folder
  /// if it was the last one in it.
  Future<void> deleteRoutine(Routine routine) async {
    if (routines.isOwn(routine) && routine.folder != null) {
      await _keepIfEmptied({routine.folder!}, without: {routine.id});
    }
    await routines.delete(routine.id);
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
