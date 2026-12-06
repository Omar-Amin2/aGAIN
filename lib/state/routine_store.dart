import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/program_repository.dart';
import '../db/repositories/routine_repository.dart';
import '../db/repositories/session_repository.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../services/cloud/backup_phone.dart' show coachDevice, nonPhoneWriters;
import '../services/cloud/sync_models.dart' show RoutineDeletedElsewhere;
import '../services/routine_sections.dart' show FolderNames;
import '../l10n/l10n.dart';

/// The lifter's routines with their items, and the programs whose days some
/// of them are. One store for both, since a program's days are routines: a
/// change to either reloads the list Home and the Routines tab show.
class RoutineStore extends ChangeNotifier {
  /// [programs] defaults to the one on [_repo]'s database. With [prefs], a
  /// deleted routine stays in Recently deleted ([recentlyDeleted]).
  RoutineStore(this._repo, {ProgramRepository? programs, SharedPreferences? prefs, this.fileLoose = true})
      : _programRepo = programs ?? _repo.programs,
        _prefs = prefs;

  /// The name [load] gives the program holding the routines in no folder
  /// ([ProgramRepository.fileLoose]). Stored in English, so phones in two
  /// languages write the same name, and shown in the lifter's ([programs]).
  static const mineProgramName = 'My workouts';

  /// Whether [load] files each routine in no program in one (owner, 4 Dec:
  /// Routines went; [ProgramRepository.fileLoose]). False leaves them as
  /// they are, for the folder code's own tests until folders go.
  final bool fileLoose;

  final RoutineRepository _repo;
  final ProgramRepository _programRepo;
  final SharedPreferences? _prefs;

  /// Where [recentlyDeleted] is kept: on this phone only, not in a backup
  /// (`PreferencesSection` has no `routines.` prefix) and cleared by Erase
  /// all data.
  static const deletedKey = 'routines.deleted';

  /// How long a deleted routine stays in Recently deleted: as long as a
  /// workout does (F193).
  static const deletedRetention = SessionRepository.deletedRetention;

  List<DeletedRoutine> _deleted = const [];

  /// Routines deleted in the last [deletedRetention], the newest first,
  /// each to put back after its Undo is gone ([restoreDeleted]). A deleted
  /// workout gets 30 days; a routine, which takes longer to build again,
  /// got only the 5 s of its Undo (F193).
  List<DeletedRoutine> get recentlyDeleted => _deleted;

  /// Whether deleted routines are kept ([recentlyDeleted]).
  bool get keepsDeleted => _prefs != null;

  List<Routine> _routines = const [];
  Map<String, List<RoutineExercise>> _items = const {};

  /// Every program as read, "My workouts" in English ([mineProgramName]),
  /// and those with a day at that read.
  List<Program> _read = const [];
  Set<String> _withDays = const {};

  /// [_read] with "My workouts" in the lifter's language (the name it got,
  /// [_namedIn]), and as [programs] lists them.
  List<Program> _named = const [];
  List<Program> _listed = const [];
  String? _namedIn;
  bool _loaded = false;

  List<Routine> get routines => _routines;
  bool get loaded => _loaded;
  List<RoutineExercise> itemsFor(String routineId) => _items[routineId] ?? const [];

  /// Every program enrolled in, the newest first, "My workouts" in the
  /// lifter's language now (a switch of language reloads nothing). Not one
  /// that never ran and has no day left (its routines all moved to programs
  /// of their own): nothing to show, nothing it would run. [findProgram]
  /// still finds it, for an Undo that puts one back.
  List<Program> get programs {
    _name();
    return _listed;
  }

  void _name() {
    final mine = tr('My workouts');
    if (mine == _namedIn) return;
    _namedIn = mine;
    _named = [for (final p in _read) p.name == mineProgramName ? p.copyWith(name: mine) : p];
    _listed = [
      for (final p in _named)
        if (!p.neverRan || _withDays.contains(p.id)) p,
    ];
  }

  /// The program running now; null when none is.
  Program? get activeProgram {
    for (final p in programs) {
      if (p.isActive) return p;
    }
    return null;
  }

