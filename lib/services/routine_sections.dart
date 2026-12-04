import 'dart:convert';

import '../models/program.dart';
import '../models/routine.dart';
import '../l10n/l10n.dart';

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
  /// but no longer what they train. Everything else starts open, one that
  /// never ran too ([Program.neverRan]: the lifter's routines, filed).
  bool get collapsedByDefault => program != null && !program!.isActive && !program!.neverRan;

  /// [routines] (in the store's order: program days first, then the
  /// lifter's own by position) in sections: one per program with days left
  /// (running first, then ended ones, as the list orders them), then one
  /// per folder, in the lifter's [folderOrder] (A–Z without one, and for
  /// those it doesn't list, after them; [FolderNames.ordered]), then "My
  /// routines" for the rest, when there are any or there is a folder
  /// (Hevy's default section: a routine dragged out of the last folder needs
  /// somewhere to go). [folders] are the folders the lifter keeps
  /// (`RoutineSectionsStore`): one with no routines in it is a section too,
  /// empty. A routine whose program [programs] doesn't know is the lifter's
  /// own; a program day shows with its program whatever its folder says.
  static List<RoutineSection> group(List<Routine> routines, List<Program> programs,
      {Iterable<String> folders = const [], List<String> folderOrder = const []}) {
    final byId = {for (final p in programs) p.id: p};
    final programDays = <String, List<Routine>>{};
    final filed = <String, List<Routine>>{};
    final mine = <Routine>[];
    for (final r in routines) {
      final programId = r.programId;
      if (programId != null && byId.containsKey(programId)) {
        programDays.putIfAbsent(programId, () => []).add(r);
      } else if (r.folder case final folder?) {
        filed.putIfAbsent(folder, () => []).add(r);
      } else {
        mine.add(r);
      }
    }
    for (final name in folders) {
      filed.putIfAbsent(name, () => []);
    }
    final folderNames = FolderNames.ordered(filed.keys, folderOrder);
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
      for (final name in folderNames)
        RoutineSection._(
          key: folderKey(name),
          kind: RoutineSectionKind.folder,
          title: name,
          routines: List.unmodifiable(filed[name]!),
        ),
      if (mine.isNotEmpty || folderNames.isNotEmpty)
        RoutineSection._(
          key: mineKey,
          kind: RoutineSectionKind.mine,
          title: tr(mineTitle),
          routines: List.unmodifiable(mine),
        ),
    ];
  }

  /// The keys [group] could give for [routines], [programs] and [folders]
  /// now, every section counted whether shown or not: what
  /// `RoutineSectionsStore.prune` keeps.
  static Set<String> keysFor(List<Routine> routines, List<Program> programs,
          {Iterable<String> folders = const []}) =>
      {for (final s in group(routines, programs, folders: folders)) s.key, mineKey};

  bool get isEmpty => routines.isEmpty;

  /// Whether a routine moved here (Move to…, a drag) is filed in a folder:
  /// a folder or "My routines". One moved to a program becomes its day.
  bool get takesRoutines => kind != RoutineSectionKind.program;

  /// The folder a routine filed here has: the title for a folder, null for
  /// "My routines" (and a program, which [takesRoutines] rules out).
  String? get folder => kind == RoutineSectionKind.folder ? title : null;
}

/// What a folder may be called (hevy-reference H15, `routines.folder`).
abstract final class FolderNames {
  /// The longest name the folder sheets take, in characters (runes here:
  /// an emoji is one). At four UTF-8 bytes a rune at most, any such name
  /// stays within [RoutineSection.maxFolderKeyBytes], so its key is the
  /// name itself.
  static const maxLength = 40;

  /// [raw] as it is stored: trimmed, with each run of white space one space.
  static String clean(String raw) => raw.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Same name to the lifter: case doesn't count.
  static bool same(String a, String b) => clean(a).toLowerCase() == clean(b).toLowerCase();

  /// A–Z, case not counting, then as written (so "arms" and "Arms" keep
  /// one order).
  static int compare(String a, String b) {
    final c = a.toLowerCase().compareTo(b.toLowerCase());
    return c != 0 ? c : a.compareTo(b);
  }

  /// [names] in the lifter's [order] (Reorder folders); those it doesn't
  /// list (made since) after them, A–Z. All A–Z without an order.
  static List<String> ordered(Iterable<String> names, List<String> order) {
    final place = <String, int>{};
    for (final (i, name) in order.indexed) {
      place.putIfAbsent(name, () => i);
    }
    return names.toList()
      ..sort((a, b) => switch ((place[a], place[b])) {
            (final x?, final y?) => x.compareTo(y),
            (_?, null) => -1,
            (null, _?) => 1,
            _ => compare(a, b),
          });
  }

  /// Why [raw] can't name a folder, given the folders there are
  /// ([existing]); null when it can. [renaming] is the folder being renamed,
  /// which may keep its name in another case.
  static String? problem(String raw, Iterable<String> existing, {String? renaming}) {
    final name = clean(raw);
    if (name.isEmpty) return tr('Give the folder a name.');
    if (same(name, RoutineSection.mineTitle) || same(name, tr(RoutineSection.mineTitle))) {
      return tr('"{0}" holds the routines in no folder. Pick another name.', [tr(RoutineSection.mineTitle)]);
    }
    // Kept as it is in its section's key, so its collapse state and an
    // empty folder fit a Hive key (RoutineSection.folderKey).
    if (name.runes.length > maxLength ||
        utf8.encode(name).length > RoutineSection.maxFolderKeyBytes) {
      return tr('That name is too long.');
    }
    for (final other in existing) {
      if (renaming != null && other == renaming) continue;
      if (same(other, name)) return tr('You already have a folder called "{0}".', [other]);
    }
    return null;
  }
}

/// What a program the lifter makes or renames may be called (the program
/// editor, a program's ⋯ › Rename). Programs may share a name, as two
/// installs of one starter program do; a section header still has to read.
abstract final class ProgramNames {
  /// The longest name, in characters (runes), as for folders.
  static const maxLength = FolderNames.maxLength;

  /// Why [raw] can't name a program; null when it can.
  static String? problem(String raw) {
    final name = FolderNames.clean(raw);
    if (name.isEmpty) return tr('Give the program a name.');
    if (FolderNames.same(name, RoutineSection.mineTitle) ||
        FolderNames.same(name, tr(RoutineSection.mineTitle))) {
      return tr('"{0}" holds the routines in no folder. Pick another name.', [tr(RoutineSection.mineTitle)]);
    }
    if (name.runes.length > maxLength) return tr('That name is too long.');
    return null;
  }
}

/// Names for routines (the builder's title, a routine's ⋯ › Rename).
abstract final class RoutineNames {
  /// Why [raw] can't name a routine; null when it can. Routines may share
  /// a name: a copy and its original do until one is renamed.
  static String? problem(String raw) =>
      FolderNames.clean(raw).isEmpty ? tr('Give the routine a name.') : null;

  /// "[base] N" for the smallest N from [from] that none of [taken] is
  /// called (case and spaces not counting): what a new routine is called
  /// until the lifter names it ("Routine 3", a program's "Day 2").
  static String suggest(String base, Iterable<String> taken, {int from = 1}) {
    final names = {for (final t in taken) FolderNames.clean(t).toLowerCase()};
    for (var n = from;; n++) {
      final name = '$base $n';
      if (!names.contains(name.toLowerCase())) return name;
    }
  }
}
