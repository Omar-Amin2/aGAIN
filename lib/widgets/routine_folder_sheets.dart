import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/program.dart';
import '../models/routine.dart';
import '../screens/routine_builder_screen.dart';
import '../services/routine_sections.dart';
import '../state/routine_folders.dart';
import '../state/routine_sections_store.dart';
import '../state/routine_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'training_max_raise_sheet.dart' show usesTrainingMax;
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// The Routines tab's folders (hevy-reference H15, §3.1): the sheets behind
/// New folder (the tab's Create › Folder, and Move to…'s own row), a
/// folder's ⋯ (Reorder folders, Rename, Add a routine, Delete; its Share is
/// with the routine share sheets) and a routine's ⋯ › Move to… (a folder or
/// a program). What they change goes through [RoutineFolders].

RoutineFolders _folders(BuildContext context) =>
    RoutineFolders(context.read<RoutineStore>(), context.read<RoutineSectionsStore>());

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// A folder New folder made: its name, and the routines moved into it.
typedef MadeFolder = ({String name, Set<String> moved});

/// "New folder": a name, and which of the lifter's routines move into it
/// ([moving] ticked to start with, and then the caller says what was made).
/// Completes with what it made, or null when closed.
Future<MadeFolder?> showNewFolderSheet(BuildContext context, {Set<String> moving = const {}}) =>
    showGlassSheet<MadeFolder>(context, builder: (_) => _NewFolderSheet(moving: moving));

/// What New folder made, for its snackbar.
String _madeText(MadeFolder made) => made.moved.isEmpty
    ? tr('Made the folder "{0}".', [made.name])
    : tr('Made "{0}" with {1}.', [made.name, plural(made.moved.length, 'routine')]);

/// A folder's ⋯ › Rename.
Future<void> showRenameFolderSheet(BuildContext context, String folder) =>
    showGlassSheet<void>(context, builder: (_) => _RenameFolderSheet(folder: folder));

/// A folder's ⋯ › Add a routine, and an empty section's "Add a routine" tile:
/// a new routine made in [folder] (null: "My routines"), or routines moved
/// into it.
Future<void> showAddToFolderSheet(BuildContext context, String? folder) async {
  final made = await showGlassSheet<bool>(context, builder: (_) => _AddToFolderSheet(folder: folder));
  if (made == true && context.mounted) await newRoutineInFolder(context, folder);
}

/// A folder's ⋯ › Reorder folders (Hevy's folder reorder by drag): the
/// folders in their order, each dragged by its handle; "Sort A–Z" goes back
/// to the order a new lifter has. Each change is saved as it is made.
Future<void> showReorderFoldersSheet(BuildContext context) =>
    showGlassSheet<void>(context, builder: (_) => const _ReorderFoldersSheet());

/// A routine's ⋯ › Move to… (owner request, 1.0.1): another program, where
/// it becomes the last day, "My routines", the other folders, or a new one.
/// A program day filed in a folder leaves its program; the one day a
/// running program has left has no Move to… ([RoutineStore.canMove]).
Future<void> showMoveToSheet(BuildContext context, Routine routine) async {
  final messenger = ScaffoldMessenger.of(context);
  final pick = await showGlassSheet<_Destination>(
      context, builder: (_) => _MoveToSheet(routine: routine));
  if (pick == null || !context.mounted) return;
  if (pick.program case final program?) {
    await moveRoutineToProgram(context, routine, program);
    return;
  }
  if (pick.isNew) {
    final folders = _folders(context);
    // Any of the lifter's routines may be ticked in the sheet.
    final before = folders.snapshot([routine.id, for (final r in folders.movable) r.id]);
    final made = await showNewFolderSheet(context, moving: {routine.id});
    if (made == null) return;
    // The lifter may have unticked it, or ticked others too.
    final text = made.moved.length == 1 && made.moved.contains(routine.id)
        ? tr('Moved {0} to {1}.', [routine.name, made.name])
        : _madeText(made);
    if (made.moved.isEmpty) {
      _say(messenger, text);
      return;
    }
    // Undo moves them back, and the folder goes if that empties it.
    showUndoSnack(
      messenger,
      text,
      undo: () async {
        await folders.putBack(MovedRoutines(
          folders: {
            for (final id in made.moved)
              if (before.folders.containsKey(id)) id: before.folders[id],
          },
          // A program day's program as it was, its other days too.
          days: before.days,
          order: before.order,
        ));
        if (folders.routines.routinesInFolder(made.name).isEmpty) await folders.delete(made.name);
      },
      failed: tr('Couldn\'t bring {0} back. Try again.',
          [made.moved.length == 1 ? routine.name : plural(made.moved.length, 'routine')]),
    );
    return;
  }
  await moveRoutines(context, [routine], pick.folder);
}

