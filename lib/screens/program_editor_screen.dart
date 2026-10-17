import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../services/routine_sections.dart';
import '../state/library_store.dart';
import '../state/program_draft_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/program_sheets.dart';
import '../widgets/undo_snack.dart';
import 'routine_builder_screen.dart';
import '../l10n/l10n.dart';

/// What a button that opens the editor on a new program says (owner
/// feedback, UX round 2: one name for one action).
const kCreateProgramLabel = 'Create a program';

/// Opens the program editor: a new program of the lifter's own when
/// [program] is null (the Routines tab's Create › Program, or its empty
/// Programs' "Create a program"), else [program]'s ⋯ › Edit days. The
/// named route [AppRoutes.programEditor] with `{'program': program}`. With
/// [draft], it opens on the work kept when the app last left it (F69).
Future<void> openProgramEditor(BuildContext context, {Program? program, ProgramDraft? draft}) =>
    Navigator.of(context).pushNamed(AppRoutes.programEditor, arguments: {'program': program, 'draft': ?draft});

/// Whether [draft] still applies: a new program's, or its program's as it
/// is now ([ProgramDraft.openedAs]). One deleted or changed since (a sync,
/// a restore, another edit) isn't offered: its days would undo what came
/// after.
bool programDraftFresh(RoutineStore store, ProgramDraft draft) {
  final id = draft.programId;
  if (id == null) return true;
  final program = store.findProgram(id);
  return program != null && _fingerprint(store, program) == draft.openedAs;
}

String _fingerprint(RoutineStore store, Program program) => ProgramDraft.fingerprint(
    program.name, [for (final r in store.routinesIn(program.id)) r.id], program.daysPerWeek);

/// On the Routines tab, after a cold start that lost the program editor
/// (F69, as the builder's `UnsavedRoutineCard`): "Unsaved program · My
/// program · 3 days", with Continue and Discard (with Undo).
class UnsavedProgramCard extends StatelessWidget {
  const UnsavedProgramCard({super.key, this.padding = const EdgeInsets.only(bottom: AppSpacing.md)});

  final EdgeInsets padding;

  Future<void> _discard(BuildContext context, ProgramDraftStore drafts, ProgramDraft draft) async {
    final messenger = ScaffoldMessenger.of(context);
    await drafts.clear();
    showUndoSnack(messenger, tr('Unsaved program discarded.'), undo: () => drafts.save(draft));
  }

