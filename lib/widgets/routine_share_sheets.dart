import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../config/pro_features.dart';
import '../data/starter_programs.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../services/document_picker.dart';
import '../services/file_sharer.dart';
import '../models/exercise.dart';
import '../services/import/exercise_matcher.dart' show NewExerciseSpec;
import '../services/import/import_service.dart';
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
/// them. A day of a Pro program ([proProgramOf]) goes as the note the
/// program's own Share sends, so Pro's programs aren't handed out day by
/// day either; Duplicate still copies it, for the lifter's own use.
Future<void> shareRoutine(BuildContext context, Routine routine) {
  final pro = proProgramOf(context.read<RoutineStore>(), routine);
  return showGlassSheet<void>(context,
      builder: (_) => pro == null ? _ShareRoutineSheet(routine: routine) : _ShareProProgramSheet(name: pro));
}

/// A folder's ⋯ › Share (Hevy's folder Share): its routines as one message
/// or as one file each, without the lifter's weights unless they include
/// them. Each carries the folder's name, so they can be added into a folder
/// of that name. Days of a Pro program filed there ([proProgramOf]) stay
/// out, said under the list; a folder of one Pro program's days and nothing
/// else sends the program's note, as the program's Share does.
Future<void> shareFolder(BuildContext context, String folder) {
  final store = context.read<RoutineStore>();
  final pro = _onlyProProgram(store, store.routinesInFolder(folder));
  return showGlassSheet<void>(context,
      builder: (_) => pro != null ? _ShareProProgramSheet(name: pro) : _ShareFolderSheet(folder: folder));
}

/// The Pro program every routine of [routines] with exercises is a day of
/// ([proProgramOf]), or null: with any of the lifter's own, or days of two
/// Pro programs, the folder's sheet goes instead, naming each program whose
/// days stay out.
String? _onlyProProgram(RoutineStore store, Iterable<Routine> routines) {
  final programs = {
    for (final r in routines)
      if (store.itemsFor(r.id).isNotEmpty) proProgramOf(store, r),
  };
  return programs.length == 1 ? programs.single : null;
}

/// The Pro program [routine] is a day of, by name, or null: its program's
/// when that is a Pro starter program ([EarlyAccess.advancedPrograms],
/// [ProPrograms]), running or ended; else the Pro program its exercises are
/// a day of as installed ([StarterPrograms.proProgramOfDay]): one filed out
/// of an ended program, or a copy.
String? proProgramOf(RoutineStore store, Routine routine) {
  final program = store.findProgram(routine.programId);
  if (program != null && _isProProgram(program.templateId)) return program.name;
  final template = StarterPrograms.proProgramOfDay(store.itemsFor(routine.id));
  return template == null ? null : tr(template.name);
}

bool _isProProgram(String templateId) =>
    EarlyAccess.advancedPrograms.contains(templateId) || ProPrograms.ids.contains(templateId);

