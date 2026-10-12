import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../models/routine.dart';
import '../services/document_picker.dart';
import '../services/file_sharer.dart';
import '../models/exercise.dart';
import '../services/import/exercise_matcher.dart' show NewExerciseSpec;
import '../services/routine_sections.dart';
import '../services/routine_share.dart';
import '../state/library_store.dart';
import '../state/routine_folders.dart';
import '../state/routine_sections_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// Routine ⋯ › Share: the routine as a message or a `.wtroutine` file
/// ([SharedRoutine]), without the lifter's weights unless they include
/// them.
Future<void> shareRoutine(BuildContext context, Routine routine) =>
    showGlassSheet<void>(context, builder: (_) => _ShareRoutineSheet(routine: routine));

/// A folder's ⋯ › Share (Hevy's folder Share): its routines as one message
/// or as one file each, without the lifter's weights unless they include
/// them. Each carries the folder's name, so they can be added into a folder
/// of that name.
Future<void> shareFolder(BuildContext context, String folder) =>
    showGlassSheet<void>(context, builder: (_) => _ShareFolderSheet(folder: folder));

/// "Add a shared routine" (Settings › Data, and the Routines tab's Create ›
/// Shared routine): paste the message or choose the file, see how its
/// exercises land here, add it. With [file] (a `.wtroutine` opened from
/// another app) it opens on that file, read as if chosen; with [text] (a
/// chat AI's answer, from Ask your AI) on that text, read as if pasted.
Future<void> showAddSharedRoutine(BuildContext context, {PickedDocument? file, String? text}) =>
    showGlassSheet<void>(context, builder: (_) => _AddSharedRoutineSheet(file: file, text: text));

class _ShareRoutineSheet extends StatefulWidget {
  const _ShareRoutineSheet({required this.routine});
  final Routine routine;

  @override
  State<_ShareRoutineSheet> createState() => _ShareRoutineSheetState();
}

class _ShareRoutineSheetState extends State<_ShareRoutineSheet> {
  bool _weights = false;
  bool _busy = false;
  String? _error;
  String? _done;
  final _button = GlobalKey();

  SharedRoutine _shared() => SharedRoutine.of(
        widget.routine,
        context.read<RoutineStore>().itemsFor(widget.routine.id),
        context.read<LibraryStore>().byId,
        includeWeights: _weights,
      );

  Rect? _origin() {
    final box = _button.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
  }

