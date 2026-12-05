import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../app_routes.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../services/demo_service.dart';
import '../services/routine_sections.dart' show RoutineNames;
import '../services/supersets.dart';
import '../state/builder_draft_store.dart';
import '../state/active_session_controller.dart' show SwitchPreview;
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_item_draft.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_defaults.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/adaptive.dart' show AppIcons;
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/custom_exercise_actions.dart' show ExerciseHolder, ExerciseHolderScope;
import '../widgets/exercise_reorder.dart';
import '../widgets/feature_gate.dart';
import '../widgets/glass.dart';
import '../widgets/routine_actions.dart';
import '../widgets/routine_builder/routine_exercise_card.dart';
import '../widgets/routine_builder/routine_rest.dart';
import '../widgets/superset_tag.dart';
import '../widgets/swap_sheet.dart';
import '../widgets/undo_snack.dart';
import 'exercise_library_screen.dart';
import '../l10n/l10n.dart';

/// What a button that opens the builder on a new routine says, wherever
/// it is: Home, History's and the Routines page's empty states, the first
/// run (owner feedback, UX round 2: one name for one action).
const kCreateRoutineLabel = 'Create a routine';

/// Opens the builder on [routine], or on a new routine when null: the
/// named route [AppRoutes.routineBuilder] with `{'routine': routine}`. A
/// new routine is called [name] until the lifter names it ("Day 3" from
/// the program editor), else "Routine N" ([RoutineNames.suggest]). With
/// [draft], it opens on the work kept when the app last left it (F69).
/// With [unit], weights are shown and typed in it rather than Settings'
/// (a coach making a day for a client in theirs).
Future<void> openRoutineBuilder(
  BuildContext context, {
  Routine? routine,
  String? name,
  BuilderDraft? draft,
  WeightUnit? unit,
}) =>
    Navigator.of(context).pushNamed(AppRoutes.routineBuilder,
        arguments: {'routine': routine, 'name': ?name, 'draft': ?draft, 'unit': ?unit});

/// The builder's kept work ([BuilderDraftStore]) opened again (Home's and
/// the Routines tab's [UnsavedRoutineCard]): over its routine as it is now,
/// or, if that changed since (a workout's progression, a sync, a restore),
/// over it or as a copy, as the lifter picks; as a new routine if it was
/// deleted.
Future<void> continueBuilderDraft(BuildContext context) async {
  final draft = context.read<SettingsController>().builderDraft.draft;
  if (draft == null) return;
  final store = context.read<RoutineStore>();
  final routine = store.find(draft.routineId);
  if (draft.routineId != null && routine == null) {
    return openRoutineBuilder(context, draft: draft.asNew());
  }
  if (routine != null && BuilderDraft.fingerprint(routine.name, store.itemsFor(routine.id)) != draft.openedAs) {
    final over = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('{0} changed since', [routine.name])),
        content: Text(tr('It changed after you left your edits, after a workout or from another phone. Put your edits over it, or keep them as a copy?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Keep as a copy'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Put them over it'))),
        ],
      ),
    );
    if (over == null || !context.mounted) return;
    if (!over) return openRoutineBuilder(context, draft: draft.asNew(name: tr('{0} (copy)', [draft.name])));
  }
  return openRoutineBuilder(context, routine: routine, draft: draft);
}

/// On Home and the Routines tab, after a cold start that lost the builder
/// (F69): "Unsaved routine · Push Day · 6 exercises", with Continue and
/// Discard (with Undo: it throws away minutes of work). As the workout's
/// Resume does, it shows wherever the lifter lands.
class UnsavedRoutineCard extends StatelessWidget {
  const UnsavedRoutineCard({super.key, this.padding = const EdgeInsets.only(bottom: AppSpacing.md)});

  final EdgeInsets padding;

  Future<void> _discard(BuildContext context, BuilderDraftStore drafts, BuilderDraft draft) async {
    final messenger = ScaffoldMessenger.of(context);
    await drafts.clear();
    showUndoSnack(messenger, tr('Unsaved routine discarded.'), undo: () => drafts.save(draft));
  }