/// Files [routines] in [folder] (null: "My routines"), before routine
/// [before] or at the end, and says so with Undo, as the tab's other
/// changes have: a drag let go over a collapsed folder looks like the
/// routine vanished. Undo files them back at their places
/// ([RoutineFolders.putBack]). A failure says so.
Future<void> moveRoutines(BuildContext context, List<Routine> routines, String? folder,
    {String? before}) async {
  final messenger = ScaffoldMessenger.of(context);
  final folders = _folders(context);
  final where = folder ?? tr(RoutineSection.mineTitle);
  final what = routines.length == 1 ? routines.single.name : plural(routines.length, 'routine');
  try {
    final moved = await folders.moveForUndo([for (final r in routines) r.id], folder, before: before);
    showUndoSnack(
      messenger,
      tr('Moved {0} to {1}.', [what, where]),
      undo: () => folders.putBack(moved),
      failed: tr('Couldn\'t bring {0} back. Try again.', [what]),
    );
  } catch (e) {
    debugPrint('Move to folder: $e');
    _say(messenger, tr('Couldn\'t move it. Try again.'));
  }
}

/// Makes [routine] a day of [program], before day [before] or its last
/// ([RoutineFolders.moveToProgramForUndo]), and says so with Undo, which
/// puts it, and the days of the programs it left and joined, back as they
/// were. A failure says so.
Future<void> moveRoutineToProgram(BuildContext context, Routine routine, Program program,
    {String? before}) async {
  final messenger = ScaffoldMessenger.of(context);
  final folders = _folders(context);
  try {
    final moved = await folders.moveToProgramForUndo(routine.id, program.id, before: before);
    if (moved == null) return;
    showUndoSnack(
      messenger,
      tr('Moved {0} to {1}.', [routine.name, program.name]),
      undo: () => folders.putBack(moved),
      failed: tr('Couldn\'t bring {0} back. Try again.', [routine.name]),
    );
  } catch (e) {
    debugPrint('Move to program: $e');
    _say(messenger, tr('Couldn\'t move it. Try again.'));
  }
}

/// A folder's ⋯ › Delete: at once, with Undo rather than a question first
/// (owner feedback, UX round 1): its routines move to "My routines", and
/// Undo files them back in it, at their places, with the folder's place
/// and collapse state ([RoutineFolders.restore]).
Future<void> deleteFolderWithUndo(BuildContext context, String folder) async {
  final count = context.read<RoutineStore>().routinesInFolder(folder).length;
  final messenger = ScaffoldMessenger.of(context);
  final folders = _folders(context);
  final RemovedFolder removed;
  try {
    removed = await folders.deleteForUndo(folder);
  } catch (e) {
    debugPrint('Delete folder: $e');
    _say(messenger, tr('Couldn\'t delete the folder. Try again.'));
    return;
  }
  showUndoSnack(
    messenger,
    count == 0 ? tr('Deleted "{0}".', [folder]) : tr('Deleted "{0}". Its routines are in {1}.', [folder, tr(RoutineSection.mineTitle)]),
    undo: () => folders.restore(removed),
    failed: tr('Couldn\'t bring the folder back. Try again.'),
  );
}

/// Opens the routine builder for a new routine and, once it is saved, files
/// it in [folder] (null: "My routines", where the builder makes it). Only
/// the routine the builder saved ([RoutineStore.lastSavedId]): not one added
/// meanwhile, a shared routine opened over the builder from another app or
/// one a sync brings.
Future<void> newRoutineInFolder(BuildContext context, String? folder) async {
  final store = context.read<RoutineStore>();
  final folders = _folders(context);
  final messenger = ScaffoldMessenger.of(context);
  final before = {for (final r in store.routines) r.id};
  final saves = store.saveCount;
  await openRoutineBuilder(context);
  if (folder == null || store.saveCount == saves) return;
  final made = store.find(store.lastSavedId);
  if (made == null || before.contains(made.id) || !store.isOwn(made) || made.folder != null) return;
  try {
    await folders.move([made.id], folder);
  } catch (e) {
    debugPrint('New routine in folder: $e');
    _say(messenger, tr('Saved {0}, but couldn\'t put it in {1}.', [made.name, folder]));
  }
}