/// A program's ⋯ › Share (owner, 13 Oct; free): its days as one message or
/// one file each, as a folder's go, each carrying the program it is a day
/// of, so whoever adds them can run it as a program of their own. A Pro
/// starter program ([EarlyAccess.advancedPrograms], [ProPrograms]) goes as a note naming
/// it instead: the other person starts it from the app, so Pro's programs
/// aren't handed over as routines. So do the lifter's own program's days of
/// a Pro program ([proProgramOf], moved in from it): they stay out, said
/// under the list, and a program of one Pro program's days alone is its
/// note.
Future<void> shareProgram(BuildContext context, Program program) {
  final store = context.read<RoutineStore>();
  final pro = _isProProgram(program.templateId) ? program.name : _onlyProProgram(store, store.routinesIn(program.id));
  return showGlassSheet<void>(context,
      builder: (_) =>
          pro != null ? _ShareProProgramSheet(name: pro) : _ShareFolderSheet(folder: program.name, program: program));
}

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
        () => sharer.shareText(text, subject: widget.routine.name, origin: origin), tr('Shared.'));
  }

  Future<void> _shareFile() {
    final sharer = context.read<FileSharer>();
    final files = context.read<RoutineShareFiles>();
    final shared = _shared();
    return _run(() async {
      final file = await files.write(shared);
      return sharer.shareFile(file,
          mimeType: SharedRoutine.mimeType, subject: widget.routine.name, origin: _origin());
    }, tr('Shared.'));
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
    final library = context.read<LibraryStore>();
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
              tr('Send it as a message or a file. The person who gets it adds it in {0} from Settings › Backup & data › Add a shared routine.', [AppInfo.name]),
              style: context.secondaryText,
            ),
            const SizedBox(height: AppSpacing.md),
            for (final (i, e) in shared.exercises.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${i + 1}. ${library.find(e.exerciseId ?? '')?.displayName ?? e.name}: '
                    '${e.describe(unit)}'),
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
  const _ShareFolderSheet({required this.folder, this.program});

  /// The folder's name, or the [program]'s.
  final String folder;

  /// The program whose days go, when sharing one.
  final Program? program;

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
    if (widget.program case final program?) {
      // A Pro program's days stay out ([_proDays]).
      final days = [
        for (final r in store.routinesIn(program.id))
          if (store.itemsFor(r.id).isEmpty || proProgramOf(store, r) == null) r,
      ];
      final withExercises = [
        for (final r in days)
          if (store.itemsFor(r.id).isNotEmpty) r,
      ];
      return [
        for (final r in days)
          (
            r,
            SharedRoutine.of(r, store.itemsFor(r.id), library,
                includeWeights: _weights,
                // Days numbered among those that go, so they stay 0, 1, 2….
                program: SharedProgramDay(
                    name: program.name,
                    day: math.max(0, withExercises.indexOf(r)),
                    daysPerWeek: program.daysPerWeek)),
          ),
      ];
    }
    return [
      for (final r in store.routinesInFolder(widget.folder))
        if (store.itemsFor(r.id).isEmpty || proProgramOf(store, r) == null)
          (
            r,
            SharedRoutine.of(r, store.itemsFor(r.id), library,
                includeWeights: _weights, folder: widget.folder),
          ),
    ];
  }

  /// A folder's or program's days of Pro programs, which stay out
  /// ([shareFolder], [shareProgram]): their names by program.
  Map<String, List<String>> _proDays() {
    final store = context.read<RoutineStore>();
    final out = <String, List<String>>{};
    final routines = switch (widget.program) {
      null => store.routinesInFolder(widget.folder),
      final p => store.routinesIn(p.id),
    };
    for (final r in routines) {
      if (store.itemsFor(r.id).isEmpty) continue;
      if (proProgramOf(store, r) case final program?) (out[program] ??= []).add(r.name);
    }
    return out;
  }

  bool get _isProgram => widget.program != null;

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
      if (mounted) {
        _error = _isProgram
            ? tr('Couldn\'t share the program. Try again.')
            : tr('Couldn\'t share the folder. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _text() => _isProgram
      ? SharedRoutine.encodeProgramText(
          widget.folder, _shared(), context.read<SettingsController>().unit)
      : SharedRoutine.encodeFolderText(
          widget.folder, _shared(), context.read<SettingsController>().unit);

  Future<void> _shareText() {
    final sharer = context.read<FileSharer>();
    final text = _text();
    final origin = _origin();
    return _run(() => sharer.shareText(text, subject: widget.folder, origin: origin), tr('Shared.'));
  }

  Future<void> _shareFiles() {
    final sharer = context.read<FileSharer>();
    final files = context.read<RoutineShareFiles>();
    final shared = _shared();
    return _run(() async {
      final written = await files.writeAll(shared);
      return sharer.shareFiles(written,
          mimeType: SharedRoutine.mimeType, subject: widget.folder, origin: _origin());
    }, tr('Shared.'));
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
              _isProgram
                  ? tr('Send its days as one message or as files. The person who gets them adds them in {0} from Settings › Backup & data › Add a shared routine, and can run them as a program of their own.', [AppInfo.name])
                  : tr('Send its routines as one message or as files. The person who gets them adds them in {0} from Settings › Backup & data › Add a shared routine, into a folder called {1}.', [AppInfo.name, widget.folder]),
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
                child: Text(tr('Left out, with no exercises: {0}.', [empty.join(listComma)]),
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ),
            // Pro's programs go as a note, from the program's Share.
            for (final MapEntry(key: program, value: days) in _proDays().entries)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(tr('Left out, as days of {0}, one of {1}\'s advanced programs: {2}.', [program, AppInfo.name, days.join(listComma)]),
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

/// A Pro starter program's Share: a note naming it, for a message.
class _ShareProProgramSheet extends StatefulWidget {
  const _ShareProProgramSheet({required this.name});

  /// The program's name.
  final String name;

  @override
  State<_ShareProProgramSheet> createState() => _ShareProProgramSheetState();
}

class _ShareProProgramSheetState extends State<_ShareProProgramSheet> {
  final _button = GlobalKey();
  String? _error;

  /// The note: what to start, and where.
  static String note(String program) => tr('I\'m training with {0} in {1}. To start it too: Routines › Create › Starter plan › {2}.', [program, AppInfo.name, program]);

  Future<void> _share() async {
    final box = _button.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
    try {
      await context
          .read<FileSharer>()
          .shareText(note(widget.name), subject: widget.name, origin: origin);
    } catch (e) {
      debugPrint('Pro program share: $e');
      if (mounted) setState(() => _error = tr('Couldn\'t share the program. Try again.'));
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Share {0}', [widget.name]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                tr('{0} is one of {1}\'s advanced programs, so its days don\'t go as routines. Send a note telling them where to start it.', [widget.name, AppInfo.name]),
                style: context.secondaryText,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(note(widget.name)),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.sm),
                InlineError(_error!),
              ],
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                key: _button,
                label: tr('Share as a message'),
                icon: Icons.ios_share_rounded,
                onPressed: _share,
              ),
            ],
          ),
        ),
      );
}

