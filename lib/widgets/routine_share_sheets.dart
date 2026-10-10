import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../models/routine.dart';
import '../services/document_picker.dart';
import '../services/file_sharer.dart';
import '../services/routine_share.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';

/// Routine ⋯ › Share: the routine as a message or a `.wtroutine` file
/// ([SharedRoutine]), without the lifter's weights unless they include
/// them.
Future<void> shareRoutine(BuildContext context, Routine routine) =>
    showGlassSheet<void>(context, builder: (_) => _ShareRoutineSheet(routine: routine));

/// "Add a shared routine" (Settings › Data, and under the Routines tab's
/// list): paste the message or choose the file, see how its
/// exercises land here, add it.
Future<void> showAddSharedRoutine(BuildContext context) =>
    showGlassSheet<void>(context, builder: (_) => const _AddSharedRoutineSheet());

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
      if (mounted) _error = 'Couldn\'t share the routine. Try again.';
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
    }, 'Copied. Paste it into a message.');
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
            Text('Share ${widget.routine.name}', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Send it as a message or a file. The person who gets it adds it in '
              '${AppInfo.name} from Settings › Data › Add a shared routine.',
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
              title: const Text('Include my weights'),
              subtitle: Text(
                  _weights ? 'They start from your weights.' : 'They fill in their own weights.',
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
              label: 'Share as a message',
              icon: Icons.ios_share_rounded,
              loading: _busy,
              onPressed: _busy || shared.exercises.isEmpty ? null : _shareText,
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: 'As a file',
                    icon: Icons.insert_drive_file_outlined,
                    expand: true,
                    onPressed: _busy || shared.exercises.isEmpty ? null : _shareFile,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: GlassButton(
                    label: 'Copy',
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

class _AddSharedRoutineSheet extends StatefulWidget {
  const _AddSharedRoutineSheet();

  @override
  State<_AddSharedRoutineSheet> createState() => _AddSharedRoutineSheetState();
}

class _AddSharedRoutineSheetState extends State<_AddSharedRoutineSheet> {
  final _text = TextEditingController();
  RoutineShareImport? _plan;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _read(String input) {
    setState(() {
      _plan = null;
      _error = null;
      if (input.trim().isEmpty) return;
      try {
        final shared = SharedRoutine.decode(input);
        _plan = RoutineShareImport.plan(shared, context.read<LibraryStore>().all);
      } on RoutineShareException catch (e) {
        _error = e.message;
      }
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      setState(() => _error = 'Nothing to paste. Copy the whole message first.');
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
      final String text;
      try {
        text = utf8.decode(picked.bytes);
      } on FormatException {
        setState(() {
          _plan = null;
          _error = 'This file isn\'t a shared routine.';
        });
        return;
      }
      _text.clear();
      _read(text);
    } catch (e) {
      debugPrint('Routine file: $e');
      if (mounted) setState(() => _error = 'Couldn\'t open that file. Try again.');
    }
  }

  Future<void> _add() async {
    final plan = _plan!;
    final library = context.read<LibraryStore>();
    final routines = context.read<RoutineStore>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final (routine, items) = await plan.build((spec) => library.addCustom(
            name: spec.name,
            muscleGroup: spec.muscleGroup,
            equipmentType: spec.equipment,
            tracking: spec.tracking,
          ));
      await routines.save(routine, items);
      nav.pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Added ${routine.name} to your routines.')));
    } catch (e) {
      debugPrint('Add shared routine: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Couldn\'t add the routine. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final plan = _plan;
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Add a shared routine', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Paste the message you were sent, or choose the ${SharedRoutine.extension} file.',
                style: context.secondaryText),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 5,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(labelText: 'Shared routine'),
              onChanged: _read,
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: 'Paste',
                    icon: Icons.content_paste_rounded,
                    expand: true,
                    onPressed: _busy ? null : _paste,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: GlassButton(
                    label: 'Choose a file',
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
            if (plan != null) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(plan.routine.name,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              Text(
                [
                  plural(plan.exercises.length, 'exercise'),
                  if (plan.newExercises > 0) '${plural(plan.newExercises, 'new exercise')} to add',
                  if (plan.routine.includesWeights) 'with weights',
                ].join(' · '),
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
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
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(
              label: 'Add routine',
              icon: Icons.playlist_add_rounded,
              loading: _busy,
              onPressed: plan == null || _busy ? null : _add,
            ),
          ],
        ),
      ),
    );
  }
}