/// The folder name field of New folder and Rename: [FolderNames.maxLength]
/// characters, its problem shown under it once the lifter has typed.
class _NameField extends StatelessWidget {
  const _NameField({required this.controller, required this.error, required this.onSubmitted});

  final TextEditingController controller;
  final String? error;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        inputFormatters: [LengthLimitingTextInputFormatter(FolderNames.maxLength)],
        decoration: InputDecoration(labelText: tr('Folder name'), errorText: error, errorMaxLines: 3),
        onSubmitted: (_) => onSubmitted(),
      );
}

/// Where a routine is now: "In Summer", "In My routines".
String _whereIs(Routine r) => tr('In {0}', [r.folder ?? tr(RoutineSection.mineTitle)]);

/// The lifter's routines as rows to tick, each saying where it is now.
class _RoutineChecklist extends StatelessWidget {
  const _RoutineChecklist({required this.routines, required this.ticked, required this.onChanged});

  final List<Routine> routines;
  final Set<String> ticked;
  final void Function(String id, bool on)? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          for (final r in routines)
            CheckboxListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: ticked.contains(r.id),
              onChanged: onChanged == null ? null : (v) => onChanged!(r.id, v ?? false),
              title: Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(_whereIs(r), style: TextStyle(color: p.textSecondary, fontSize: 13)),
            ),
        ],
      ),
    );
  }
}

class _NewFolderSheet extends StatefulWidget {
  const _NewFolderSheet({required this.moving});
  final Set<String> moving;

  @override
  State<_NewFolderSheet> createState() => _NewFolderSheetState();
}

class _NewFolderSheetState extends State<_NewFolderSheet> {
  final _name = TextEditingController();
  late final Set<String> _ticked = {...widget.moving};
  bool _typed = false;
  bool _busy = false;
  String? _failed;

  @override
  void initState() {
    super.initState();
    // The problem under the field (and the button) follow each key.
    _name.addListener(() => setState(() => _typed = _typed || _name.text.isNotEmpty));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final folders = _folders(context);
    final problem = folders.problem(_name.text);
    if (problem != null || _busy) {
      setState(() => _typed = true);
      return;
    }
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      final moved = {..._ticked};
      final made = (name: await folders.create(_name.text, moved), moved: moved);
      nav.pop(made);
      // Move to…'s "New folder" says where its routine went.
      if (widget.moving.isEmpty) _say(messenger, _madeText(made));
    } catch (e) {
      debugPrint('New folder: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = tr('Couldn\'t make the folder. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders(context);
    context.watch<RoutineStore>();
    final problem = folders.problem(_name.text);
    // A program's day it was opened for shows too.
    final movable = [
      for (final id in widget.moving)
        if (folders.routines.find(id) case final r? when !folders.routines.isOwn(r) && folders.routines.canMove(r)) r,
      ...folders.movable,
    ];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('New folder'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
              tr('Group routines the way you train: a block, a split, a gym. Folders just group them; a program\'s routines take turns as Up next on Home.'),
              style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          _NameField(
              controller: _name, error: _typed ? problem : null, onSubmitted: _create),
          if (movable.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(tr('Move routines into it'), style: Theme.of(context).textTheme.titleSmall),
            Text(tr('Optional. You can add them later from the folder\'s ⋯.'),
                style: context.secondaryText),
            _RoutineChecklist(
              routines: movable,
              ticked: _ticked,
              onChanged: _busy
                  ? null
                  : (id, on) => setState(() => on ? _ticked.add(id) : _ticked.remove(id)),
            ),
          ],
          if (_failed != null) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(_failed!),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: _ticked.isEmpty
                ? tr('Make folder')
                : tr('Make folder with {0}', [plural(_ticked.length, 'routine')]),
            icon: Icons.create_new_folder_outlined,
            loading: _busy,
            onPressed: problem == null && !_busy ? _create : null,
          ),
        ],
      ),
    );
  }
}

class _RenameFolderSheet extends StatefulWidget {
  const _RenameFolderSheet({required this.folder});
  final String folder;

  @override
  State<_RenameFolderSheet> createState() => _RenameFolderSheetState();
}