  Program? findProgram(String? id) {
    if (id == null) return null;
    _name();
    for (final p in _named) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// The programs holding the lifter's own routines (owner, 4 Dec: filed
  /// at [load]): "My workouts" and the former folders, until the lifter
  /// starts one ([Program.neverRan]). With no program running, Up next
  /// rotates through their days as it did through the routines in no
  /// program (`NextWorkout.resolve`).
  Set<String> get ownProgramIds => {
        for (final p in programs)
          if (p.neverRan) p.id,
      };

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
  /// ([ProgramRepository.endAllButNewest]). A routine in no program is
  /// filed in one (owner, 4 Dec: Routines went): its folder's, or "My
  /// workouts" ([ProgramRepository.fileLoose]).
  Future<void> load() async {
    try {
      final ended = await _programRepo.endAllButNewest();
      if (ended > 0) debugPrint('Ended $ended program(s) running beside a newer one');
    } catch (e) {
      // The newest still leads Up next; the others read as running until
      // the next load.
      debugPrint('Programs not tidied: $e');
    }
    if (fileLoose) {
      try {
        await _programRepo.fileLoose(mineName: mineProgramName);
      } catch (e) {
        // The Routines tab still lists them, apart, until a load files them.
        debugPrint('Routines not filed in programs: $e');
      }
    }
    _routines = await _repo.getAll();
    _items = await _repo.getAllItemsByRoutine();
    _withDays = {for (final r in _routines) ?r.programId};
    _read = await _programRepo.getAll();
    _namedIn = null;
    await _readDeleted();
    await _dropRestoredElsewhere();
    _loaded = true;
    notifyListeners();
  }

  /// [recentlyDeleted] as kept, without those past [deletedRetention].
  Future<void> _readDeleted() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final now = clock.now();
    try {
      final all = [
        for (final e in (jsonDecode(prefs.getString(deletedKey) ?? '[]') as List).cast<Map<String, Object?>>())
          DeletedRoutine._fromJson(e),
      ];
      _deleted = [for (final d in all) if (now.difference(d.deletedAt) < deletedRetention) d];
      if (_deleted.length != all.length) await _writeDeleted();
    } catch (e) {
      debugPrint('Recently deleted routines not read: $e');
      _deleted = const [];
    }
  }

  /// Drops from [recentlyDeleted] each routine back in the list as a copy
  /// restored elsewhere: by another phone's Recently deleted, or by an AI
  /// app's restore_routine (functions/src/mcp/routines.ts). A copy keeps
  /// the routine's name and `created_at` under a new id
  /// ([RoutineRepository.restoreCopy] and the server alike), so a second
  /// Restore here would bring it back twice.
  Future<void> _dropRestoredElsewhere() async {
    if (_deleted.isEmpty) return;
    final here = {for (final r in _routines) (r.name, r.createdAt.millisecondsSinceEpoch): r.id};
    await _dropDeleted({
      for (final d in _deleted)
        if (here[(d.name, d._row['created_at'])] case final id? when id != d.id) d.id,
    });
  }

  Future<void> _writeDeleted() async =>
      _prefs?.setString(deletedKey, jsonEncode([for (final d in _deleted) d._toJson()]));

  /// Keeps each routine [removed] took in [recentlyDeleted], deleted at
  /// [at] (now) by device [by] (null: this phone).
  Future<void> _keepDeleted(RemovedRoutines removed, {DateTime? at, String? by}) async {
    if (_prefs == null || removed.routines.isEmpty) return;
    final when = at ?? clock.now();
    final gone = {for (final r in removed.routines) r['id']};
    _deleted = [
      for (final r in removed.each) DeletedRoutine._(r, when, by),
      for (final d in _deleted) if (!gone.contains(d.id)) d,
    ]..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    try {
      await _writeDeleted();
    } catch (e) {
      // Undo still has it; only the 30 days are lost.
      debugPrint('Deleted routine not kept: $e');
    }
  }