/// What a new exercise, or one the lifter picked, will be: "Closest: Hip
/// Thrust (Machine)", "Instead of Hip Thrust", "Tap to use one you have".
String _choice(PlannedExercise e) => e.picked
    ? tr('Instead of {0}', [e.create.name])
    : e.closest != null
        ? tr('Closest: {0}', [e.closest!.displayName])
        : tr('Tap to use one you have');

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

  /// Whether a program's days are made a program here; null until the
  /// lifter chooses: then on unless a program runs now (it would end).
  bool? _asProgram;

  /// The names the lifter matched by hand before (F70), once read: an
  /// exercise shared under one of them is their pick again, unasked.
  Map<String, String> _aliases = const {};

  /// The text [_plans] were read from, read again once [_aliases] are in.
  String _input = '';

  @override
  void initState() {
    super.initState();
    if (widget.file case final file?) _readFile(file, rebuild: false);
    if (widget.text case final text?) {
      _text.text = text;
      _parse(text);
    }
    _loadAliases();
  }

  Future<void> _loadAliases() async {
    try {
      final aliases = await context.read<ImportService>().aliasesFor(RoutineShareImport.aliasSource);
      if (!mounted || aliases.isEmpty) return;
      setState(() {
        _aliases = aliases;
        if (_plans.isNotEmpty) _parse(_input);
      });
    } catch (e) {
      debugPrint('Exercise aliases not read: $e');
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
    _input = input;
    if (input.trim().isEmpty) return;
    try {
      final library = context.read<LibraryStore>().all;
      _plans = [
        for (final shared in SharedRoutine.decodeAll(input))
          RoutineShareImport.plan(shared, library, aliases: _aliases),
      ];
    } on RoutineShareException catch (e) {
      _error = e.text;
    }
  }

  /// The folder the routines were shared with, if they name one.
  String? get _sharedFolder {
    for (final plan in _plans) {
      if (plan.routine.folder case final folder?) return folder;
    }
    return null;
  }

  /// The program the routines are the days of: when every one says the
  /// same program (a program's Share), its name and days a week.
  SharedProgramDay? get _sharedProgram {
    final first = _plans.firstOrNull?.routine.program;
    if (first == null) return null;
    for (final plan in _plans) {
      if (plan.routine.program?.name != first.name) return null;
    }
    return first;
  }

  /// The program running on this phone, which starting the shared one ends.
  Program? _running(RoutineStore store) => store.programs.where((p) => p.isActive).firstOrNull;

  bool _makeProgram(RoutineStore store) =>
      _sharedProgram != null && (_asProgram ?? _running(store) == null);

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

  /// [e]'s picker: an exercise on this phone for every exercise shared under
  /// its name, in every routine read, or back to a new one (F70).
  Future<void> _pick(PlannedExercise e) async {
    final picked = await showGlassSheet<({Exercise? exercise})>(
      context,
      builder: (_) => _PickExerciseSheet(planned: e),
    );
    if (picked == null || !mounted) return;
    setState(() {
      for (final plan in _plans) {
        plan.use(e.create.name, picked.exercise);
      }
    });
  }

  /// Remembers what the lifter matched by hand in [plans] (F70), as a
  /// reviewed workout import does, so the next paste of a name matches with
  /// no review: each pick, and a name matched before but made new again,
  /// for the exercise [created] for it. A failure costs only the memory.
  Future<void> _rememberPicks(
      List<RoutineShareImport> plans, Map<String, Future<Exercise>> created, ImportService importer) async {
    try {
      final picks = <String, String>{};
      for (final plan in plans) {
        for (final e in plan.exercises) {
          final name = e.create.name.trim();
          if (e.picked && e.exercise != null) {
            picks[name] = e.exercise!.id;
          } else if (e.isNew && _aliases.containsKey(name.toLowerCase())) {
            if (created[e.create.name.toLowerCase()] case final made?) picks[name] = (await made).id;
          }
        }
      }
      if (picks.isNotEmpty) await importer.rememberAliases(RoutineShareImport.aliasSource, picks);
    } catch (e) {
      debugPrint('Shared exercise picks not remembered: $e');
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
    final program = _makeProgram(routines) ? _sharedProgram : null;
    final shared = program == null && _intoFolder ? _sharedFolder : null;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final importer = context.read<ImportService>();
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    setState(() {
      _busy = true;
      _error = null;
    });
    final created = <String, Future<Exercise>>{};
    // One of the lifter's own by the name is used: addCustom refuses a
    // second, which would fail the whole add.
    Future<Exercise> create(NewExerciseSpec spec) =>
        created[spec.name.toLowerCase()] ??= switch (library.customNamed(spec.name)) {
          final mine? => Future.value(mine),
          null => library.addCustom(
              name: spec.name,
              muscleGroup: spec.muscleGroup,
              equipmentType: spec.equipment,
              tracking: spec.tracking,
            ),
        };
    final added = <Routine>[];
    // Last first: each new routine goes to the top, so they end up in the
    // order they were shared in, and are filed so in a program at the load
    // after the last.
    for (final plan in plans.reversed) {
      try {
        final (routine, items) = await plan.build(create);
        await routines.addShared(routine, items, reload: false);
        added.add(routine);
      } catch (e) {
        debugPrint('Add shared routine: $e');
        await routines.load();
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
    await routines.load();
    await _rememberPicks(plans, created, importer);
    if (program != null) {
      // Day 0 first, as shared.
      // [added] runs last plan first.
      final byDay = [
        for (final (i, plan) in plans.indexed) (plan.routine.program!.day, added[plans.length - 1 - i]),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      final days = [for (final (_, routine) in byDay) routine.id];
      nav.pop();
      try {
        await routines.createProgram(program.name, days, daysPerWeek: program.daysPerWeek);
        say(tr('Added {0}. Up next follows its days.', [program.name]));
      } catch (e) {
        debugPrint('Shared program not made: $e');
        say(tr('Added {0}, but couldn\'t make them a program.', [plural(added.length, 'routine')]));
      }
      return;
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
      say(added.length == 1
          ? tr('Added {0}, but couldn\'t put it in {1}.', [what, shared])
          : tr('Added {0}, but couldn\'t put them in {1}.', [what, shared]));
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
    final program = _sharedProgram;
    final store = context.watch<RoutineStore>();
    final running = _running(store);
    final asProgram = _makeProgram(store);
    final folder = asProgram ? null : _sharedFolder;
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
              // Each name once, across every routine: a few days of an AI's
              // plan share their new exercises (F70).
              if ({
                for (final each in plans)
                  for (final e in each.exercises)
                    if (e.choosable) e.create.name.toLowerCase(): e,
              }.values.toList()
                  case final choosable when choosable.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Text(tr('New exercises'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(tr('Each is added as your own; tap one to use an exercise you have instead.'),
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                for (final e in choosable)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 48,
                    leading: Icon(
                      e.isNew ? Icons.add_circle_outline_rounded : Icons.check_circle_rounded,
                      color: e.isNew ? p.textSecondary : p.accentText,
                    ),
                    title: Text(e.exercise?.displayName ?? e.create.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(_choice(e), style: TextStyle(color: p.textSecondary, fontSize: 13)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _busy ? null : () => _pick(e),
                  ),
              ],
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
                  title: Text(e.exercise?.displayName ?? e.create.name,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      '${e.isNew ? tr('New exercise') : tr('On this phone')} · ${e.shared.describe(unit)}'
                      '${e.choosable ? '\n${_choice(e)}' : ''}',
                      style: TextStyle(color: p.textSecondary, fontSize: 13)),
                  // A new one, or the lifter's pick, can be another
                  // exercise on this phone (F70); a sure match can't.
                  trailing: e.choosable ? const Icon(Icons.chevron_right_rounded) : null,
                  onTap: e.choosable && !_busy ? () => _pick(e) : null,
                ),
            ],
            if (program != null) ...[
              const SizedBox(height: AppSpacing.sm),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Run it as your program')),
                subtitle: Text(
                    running == null
                        ? tr('{0}, with Up next following its days.', [program.name])
                        : tr('Ends {0}; its routines stay.', [running.name]),
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                value: asProgram,
                onChanged: _busy ? null : (v) => setState(() => _asProgram = v),
              ),
            ],
            if (folder != null) ...[
              const SizedBox(height: AppSpacing.sm),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(plans.length == 1
                    ? tr('Put it in {0}', [existing ?? folder])
                    : tr('Put them in {0}', [existing ?? folder])),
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

/// A shared exercise's picker (F70): the exercises on this phone closest to
/// [planned] (those logged the same way first), the library's search, and
/// "Keep as a new exercise". Pops `(exercise: …)`, null to keep it new.
class _PickExerciseSheet extends StatefulWidget {
  const _PickExerciseSheet({required this.planned});
  final PlannedExercise planned;

  @override
  State<_PickExerciseSheet> createState() => _PickExerciseSheetState();
}

class _PickExerciseSheetState extends State<_PickExerciseSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// [list] with the exercises logged as the shared one is first.
  List<Exercise> _sameTrackingFirst(Iterable<Exercise> list) {
    final tracking = widget.planned.shared.tracking;
    return [
      for (final e in list) if (e.tracking == tracking) e,
      for (final e in list) if (e.tracking != tracking) e,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.watch<LibraryStore>();
    final planned = widget.planned;
    final query = _search.text.trim();
    final results = query.isEmpty ? const <Exercise>[] : _sameTrackingFirst(library.search(query: query).take(30));
    final suggestions = _sameTrackingFirst(planned.suggestions.take(5));

    Widget tile(Exercise e) => ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 48,
          title: Text(e.displayName, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
              [
                '${e.displayMuscle} · ${e.displayEquipment}${e.isCustom ? ' · ${tr('Custom')}' : ''}',
                // A hold picked for a weight × reps exercise keeps its time.
                if (e.tracking != planned.shared.tracking) tr('Logged another way; the shared targets stay.'),
              ].join('\n'),
              style: TextStyle(color: p.textSecondary, fontSize: 13)),
          trailing: planned.exercise?.id == e.id
              ? Icon(Icons.check_rounded, color: p.accentText)
              : const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.pop(context, (exercise: e)),
        );

    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Use instead of {0}', [planned.create.name]), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(tr('Pick an exercise you have, so its history, records and demo carry on. Or keep it as a new one.'),
                style: context.secondaryText),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: tr('Search the library'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('Clear'),
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
            if (query.isEmpty && suggestions.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Text(tr('Closest names'), style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final e in suggestions) tile(e),
            ],
            if (query.isNotEmpty && results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(tr('No exercises match.'), style: TextStyle(color: p.textSecondary)),
              ),
            for (final e in results) tile(e),
            const Divider(height: AppSpacing.lg),
            ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: 48,
              leading: Icon(Icons.add_circle_outline_rounded, color: p.textSecondary),
              title: Text(tr('Keep as a new exercise')),
              subtitle: Text(tr('Added as your own, named {0}', [planned.create.name]),
                  style: TextStyle(color: p.textSecondary, fontSize: 13)),
              trailing: planned.isNew ? Icon(Icons.check_rounded, color: p.accentText) : null,
              onTap: () => Navigator.pop(context, (exercise: null)),
            ),
          ],
        ),
      ),
    );
  }
}