class _RenameFolderSheetState extends State<_RenameFolderSheet> {
  late final _name = TextEditingController(text: widget.folder)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.folder.length);
  bool _busy = false;
  String? _failed;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _unchanged => FolderNames.clean(_name.text) == widget.folder;

  Future<void> _save() async {
    final folders = _folders(context);
    if (_busy || folders.problem(_name.text, renaming: widget.folder) != null) return;
    final nav = Navigator.of(context);
    if (_unchanged) {
      nav.pop();
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      final name = await folders.rename(widget.folder, _name.text);
      nav.pop();
      _say(messenger, tr('Renamed "{0}" to "{1}".', [widget.folder, name]));
    } catch (e) {
      debugPrint('Rename folder: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = tr('Couldn\'t rename the folder. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders(context);
    return ValueListenableBuilder(
      valueListenable: _name,
      builder: (context, _, _) {
        final problem = folders.problem(_name.text, renaming: widget.folder);
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Rename folder'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              _NameField(controller: _name, error: problem, onSubmitted: _save),
              if (_failed != null) ...[
                const SizedBox(height: AppSpacing.sm),
                InlineError(_failed!),
              ],
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                label: tr('Save'),
                loading: _busy,
                onPressed: problem == null && !_busy ? _save : null,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AddToFolderSheet extends StatefulWidget {
  const _AddToFolderSheet({required this.folder});

  /// Null: "My routines".
  final String? folder;

  @override
  State<_AddToFolderSheet> createState() => _AddToFolderSheetState();
}

class _AddToFolderSheetState extends State<_AddToFolderSheet> {
  final _ticked = <String>{};
  bool _busy = false;

  Future<void> _move() async {
    final store = context.read<RoutineStore>();
    final routines = [for (final id in _ticked) ?store.find(id)];
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    await moveRoutines(context, routines, widget.folder);
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<RoutineStore>();
    final others = [
      for (final r in _folders(context).movable)
        if (r.folder != widget.folder) r,
    ];
    final mine = widget.folder == null;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Add to {0}', [widget.folder ?? tr(RoutineSection.mineTitle)]),
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            // The builder's one name everywhere (UX round 2).
            label: tr(kCreateRoutineLabel),
            icon: Icons.add_rounded,
            expand: true,
            // The sheet closes, then the builder opens over the tab.
            onPressed: _busy ? null : () => Navigator.pop(context, true),
          ),
          if (others.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(tr('Or move routines here'), style: Theme.of(context).textTheme.titleSmall),
            _RoutineChecklist(
              routines: others,
              ticked: _ticked,
              onChanged: _busy
                  ? null
                  : (id, on) => setState(() => on ? _ticked.add(id) : _ticked.remove(id)),
            ),
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              label: _ticked.isEmpty ? tr('Move routines') : tr('Move {0}', [plural(_ticked.length, 'routine')]),
              icon: Icons.drive_file_move_outline,
              loading: _busy,
              onPressed: _ticked.isEmpty || _busy ? null : _move,
            ),
          ] else ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
                mine
                    ? tr('None of your routines are in a folder.')
                    : tr('All your own routines are in this folder already.'),
                style: context.secondaryText),
          ],
        ],
      ),
    );
  }
}

class _ReorderFoldersSheet extends StatefulWidget {
  const _ReorderFoldersSheet();

  @override
  State<_ReorderFoldersSheet> createState() => _ReorderFoldersSheetState();
}

class _ReorderFoldersSheetState extends State<_ReorderFoldersSheet> {
  /// The folders as shown: the order being made, ahead of the box.
  late List<String> _names = _folders(context).names;
  String? _failed;