  /// Keeps routines another device deleted ([deletes], from a sync's pull)
  /// in [recentlyDeleted], as this phone had them just before, so Restore
  /// brings them back here as it does one deleted here: as a copy under a
  /// new id ([restoreDeleted]), since the delete is final in the account.
  /// Each says where it went ([DeletedRoutine.deletedBy]). Keeping them
  /// writes nothing to the database, so nothing goes back up.
  Future<void> keepDeletedElsewhere(Iterable<RoutineDeletedElsewhere> deletes) async {
    if (_prefs == null) return;
    final now = clock.now();
    for (final d in deletes) {
      final at = DateTime.fromMillisecondsSinceEpoch(d.deletedAtMs);
      // Past its 30 days already (a phone that was off for a month).
      if (now.difference(at) >= deletedRetention) continue;
      await _keepDeleted(RemovedRoutines.fromJson(d.removed), at: at, by: d.deviceId);
    }
    notifyListeners();
  }

  /// Drops routines [ids] from [recentlyDeleted]: they are back.
  Future<void> _dropDeleted(Set<Object?> ids) async {
    if (_prefs == null || !_deleted.any((d) => ids.contains(d.id))) return;
    _deleted = [for (final d in _deleted) if (!ids.contains(d.id)) d];
    try {
      await _writeDeleted();
    } catch (e) {
      // Shown no more; read back at the next launch, where Restore makes a
      // second copy at worst.
      debugPrint('Recently deleted routines not written: $e');
    }
  }

  /// Puts [deleted] back from Recently deleted, as a new routine
  /// ([RoutineRepository.restoreCopy]): in its folder if [folders] still
  /// has it, in its program if that is still here, else at the end of My
  /// routines. Returns the routine, and the workouts that name it again.
  Future<(Routine?, Iterable<String>)> restoreDeleted(DeletedRoutine deleted, {Set<String> folders = const {}}) async {
    final ids = await _repo.restoreCopy(deleted.removed, const Uuid().v4, folders: folders);
    await _dropDeleted({deleted.id});
    await load();
    return (find(ids.firstOrNull), deleted.removed.sessions.keys);
  }

  /// Removes [deleted] from Recently deleted now, for good.
  Future<void> forgetDeleted(DeletedRoutine deleted) async {
    await _dropDeleted({deleted.id});
    notifyListeners();
  }

  int _saves = 0;
  String? _lastSaved;

  /// How many routines [save] has saved since launch, and the last one's
  /// id ([lastSavedId]): how a caller that opened the routine builder finds
  /// the routine it saved (`newRoutineInFolder`). A routine added another
  /// way, a shared one ([addShared]) or one a sync brings, doesn't count.
  int get saveCount => _saves;
  String? get lastSavedId => _lastSaved;

  Future<void> save(Routine routine, List<RoutineExercise> items) async {
    await _repo.save(routine, items);
    _saves++;
    _lastSaved = routine.id;
    await load();
  }

  /// Saves a routine someone shared ("Add a shared routine") as [save]
  /// does, but not as one the lifter saved ([saveCount]): it can be added
  /// over the routine builder, from a file opened in another app. With
  /// [reload] false the caller [load]s after the last of several: saved
  /// last first (each goes to the top of the list), they are then filed in
  /// a program together, in the order shared, not one by one in the order
  /// saved ([ProgramRepository.fileLoose]).
  Future<void> addShared(Routine routine, List<RoutineExercise> items, {bool reload = true}) async {
    await _repo.save(routine, items);
    if (reload) await load();
  }

  /// Deletes the routine, and returns what went, for [restore] (Undo). A
  /// program left with no days ends (roadmap §4.11), in the same
  /// transaction. The routine leaves the list at once, before anything is
  /// written: a card swiped away must not be built again. If the delete
  /// fails, the list is read back and the error rethrown.
  Future<RemovedRoutines> delete(String routineId) async {
    _routines = [for (final r in _routines) if (r.id != routineId) r];
    notifyListeners();
    try {
      final removed = await _repo.deleteForUndo([routineId]);
      await _keepDeleted(removed);
      return removed;
    } finally {
      await load();
    }
  }

  /// Puts back what [delete] or [deleteProgram] took away (Undo): the
  /// routines with their exercises, rest plans, folder and place in the
  /// list, their workouts' link to them, and the program
  /// ([RoutineRepository.restore]). Signed in, the Undo wins over its own
  /// delete, as a workout's does ([forgetDeletes]).
  Future<void> restore(RemovedRoutines removed) async {
    try {
      if (await forgetDeletes?.call(removed) ?? true) {
        await _repo.restore(removed);
      } else {
        // The delete reached the account before the Undo (a sync ran
        // between): final there, so they come back under new ids, as from
        // Recently deleted, and a deleted program with them.
        await _repo.restoreCopy(removed, const Uuid().v4, folders: {for (final r in _routines) ?r.folder});
      }
      await _dropDeleted({for (final r in removed.routines) r['id']});
    } finally {
      await load();
    }
  }