  /// Runs [action], then says [done] unless the share sheet was closed
  /// without sharing.
  Future<void> _run(Future<ShareOutcome?> Function() action, String done) async {
    setState(() {
      _busy = true;
      _error = null;
      _done = null;
    });
    try {
      final outcome = await action();
      if (mounted && outcome != ShareOutcome.dismissed) _done = done;
    } catch (e) {
      debugPrint('Routine share: $e');
      if (mounted) _error = tr('Couldn\'t share the routine. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareText() {
    final sharer = context.read<FileSharer>();
    final text = _shared().encodeText(context.read<SettingsController>().unit);
    final origin = _origin();
    return _run(
        () => sharer.shareText(text, subject: widget.routine.name, origin: origin), 'Shared.');
  }

  Future<void> _shareFile() {
    final sharer = context.read<FileSharer>();
    final files = context.read<RoutineShareFiles>();
    final shared = _shared();
    return _run(() async {
      final file = await files.write(shared);
      return sharer.shareFile(file,
          mimeType: SharedRoutine.mimeType, subject: widget.routine.name, origin: _origin());
    }, 'Shared.');
  }

  Future<void> _copy() {
    final text = _shared().encodeText(context.read<SettingsController>().unit);
    return _run(() async {
      await Clipboard.setData(ClipboardData(text: text));
      return null;
    }, tr('Copied. Paste it into a message.'));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    context.watch<RoutineStore>();
    final shared = _shared();
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Share {0}', [widget.routine.name]), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              tr('Send it as a message or a file. The person who gets it adds it in {0} from Settings › Data › Add a shared routine.', [AppInfo.name]),
              style: context.secondaryText,
            ),
            const SizedBox(height: AppSpacing.md),
            for (final (i, e) in shared.exercises.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${i + 1}. ${e.name}: ${e.describe(unit)}'),
              ),
            const SizedBox(height: AppSpacing.sm),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Include my weights')),
              subtitle: Text(
                  _weights ? tr('They start from your weights.') : tr('They fill in their own weights.'),
                  style: TextStyle(color: p.textSecondary, fontSize: 13)),
              value: _weights,
              onChanged: _busy ? null : (v) => setState(() => _weights = v),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              InlineError(_error!),
            ],
            if (_done != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                liveRegion: true,
                child: Text(_done!, style: TextStyle(color: p.accentText)),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              key: _button,
              label: tr('Share as a message'),
              icon: Icons.ios_share_rounded,
              loading: _busy,
              onPressed: _busy || shared.exercises.isEmpty ? null : _shareText,
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: tr('As a file'),
                    icon: Icons.insert_drive_file_outlined,
                    expand: true,
                    onPressed: _busy || shared.exercises.isEmpty ? null : _shareFile,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: GlassButton(
                    label: tr('Copy'),
                    icon: Icons.copy_rounded,
                    expand: true,
                    onPressed: _busy || shared.exercises.isEmpty ? null : _copy,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareFolderSheet extends StatefulWidget {
  const _ShareFolderSheet({required this.folder});
  final String folder;

  @override
  State<_ShareFolderSheet> createState() => _ShareFolderSheetState();
}

class _ShareFolderSheetState extends State<_ShareFolderSheet> {
  bool _weights = false;
  bool _busy = false;
  String? _error;
  String? _done;
  final _button = GlobalKey();

  /// The folder's routines as they go out; one with no exercises has
  /// nothing to share.
  List<(Routine, SharedRoutine)> _all() {
    final store = context.read<RoutineStore>();
    final library = context.read<LibraryStore>().byId;
    return [
      for (final r in store.routinesInFolder(widget.folder))
        (
          r,
          SharedRoutine.of(r, store.itemsFor(r.id), library,
              includeWeights: _weights, folder: widget.folder),
        ),
    ];
  }

  List<SharedRoutine> _shared() => [
        for (final (_, shared) in _all())
          if (shared.exercises.isNotEmpty) shared,
      ];

  Rect? _origin() {
    final box = _button.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _run(Future<ShareOutcome?> Function() action, String done) async {
    setState(() {
      _busy = true;
      _error = null;
      _done = null;
    });
    try {
      final outcome = await action();
      if (mounted && outcome != ShareOutcome.dismissed) _done = done;
    } catch (e) {
      debugPrint('Folder share: $e');
      if (mounted) _error = tr('Couldn\'t share the folder. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _text() => SharedRoutine.encodeFolderText(
      widget.folder, _shared(), context.read<SettingsController>().unit);

  Future<void> _shareText() {
    final sharer = context.read<FileSharer>();
    final text = _text();
    final origin = _origin();
    return _run(() => sharer.shareText(text, subject: widget.folder, origin: origin), 'Shared.');
  }

  Future<void> _shareFiles() {
    final sharer = context.read<FileSharer>();
    final files = context.read<RoutineShareFiles>();
    final shared = _shared();
    return _run(() async {
      final written = await files.writeAll(shared);
      return sharer.shareFiles(written,
          mimeType: SharedRoutine.mimeType, subject: widget.folder, origin: _origin());
    }, 'Shared.');
  }

  Future<void> _copy() {
    final text = _text();
    return _run(() async {
      await Clipboard.setData(ClipboardData(text: text));
      return null;
    }, tr('Copied. Paste it into a message.'));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    context.watch<RoutineStore>();
    context.select<SettingsController, WeightUnit>((s) => s.unit);
    final all = _all();
    final shared = [
      for (final (_, s) in all)
        if (s.exercises.isNotEmpty) s,
    ];
    final empty = [
      for (final (r, s) in all)
        if (s.exercises.isEmpty) r.name,
    ];
    final none = shared.isEmpty || _busy;
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Share {0}', [widget.folder]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              tr('Send its routines as one message or as files. The person who gets them adds them in {0} from Settings › Data › Add a shared routine, into a folder called {1}.', [AppInfo.name, widget.folder]),
              style: context.secondaryText,
            ),
            const SizedBox(height: AppSpacing.md),
            for (final r in shared)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${r.name} · ${plural(r.exercises.length, 'exercise')}',
                    maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            if (empty.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(tr('Left out, with no exercises: {0}.', [empty.join(', ')]),
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ),
            const SizedBox(height: AppSpacing.sm),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Include my weights')),
              subtitle: Text(
                  _weights ? tr('They start from your weights.') : tr('They fill in their own weights.'),
                  style: TextStyle(color: p.textSecondary, fontSize: 13)),
              value: _weights,
              onChanged: _busy ? null : (v) => setState(() => _weights = v),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              InlineError(_error!),
            ],
            if (_done != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                liveRegion: true,
                child: Text(_done!, style: TextStyle(color: p.accentText)),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              key: _button,
              label: tr('Share as a message'),
              icon: Icons.ios_share_rounded,
              loading: _busy,
              onPressed: none ? null : _shareText,
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: tr('As files'),
                    icon: Icons.insert_drive_file_outlined,
                    expand: true,
                    onPressed: none ? null : _shareFiles,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: GlassButton(
                    label: tr('Copy'),
                    icon: Icons.copy_rounded,
                    expand: true,
                    onPressed: none ? null : _copy,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "3 exercises · 1 new exercise to add · with weights".
String _summary(RoutineShareImport plan) => [
      plural(plan.exercises.length, 'exercise'),
      if (plan.newExercises > 0) tr('{0} to add', [plural(plan.newExercises, 'new exercise')]),
      if (plan.routine.includesWeights) tr('with weights'),
    ].join(' · ');

class _AddSharedRoutineSheet extends StatefulWidget {
  const _AddSharedRoutineSheet({this.file, this.text});

  final PickedDocument? file;
  final String? text;

  @override
  State<_AddSharedRoutineSheet> createState() => _AddSharedRoutineSheetState();
}

class _AddSharedRoutineSheetState extends State<_AddSharedRoutineSheet> {
  final _text = TextEditingController();

  /// The routines read, one or (a folder's message) several.
  List<RoutineShareImport> _plans = const [];
  String? _error;
  bool _busy = false;

  /// Whether routines shared with a folder go into a folder of its name.
  bool _intoFolder = true;

  @override
  void initState() {
    super.initState();
    if (widget.file case final file?) _readFile(file, rebuild: false);
    if (widget.text case final text?) {
      _text.text = text;
      _parse(text);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _read(String input) => setState(() => _parse(input));

  void _parse(String input) {
    _plans = const [];
    _error = null;
    if (input.trim().isEmpty) return;
    try {
      final library = context.read<LibraryStore>().all;
      _plans = [
        for (final shared in SharedRoutine.decodeAll(input)) RoutineShareImport.plan(shared, library),
      ];
    } on RoutineShareException catch (e) {
      _error = e.message;
    }
  }

  /// The folder the routines were shared with, if they name one.
  String? get _sharedFolder {
    for (final plan in _plans) {
      if (plan.routine.folder case final folder?) return folder;
    }
    return null;
  }

  /// This phone's folder of [shared]'s name ("summer" for "Summer"), or
  /// null when there is none.
  String? _existing(String shared, RoutineFolders folders) {
    for (final name in folders.names) {
      if (FolderNames.same(name, shared)) return name;
    }
    return null;
  }

  /// [picked]'s text, read as a shared routine: the file chosen here, or
  /// one opened from another app ([rebuild] false while the sheet is first
  /// built).
  void _readFile(PickedDocument picked, {bool rebuild = true}) {
    void apply() {
      final String text;
      try {
        text = utf8.decode(picked.bytes);
      } on FormatException {
        _plans = const [];
        _error = tr('This file isn\'t a shared routine.');
        return;
      }
      _text.clear();
      _parse(text);
    }

    rebuild ? setState(apply) : apply();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      setState(() => _error = tr('Nothing to paste. Copy the whole message first.'));
      return;
    }
    _text.text = text;
    _read(text);
  }

  Future<void> _chooseFile() async {
    final picker = context.read<DocumentPicker>();
    try {
      final picked = await picker.pickDocument();
      if (picked == null || !mounted) return;
      _readFile(picked);
    } catch (e) {
      debugPrint('Routine file: $e');
      if (mounted) setState(() => _error = tr('Couldn\'t open that file. Try again.'));
    }
  }

  /// Adds every routine read, in order, then files them in the folder they
  /// were shared with (this phone's of that name, or a new one) when asked.
  /// A new exercise two of them use is made once.
  Future<void> _add() async {
    final plans = _plans;
    final library = context.read<LibraryStore>();
    final routines = context.read<RoutineStore>();
    final folders = RoutineFolders(routines, context.read<RoutineSectionsStore>());
    final shared = _intoFolder ? _sharedFolder : null;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    setState(() {
      _busy = true;
      _error = null;
    });
    final created = <String, Future<Exercise>>{};
    Future<Exercise> create(NewExerciseSpec spec) =>
        created[spec.name.toLowerCase()] ??= library.addCustom(
          name: spec.name,
          muscleGroup: spec.muscleGroup,
          equipmentType: spec.equipment,
          tracking: spec.tracking,
        );
    final added = <Routine>[];
    // Last first: each new routine goes to the top, so they end up in the
    // order they were shared in.
    for (final plan in plans.reversed) {
      try {
        final (routine, items) = await plan.build(create);
        await routines.addShared(routine, items);
        added.add(routine);
      } catch (e) {
        debugPrint('Add shared routine: $e');
        if (added.isEmpty) {
          if (mounted) {
            setState(() {
              _busy = false;
              _error = plans.length == 1
                  ? tr('Couldn\'t add the routine. Try again.')
                  : tr('Couldn\'t add the routines. Try again.');
            });
          }
          return;
        }
        // Some are in: what was added stays, and says so.
        nav.pop();
        say(tr('Added {0} of {1}. Couldn\'t add {2}.', [plural(added.length, 'routine'), plans.length, plan.routine.name]));
        return;
      }
    }
    String? into;
    if (shared != null) {
      final ids = [for (final r in added.reversed) r.id];
      try {
        final existing = _existing(shared, folders);
        if (existing != null) {
          await folders.move(ids, existing);
          into = existing;
        } else if (folders.problem(shared) == null) {
          into = await folders.create(shared, ids);
        }
      } catch (e) {
        debugPrint('Shared routines not filed: $e');
      }
    }
    nav.pop();
    final what = added.length == 1 ? added.single.name : plural(added.length, 'routine');
    if (shared != null && into == null) {
      say(tr('Added {0}, but couldn\'t put {1} in {2}.', [what, added.length == 1 ? 'it' : 'them', shared]));
    } else {
      say(into == null ? tr('Added {0} to your routines.', [what]) : tr('Added {0} to {1}.', [what, into]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final plans = _plans;
    final plan = plans.length == 1 ? plans.single : null;
    final folder = _sharedFolder;
    final existing = folder == null
        ? null
        : _existing(folder,
            RoutineFolders(context.watch<RoutineStore>(), context.read<RoutineSectionsStore>()));
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Add a shared routine'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(tr('Paste the message you were sent, or choose the {0} file.', [SharedRoutine.extension]),
                style: context.secondaryText),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 5,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(labelText: tr('Shared routine')),
              onChanged: _read,
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: tr('Paste'),
                    icon: Icons.content_paste_rounded,
                    expand: true,
                    onPressed: _busy ? null : _paste,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: GlassButton(
                    label: tr('Choose a file'),
                    icon: Icons.folder_open_rounded,
                    expand: true,
                    onPressed: _busy ? null : _chooseFile,
                  ),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            if (plans.length > 1) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(plural(plans.length, 'routine'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              for (final each in plans)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  minTileHeight: 48,
                  leading: Icon(Icons.list_alt_rounded, color: p.textSecondary),
                  title: Text(each.routine.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_summary(each), style: TextStyle(color: p.textSecondary, fontSize: 13)),
                ),
            ],
            if (plan != null) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(plan.routine.name,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              Text(_summary(plan), style: TextStyle(color: p.textSecondary, fontSize: 13)),
              for (final e in plan.exercises)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  minTileHeight: 48,
                  leading: Icon(
                    e.isNew ? Icons.add_circle_outline_rounded : Icons.check_circle_rounded,
                    color: e.isNew ? p.textSecondary : p.accentText,
                  ),
                  title: Text(e.exercise?.name ?? e.create.name,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      '${e.isNew ? 'New exercise' : 'On this phone'} · ${e.shared.describe(unit)}',
                      style: TextStyle(color: p.textSecondary, fontSize: 13)),
                ),
            ],
            if (folder != null) ...[
              const SizedBox(height: AppSpacing.sm),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Put {0} in {1}', [plans.length == 1 ? 'it' : 'them', existing ?? folder])),
                subtitle: Text(
                    existing != null ? tr('Your folder of that name.') : tr('A new folder.'),
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                value: _intoFolder,
                onChanged: _busy ? null : (v) => setState(() => _intoFolder = v),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(
              label: plans.length > 1 ? tr('Add {0}', [plural(plans.length, 'routine')]) : tr('Add routine'),
              icon: Icons.playlist_add_rounded,
              loading: _busy,
              onPressed: plans.isEmpty || _busy ? null : _add,
            ),
          ],
        ),
      ),
    );
  }
}