  Future<void> _save(List<String> names) async {
    final folders = _folders(context);
    setState(() {
      _names = names.isEmpty ? ([..._names]..sort(FolderNames.compare)) : names;
      _failed = null;
    });
    try {
      await folders.reorder(names);
    } catch (e) {
      debugPrint('Reorder folders: $e');
      if (mounted) {
        setState(() {
          _names = folders.names;
          _failed = tr('Couldn\'t save the order. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    final az = [..._names]..sort(FolderNames.compare);
    final sorted = _names.indexed.every((e) => az[e.$1] == e.$2);
    // One scrolling list, the title and buttons with it: at large text the
    // sheet can be shorter than all of them.
    return Material(
      type: MaterialType.transparency,
      child: ReorderableListView.builder(
        shrinkWrap: true,
        buildDefaultDragHandles: false,
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Reorder folders'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
                tr('Drag a folder by its handle. Programs stay above them, {0} below.', [tr(RoutineSection.mineTitle)]),
                style: context.secondaryText),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
        footer: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_failed != null) ...[
              const SizedBox(height: AppSpacing.sm),
              InlineError(_failed!),
            ],
            const SizedBox(height: AppSpacing.md),
            PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
            const SizedBox(height: AppSpacing.xs),
            Center(
              child: AdaptiveTextButton(
                  label: tr('Sort A–Z'), onPressed: sorted ? null : () => _save(const [])),
            ),
          ],
        ),
        itemCount: _names.length,
        onReorderItem: (from, to) {
          final next = [..._names];
          next.insert(to, next.removeAt(from));
          _save(next);
        },
        itemBuilder: (context, i) {
          final name = _names[i];
          return ListTile(
            key: ValueKey(name),
            contentPadding: EdgeInsets.zero,
            minTileHeight: 56,
            leading: Icon(Icons.folder_outlined, color: p.textSecondary),
            title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(plural(store.routinesInFolder(name).length, 'routine'),
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
            trailing: ReorderableDragStartListener(
              index: i,
              child: Semantics(
                label: tr('Drag to move {0}', [name]),
                child: SizedBox.square(
                  dimension: 48,
                  child: Icon(Icons.drag_indicator_rounded, color: p.textTertiary),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Where Move to… sends a routine: a program, a folder, "My routines"
/// (no program, no folder), or a new folder.
class _Destination {
  const _Destination.folder(this.folder)
      : program = null,
        isNew = false;
  const _Destination.program(Program this.program)
      : folder = null,
        isNew = false;
  const _Destination.create()
      : folder = null,
        program = null,
        isNew = true;

  final String? folder;
  final Program? program;
  final bool isNew;
}

class _MoveToSheet extends StatelessWidget {
  const _MoveToSheet({required this.routine});
  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    final folders = _folders(context);
    final day = store.find(routine.id) ?? routine;
    // A program's day is in no folder while it is one: filing it takes it
    // out of the program.
    final from = store.isOwn(day) ? null : store.findProgram(day.programId);
    final current = from != null ? null : day.folder;
    // The programs with days, as the list shows them (running first).
    final programs = [
      for (final s in RoutineSection.group(store.routines, store.programs))
        if (s.program case final program? when program.id != from?.id) program,
    ];
    String count(String? folder) => plural(store.routinesInFolder(folder).length, 'routine');
    Widget row(IconData icon, String title, String? subtitle, _Destination to) => ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 48,
          leading: Icon(icon, color: p.textSecondary),
          title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: subtitle == null
              ? null
              : Text(subtitle, style: TextStyle(color: p.textSecondary, fontSize: 13)),
          onTap: () => Navigator.pop(context, to),
        );
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(text, style: Theme.of(context).textTheme.titleSmall),
        );
    final String now;
    if (from == null) {
      now = tr('Now in {0}.', [current ?? tr(RoutineSection.mineTitle)]);
    } else if (!from.isActive) {
      now = tr('It leaves {0}. Start again won\'t include it.', [from.name]);
    } else {
      final at = store.routinesIn(from.id).indexWhere((r) => r.id == day.id);
      now = tr('Now day {0} of {1}. Moved out, the program goes on without it.', [at + 1, from.name]);
    }
    // 5/3/1's raise and cycle go by its days: one moved out keeps its
    // percentages, but its maxes are no longer raised with the others.
    final maxes = from != null && from.isActive && usesTrainingMax(context, from);
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Move {0}', [routine.name]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(now, style: context.secondaryText),
            if (maxes) ...[
              const SizedBox(height: 4),
              Text(tr('Its training maxes and cycle won\'t count it then.'), style: context.secondaryText),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (programs.isNotEmpty) ...[
              heading(tr('Programs')),
              for (final program in programs)
                row(
                    AppIcons.program,
                    program.name,
                    program.isActive
                        ? tr('As day {0}', [store.routinesIn(program.id).length + 1])
                        : tr('Ended. As day {0}', [store.routinesIn(program.id).length + 1]),
                    _Destination.program(program)),
              heading(tr('Folders')),
            ],
            if (current != null || from != null)
              row(Icons.folder_off_outlined, tr(RoutineSection.mineTitle), count(null),
                  const _Destination.folder(null)),
            for (final name in folders.names)
              if (name != current)
                row(Icons.folder_outlined, name, count(name), _Destination.folder(name)),
            row(Icons.create_new_folder_outlined, tr('New folder'), null, const _Destination.create()),
          ],
        ),
      ),
    );
  }
}