  /// Set by sync (`SyncController`): before [restore] writes an Undo back,
  /// forgets the deletes it undoes that never left this phone, which the
  /// next push would otherwise send, taking the routines away again. False
  /// when they reached the account already (`SyncEngine.forgetUnsentDeletes`).
  Future<bool> Function(RemovedRoutines removed)? forgetDeletes;

  /// The folders ("For Mona") a coach makes a client's days in, set in
  /// `main` from `CoachSendMemory.clientFolders`. Those days are the
  /// client's, not the coach's own training: the Programs tab, Move to,
  /// the Start sheet and Change leave them out.
  Set<String> Function() clientFolders = _noFolders;
  static Set<String> _noFolders() => const {};

  /// Whether [p] holds a client's days: not yet run, named for a client folder.
  bool isClientProgram(Program p) =>
      p.neverRan && clientFolders().any((f) => FolderNames.same(f, p.name));

  /// Whether [r] is a day made for a client.
  bool isClientDay(Routine r) {
    final p = findProgram(r.programId);
    if (p != null) return isClientProgram(p);
    final folder = r.folder;
    return folder != null && clientFolders().any((f) => FolderNames.same(f, folder));
  }

  /// [routines] without the days made for clients.
  List<Routine> get ownRoutines => [for (final r in routines) if (!isClientDay(r)) r];

  /// Renames routine [id] (its ⋯ › Rename); nothing else about it changes.
  /// The list changes at once; if saving fails it is read back and the
  /// error rethrown. A blank name throws an [ArgumentError].
  Future<void> rename(String id, String name) async {
    final routine = find(id);
    if (routine == null) return;
    _routines = [for (final r in _routines) r.id == id ? r.copyWith(name: name) : r];
    notifyListeners();
    try {
      await _repo.rename(id, name);
    } finally {
      await load();
    }
  }

  /// Starts [program] with [days] as its routines (day 0 first), ending the
  /// one running now, all in one transaction ([ProgramRepository.enroll]).
  /// On a failure nothing changed, and the error is rethrown.
  Future<void> enroll(Program program, List<ProgramDay> days) async {
    await _programRepo.enroll(program, days);
    await load();
  }

  /// Adds [days] after running program [programId]'s last day
  /// ([ProgramRepository.addDays]): a block's next week.
  Future<void> addProgramDays(String programId, List<ProgramDay> days, {DateTime? at}) async {
    try {
      await _programRepo.addDays(programId, days, at: at);
    } finally {
      await load();
    }
  }

  /// Ends program [id]; its routines stay, still its days.
  Future<void> endProgram(String id, {DateTime? at}) async {
    await _programRepo.end(id, at: at);
    await load();
  }

  /// Runs ended program [id] again (Start again, End program's Undo): the
  /// one running now ends ([ProgramRepository.resume]).
  Future<void> resumeProgram(String id, {DateTime? at}) async {
    try {
      await _programRepo.resume(id, at: at);
    } finally {
      await load();
    }
  }

  /// Starts the lifter's own program [name] (the program editor) with
  /// routines [dayIds] as its days, day 0 first, ending the one running now,
  /// in one transaction ([ProgramRepository.create]): it then runs as a
  /// starter program does (Up next rotates through it, its section, End
  /// program). [daysPerWeek] is what the lifter said, if anything
  /// ([Program.daysPerWeek]). Returns the program; on a failure nothing
  /// changed and the error is rethrown.
  Future<Program> createProgram(String name, List<String> dayIds,
      {int? daysPerWeek, DateTime? now}) async {
    final program = Program(
      id: const Uuid().v4(),
      templateId: Program.customTemplate(daysPerWeek: daysPerWeek),
      name: name,
      startedAt: now ?? DateTime.now(),
    );
    await _programRepo.create(program, dayIds);
    await load();
    return findProgram(program.id) ?? program;
  }