  @override
  Widget build(BuildContext context) {
    final drafts = context.read<SettingsController>().builderDraft;
    return ListenableBuilder(
      listenable: drafts,
      builder: (context, _) {
        final draft = drafts.draft;
        // While the builder is open, its own work is in it, not here.
        if (draft == null || ModalRoute.of(context)?.isCurrent == false) return const SizedBox.shrink();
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
                      child: Text(tr('Unsaved routine'),
                          style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17)),
                    ),
                  ),
                ]),
                const SizedBox(height: AppSpacing.xs),
                Text('${draft.name} · ${plural(draft.items.length, 'exercise')}',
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
                      onPressed: () => continueBuilderDraft(context),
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

/// Screen 5: name a routine, add exercises, set targets, attach photos.
///
/// The name is the title at the top, plainly editable (a pencil beside it,
/// Hevy's "Routine title"): a new routine starts as "Routine 3" with the
/// field focused and the name selected, so the first thing typed names it.
///
/// Each exercise is the workout's card without ✓ or PREVIOUS
/// ([RoutineExerciseCard], hevy-reference H16), with its rest row opening
/// the per-set rest sheet (roadmap §3.8).
///
/// "Add exercises" is the bar's +, at the top (owner feedback, UX round 1)
/// and always in reach however long the routine, and a button of the same
/// name under the last card (owner, after UX round 2: both ends). A routine
/// with none has that button under its name, its empty state's. Exercises picked go at the end
/// (Hevy's place for them), and the first of them scrolls into view. Removing an exercise or a set says so with Undo, which
/// puts it back where it was. A long press on a card's header, or a drag on
/// its handle, turns the cards into one line each to move it
/// ([ExerciseReorderHost]). The routine's own rest is under
/// the list ([RoutineRestPanel]): "Rest for new exercises" with Apply to
/// all, or a Beginner's "Rest between sets". There is no "One for all /
/// Per exercise" mode any more: it overwrote each exercise's rest.
class RoutineBuilderScreen extends StatefulWidget {
  const RoutineBuilderScreen({super.key, this.routine, this.suggestedName, this.draft, this.unit});
  final Routine? routine;

  /// The unit weights are shown and typed in; Settings' when null.
  final WeightUnit? unit;

  /// The work kept when the app last left the builder (F69), to open on.
  final BuilderDraft? draft;

  /// The bar's "+" (Add exercises), the builder's one way to add (for
  /// tests).
  static const addKey = ValueKey('builder-add');

  /// "Add exercises" under the name while the routine has none: the empty
  /// routine's own button (for tests).
  static const addEmptyKey = ValueKey('builder-add-empty');

  /// The same button under the last card once the routine has exercises,
  /// beside the bar's "+" (for tests).
  static const addEndKey = ValueKey('builder-add-end');

  /// The list of cards (for tests).
  static const listKey = ValueKey('builder-list');

  /// A new routine's name until the lifter changes it; "Routine N" when
  /// null.
  final String? suggestedName;

  @override
  State<RoutineBuilderScreen> createState() => _RoutineBuilderScreenState();
}

/// The bar's ⋯.
enum _BarAction { delete }

class _RoutineBuilderScreenState extends State<RoutineBuilderScreen> {
  static const _uuid = Uuid();

  final _form = GlobalKey<FormState>();
  final _nameKey = GlobalKey();
  final _nameFocus = FocusNode();
  final _saveBarKey = GlobalKey();
  final _scroll = ScrollController();
  late final TextEditingController _name;
  late final WeightUnit _unit;
  final List<RoutineItemDraft> _drafts = [];

  /// The routine's rest after each set: what new exercises rest, what
  /// Apply to all sets, and a Beginner's "Rest between sets". Not saved
  /// itself (design/rest.md §5.2).
  late int _routineRest;

  /// Until the lifter sets [_routineRest] (or applies it), a new routine's
  /// exercises rest Settings' time for their kind (big lifts or other),
  /// and the panel shows Settings' "other" time.
  late bool _restFollowsSettings;

  bool _saving = false;
  bool _dirty = false;

  /// A snackbar names a field to fix: the first edit takes it away.
  bool _problemShown = false;

  /// The exercise whose removed set the snackbar's Undo puts back.
  RoutineItemDraft? _undoFor;

  /// Exercises removed while their Undo shows: kept whole (rows, rest,
  /// edits) until it closes, then let go.
  final Set<RoutineItemDraft> _removed = {};

  /// This screen's Undo (a set or an exercise): it goes with the screen,
  /// as it would put something back into a routine no longer open.
  final _undo = ScreenUndo();

  /// Exercises a Beginner's "Rest between sets" found resting a time of
  /// their own after each set (a starter program's 1:00 on the crunch):
  /// it leaves them, even when it passes through their time on the way
  /// ([_keepsOwnRest]).
  final Set<RoutineItemDraft> _ownRest = {};

  bool get _isEdit => widget.routine != null;

  /// Made for someone else, in their unit ([RoutineBuilderScreen.unit]):
  /// one unit for every exercise, and new exercises' targets from the
  /// plain defaults, not this phone's level and history.
  bool get _forClient => widget.unit != null;

  /// What [e]'s weights are shown and typed in.
  WeightUnit _unitOf(Exercise e) => _forClient ? _unit : (e.unitOverride ?? _unit);

  /// The level a new exercise's targets are for.
  ExperienceLevel _itemLevel(TrainingProfile training) =>
      _forClient ? ExperienceLevel.intermediate : training.effectiveLevel;

  /// Leaving for another app goes through hidden and paused before the
  /// system may end the process: the edits are kept then ([_keepDraft]).
  late final AppLifecycleListener _lifecycle;

  /// The routine as opened ([BuilderDraft.openedAs]).
  late final String _openedAs;

  /// Whether the draft slot holds this builder's work (it wrote it, or
  /// opened on it): Save, Discard and Delete take it away.
  bool _ownsDraft = false;

  /// Work kept for this routine (or a new one) that this builder didn't
  /// open on: offered at the top, to restore or discard.
  BuilderDraft? _offered;

  BuilderDraftStore get _draftStore => context.read<SettingsController>().builderDraft;

  @override
  void initState() {
    super.initState();
    final training = context.read<TrainingProfile>();
    _unit = widget.unit ?? context.read<SettingsController>().workoutUnit;
    final name = widget.routine?.name ??
        widget.suggestedName ??
        RoutineNames.suggest(
            tr('Routine'), [for (final r in context.read<RoutineStore>().routines) r.name]);
    _name = TextEditingController(text: name);
    // A new routine's name is selected, so typing replaces it.
    if (!_isEdit) _name.selection = TextSelection(baseOffset: 0, extentOffset: name.length);
    final items = _isEdit ? context.read<RoutineStore>().itemsFor(widget.routine!.id) : const [];
    for (final i in items) {
      _track(RoutineItemDraft(i));
    }
    // An existing routine's exercises already rest what they rest; the
    // panel starts at the time most of them share.
    final shared = routineRestOf([for (final i in items) i.restSeconds],
        settingsDefault: training.restOtherSeconds);
    _restFollowsSettings = shared == null;
    _routineRest = shared ?? training.restOtherSeconds;
    _openedAs = BuilderDraft.fingerprint(widget.routine?.name ?? '', [...items]);
    if (widget.draft case final draft?) {
      _applyDraft(draft);
      _ownsDraft = true;
    } else if (_draftStore.draft case final kept? when kept.routineId == widget.routine?.id) {
      _offered = kept;
    }
    _lifecycle = AppLifecycleListener(onHide: _keepDraft, onPause: _keepDraft);
  }

  /// Opens on [draft]: its name, its exercises (but those the library no
  /// longer has, merged or deleted since: Save would fail on them) and its
  /// rest. Unsaved, as it was.
  void _applyDraft(BuilderDraft draft) {
    final library = context.read<LibraryStore>();
    final routine = widget.routine;
    final kept = {
      if (routine != null)
        for (final i in context.read<RoutineStore>().itemsFor(routine.id)) i.id,
    };
    for (final d in _drafts) {
      d
        ..removeListener(_edited)
        ..dispose();
    }
    _drafts.clear();
    _name.text = draft.name;
    for (final (i, item) in draft.items.indexed) {
      if (library.find(item.exerciseId) == null) continue;
      _track(RoutineItemDraft(item, isNew: draft.isNew[i] || !kept.contains(item.id)));
    }
    _routineRest = draft.routineRest;
    _restFollowsSettings = draft.restFollowsSettings;
    _dirty = true;
  }

  /// Keeps the edits not saved, while there are any (F69): written when the
  /// app is hidden, not on each edit, so typing writes nothing.
  void _keepDraft() {
    if (!_dirty || _saving || !mounted) return;
    _ownsDraft = true;
    final routineId = widget.routine?.id;
    _draftStore
        .save(BuilderDraft(
          routineId: routineId,
          name: _name.text,
          items: [
            for (final (i, d) in _drafts.indexed) d.toItem(routineId: routineId ?? '', order: i, newId: _uuid.v4),
          ],
          isNew: [for (final d in _drafts) d.isNew],
          routineRest: _routineRest,
          restFollowsSettings: _restFollowsSettings,
          openedAs: _openedAs,
          savedAt: clock.now(),
        ))
        .catchError((Object e) => debugPrint('Builder draft not kept: $e'));
  }

  /// Takes this builder's kept work away: saved, discarded or deleted.
  void _dropDraft() {
    if (!_ownsDraft) return;
    _ownsDraft = false;
    _draftStore.clear().catchError((Object e) => debugPrint('Builder draft not cleared: $e'));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    // Left some way other than Save, Discard or Delete, which take it away
    // before they pop.
    _undo.disposeLater();
    _name.dispose();
    _nameFocus.dispose();
    _scroll.dispose();
    for (final d in _drafts) {
      d
        ..removeListener(_edited)
        ..dispose();
    }
    for (final d in _removed) {
      d.dispose();
    }
    _removed.clear();
    super.dispose();
  }

  void _track(RoutineItemDraft d) {
    d.addListener(_edited);
    _drafts.add(d);
  }

  void _edited() {
    _dirty = true;
    if (_problemShown) {
      _problemShown = false;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
    }
  }

  /// Clear of the Save button, which sits at the bottom of the body where
  /// a floating snackbar would cover it.
  EdgeInsets _aboveSave() {
    final bar = _saveBarKey.currentContext?.findRenderObject();
    final saveHeight = bar is RenderBox && bar.hasSize ? bar.size.height : 0.0;
    return EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, saveHeight + AppSpacing.sm);
  }

  /// A snackbar just above the Save button. [undo] adds Undo
  /// ([showUndoSnack]), which puts something back into [of]: removing that
  /// exercise replaces the snackbar with its own, and an Undo for an
  /// exercise no longer here does nothing.
  void _notice(String message, {VoidCallback? undo, RoutineItemDraft? of, bool problem = false}) {
    _problemShown = problem;
    _undoFor = undo == null ? null : of;
    final messenger = ScaffoldMessenger.of(context);
    if (undo != null) {
      _showUndo(messenger, message, () {
        if (of == null || _drafts.contains(of)) undo();
      });
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), margin: _aboveSave()));
  }

  /// [message] with Undo above Save, gone with the screen.
  void _showUndo(ScaffoldMessengerState messenger, String message, VoidCallback undo,
      {VoidCallback? commit}) {
    _undo.show(messenger, message, margin: _aboveSave(), undo: () {
      if (mounted) undo();
    }, commit: commit);
  }

  /// What the routine's rest shows: Settings' time for other exercises
  /// while new exercises still follow Settings.
  int _shownRest(TrainingProfile training) =>
      _restFollowsSettings ? training.restOtherSeconds : _routineRest;

  /// What a new [exercise] rests.
  int _newRest(Exercise exercise) {
    final training = context.read<TrainingProfile>();
    return _restFollowsSettings ? training.restFor(exercise) : _routineRest;
  }

  /// Picks exercises to add at the end (Hevy's place for them). From the
  /// bar's + ([reveal]) the first of them scrolls into view: the end may be
  /// screens away.
  Future<void> _addExercises({bool reveal = false}) async {
    // Those in the routine say "Added", and can be added again: a routine
    // can plan the same exercise twice (P7), each its own card.
    final picked = await pickExercises(
      context,
      added: _drafts.map((d) => d.exerciseId).toSet(),
      holder: ExerciseHolder.routineBuilder,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    // The level's targets (roadmap §4.4), shaped by the lifter's own
    // Advanced targets (the flag, not the level: without it there is no
    // range to set or clear), at the weight of the last top set when the
    // exercise was done before: History is in memory, so nothing waits.
    final training = context.read<TrainingProfile>();
    final level = _itemLevel(training);
    final advancedTargets = training.isOn(Feature.builderAdvanced);
    final history = context.read<HistoryStore>();
    final first = _drafts.length;
    setState(() {
      _dirty = true;
      for (final e in picked) {
        final item = newRoutineItem(
          e,
          restSeconds: _newRest(e),
          level: level,
          advancedTargets: advancedTargets,
          lastTopSet: _forClient
              ? null
              : TrainingDefaults.lastTopSet(
                  sessions: history.sessions,
                  setsBySession: history.setsBySession,
                  exerciseId: e.id,
                ),
          unit: _unitOf(e),
        );
        _track(RoutineItemDraft(item, isNew: true));
      }
    });
    if (reveal && first < _drafts.length) {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && first < _drafts.length) await _reveal(_drafts[first].cardKey, first);
    }
  }

  /// Takes [d] out, with Undo: it comes back where it was, rows, rest and
  /// edits and all (the draft is kept until the snackbar closes), in its
  /// superset again (a superset left with one card is none, logging.md
  /// §15.5).
  void _remove(RoutineItemDraft d) {
    final at = _drafts.indexOf(d);
    if (at < 0) return;
    final ownRest = _ownRest.contains(d);
    final name = _nameOf(d);
    final messenger = ScaffoldMessenger.of(context);
    final group = d.supersetGroup;
    final partners = [
      for (final x in _drafts)
        if (!identical(x, d) && group != null && x.supersetGroup == group) x,
    ];
    setState(() {
      _drafts.removeAt(at);
      _ownRest.remove(d);
      _dirty = true;
      _settleGroups();
    });
    // Its set's Undo would put a set back into an exercise that is gone.
    if (_undoFor == d) _undoFor = null;
    _problemShown = false;
    d.removeListener(_edited);
    _removed.add(d);
    _showUndo(
      messenger,
      tr('Removed {0}', [name]),
      () {
        if (!_removed.remove(d)) return;
        setState(() {
          var back = at.clamp(0, _drafts.length);
          // Never into the middle of a superset made since: after it.
          final left = back > 0 ? _drafts[back - 1].supersetGroup : null;
          if (left != null && back < _drafts.length && _drafts[back].supersetGroup == left && group != left) {
            back = Supersets.runOf(_groups, left)!.end + 1;
          }
          _drafts.insert(back, d);
          // Its superset again, with the cards it had that are in none now.
          for (final x in partners) {
            if (_drafts.contains(x) && x.supersetGroup == null) x.setSupersetGroup(group);
          }
          _settleGroups();
          if (ownRest) _ownRest.add(d);
          _dirty = true;
        });
        d.addListener(_edited);
        SemanticsService.sendAnnouncement(View.of(context), tr('{0} is back', [name]), Directionality.of(context));
      },
      // Its card went with the frame it was removed in; the draft now.
      commit: () {
        if (_removed.remove(d)) d.dispose();
      },
    );
  }

  /// The ⋮ menu's "Replace exercise" (the workout card's, hevy-reference
  /// §2.10, §3.2): the same-movement sheet, then the pick in [d]'s place,
  /// its rows, warm-ups, rest, superset and rule kept, at its own weight
  /// ([replacedRoutineItem]), with Undo. Strict as the workout's Replace:
  /// one already in the routine can't be picked (Add can still add it).
  Future<void> _replace(RoutineItemDraft d) async {
    final from = context.read<LibraryStore>().find(d.exerciseId);
    if (from == null) return;
    final to = await showSwapSheet(
      context,
      exercise: from,
      preview: const SwitchPreview(inPlace: true, logged: 0, moving: 0),
      inWorkout: {for (final x in _drafts) x.exerciseId},
      inBuilder: true,
    );
    final at = _drafts.indexOf(d);
    if (to == null || !mounted || at < 0 || to.id == d.exerciseId) return;
    final training = context.read<TrainingProfile>();
    final history = context.read<HistoryStore>();
    final fresh = newRoutineItem(
      to,
      restSeconds: _newRest(to),
      level: _itemLevel(training),
      advancedTargets: training.isOn(Feature.builderAdvanced),
      lastTopSet: _forClient
          ? null
          : TrainingDefaults.lastTopSet(
              sessions: history.sessions,
              setsBySession: history.setsBySession,
              exerciseId: to.id,
            ),
      unit: _unitOf(to),
    );
    final item = d.toItem(routineId: d.base.routineId, order: d.base.orderInRoutine, newId: () => '');
    final n = RoutineItemDraft(replacedRoutineItem(item, to, fresh: fresh), isNew: d.isNew)
      ..restShown.value = d.restShown.value;
    final message = tr('{0} in place of {1}', [to.displayName, from.displayName]);
    setState(() {
      _drafts[at] = n;
      if (_ownRest.remove(d)) _ownRest.add(n);
      _dirty = true;
    });
    // Its set's Undo would put a set back into an exercise that is gone.
    if (_undoFor == d) _undoFor = null;
    _problemShown = false;
    d.removeListener(_edited);
    n.addListener(_edited);
    _removed.add(d);
    SemanticsService.sendAnnouncement(View.of(context), message, Directionality.of(context));
    _showUndo(
      ScaffoldMessenger.of(context),
      message,
      () {
        if (!_removed.remove(d)) return;
        final i = _drafts.indexOf(n);
        if (i < 0) {
          d.dispose();
          return;
        }
        setState(() {
          // In the superset the card is in now.
          d.setSupersetGroup(n.supersetGroup);
          _drafts[i] = d;
          if (_ownRest.remove(n)) _ownRest.add(d);
          _dirty = true;
        });
        if (_undoFor == n) _undoFor = null;
        n.removeListener(_edited);
        d.addListener(_edited);
        // Its card goes with this frame.
        WidgetsBinding.instance.addPostFrameCallback((_) => n.dispose());
        SemanticsService.sendAnnouncement(
            View.of(context), tr('{0} is back', [from.displayName]), Directionality.of(context));
      },
      commit: () {
        if (_removed.remove(d)) d.dispose();
      },
    );
  }

  /// Moves the exercise at [from] to [to] (a drag, or a screen reader's or
  /// keyboard's Move), supersets kept together ([Supersets.move]): a member
  /// moved away from the others leaves its group, with Undo, and a card
  /// dropped between two members goes past their group.
  void _move(int from, int to) {
    if (from == to || from < 0 || from >= _drafts.length) return;
    final d = _drafts[from];
    final tag = Supersets.tags(_groups)[from];
    final before = _snapshot;
    _applyLayout(Supersets.move(_groups, from, to.clamp(0, _drafts.length - 1)));
    if (tag != null && d.supersetGroup == null) _offerGroupsUndo(tr('{0} left {1}.', [_nameOf(d), tag.label]), before);
  }

  // ---- Supersets and circuits (logging.md §15.2, hevy-reference §2.11) -----

  /// Each card's superset group, in list order.
  List<int?> get _groups => [for (final d in _drafts) d.supersetGroup];

  /// The cards and their groups as they are, for an Undo.
  ({List<RoutineItemDraft> order, List<int?> groups}) get _snapshot => (order: [..._drafts], groups: _groups);

  String _nameOf(RoutineItemDraft d) => context.read<LibraryStore>().find(d.exerciseId)?.displayName ?? tr('Exercise');

  /// The cards in [layout]'s order with its groups.
  void _applyLayout(SupersetLayout layout) {
    if (layout.sameAs(_groups)) return;
    setState(() {
      final next = layout.apply(_drafts);
      _drafts
        ..clear()
        ..addAll(next);
      for (final (i, d) in _drafts.indexed) {
        d.setSupersetGroup(layout.groups[i]);
      }
      _dirty = true;
    });
  }

  /// A superset is two or more cards next to each other: one left alone is
  /// in none. Inside a setState.
  void _settleGroups() {
    final normal = Supersets.normalize(_groups);
    for (final (i, d) in _drafts.indexed) {
      d.setSupersetGroup(normal[i]);
    }
  }

  /// [message] with Undo above Save, putting back the order and groups of
  /// [before], unless the cards changed since.
  void _offerGroupsUndo(String message, ({List<RoutineItemDraft> order, List<int?> groups}) before) {
    final after = _snapshot;
    _undoFor = null;
    _showUndo(ScaffoldMessenger.of(context), message, () {
      if (!listEquals(_drafts, after.order) || !listEquals(_groups, after.groups)) {
        _notice(tr('The routine has changed since. Use Add to superset instead.'));
        return;
      }
      _applyLayout(SupersetLayout([for (final d in before.order) _drafts.indexOf(d)], before.groups));
    });
  }

  /// The ⋮ menu's "Add to superset" (Hevy's "Superset Bench Press with…"):
  /// the other exercises, those in a superset with its pill (picking one
  /// makes a circuit); on a member, "Add to Superset A" offers those in none.
  /// The pick and [d] become one group, the one joining moved next to the
  /// other ([Supersets.pair]).
  Future<void> _addToSuperset(RoutineItemDraft d) async {
    final library = context.read<LibraryStore>();
    final tags = Supersets.tags(_groups);
    final at = _drafts.indexOf(d);
    if (at < 0) return;
    final own = tags[at];
    final candidates = [
      for (final (k, x) in _drafts.indexed)
        if (k != at && (own == null || tags[k] == null)) (draft: x, tag: tags[k]),
    ];
    if (candidates.isEmpty) return;
    final name = _nameOf(d);
    final picked = await showSupersetSheet(
      context,
      title: own == null ? tr('Superset {0} with…', [name]) : tr('Add to {0}', [own.label]),
      message: own != null
          ? tr('Done in turn, a set of each, then rest.')
          : candidates.any((c) => c.tag != null)
              ? tr('Done in turn, a set of each, then rest. Pick one in a superset to make a circuit.')
              : tr('Done in turn, a set of each, then rest.'),
      options: [
        for (final c in candidates)
          SupersetOption(
            exercise: library.find(c.draft.exerciseId) ??
                Exercise(id: c.draft.exerciseId, name: 'Exercise', muscleGroup: '', equipmentType: ''),
            detail: _setsLabel(c.draft),
            tag: c.tag,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final s = _drafts.indexOf(d);
    final t = _drafts.indexOf(candidates[picked].draft);
    if (s < 0 || t < 0) return;
    final taken = [..._groups, for (final r in _removed) r.supersetGroup];
    _applyLayout(Supersets.pair(_groups, s, t, newGroup: Supersets.freeId(taken)));
    final tag = Supersets.tags(_groups)[_drafts.indexOf(d)];
    if (tag == null) return;
    final members = [
      for (final x in _drafts)
        if (x.supersetGroup == d.supersetGroup) _nameOf(x),
    ];
    SemanticsService.sendAnnouncement(
        View.of(context), tr('{0} are {1}', [listAnd(members), tag.label]), Directionality.of(context));
  }

  /// The ⋮ menu's "Remove from superset": [d] leaves its group (from the
  /// middle, to just after it), with Undo.
  void _leaveSuperset(RoutineItemDraft d) {
    final at = _drafts.indexOf(d);
    final tag = at < 0 ? null : Supersets.tags(_groups)[at];
    if (tag == null) return;
    final before = _snapshot;
    _applyLayout(Supersets.leave(_groups, at));
    _offerGroupsUndo(tr('{0} left {1}.', [_nameOf(d), tag.label]), before);
  }

  /// Whether [d] rests a time of its own after each set rather than the
  /// routine's [routineRest]: found so by an earlier move of a Beginner's
  /// stepper, or resting another time now.
  bool _keepsOwnRest(RoutineItemDraft d, int routineRest) =>
      _ownRest.contains(d) || d.rest.defaultSeconds != routineRest;

  /// The routine's rest stepper moved. With rest controls it only feeds
  /// new exercises and Apply to all. A Beginner's "Rest between sets" sets
  /// the rest after each set of every exercise that rests the routine's
  /// time; one with a time of its own (its card's "Custom rest on this
  /// exercise") keeps it, as the card says, and so do every per-set value
  /// and "→ Next".
  void _routineRestChanged(int seconds, {required bool beginner}) {
    final before = _shownRest(context.read<TrainingProfile>());
    setState(() {
      _routineRest = seconds;
      _restFollowsSettings = false;
      _dirty = true;
    });
    if (!beginner) return;
    for (final d in _drafts) {
      if (_keepsOwnRest(d, before)) {
        _ownRest.add(d);
      } else {
        d.setDefaultRest(seconds);
      }
    }
  }

  /// "Apply 1:30 to 5 exercises? Custom per-set times are kept."
  Future<void> _applyToAll(int seconds) async {
    final ok = await confirmDialog(
      context,
      title: applyAllTitle(seconds, _drafts.length),
      message: tr('Custom per-set times are kept.'),
      confirmLabel: tr('Apply'),
      destructive: false,
    );
    if (!ok || !mounted) return;
    setState(() {
      _routineRest = seconds;
      _restFollowsSettings = false;
      // Every exercise rests the routine's time now.
      _ownRest.clear();
    });
    for (final d in _drafts) {
      d.setDefaultRest(seconds);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final store = context.read<RoutineStore>();
    final demos = context.read<DemoService>();
    final library = context.read<LibraryStore>();
    final training = context.read<TrainingProfile>();
    final nav = Navigator.of(context);

    _form.currentState!.validate();
    if (Validators.required(_name.text) != null) {
      _notice(tr('Give the routine a name.'), problem: true);
      await _reveal(_nameKey, -1);
      return;
    }
    if (_drafts.isEmpty) {
      _notice(tr('Add at least one exercise.'));
      return;
    }

    // The cards' values are checked as they are typed, so every draft
    // saves, built on screen or not.
    setState(() => _saving = true);
    try {
      final name = _name.text.trim();
      final routine = widget.routine?.copyWith(name: name) ??
          Routine(id: _uuid.v4(), name: name, createdAt: DateTime.now());
      // Kept items keep their ids, so the repository updates them in place.
      // Supersets numbered 0, 1, 2… in routine order, members together.
      final items = RoutineExercise.withSupersets([
        for (var i = 0; i < _drafts.length; i++)
          _drafts[i].toItem(routineId: routine.id, order: i, newId: _uuid.v4).copyWith(supersetGroup: () => null),
      ], _groups);
      // A training max changed by hand starts the program's next cycle, as
      // the raise does, so the summary's "Cycle done" stops asking (F253).
      final before = {for (final i in store.itemsFor(routine.id)) i.exerciseId: i.trainingMaxKg};
      final raised = items.any((i) => before[i.exerciseId] != null && i.trainingMaxKg != before[i.exerciseId]);
      await store.save(routine, items);
      if (raised && routine.programId != null) await training.markTrainingMaxRaised(routine.programId!);
      _dropDraft();
      demos.prefetch(items.map((i) => library.find(i.exerciseId)).whereType<Exercise>());
      _dirty = false;
      _undo.dismiss();
      nav.pop();
    } catch (_) {
      // The screen stays, every edit on it and Save working again.
      if (mounted) _notice(tr('Couldn\'t save the routine. Your changes are still here. Try again.'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Scrolls [key]'s widget into view. The list builds cards lazily, so
  /// while card [index] isn't built it jumps a screen at a time toward it
  /// (the name, above the cards, is -1).
  Future<void> _reveal(GlobalKey key, int index) async {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    // Far more screens than any routine has; it only guards the loop.
    for (var jumps = 0; jumps < 100 && mounted; jumps++) {
      final target = key.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(target,
            alignment: 0.1, duration: duration, curve: Curves.easeOut);
        return;
      }
      if (!_scroll.hasClients) return;
      final built = [
        for (var i = 0; i < _drafts.length; i++)
          if (_drafts[i].cardKey.currentContext != null) i,
      ];
      final position = _scroll.position;
      final forward = built.isEmpty
          ? position.pixels < position.maxScrollExtent
          : index > built.last;
      final next = (position.pixels + (forward ? 1 : -1) * position.viewportDimension)
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (next == position.pixels) return;
      position.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// The pencil beside the name: the field, focused, its name selected.
  void _editName() {
    _nameFocus.requestFocus();
    _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);
  }

  /// Delete, with Undo on the screen underneath rather than a confirm
  /// ([deleteRoutineWithUndo]): its workouts stay, and Undo brings the
  /// routine back as it was saved. With edits not saved here it asks first,
  /// as Back's "Discard changes?" does: Undo can't bring those back, where
  /// the confirm stays (decisions.md, "nothing can bring it back").
  Future<void> _delete() async {
    final store = context.read<RoutineStore>();
    if (_dirty) {
      final ok = await confirmDialog(
        context,
        title: tr('Delete {0}?', [(store.find(widget.routine!.id) ?? widget.routine!).name]),
        message: tr('Your unsaved changes go too. Undo brings back the routine as it was last saved.'),
        confirmLabel: tr('Delete'),
      );
      if (!ok || !mounted) return;
    }
    final routine = store.find(widget.routine!.id) ?? widget.routine!;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    _dirty = false;
    _dropDraft();
    _undo.dismiss();
    // It leaves the list at once; the builder closes over it.
    final deleting = deleteRoutineWithUndo(context, routine, messenger: messenger);
    nav.pop();
    await deleting;
  }

  Future<void> _maybeLeave() async {
    if (!_dirty) {
      _dropDraft();
      _undo.dismiss();
      Navigator.of(context).pop();
      return;
    }
    final discard = await confirmDialog(
      context,
      title: tr('Discard changes?'),
      message: tr('Your edits to this routine haven\'t been saved.'),
      // Not "Discard": in Arabic both it and Cancel are إلغاء, two buttons alike.
      confirmLabel: tr('Discard changes'),
    );
    if (discard && mounted) {
      _dirty = false;
      _dropDraft();
      _undo.dismiss();
      Navigator.of(context).pop();
    }
  }

  /// Work kept for this routine that this builder didn't open on (F69):
  /// "Unsaved changes from 14:05", Restore or Discard.
  Widget _offeredBanner(BuilderDraft offered, AppPalette p) => Padding(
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
              Text(tr('{0} · {1}', [offered.name, plural(offered.items.length, 'exercise')]),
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

  // The cards hold exercise ids until saved: no merging or deleting one
  // from a details sheet opened here.
  @override
  Widget build(BuildContext context) =>
      ExerciseHolderScope(holder: ExerciseHolder.routineBuilder, child: _screen(context));

  Widget _screen(BuildContext context) {
    final library = context.watch<LibraryStore>();
    final training = context.watch<TrainingProfile>();
    final beginner = !context.feature(Feature.restControls);
    final shownRest = _shownRest(training);
    final bigLifts = training.restCompoundSeconds;
    final p = context.palette;
    final tags = Supersets.tags(_groups);
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_offered case final offered?) _offeredBanner(offered, p),
        TextFormField(
          key: _nameKey,
          controller: _name,
          focusNode: _nameFocus,
          // A new routine asks for its name first.
          autofocus: !_isEdit,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onChanged: (_) => _edited(),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: tr('Routine name'),
            hintText: tr('e.g. Push Day'),
            suffixIcon: IconButton(
              tooltip: tr('Rename routine'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: _editName,
            ),
          ),
          validator: (v) => Validators.required(v, tr('Name')),
        ),
        // No Add here: the bar's "+" is at the top and the list's end has
        // the other (owner feedback: both ends, one name).
        SectionLabel(tr('Exercises ({0})', [_drafts.length])),
        if (_drafts.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.cardInset, 0, AppSpacing.cardInset, AppSpacing.sm),
            child: Text(tr('Hold a card, or drag its handle, to reorder.'),
                style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
          ),
      ],
    );
    final footer = Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Add at both ends (owner, after UX round 2): the bar's "+" at
          // the top, and this button under the last card, where the thumb
          // is; with no exercises yet it is the empty routine's button,
          // right under the name.
          GlassButton(
            key: _drafts.isEmpty ? RoutineBuilderScreen.addEmptyKey : RoutineBuilderScreen.addEndKey,
            label: tr('Add exercises'),
            icon: Icons.add_rounded,
            expand: true,
            // As the bar's +: the first exercise picked scrolls into view.
            onPressed: () => _addExercises(reveal: true),
          ),
          const SizedBox(height: AppSpacing.lg),
          RoutineRestPanel(
            seconds: shownRest,
            beginner: beginner,
            exercises: _drafts.length,
            ownRest: beginner ? _drafts.where((d) => _keepsOwnRest(d, shownRest)).length : 0,
            bigLiftSeconds: _restFollowsSettings && bigLifts != shownRest ? bigLifts : null,
            onChanged: (v) => _routineRestChanged(v, beginner: beginner),
            onApplyAll: beginner ? null : () => _applyToAll(shownRest),
          ),
        ],
      ),
    );
    return PopScope(
      // Always intercept back; _maybeLeave pops directly when nothing changed.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GlassScaffold(
        // A form: 480 dp at most on a tablet (roadmap P6).
        maxWidth: kFormMaxWidth,
        // Back goes through the PopScope above, which asks before
        // discarding edits.
        appBar: AppBar(
          title: Text(_isEdit ? tr('Edit routine') : tr('New routine')),
          actions: [
            // Always in reach, however far down the list is scrolled: the
            // one way to add once the routine has an exercise.
            IconButton(
              key: RoutineBuilderScreen.addKey,
              icon: Icon(AppIcons.add),
              tooltip: tr('Add exercises'),
              onPressed: () => _addExercises(reveal: true),
            ),
            // Delete in a ⋯, not beside the +: a slip off "+" only opens
            // the menu.
            if (_isEdit)
              PopupMenuButton<_BarAction>(
                tooltip: tr('More'),
                icon: Icon(AppIcons.more),
                color: Color.alphaBlend(p.glassFillStrong, p.base),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  side: BorderSide(color: p.glassBorder),
                ),
                onSelected: (a) => switch (a) {
                  _BarAction.delete => _delete(),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: _BarAction.delete,
                    child: Row(
                      children: [
                        Icon(AppIcons.delete, size: 20, color: p.dangerText),
                        const SizedBox(width: AppSpacing.md),
                        Flexible(child: Text(tr('Delete routine'), style: TextStyle(color: p.dangerText))),
                      ],
                    ),
                  ),
                ],
              ),
            const SizedBox(width: AppSpacing.xs),
          ],
        ),
        body: Form(
          key: _form,
          child: Column(
            children: [
              Expanded(
                child: ExerciseReorderHost(
                  entries: [
                    for (final d in _drafts)
                      ReorderEntry(
                        key: d.key,
                        // One the library no longer has keeps its place.
                        exercise: library.find(d.exerciseId) ??
                            Exercise(id: d.exerciseId, name: 'Exercise', muscleGroup: '', equipmentType: ''),
                        detail: _setsLabel(d),
                        superset: tags[_drafts.indexOf(d)],
                      ),
                  ],
                  onMove: _move,
                  onSettled: (i) {
                    if (i < _drafts.length) _reveal(_drafts[i].cardKey, i);
                  },
                  // The name and the rest panel stay built off screen, as
                  // the cards between them come and go: a check made with the
                  // name scrolled away still shows on it.
                  child: CustomScrollView(
                    key: RoutineBuilderScreen.listKey,
                    controller: _scroll,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      SliverPadding(
                        // Top inset leaves room for the name field's floating label.
                        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
                        sliver: SliverToBoxAdapter(child: header),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                        sliver: SliverList.builder(
                          itemCount: _drafts.length,
                          findChildIndexCallback: (key) {
                            final i = _drafts.indexWhere((d) => d.key == key);
                            return i < 0 ? null : i;
                          },
                          itemBuilder: (context, i) {
                            final d = _drafts[i];
                            final exercise = library.find(d.exerciseId);
                            return Padding(
                              key: d.key,
                              padding: const EdgeInsets.only(bottom: AppSpacing.md),
                              child: exercise == null
                                  ? SizedBox.shrink(key: d.cardKey)
                                  // A screen reader's Move up / Move down, as a
                                  // reorderable list's item has them.
                                  : Semantics(
                                      container: true,
                                      customSemanticsActions: ReorderActions.of(context, d.key),
                                      child: RoutineExerciseCard(
                                        key: d.cardKey,
                                        draft: d,
                                        exercise: exercise,
                                        // The exercise's own unit, as its workout card's
                                        // (a client's routine: theirs, fixed).
                                        unit: _unitOf(exercise),
                                        settingsUnit: _unit,
                                        unitFixed: _forClient,
                                        routineRest: shownRest,
                                        keepsOwnRest: beginner && _keepsOwnRest(d, shownRest),
                                        onRemove: () => _remove(d),
                                        onReplace: () => _replace(d),
                                        onNotice: _notice,
                                        superset: tags[i],
                                        onAddToSuperset: _drafts.length > 1 &&
                                                (tags[i] == null || tags.any((t) => t == null))
                                            ? () => _addToSuperset(d)
                                            : null,
                                        onLeaveSuperset: tags[i] == null ? null : () => _leaveSuperset(d),
                                      ),
                                    ),
                            );
                          },
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
                        sliver: SliverToBoxAdapter(child: footer),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottom: Padding(
          key: _saveBarKey,
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
          child: PrimaryButton(
            label: _isEdit ? tr('Save changes') : tr('Save routine'),
            icon: Icons.check_rounded,
            loading: _saving,
            onPressed: _save,
          ),
        ),
      ),
    );
  }

  /// "3 sets", or "2 warm-ups · 3 sets": the line's detail while moving.
  static String _setsLabel(RoutineItemDraft d) =>
      d.warmupSets == 0 ? plural(d.sets, 'set') : '${plural(d.warmupSets, 'warm-up')} · ${plural(d.sets, 'set')}';
}
