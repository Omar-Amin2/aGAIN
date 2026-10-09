import 'dart:convert';

import '../models/program.dart';
import '../models/routine.dart';

/// What a section of the Routines tab holds.
enum RoutineSectionKind {
  /// One program's days ("Starter Full Body · 2"), running or ended.
  program,

  /// A folder the lifter made (`routines.folder`).
  folder,

  /// The lifter's own routines in no folder.
  mine,
}

/// One collapsible section of the Routines tab (hevy-reference H15): a
/// program's days, a folder, or "My routines", with its routines in list
/// order.
class RoutineSection {
  const RoutineSection._({
    required this.key,
    required this.kind,
    required this.title,
    required this.routines,
    this.program,
  });

  /// Stable across launches: what `RoutineSectionsStore` keeps the collapse
  /// state under (`program:<id>`, `folder:<name>`, `mine`).
  final String key;
  final RoutineSectionKind kind;

  /// The program's or folder's name, or "My routines".
  final String title;

  /// In the order the list shows them: a program's by day, the rest by
  /// `routines.position`.
  final List<Routine> routines;

  /// The program of a [RoutineSectionKind.program] section.
  final Program? program;

  static const mineKey = 'mine';
  static const mineTitle = 'My routines';

  static String programKey(String programId) => 'program:$programId';

  /// The longest folder name, in UTF-8 bytes, kept in its key as it is:
  /// with `folder:` it stays within Hive's 255.
  static const maxFolderKeyBytes = 200;

  /// A folder's key. Hive stores a key's length in one byte, of its UTF-8
  /// bytes rather than its characters (an Arabic letter is two bytes, an
  /// emoji four), and a longer key breaks the box. So a name over
  /// [maxFolderKeyBytes] bytes is keyed by a hash of it (FNV-1a, the same on
  /// every run).
  static String folderKey(String folder) {
    if (utf8.encode(folder).length <= maxFolderKeyBytes) return 'folder:$folder';
    var hash = 0x811c9dc5;
    for (final unit in folder.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'folder:#${hash.toRadixString(16)}';
  }

  /// The header: "Starter Full Body · 2".
  String get label => '$title · ${routines.length}';

  /// An ended program starts collapsed: its days are the lifter's to keep,
  /// but no longer what they train. Everything else starts open.
  bool get collapsedByDefault => program != null && !program!.isActive;

  /// [routines] (in the store's order: program days first, then the
  /// lifter's own by position) in sections: one per program with days left
  /// (running first, then ended ones, as the list orders them), then one
  /// per folder (in the order their first routine comes), then "My
  /// routines" for the rest, when there are any. A routine whose program
  /// [programs] doesn't know is the lifter's own; a program day shows with
  /// its program whatever its folder says.
  static List<RoutineSection> group(List<Routine> routines, List<Program> programs) {
    final byId = {for (final p in programs) p.id: p};
    final programDays = <String, List<Routine>>{};
    final folders = <String, List<Routine>>{};
    final mine = <Routine>[];
    for (final r in routines) {
      final programId = r.programId;
      if (programId != null && byId.containsKey(programId)) {
        programDays.putIfAbsent(programId, () => []).add(r);
      } else if (r.folder case final folder?) {
        folders.putIfAbsent(folder, () => []).add(r);
      } else {
        mine.add(r);
      }
    }
    // Running first, then in the list's own order (newest ended first).
    final programIds = [
      for (final id in programDays.keys)
        if (byId[id]!.isActive) id,
      for (final id in programDays.keys)
        if (!byId[id]!.isActive) id,
    ];
    int byDay(Routine a, Routine b) {
      final c = (a.programDay ?? 0).compareTo(b.programDay ?? 0);
      return c != 0 ? c : routines.indexOf(a).compareTo(routines.indexOf(b));
    }
    return [
      for (final id in programIds)
        RoutineSection._(
          key: programKey(id),
          kind: RoutineSectionKind.program,
          title: byId[id]!.name,
          routines: List.unmodifiable(programDays[id]!..sort(byDay)),
          program: byId[id],
        ),
      for (final MapEntry(key: name, value: list) in folders.entries)
        RoutineSection._(
          key: folderKey(name),
          kind: RoutineSectionKind.folder,
          title: name,
          routines: List.unmodifiable(list),
        ),
      if (mine.isNotEmpty)
        RoutineSection._(
          key: mineKey,
          kind: RoutineSectionKind.mine,
          title: mineTitle,
          routines: List.unmodifiable(mine),
        ),
    ];
  }

  /// The keys [group] could give for [routines] and [programs] now, every
  /// section counted whether shown or not: what `RoutineSectionsStore.prune`
  /// keeps.
  static Set<String> keysFor(List<Routine> routines, List<Program> programs) =>
      {for (final s in group(routines, programs)) s.key, mineKey};
}