  /// Saves the program editor's changes to [program] (its name, and its
  /// template for the days a week of the lifter's own) and makes routines
  /// [dayIds] its days in that order; days taken out go to My workouts
  /// ([ProgramRepository.update]). Taken out of My workouts itself, where
  /// nothing comes after, they are deleted, and stay in Recently deleted
  /// ([delete]'s 30 days).
  Future<void> updateProgram(Program program, List<String> dayIds) async {
    try {
      if (isMyWorkouts(program)) {
        final out = [
          for (final r in routinesIn(program.id))
            if (!dayIds.contains(r.id)) r.id,
        ];
        if (out.isNotEmpty) await _keepDeleted(await _repo.deleteForUndo(out));
      }
      await _programRepo.update(program, dayIds);
    } finally {
      await load();
    }
  }

  /// Whether [program] is My workouts, where the routines in no program go
  /// ([ProgramRepository.isMyWorkouts]): renamed or not, started or not.
  bool isMyWorkouts(Program? program) => ProgramRepository.isMyWorkouts(program?.id);

  /// Renames program [id] (its ⋯ › Rename). A blank name throws an
  /// [ArgumentError].
  Future<void> renameProgram(String id, String name) async {
    try {
      await _programRepo.rename(id, name);
    } finally {
      await load();
    }
  }

