import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../models/coach_program.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../services/cloud/coach_api.dart';
import '../services/routine_sections.dart';
import '../state/client_coach_controller.dart' show messageFor;
import '../state/coach_controller.dart';
import '../state/library_store.dart';
import '../state/program_draft_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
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
/// With [sendTo], it makes a program for a coach's client and sends it
/// ([ProgramEditorScreen.sendTo]).
Future<void> openProgramEditor(BuildContext context, {Program? program, ProgramDraft? draft, SendTarget? sendTo}) =>
    Navigator.of(context).pushNamed(AppRoutes.programEditor,
        arguments: {'program': program, 'draft': ?draft, 'sendTo': ?sendTo});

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

/// [raw] cleaned and cut to a program or folder name's length.
String clipProgramName(String raw) {
  final name = FolderNames.clean(raw);
  if (name.runes.length <= FolderNames.maxLength) return name;
  return String.fromCharCodes(name.runes.take(FolderNames.maxLength)).trim();
}

/// Where a day made for client [clientName] is filed: "For Mona" (one of
/// that name already, case not counting, if there is one).
String clientFolderName(RoutineStore store, String clientName) {
  final name = clipProgramName(tr('For {0}', [clientName]));
  return store.folderNames.firstWhere((f) => FolderNames.same(f, name), orElse: () => name);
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
  const ProgramEditorScreen({super.key, this.program, this.draft, this.sendTo});

  /// Null for a new program.
  final Program? program;

  /// The work kept when the app last left the editor (F69), to open on.
  final ProgramDraft? draft;

  /// A coach's client to make a program for (coach-2 T10): it opens on the
  /// days last sent them that are still here (or on [draft]'s, a PDF
  /// import's, coach-4 T12), its days are built in the
  /// client's unit, a day made here is filed in "For {client}", and its
  /// button sends it rather than starting it here. No draft is kept and
  /// nothing changes on this phone's own plan. Without [program].
  final SendTarget? sendTo;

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

  /// Making a program for [ProgramEditorScreen.sendTo].
  bool get _sending => widget.sendTo != null;

  /// The server calls of send mode; null otherwise.
  CoachController? _coach;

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
    if (widget.sendTo case final to?) {
      _coach = CoachController(api: context.read<CoachApi>());
      // An imported program's days, else the days last sent.
      final draft = widget.draft;
      final last = draft == null ? context.read<SettingsController>().coachSent.lastSent(to.linkId) : null;
      final name = draft?.name ?? last?.name ?? clipProgramName(tr('Program for {0}', [to.clientName]));
      _name = TextEditingController(text: name)
        ..selection = TextSelection(baseOffset: 0, extentOffset: name.length);
      // A day deleted since is left out.
      _days = [for (final id in draft?.days ?? last?.dayIds ?? const <String>[]) if (store.find(id) != null) id];
      _daysPerWeek = draft != null ? draft.daysPerWeek : last?.daysPerWeek;
      if (draft != null) _made.addAll(draft.made);
    } else if (program != null) {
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
    if (_sending) {
      // A program for someone else keeps no draft (and offers none).
    } else if (widget.draft case final draft?) {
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
    if (_sending || !_dirty || _saving || !mounted) return;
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
    _coach?.dispose();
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

  String _clientFolder(RoutineStore store) => clientFolderName(store, widget.sendTo!.clientName);

  /// Send mode's limit on days (the server's).
  bool _full(RoutineStore store) => _sending && _dayRoutines(store).length >= CoachProgramPayload.maxDays;

  /// "New routine": the builder, on a routine called "Day N"; the routine
  /// it saves becomes the next day.
  Future<void> _newDay() async {
    final store = context.read<RoutineStore>();
    final before = {for (final r in store.routines) r.id};
    final saves = store.saveCount;
    final name = RoutineNames.suggest(tr('Day'), [
      for (final r in store.routines) r.name,
    ], from: _dayRoutines(store).length + 1);
    await openRoutineBuilder(context, name: name, unit: widget.sendTo?.unit);
    if (!mounted || store.saveCount == saves) return;
    final made = store.find(store.lastSavedId);
    if (made == null || before.contains(made.id) || _days.contains(made.id)) return;
    if (_sending) {
      try {
        await context.read<SettingsController>().coachSent.keepClientFolder(_clientFolder(store));
        await store.moveToFolder([made.id], _clientFolder(store));
      } catch (e) {
        debugPrint('Day not filed for the client: $e');
      }
      if (!mounted) return;
    }
    _changed(() {
      _days.add(made.id);
      _made.add(made.id);
    });
  }

  /// "Add routines": routines the lifter has, ticked, become the next days.
  Future<void> _pickDays() async {
    final picked = await showGlassSheet<List<String>>(
      context,
      builder: (_) => _PickDaysSheet(program: widget.program, chosen: _days.toSet(), sending: _sending),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final room = _sending
        ? math.max(0, CoachProgramPayload.maxDays - _dayRoutines(context.read<RoutineStore>()).length)
        : picked.length;
    _changed(() => _days.addAll(picked.where((id) => !_days.contains(id)).take(room)));
  }

  void _remove(Routine day) {
    final at = _days.indexOf(day.id);
    if (at < 0) return;
    _changed(() => _days.removeAt(at));
    _undo.show(
      ScaffoldMessenger.of(context),
      // Out of My workouts, where nothing comes after, Save deletes it
      // (RoutineStore.updateProgram).
      context.read<RoutineStore>().isMyWorkouts(widget.program)
          ? tr('Took "{0}" out. Saving deletes it; it stays in Recently deleted for {1} days.',
              [day.name, RoutineStore.deletedRetention.inDays])
          : tr('Took "{0}" out. It goes to My workouts.', [day.name]),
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

  /// The days as the server takes them: weights in kg, each day's items.
  CoachProgramPayload _payload(RoutineStore store) => CoachProgramPayload.fromRoutines(
        name: FolderNames.clean(_name.text),
        daysPerWeek: _daysPerWeek,
        days: [for (final r in _dayRoutines(store)) (r, store.itemsFor(r.id))],
        library: context.read<LibraryStore>().byId,
      );

  /// Send mode's "Send to Mona": it is sent, remembered for next time (a PDF
  /// import being checked for the client is done with), and the editor
  /// closes; a failure (offline within the API's timeout) keeps
  /// it open with the reason, and nothing is sent.
  Future<void> _send() async {
    final to = widget.sendTo!;
    final store = context.read<RoutineStore>();
    if (_saving || _problem(store) != null) return;
    FocusScope.of(context).unfocus();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final memory = context.read<SettingsController>().coachSent;
    final payload = _payload(store);
    setState(() {
      _saving = true;
      _failed = null;
    });
    final id = await _coach!.sendProgram(to.clientUid, payload);
    if (id == null) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = messageFor(_coach!.error ?? CoachApiError.server);
        });
      }
      return;
    }
    try {
      await memory.remember(to.linkId,
          name: payload.name, daysPerWeek: payload.daysPerWeek, dayIds: [for (final r in _dayRoutines(store)) r.id]);
      await memory.clearImport(to.linkId);
      await memory.clearPendingImport(to.linkId);
    } catch (e) {
      debugPrint('What was sent is not remembered: $e');
    }
    _dirty = false;
    _undo.dismiss();
    _say(messenger, tr('Sent {0} to {1}. It starts when they accept it.', [payload.name, to.clientName]));
    if (mounted) nav.pop();
  }

  /// Send mode's "Save as template": kept on the server to send again; the
  /// editor stays open.
  Future<void> _saveTemplate() async {
    final store = context.read<RoutineStore>();
    if (_saving || _problem(store) != null) return;
    FocusScope.of(context).unfocus();
    final messenger = ScaffoldMessenger.of(context);
    final payload = _payload(store);
    setState(() {
      _saving = true;
      _failed = null;
    });
    final id = await _coach!.saveTemplate(payload);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failed = id == null ? messageFor(_coach!.error ?? CoachApiError.server) : null;
    });
    if (id != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(tr('Saved {0} as a template.', [payload.name])),
          behavior: SnackBarBehavior.floating,
          margin: _aboveSave(),
        ));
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
    // Where the days made here are: a client's in "For Mona".
    final kept = _sending ? _clientFolder(store) : tr('My workouts');
    final discard = await confirmDialog(
      context,
      title: _isEdit ? tr('Discard changes?') : tr('Discard this program?'),
      message: [
        _isEdit
            ? tr('Your edits to this program haven\'t been saved.')
            : _sending
            ? tr("It hasn't been sent.")
            : tr('It hasn\'t been started.'),
        if (made.length == 1) tr('{0} stays in {1}.', [made.single.name, kept]),
        if (made.length > 1) tr('The days you made stay in {0}.', [kept]),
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
    final to = widget.sendTo;
    final full = _full(store);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GlassScaffold(
        maxWidth: kFormMaxWidth,
        appBar: AppBar(
          title: Text(to != null
              ? tr('Program for {0}', [to.clientName])
              : _isEdit
              ? tr('Edit program')
              : tr('New program')),
          actions: [
            if (to != null)
              IconButton(
                icon: const Icon(Icons.bookmark_add_outlined),
                tooltip: tr('Save as template'),
                onPressed: problem == null && !_saving ? _saveTemplate : null,
              ),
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
              if (!_isEdit && !_sending) ...[
                Text(
                  tr('Pick the days you do in turn. Up next on Home goes through them in order, then starts again.'),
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
                      ? tr('Make a new day, or add days you have.')
                      : tr('Up next goes in this order, then round again.'),
                  style: context.secondaryText,
                ),
              ),
            ],
          ),
          footer: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AddDayButtons(
                  onNew: _saving || full ? null : _newDay,
                  onPick: _saving || full ? null : _pickDays,
                ),
                if (full) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    tr('A program has at most {0} days.', [CoachProgramPayload.maxDays]),
                    textAlign: TextAlign.center,
                    style: context.secondaryText,
                  ),
                ],
              ],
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
                  unit: to?.unit,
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
              ] else if (!_isEdit && !_sending && days.isNotEmpty) ...[
                Text(
                  [
                    tr('Up next follows it.'),
                    if (ends != null) tr('{0} ends; you keep its days.', [ends.name]),
                  ].join(' '),
                  textAlign: TextAlign.center,
                  style: context.secondaryText,
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              PrimaryButton(
                label: to != null
                    ? tr('Send to {0}', [to.clientName])
                    : _isEdit
                    ? tr('Save changes')
                    : tr('Start program'),
                icon: to != null
                    ? Icons.send_rounded
                    : _isEdit
                    ? Icons.check_rounded
                    : Icons.play_arrow_rounded,
                loading: _saving,
                onPressed: problem == null && !_saving ? (to != null ? _send : _save) : null,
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
      label: tr('New day'),
      icon: Icons.add_rounded,
      expand: true,
      onPressed: onNew,
    );
    final pick = GlassButton(
      label: tr('Add existing days'),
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
    this.unit,
  });

  final Routine day;
  final int number;
  final int index;
  final VoidCallback? onRemove;

  /// The unit the builder opens in; Settings' when null.
  final WeightUnit? unit;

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
      onTap: () => openRoutineBuilder(context, routine: day, unit: unit),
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
  const _PickDaysSheet({required this.program, required this.chosen, this.sending = false});

  final Program? program;
  final Set<String> chosen;

  /// For a client (send mode): nothing moves here.
  final bool sending;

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
      // The lifter's routines, filed (owner, 4 Dec): no day of a plan.
      if (p.neverRan) return tr('In {0}', [p.name]);
      return tr('Day {0} of {1}', [(r.programDay ?? 0) + 1, p.name]);
    }
    return tr('In {0}', [r.folder ?? tr('My workouts')]);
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
          Text(tr('Add existing days'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            others.isNotEmpty
                ? widget.sending
                      ? tr("They're sent as its next days. Yours stay where they are.")
                      : tr('They move into the program, as its next days.')
                : store.routines.isEmpty
                ? tr('You have no days yet. Make a new one instead.')
                : tr('All your days are in this program already. Make a new one instead.'),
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