  @override
  Widget build(BuildContext context) {
    final drafts = context.read<SettingsController>().programDraft;
    final store = context.watch<RoutineStore>();
    return ListenableBuilder(
      listenable: drafts,
      builder: (context, _) {
        final draft = drafts.draft;
        // While the editor is open, its own work is in it, not here.
        if (draft == null || !programDraftFresh(store, draft) || ModalRoute.of(context)?.isCurrent == false) {
          return const SizedBox.shrink();
        }
        final p = context.palette;
        return Padding(
          padding: padding,
          child: GlassPanel(
            radius: AppRadii.md,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Icon(Icons.edit_note_rounded, color: p.accent),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(tr('Unsaved program'),
                          style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17)),
                    ),
                  ),
                ]),
                const SizedBox(height: AppSpacing.xs),
                Text(tr('{0} · {1}', [draft.name, plural(draft.days.length, 'day')]),
                    style: TextStyle(color: p.textSecondary)),
                const SizedBox(height: AppSpacing.xs),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: AppSpacing.sm,
                  overflowSpacing: AppSpacing.xs,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => _discard(context, drafts, draft),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(tr('Discard'), style: TextStyle(color: p.textSecondary)),
                    ),
                    TextButton(
                      onPressed: () =>
                          openProgramEditor(context, program: store.findProgram(draft.programId), draft: draft),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(tr('Continue'), style: TextStyle(color: p.accentText, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Make or edit a program (owner feedback, UX round 1: "i am not able to
/// create my own program"). A program is routines done in turn: Up next on
/// Home goes through its days in order, then round again, exactly as for a
/// starter program (P5a's rotation, section, End program). Folders only
/// group routines.
///
/// The lifter names it (a new one starts as "My program", focused and
/// selected), says how many days a week it is for if they like (their own
/// programs only: a starter program's template stays), and lists its days:
/// each day is a routine, made new here (the routine builder, named "Day 3"
/// until named) or picked from the routines they have, then dragged into
/// order. A day taken out goes back to the lifter's own routines; nothing is
/// deleted. Nothing is written until Start program / Save changes, but a
/// routine made here is saved by the builder as it closes, so it stays in
/// "My routines" if the program is then discarded. Edits not saved are kept
/// as the app goes to the background ([ProgramDraftStore], F69).
class ProgramEditorScreen extends StatefulWidget {
  const ProgramEditorScreen({super.key, this.program, this.draft});

  /// Null for a new program.
  final Program? program;

  /// The work kept when the app last left the editor (F69), to open on.
  final ProgramDraft? draft;

  @override
  State<ProgramEditorScreen> createState() => _ProgramEditorScreenState();
}

class _ProgramEditorScreenState extends State<ProgramEditorScreen> {
  final _nameFocus = FocusNode();
  final _saveBarKey = GlobalKey();
  late final TextEditingController _name;

  /// The days, as routine ids, day 1 first.
  late List<String> _days;
  int? _daysPerWeek;

  /// Routines the builder made from here: they stay if this is discarded.
  final _made = <String>{};
  bool _dirty = false;
  bool _saving = false;
  String? _failed;

  /// A day's Undo: it goes with the editor, as it would put a day back
  /// into a program no longer open.
  final _undo = ScreenUndo();

  bool get _isEdit => widget.program != null;

  /// Days a week is the lifter's own programs' (a starter program's
  /// template id names its template).
  bool get _ownsDays => widget.program?.isCustom ?? true;

  /// Leaving for another app goes through hidden and paused before the
  /// system may end the process: the edits are kept then ([_keepDraft]),
  /// as the builder's are (F69).
  late final AppLifecycleListener _lifecycle;

  /// The program as opened ([ProgramDraft.openedAs]); '' for a new one.
  late final String _openedAs;

  /// Whether the draft slot holds this editor's work (it wrote it, or
  /// opened on it): Start program, Save changes, Discard and Delete take it
  /// away.
  bool _ownsDraft = false;

  /// Work kept for this program (or a new one) that this editor didn't
  /// open on: offered at the top, to restore or discard.
  ProgramDraft? _offered;

  ProgramDraftStore get _draftStore => context.read<SettingsController>().programDraft;

  @override
  void initState() {
    super.initState();
    final store = context.read<RoutineStore>();
    final program = widget.program;
    if (program != null) {
      _name = TextEditingController(text: program.name);
      _days = [for (final r in store.routinesIn(program.id)) r.id];
      _daysPerWeek = program.daysPerWeek;
    } else {
      final taken = [for (final p in store.programs) p.name];
      final name = taken.any((t) => FolderNames.same(t, tr('My program')))
          ? RoutineNames.suggest(tr('My program'), taken, from: 2)
          : tr('My program');
      _name = TextEditingController(text: name)
        ..selection = TextSelection(baseOffset: 0, extentOffset: name.length);
      _days = [];
    }
    _openedAs = program == null ? '' : _fingerprint(store, store.findProgram(program.id) ?? program);
    if (widget.draft case final draft?) {
      _applyDraft(draft);
      _ownsDraft = true;
    } else if (_draftStore.draft case final kept? when kept.programId == program?.id) {
      if (programDraftFresh(store, kept)) {
        _offered = kept;
      } else {
        // Stale: the program changed since; its days would undo that.
        _draftStore.clear().catchError((Object e) => debugPrint('Program draft not cleared: $e'));
      }
    }
    _lifecycle = AppLifecycleListener(onHide: _keepDraft, onPause: _keepDraft);
  }

  /// Opens on [draft]: its name, days and days a week, unsaved as they
  /// were. A day deleted since is left out as it is shown ([_dayRoutines]).
  void _applyDraft(ProgramDraft draft) {
    _name.text = draft.name;
    _days = [...draft.days];
    _daysPerWeek = draft.daysPerWeek;
    _made
      ..clear()
      ..addAll(draft.made);
    _dirty = true;
  }

  /// Keeps the edits not saved, while there are any (F69): written when the
  /// app is hidden, not on each edit.
  void _keepDraft() {
    if (!_dirty || _saving || !mounted) return;
    _ownsDraft = true;
    _draftStore
        .save(ProgramDraft(
          programId: widget.program?.id,
          name: _name.text,
          days: [..._days],
          daysPerWeek: _daysPerWeek,
          made: [..._made],
          openedAs: _openedAs,
          savedAt: clock.now(),
        ))
        .catchError((Object e) => debugPrint('Program draft not kept: $e'));
  }

  /// Takes this editor's kept work away: saved, discarded or deleted.
  void _dropDraft() {
    if (!_ownsDraft) return;
    _ownsDraft = false;
    _draftStore.clear().catchError((Object e) => debugPrint('Program draft not cleared: $e'));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    // Left some way other than its own buttons, which take it away first.
    _undo.disposeLater();
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _changed(VoidCallback change) => setState(() {
    change();
    _dirty = true;
    _failed = null;
  });

  /// The days still there (one deleted from the builder meanwhile is gone).
  List<Routine> _dayRoutines(RoutineStore store) => [for (final id in _days) ?store.find(id)];

  /// A snackbar above the Save bar, which a floating one would cover.
  EdgeInsets _aboveSave() {
    final bar = _saveBarKey.currentContext?.findRenderObject();
    final height = bar is RenderBox && bar.hasSize ? bar.size.height : 0.0;
    return EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, height + AppSpacing.sm);
  }

  void _editName() {
    _nameFocus.requestFocus();
    _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);
  }

  /// "New routine": the builder, on a routine called "Day N"; the routine
  /// it saves becomes the next day.
  Future<void> _newDay() async {
    final store = context.read<RoutineStore>();
    final before = {for (final r in store.routines) r.id};
    final saves = store.saveCount;
    final name = RoutineNames.suggest(tr('Day'), [
      for (final r in store.routines) r.name,
    ], from: _dayRoutines(store).length + 1);
    await openRoutineBuilder(context, name: name);
    if (!mounted || store.saveCount == saves) return;
    final made = store.find(store.lastSavedId);
    if (made == null || before.contains(made.id) || _days.contains(made.id)) return;
    _changed(() {
      _days.add(made.id);
      _made.add(made.id);
    });
  }

  /// "Add routines": routines the lifter has, ticked, become the next days.
  Future<void> _pickDays() async {
    final picked = await showGlassSheet<List<String>>(
      context,
      builder: (_) => _PickDaysSheet(program: widget.program, chosen: _days.toSet()),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    _changed(() => _days.addAll(picked.where((id) => !_days.contains(id))));
  }

  void _remove(Routine day) {
    final at = _days.indexOf(day.id);
    if (at < 0) return;
    _changed(() => _days.removeAt(at));
    _undo.show(
      ScaffoldMessenger.of(context),
      tr('Took "{0}" out. It stays in your routines.', [day.name]),
      margin: _aboveSave(),
      undo: () async {
        if (!mounted || _days.contains(day.id)) return;
        _changed(() => _days.insert(math.min(at, _days.length), day.id));
      },
    );
  }

  void _reorder(List<Routine> shown, int from, int to) {
    final ids = [for (final r in shown) r.id];
    ids.insert(to, ids.removeAt(from));
    _changed(() => _days = ids);
  }

  String? _problem(RoutineStore store) =>
      ProgramNames.problem(_name.text) ??
      (_dayRoutines(store).isEmpty ? tr('Add at least one day.') : null);

  Future<void> _save() async {
    final store = context.read<RoutineStore>();
    if (_saving || _problem(store) != null) return;
    FocusScope.of(context).unfocus();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final name = FolderNames.clean(_name.text);
    final days = [for (final r in _dayRoutines(store)) r.id];
    setState(() {
      _saving = true;
      _failed = null;
    });
    try {
      final program = widget.program;
      if (program == null) {
        await store.createProgram(name, days, daysPerWeek: _daysPerWeek);
        _undo.dismiss();
        // Home's Up next: the first day that has exercises to start
        // (`NextWorkout.programDay`).
        final first = store
            .find(days.firstWhere((id) => store.itemsFor(id).isNotEmpty, orElse: () => days.first))
            ?.name;
        _say(messenger,
            first == null ? tr('{0} is your plan.', [name]) : tr('{0} is your plan. Up next: {1}.', [name, first]));
      } else {
        await store.updateProgram(
          program.copyWith(
            name: name,
            templateId: program.isCustom ? Program.customTemplate(daysPerWeek: _daysPerWeek) : null,
          ),
          days,
        );
        _undo.dismiss();
        _say(messenger, tr('Saved {0}.', [name]));
      }
      _dirty = false;
      _dropDraft();
      nav.pop();
    } catch (e) {
      debugPrint('Program not saved: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = _isEdit
              ? tr('Couldn\'t save the program. Try again.')
              : tr('Couldn\'t start the program. Try again.');
        });
      }
    }
  }

  /// "Or browse starter plans": the starter plans; one started closes
  /// the editor, as it is the program now.
  Future<void> _starterPlan() async {
    final nav = Navigator.of(context);
    final started = await choosePlan(context);
    if (started != null && mounted) {
      _dirty = false;
      _dropDraft();
      _undo.dismiss();
      nav.pop();
    }
  }

  Future<void> _delete() async {
    final program = widget.program!;
    final current = context.read<RoutineStore>().findProgram(program.id) ?? program;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final deleted = await confirmDeleteProgram(context, current, messenger: messenger);
    if (deleted && mounted) {
      _dirty = false;
      _dropDraft();
      _undo.dismiss();
      nav.pop();
    }
  }

  Future<void> _maybeLeave() async {
    if (!_dirty) {
      _dropDraft();
      _undo.dismiss();
      Navigator.of(context).pop();
      return;
    }
    final store = context.read<RoutineStore>();
    final made = [for (final id in _made) ?store.find(id)];
    final discard = await confirmDialog(
      context,
      title: _isEdit ? tr('Discard changes?') : tr('Discard this program?'),
      message: [
        _isEdit ? tr('Your edits to this program haven\'t been saved.') : tr('It hasn\'t been started.'),
        if (made.length == 1) tr('{0} stays in {1}.', [made.single.name, tr(RoutineSection.mineTitle)]),
        if (made.length > 1) tr('The routines you made stay in {0}.', [tr(RoutineSection.mineTitle)]),
      ].join(' '),
      // Not "Discard": in Arabic both it and Cancel are إلغاء, two buttons alike.
      confirmLabel: _isEdit ? tr('Discard changes') : tr('Discard program'),
    );
    if (discard && mounted) {
      _dirty = false;
      _dropDraft();
      _undo.dismiss();
      Navigator.of(context).pop();
    }
  }

  /// Work kept for this program that this editor didn't open on (F69):
  /// "Unsaved changes from 14:05", Restore or Discard, as the builder's.
  Widget _offeredBanner(ProgramDraft offered, AppPalette p) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: GlassPanel(
          radius: AppRadii.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  tr('Unsaved changes from {0}',
                      [MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(offered.savedAt))]),
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
              Text(tr('{0} · {1}', [offered.name, plural(offered.days.length, 'day')]),
                  style: TextStyle(color: p.textSecondary)),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: AppSpacing.sm,
                children: [
                  TextButton(
                    onPressed: () {
                      setState(() => _offered = null);
                      _draftStore.clear();
                    },
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: Text(tr('Discard'), style: TextStyle(color: p.textSecondary)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _applyDraft(offered);
                      _ownsDraft = true;
                      _offered = null;
                      _failed = null;
                    }),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: Text(tr('Restore'), style: TextStyle(color: p.accentText, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    final days = _dayRoutines(store);
    final problem = _problem(store);
    final running = store.activeProgram;
    final ends = !_isEdit && running != null ? running : null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GlassScaffold(
        maxWidth: kFormMaxWidth,
        appBar: AppBar(
          title: Text(_isEdit ? tr('Edit program') : tr('New program')),
          actions: [
            if (_isEdit)
              IconButton(
                icon: Icon(AppIcons.delete),
                tooltip: tr('Delete program'),
                color: p.dangerText,
                onPressed: _saving ? null : _delete,
              ),
            const SizedBox(width: AppSpacing.xs),
          ],
        ),
        body: ReorderableListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xl,
          ),
          buildDefaultDragHandles: false,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_offered case final offered?) _offeredBanner(offered, p),
              if (!_isEdit) ...[
                Text(
                  tr('Pick the routines you do in turn. Up next on Home goes through them in order, then starts again. Folders just group routines.'),
                  style: context.secondaryText,
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AdaptiveTextButton(
                    label: tr('Or browse starter plans'),
                    onPressed: _starterPlan,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              TextField(
                controller: _name,
                focusNode: _nameFocus,
                // A new program asks for its name first.
                autofocus: !_isEdit,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                inputFormatters: [LengthLimitingTextInputFormatter(ProgramNames.maxLength)],
                onChanged: (_) => _changed(() {}),
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                decoration: InputDecoration(
                  labelText: tr('Program name'),
                  errorText: ProgramNames.problem(_name.text),
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    tooltip: tr('Rename program'),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: _editName,
                  ),
                ),
              ),
              if (_ownsDays) ...[
                const SizedBox(height: AppSpacing.lg),
                _DaysPerWeek(
                  value: _daysPerWeek,
                  onChanged: (n) => _changed(() => _daysPerWeek = n),
                ),
              ],
              SectionLabel(
                tr('Days ({0})', [days.length]),
                trailing: days.length > 1
                    ? Text(tr('Drag to reorder'), style: TextStyle(color: p.textTertiary, fontSize: 12))
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.cardInset,
                  0,
                  AppSpacing.cardInset,
                  AppSpacing.md,
                ),
                child: Text(
                  days.isEmpty
                      ? tr('Each day is a routine. Make a new one or add routines you have.')
                      : tr('Up next goes in this order, then round again.'),
                  style: context.secondaryText,
                ),
              ),
            ],
          ),
          footer: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: _AddDayButtons(
              onNew: _saving ? null : _newDay,
              onPick: _saving ? null : _pickDays,
            ),
          ),
          itemCount: days.length,
          onReorderItem: (from, to) => _reorder(days, from, to),
          itemBuilder: (context, i) {
            final day = days[i];
            return Padding(
              key: ValueKey(day.id),
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: ReorderableDelayedDragStartListener(
                index: i,
                child: _DayTile(
                  day: day,
                  number: i + 1,
                  index: i,
                  onRemove: _saving ? null : () => _remove(day),
                ),
              ),
            );
          },
        ),
        bottom: Padding(
          key: _saveBarKey,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_failed != null) ...[
                InlineError(_failed!, textAlign: TextAlign.center),
                const SizedBox(height: AppSpacing.sm),
              ] else if (!_isEdit && days.isNotEmpty) ...[
                Text(
                  [
                    tr('Up next follows it.'),
                    if (ends != null) tr('{0} ends; its workouts stay in your routines.', [ends.name]),
                  ].join(' '),
                  textAlign: TextAlign.center,
                  style: context.secondaryText,
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              PrimaryButton(
                label: _isEdit ? tr('Save changes') : tr('Start program'),
                icon: _isEdit ? Icons.check_rounded : Icons.play_arrow_rounded,
                loading: _saving,
                onPressed: problem == null && !_saving ? _save : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// "Days a week": optional, Not set or 1 to 7. Up next goes by order, not
/// by weekday, so it is what the program is for, shown with it.
class _DaysPerWeek extends StatelessWidget {
  const _DaysPerWeek({required this.value, required this.onChanged});

  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Days a week'), style: Theme.of(context).textTheme.titleSmall),
        Text(tr('Optional. Up next goes by order, not by weekday.'), style: context.secondaryText),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.xs,
          children: [
            GlassChip(label: tr('Not set'), selected: value == null, onTap: () => onChanged(null)),
            for (var n = 1; n <= Program.maxDaysPerWeek; n++)
              Semantics(
                label: plural(n, 'day'),
                excludeSemantics: true,
                selected: value == n,
                button: true,
                onTap: () => onChanged(value == n ? null : n),
                child: GlassChip(
                  label: '$n',
                  selected: value == n,
                  onTap: () => onChanged(value == n ? null : n),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// "New routine" and "Add routines" under the days: side by side, or one
/// above the other at large text.
class _AddDayButtons extends StatelessWidget {
  const _AddDayButtons({required this.onNew, required this.onPick});

  final VoidCallback? onNew;
  final VoidCallback? onPick;

  @override
  Widget build(BuildContext context) {
    final make = GlassButton(
      label: tr('New routine'),
      icon: Icons.add_rounded,
      expand: true,
      onPressed: onNew,
    );
    final pick = GlassButton(
      label: tr('Add routines'),
      icon: Icons.playlist_add_rounded,
      expand: true,
      onPressed: onPick,
    );
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          make,
          const SizedBox(height: AppSpacing.sm),
          pick,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: make),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: pick),
      ],
    );
  }
}

/// One day: its number, the routine's name and exercises, Remove and a
/// drag handle. A tap opens the routine in the builder.
class _DayTile extends StatelessWidget {
  const _DayTile({
    required this.day,
    required this.number,
    required this.index,
    required this.onRemove,
  });

  final Routine day;
  final int number;
  final int index;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    final library = context.watch<LibraryStore>();
    final items = store.itemsFor(day.id);
    final names = items.map((i) => library.find(i.exerciseId)?.displayName).whereType<String>().join(listComma);
    return GlassPanel(
      blur: false,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.xs,
        AppSpacing.xs,
      ),
      onTap: () => openRoutineBuilder(context, routine: day),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: p.glassFillStrong, shape: BoxShape.circle),
              child: Text(
                '$number',
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Semantics(
                label: tr('Day {0}', [number]),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      day.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      names.isEmpty ? tr('No exercises yet') : names,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: tr('Remove {0} from the program', [day.name]),
            icon: Icon(Icons.remove_circle_outline_rounded, color: p.textSecondary),
            onPressed: onRemove,
          ),
          // Screen readers move days with the list's own actions.
          ExcludeSemantics(
            child: ReorderableDragStartListener(
              index: index,
              child: SizedBox.square(
                dimension: 48,
                child: Icon(Icons.drag_indicator_rounded, color: p.textTertiary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Add routines": every routine not a day already (one taken out in this
/// editor too), ticked to become the next days in list order, each saying
/// where it is now (a routine moves into the program; a day of another
/// program leaves that one).
class _PickDaysSheet extends StatefulWidget {
  const _PickDaysSheet({required this.program, required this.chosen});

  final Program? program;
  final Set<String> chosen;

  @override
  State<_PickDaysSheet> createState() => _PickDaysSheetState();
}

class _PickDaysSheetState extends State<_PickDaysSheet> {
  final _ticked = <String>{};

  String _where(RoutineStore store, Routine r) {
    // A day taken out of this program while editing it: still its day
    // until Save.
    if (widget.program case final edited? when r.programId == edited.id) {
      return tr('Taken out of {0}', [edited.name]);
    }
    if (store.findProgram(r.programId) case final p? when !store.isOwn(r)) {
      return tr('Day {0} of {1}', [(r.programDay ?? 0) + 1, p.name]);
    }
    return tr('In {0}', [r.folder ?? tr(RoutineSection.mineTitle)]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    // Every routine not a day now: a day taken out in this editor (its
    // Undo gone) can come back this way.
    final others = [
      for (final r in store.routines)
        if (!widget.chosen.contains(r.id)) r,
    ];
    // In the order they will be added: the list's.
    final picked = [
      for (final r in others)
        if (_ticked.contains(r.id)) r.id,
    ];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Add routines'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            others.isNotEmpty
                ? tr('They move into the program, as its next days.')
                : store.routines.isEmpty
                ? tr('You have no routines yet. Make a new one instead.')
                : tr('Every routine you have is a day already. Make a new one instead.'),
            style: context.secondaryText,
          ),
          if (others.isNotEmpty)
            Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final r in others)
                    CheckboxListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _ticked.contains(r.id),
                      onChanged: (v) =>
                          setState(() => v == true ? _ticked.add(r.id) : _ticked.remove(r.id)),
                      title: Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        _where(store, r),
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: picked.isEmpty ? tr('Add days') : tr('Add {0}', [plural(picked.length, 'day')]),
            icon: Icons.playlist_add_rounded,
            onPressed: picked.isEmpty ? null : () => Navigator.of(context).pop(picked),
          ),
        ],
      ),
    );
  }
}