  /// Deletes program [id] (its ⋯ › Delete program) and returns what went,
  /// for [restore] (Undo). Its days stay, filed in My workouts at [load]
  /// (never in a program made again from a folder they came from:
  /// `RoutineRepository.removeIn`), unless [withRoutines]: then they go
  /// too, as My workouts' always do (`DeleteProgramSheet`). No workout is
  /// deleted either way.
  Future<RemovedRoutines> deleteProgram(String id, {bool withRoutines = false}) async {
    try {
      final removed = await _programRepo.deleteForUndo(id, withRoutines: withRoutines);
      // Its routines, when they went too, stay in Recently deleted (F193).
      await _keepDeleted(removed);
      return removed;
    } finally {
      await load();
    }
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

  /// Whether [r] is the lifter's own, so it can be filed in a folder: not a
  /// day of a program the store knows (that shows with its program whatever
  /// its folder says; `RoutineSection.group`).
  bool isOwn(Routine r) => r.programId == null || findProgram(r.programId) == null;

  /// Whether [r] is a day of a program that ended: its ⋯ › Move to…
  /// files it, which takes it out of the program ([moveToFolder]).
  bool isEndedDay(Routine r) => r.programId != null && findProgram(r.programId)?.isActive == false;

  /// Whether [r] is the one day the running program has left: it stays,
  /// as a program doesn't run with no day (End program is for that). Any
  /// other routine can be moved to a folder or another program ([canMove]).
  bool isOnlyRunningDay(Routine r) {
    final program = isOwn(r) ? null : findProgram(r.programId);
    return program != null && program.isActive && routinesIn(program.id).length == 1;
  }

  /// Whether [r] can go to a folder or another program (its ⋯ › Move to…,
  /// a drag into another section): all but [isOnlyRunningDay]. A program
  /// day that goes keeps its exercises and workouts; the program's
  /// rotation goes on without it, and a training-max program's raise and
  /// cycle no longer count it.
  bool canMove(Routine r) => !isOnlyRunningDay(r);

  /// Where [r] can go with its ⋯ › Move to… (owner, 4 Dec: programs only):
  /// every program with days but its own, the running one first, then the
  /// others newest first, as the Routines tab lists them. None when it
  /// can't move ([canMove]).
  List<Program> moveTargets(Routine r) {
    if (!canMove(r)) return const [];
    final from = isOwn(r) ? null : r.programId;
    final withDays = {for (final d in _routines) ?d.programId};
    bool target(Program p) => p.id != from && withDays.contains(p.id) && !isClientProgram(p);
    return [
      for (final p in programs) if (p.isActive && target(p)) p,
      for (final p in programs) if (!p.isActive && target(p)) p,
    ];
  }

  /// The folders the lifter's own routines are filed in (not those only a
  /// program day names), as stored.
  Set<String> get folderNames => {
        for (final r in _routines)
          if (isOwn(r)) ?r.folder,
      };

  /// The lifter's own routines in folder [folder] (null: "My routines"), in
  /// list order.
  List<Routine> routinesInFolder(String? folder) =>
      [for (final r in _routines) if (isOwn(r) && r.folder == folder) r];

  /// Files routines [ids] in [folder] (null: "My routines"). A program day
  /// among them leaves its program to be filed (its ⋯ › Move to…, or a
  /// drag out of its section), the days left closing up, but not the one
  /// day a running program has left ([canMove]). They go before routine
  /// [before] when it is in that folder, else after the folder's last
  /// routine (where they are already, for an empty one). The list changes
  /// at once, as in [reorder]; if saving fails, it returns to what was
  /// saved and the error is rethrown.
  Future<void> moveToFolder(Iterable<String> ids, String? folder, {String? before}) async {
    final moving = {
      for (final id in ids)
        if (find(id) case final r? when canMove(r)) id,
    };
    if (moving.isEmpty) return;
    final leaving = {for (final id in moving) if (!isOwn(find(id)!)) id};
    final order = orderAfterMove(_routines, moving,
        inTarget: (r) => isOwn(r) && r.folder == folder, before: before);
    final byId = {for (final r in _routines) r.id: r};
    final moved = [
      for (final id in order ?? [for (final r in _routines) r.id])
        if (byId[id] case final r?)
          !moving.contains(id)
              ? r
              : leaving.contains(id)
                  ? r.copyWith(folder: () => folder, programId: () => null, programDay: () => null)
                  : r.copyWith(folder: () => folder),
    ];
    _routines = moved;
    notifyListeners();
    try {
      await _repo.setFolder(moving, folder, order: order, leaving: leaving);
    } finally {
      await load();
    }
  }

  /// Puts routines [moveToFolder] or [moveToProgram] moved back where they
  /// were: in their programs at their days (or in none, `programId` null)
  /// and in their folders, with the list in [order] (Move to…'s Undo).
  /// Those whose program is gone are left alone.
  Future<void> rejoinPrograms(Map<String, ({String? programId, int? day, String? folder})> days,
      {List<String>? order}) async {
    final known = {
      for (final MapEntry(key: id, value: d) in days.entries)
        if (find(id) != null && (d.programId == null || findProgram(d.programId) != null)) id: d,
    };
    if (known.isEmpty) return;
    try {
      await _repo.rejoinPrograms(known, order: order);
    } finally {
      await load();
    }
  }

  /// Makes routine [id] a day of program [programId] (its ⋯ › Move to…, a
  /// drag onto the program's section): before day [before] when that is
  /// one of the program's, else its last day. A day of another program
  /// leaves that one, which goes on without it ([canMove]: never the one
  /// day a running program has left). Its exercises, workouts, folder and
  /// place in the list stay ([RoutineRepository.joinProgram]). The list
  /// changes at once, as in [reorder]; if saving fails, it returns to what
  /// was saved and the error is rethrown. Returns whether it moved.
  Future<bool> moveToProgram(String id, String programId, {String? before}) async {
    final routine = find(id);
    if (routine == null || findProgram(programId) == null) return false;
    if (routine.programId == programId && !isOwn(routine)) return false;
    if (!canMove(routine)) return false;
    final from = isOwn(routine) ? null : routine.programId;
    final days = [for (final r in routinesIn(programId)) r.id];
    final at = before == null ? -1 : days.indexOf(before);
    days.insert(at < 0 ? days.length : at, id);
    final left = from == null ? const <String>[] : [for (final r in routinesIn(from)) if (r.id != id) r.id];
    final dayOf = {
      for (final (day, id) in days.indexed) id: day,
      for (final (day, id) in left.indexed) id: day,
    };
    _routines = [
      for (final r in _routines)
        r.id == id
            ? r.copyWith(programId: () => programId, programDay: () => dayOf[id])
            : dayOf.containsKey(r.id)
                ? r.copyWith(programDay: () => dayOf[r.id])
                : r,
    ];
    notifyListeners();
    try {
      return await _repo.joinProgram(id, programId, before: before);
    } finally {
      await load();
    }
  }

  /// The whole list's order once [moving] join the routines [inTarget]:
  /// before [before] if it is one of them, else right after the last of
  /// them, keeping [moving] in their list order. Null when nothing needs to
  /// move: the target is empty (or holds only [moving]), so its routines'
  /// places are theirs already.
  @visibleForTesting
  static List<String>? orderAfterMove(List<Routine> list, Set<String> moving,
      {required bool Function(Routine r) inTarget, String? before}) {
    final rest = [for (final r in list) if (!moving.contains(r.id)) r];
    final movers = [for (final r in list) if (moving.contains(r.id)) r.id];
    var at = -1;
    if (before != null && !moving.contains(before)) {
      at = rest.indexWhere((r) => r.id == before && inTarget(r));
    }
    if (at < 0) {
      final last = rest.lastIndexWhere(inTarget);
      if (last < 0) return null;
      at = last + 1;
    }
    final ids = [for (final r in rest) r.id];
    ids.insertAll(at, movers);
    return ids;
  }

  /// Saves a copy of [routine], with its exercises and targets, right
  /// after it in the list, named "[routine] (copy)" (in the lifter's
  /// language), in the same folder. One of the lifter's own routines,
  /// filed in a program that never ran (owner, 4 Dec: My workouts, a
  /// folder's), is copied into it as the next day. A plan's day (running,
  /// ended, a coach's) is copied as the lifter's own, in no folder: filed
  /// in My workouts at [load], never into the plan, which the plan's next
  /// version (a coach's) or its End then leave alone. Returns the copy.
  Future<Routine> duplicate(Routine routine, {DateTime? now}) async {
    const uuid = Uuid();
    final program = isOwn(routine) ? null : findProgram(routine.programId);
    final mine = program == null || program.neverRan;
    final copy = Routine(
      id: uuid.v4(),
      name: tr('{0} (copy)', [routine.name]),
      createdAt: now ?? DateTime.now(),
      folder: mine ? routine.folder : null,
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
    if (program != null && program.neverRan) {
      final days = routinesIn(program.id);
      final at = days.indexWhere((r) => r.id == routine.id);
      try {
        await _repo.joinProgram(copy.id, program.id,
            before: at >= 0 && at + 1 < days.length ? days[at + 1].id : null);
      } catch (e) {
        // Filed by its folder at the load below instead: still a copy.
        debugPrint('Duplicate of ${routine.id} not made a day of ${program.id}: $e');
      }
    }
    await load();
    return copy;
  }
}

/// A routine in Recently deleted ([RoutineStore.recentlyDeleted]): what its
/// delete took ([RemovedRoutines.each]) and when.
class DeletedRoutine {
  const DeletedRoutine._(this.removed, this.deletedAt, [this.deletedBy]);

  factory DeletedRoutine._fromJson(Map<String, Object?> json) => DeletedRoutine._(
      RemovedRoutines.fromJson(json['removed'] as Map<String, Object?>),
      DateTime.fromMillisecondsSinceEpoch(json['deleted_at'] as int),
      json['deleted_by'] as String?);

  final RemovedRoutines removed;
  final DateTime deletedAt;

  /// The device that deleted it, when not this phone: another phone's
  /// install id, or `mcp` for an AI app ([deletedByAiApp]). Kept by sync
  /// ([RoutineStore.keepDeletedElsewhere]).
  final String? deletedBy;

  /// Deleted by an AI app (Claude, ChatGPT) through the MCP server.
  bool get deletedByAiApp => deletedBy != coachDevice && nonPhoneWriters.contains(deletedBy);

  /// Replaced by a coach's newer version of a program (`coach`).
  bool get deletedByCoach => deletedBy == coachDevice;

  /// Who removed it, as Recently deleted says it; null when this phone did.
  String? get deletedNote => deletedByCoach
      ? tr('Replaced by your coach')
      : deletedByAiApp
          ? tr('Deleted by an AI app')
          : deletedBy != null
              ? tr('Deleted on another device')
              : null;

  Map<String, Object?> get _row => removed.routines.single;

  /// The deleted routine's id (its copy, once restored, has a new one).
  String get id => _row['id'] as String;
  String get name => _row['name'] as String;
  String? get folder => _row['folder'] as String?;
  String? get programId => _row['program_id'] as String?;
  int get exerciseCount => removed.items.length;

  Map<String, Object?> _toJson() => {
        'removed': removed.toJson(),
        'deleted_at': deletedAt.millisecondsSinceEpoch,
        if (deletedBy != null) 'deleted_by': deletedBy,
      };
}
