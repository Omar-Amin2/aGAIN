import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/routine.dart';
import '../models/experience_level.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import '../screens/exercise_library_screen.dart' show pickExercises;
import '../screens/workout_launcher.dart';
import '../state/active_session_controller.dart' show ActiveSessionController;
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../services/routine_change_set.dart' show RoutineChangeSet;
import '../services/stats_service.dart';
import '../services/supersets.dart';
import '../services/stats/volume_rules.dart' show VolumeRules;
import '../services/workout_summary.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/set_format.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'custom_exercise_actions.dart' show ExerciseHolder;
import 'effort_picker.dart';
import 'exercise_details_sheet.dart' show openExerciseDetail;
import 'glass.dart';
import 'rename_sheet.dart';
import 'save_as_routine.dart';
import 'session/pr_chip.dart' show PrMedal;
import 'session/set_table.dart' show SetTable;
import 'superset_tag.dart';
import 'undo_snack.dart';
import 'volume_context.dart';
import 'workout_notes.dart';
import 'workout_timing.dart';
import '../l10n/l10n.dart';

/// An imported workout's own title (the other app's); else the routine's
/// name now, else the name the workout was done under (a repeated workout,
/// a routine since deleted), else "Freeform workout".
String sessionTitle(BuildContext context, WorkoutSession s) {
  if (s.isImported && s.name != null) return s.name!;
  if (s.routineId == null) return s.name ?? tr('Freeform workout');
  return context.read<RoutineStore>().find(s.routineId)?.name ?? s.name ?? tr('Workout');
}

/// How many records [session] set: Home's day card shows its medal too.
int sessionRecordCount(BuildContext context, WorkoutSession session) =>
    _recordCounts(context.read<HistoryStore>(), context.read<LibraryStore>())[session.id] ?? 0;

/// How many records each finished workout set ([WorkoutSummary.recordCounts]),
/// kept until the history or the library changes: History builds every
/// tile at once, and one replay of the history serves them all.
Map<String, int> _recordCounts(HistoryStore history, LibraryStore library) {
  final key = _countsKey;
  if (key != null &&
      identical(key.$1, history.sessions) &&
      identical(key.$2, history.setsBySession) &&
      identical(key.$3, library.byId)) {
    return _counts;
  }
  _countsKey = (history.sessions, history.setsBySession, library.byId);
  return _counts = WorkoutSummary.recordCounts(
    sessions: history.sessions,
    setsBySession: history.setsBySession,
    isAssisted: (id) => library.find(id)?.tracking == ExerciseTracking.assisted,
  );
}

(List<WorkoutSession>, Map<String, List<SetEntry>>, Map<String, Exercise>)? _countsKey;
Map<String, int> _counts = const {};

class SessionTile extends StatelessWidget {
  const SessionTile({super.key, required this.session, this.showDay = true, this.onTap});

  final WorkoutSession session;
  final bool showDay;

  /// What a tap does instead of opening the workout's sheet here (the
  /// calendar's list of a day's workouts closes first, then opens it).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    context.watch<RoutineStore>();
    final history = context.watch<HistoryStore>();
    final sets = history.setsFor(session.id);
    final volume = StatsService.totalVolume(sets, rules: context.watchVolumeRules(), on: session.date);
    // What was trained, as a routine's card and Home's Up next list it: a
    // freeform workout's title says nothing of it, so "the deadlift day" is
    // found without opening each one. The same exercise twice is named once.
    final library = context.watch<LibraryStore>();
    final exercises = [
      for (final id in {for (final card in RoutineChangeSet.cardsInGroupOrder(sets)) card.exerciseId})
        ?library.find(id)?.displayName,
    ].join(listComma);
    // Hevy's medal on a workout that set records (ux.md §5.9), as its
    // summary counts them.
    final records = _recordCounts(history, library)[session.id] ?? 0;
    // The phone's 12- or 24-hour clock (F185).
    final time = clockTime(session.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context));
    final when = showDay ? '${relativeDay(session.date)} · $time' : time;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        radius: AppRadii.md,
        padding: const EdgeInsets.all(AppSpacing.cardInset),
        onTap: onTap ?? () => showSessionDetail(context, session),
        child: Row(
          children: [
            Semantics(
              label: records == 0 ? null : records == 1 ? tr('Personal record') : tr('{0} personal records', [records]),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: p.glassFillStrong,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                      ),
                      child: Icon(
                        session.routineId == null ? Icons.bolt_rounded : Icons.fitness_center_rounded,
                        color: p.accent,
                      ),
                    ),
                    // A fixed size at its corner: the same in Arabic and at
                    // any text size.
                    if (records > 0) const PositionedDirectional(top: -6, end: -6, child: PrMedal(size: 18)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sessionTitle(context, session),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(
                    '$when · ${formatWorkoutLength(session.durationSeconds)}',
                    style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                  ),
                  if (exercises.isNotEmpty)
                    Text(
                      exercises,
                      maxLines: isLargeText(context) ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.secondaryText.copyWith(fontSize: 13),
                    ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${formatCompact(unit.fromKg(volume))} ${unit.label}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(plural(StatsService.setCount(sets), 'set'),
                    style: TextStyle(color: p.textTertiary, fontSize: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The workout's sheet. [fromExerciseId] is the exercise whose page opened
/// it (its History tab): that exercise's heading closes the sheet, back to
/// its page, rather than opening a second copy of it. [fromSummary] is the
/// workout summary's "See all sets": its sets and notes to check and
/// correct, without what the summary has itself (Save as routine, the
/// date) or what belongs to History (Repeat, Change date, Rename, Delete).
Future<void> showSessionDetail(BuildContext context, WorkoutSession session,
    {String? fromExerciseId, bool fromSummary = false}) {
  return showGlassSheet<void>(
    context,
    builder: (ctx) => _SessionDetail(session: session, fromExerciseId: fromExerciseId, fromSummary: fromSummary),
  );
}

class _SessionDetail extends StatefulWidget {
  const _SessionDetail({required this.session, this.fromExerciseId, this.fromSummary = false});

  /// The workout as it was when the sheet opened; the sheet follows the
  /// stored one (a changed date) while it is open.
  final WorkoutSession session;

  /// See [showSessionDetail].
  final String? fromExerciseId;
  final bool fromSummary;

  @override
  State<_SessionDetail> createState() => _SessionDetailState();
}

class _SessionDetailState extends State<_SessionDetail> {
  String? _dateError;

  /// A set just deleted from this sheet, whose Undo shows here: the
  /// screen's snackbar would be under this sheet.
  RemovedHistorySet? _removed;

  /// The notes just cleared from this sheet's notes sheet, whose Undo shows
  /// here too; the newest of these Undos is the one shown.
  String? _clearedNotes;

  /// What [_removed] was called on its line ("Set 2", "Warm-up").
  String _removedName = '';

  /// A set as it was before a change kept when its sheet closed without
  /// Save, whose Undo shows here too.
  SetEntry? _changed;

  /// A set just added here (its entries), whose Undo shows here too.
  List<SetEntry>? _added;

  /// The routine this workout was just saved as, from this sheet.
  Routine? _savedAs;

  /// The record entries ([WorkoutSummary.recordsAndEntries]) as of the
  /// history and library they were worked out from: the sheet rebuilds on
  /// every change to History, and they take a replay of all of it.
  (List<WorkoutSession>, Map<String, List<SetEntry>>, Map<String, Exercise>)? _recordsKey;
  Set<String> _recordIds = const {};

  Set<String> _recordEntries(HistoryStore history, LibraryStore library, WorkoutSession session) {
    final key = _recordsKey;
    if (key != null &&
        identical(key.$1, history.sessions) &&
        identical(key.$2, history.setsBySession) &&
        identical(key.$3, library.byId)) {
      return _recordIds;
    }
    _recordsKey = (history.sessions, history.setsBySession, library.byId);
    final before = [
      for (final s in history.sessions)
        if (s.id != session.id && !s.date.isAfter(session.date)) s,
    ];
    return _recordIds = WorkoutSummary.recordsAndEntries(session, history.setsFor(session.id), before,
            history.setsBySession,
            isAssisted: (id) => library.find(id)?.tracking == ExerciseTracking.assisted)
        .entryIds;
  }

  /// "12 sets · 4.2k kg · +4% vs last time": the summary's totals, which
  /// are gone once it is left (the comparison for a routine's workout only,
  /// against its last one before this, as the summary has it).
  String _totals(HistoryStore history, WorkoutSession session, List<SetEntry> sets, VolumeRules rules,
      WeightUnit unit) {
    final volume = StatsService.totalVolume(sets, rules: rules, on: session.date);
    WorkoutSession? last;
    if (session.routineId != null) {
      for (final s in history.sessions) {
        if (s.id == session.id || s.routineId != session.routineId || s.date.isAfter(session.date)) continue;
        if (last == null || s.date.isAfter(last.date)) last = s;
      }
    }
    final before =
        last == null ? null : StatsService.totalVolume(history.setsFor(last.id), rules: rules, on: last.date);
    final change = before == null || before <= 0 ? null : ((volume - before) / before * 100).round();
    return [
      plural(StatsService.setCount(sets), 'set'),
      '${formatCompact(unit.fromKg(volume))} ${unit.label}',
      if (change != null)
        change == 0 ? tr('Same as last time') : tr('{0}{1}% vs last time', [change > 0 ? '+' : '−', change.abs()]),
    ].join(' · ');
  }

  /// The entries of sets swiped away and not yet deleted in the store: out
  /// of the tree on the swipe's own frame, as a dismissed Dismissible must
  /// be (decisions.md, the workout's swipe).
  final _hiding = <String>{};

  /// Swipe deletes, one after another: each renumbers the card's later sets
  /// from the store's numbers as the one before left them.
  Future<void> _swipes = Future.value();

  /// A set swiped away, as the workout's and the builder's are: deleted with
  /// the same Undo in this sheet as the edit sheet's Delete set. Not offered
  /// on the workout's only set, which would take the workout with it.
  void _swipeDelete(List<SetEntry> group, String name) {
    final history = context.read<HistoryStore>();
    final ids = {for (final s in group) s.id};
    setState(() => _hiding.addAll(ids));
    _swipes = _swipes.then((_) async {
      try {
        // By id: an earlier swipe may have renumbered it.
        final current = history.setsFor(group.first.sessionId);
        final now = current.where((s) => s.id == group.first.id).firstOrNull;
        if (now == null || current.every((s) => ids.contains(s.id))) return;
        final removed = await history.deleteSet(now);
        if (!mounted) return;
        setState(() {
          _removed = removed;
          _removedName = name;
          _changed = null;
          _clearedNotes = null;
          _added = null;
        });
      } catch (e) {
        debugPrint('Swipe set delete: $e');
        if (mounted) setState(() => _dateError = tr('Couldn\'t delete the set. Try again.'));
      } finally {
        // Undo brings the same ids back.
        if (mounted) setState(() => _hiding.removeAll(ids));
      }
    });
  }

  /// Correct or delete [set], named [name]; a delete offers Undo in this sheet.
  Future<void> _edit(SetEntry set, WeightUnit unit, Exercise? exercise, String name) async {
    final removed = await _editSet(
      context,
      set,
      unit,
      exercise,
      name,
      onClosedChange: (before, saved) async {
        try {
          await saved;
          if (!mounted) return;
          setState(() {
            _changed = before;
            _removed = null;
            _clearedNotes = null;
            _added = null;
          });
        } catch (e) {
          debugPrint('Set kept on close: $e');
          if (mounted) setState(() => _dateError = tr('Couldn\'t save the set. Try again.'));
        }
      },
      onClosedProblem: (message) {
        if (mounted) setState(() => _dateError = message);
      },
    );
    if (removed != null && mounted) {
      setState(() {
        _removed = removed;
        _removedName = name;
        _changed = null;
        _clearedNotes = null;
        _added = null;
      });
    }
  }

  /// "Add set" under a card: the set after its last, filled in with that
  /// set's values to correct (both sides of a single-side one, one set of
  /// values for the two). A working set, unrated: a drop or a warm-up
  /// copied would mislabel the forgotten set. Logged a second after the
  /// card's last set, so it stays last in its card and the card in its
  /// place (the order sets are numbered and listed in).
  void _addSet(WorkoutSession session, List<SetEntry> entries, WeightUnit unit, Exercise exercise) {
    final n = entries.map((e) => e.setNumber).fold(0, math.max);
    final at = entries.map((e) => e.loggedAt ?? session.date).fold(session.date, (a, b) => b.isAfter(a) ? b : a);
    _create(unit, exercise, [
      for (final e in entries)
        if (e.setNumber == n)
          SetEntry(
            id: const Uuid().v4(),
            sessionId: e.sessionId,
            exerciseId: e.exerciseId,
            actualReps: e.actualReps,
            actualWeight: e.actualWeight,
            setNumber: n + 1,
            side: e.side,
            occurrence: e.occurrence,
            supersetGroup: e.supersetGroup,
            durationSeconds: e.durationSeconds,
            distanceM: e.distanceM,
            loggedAt: at.add(const Duration(seconds: 1)),
          ),
    ], card: entries);
  }

  /// "Add exercise": one forgotten altogether, its first set, after the
  /// workout's last (so its card is listed last). The same exercise again
  /// is its next card.
  Future<void> _addExercise(WorkoutSession session, List<SetEntry> sets, WeightUnit unit) async {
    final picked = await pickExercises(context,
        single: true, holder: ExerciseHolder.history, title: tr('Add exercise'), action: tr('Add'));
    final exercise = picked?.firstOrNull;
    if (exercise == null || !mounted) return;
    final used = {for (final s in sets) if (s.exerciseId == exercise.id) s.occurrence};
    var occurrence = 0;
    while (used.contains(occurrence)) {
      occurrence++;
    }
    final at = sets.map((s) => s.loggedAt ?? session.date).fold(session.date, (a, b) => b.isAfter(a) ? b : a);
    final first = exercise.weakerSide ?? Side.left;
    _create(exercise.unitOverride ?? unit, exercise, [
      for (final side in exercise.isUnilateral ? [first, first == Side.left ? Side.right : Side.left] : [null])
        SetEntry(
          id: const Uuid().v4(),
          sessionId: session.id,
          exerciseId: exercise.id,
          actualReps: 0,
          actualWeight: 0,
          setNumber: 1,
          side: side,
          occurrence: occurrence,
          loggedAt: at.add(const Duration(seconds: 1)),
        ),
    ]);
  }

  /// The set form for [entries], to add them to [card] (none for a new
  /// one), named as the card will number it; Undo in this sheet once they
  /// are.
  Future<void> _create(WeightUnit unit, Exercise exercise, List<SetEntry> entries,
      {List<SetEntry> card = const []}) async {
    final name = _setNames([...card, ...entries])[entries.first.setNumber]!.name;
    final added = await showGlassSheet<List<SetEntry>>(
      context,
      builder: (_) =>
          _EditSetForm(set: entries.first, unit: unit, exercise: exercise, name: name, adding: entries),
    );
    if (added == null || !mounted) return;
    setState(() {
      _added = added;
      _removed = null;
      _changed = null;
      _clearedNotes = null;
    });
  }

  /// The workout's notes (H13): written or changed here as on the summary.
  void _editNotes(WorkoutSession session) {
    final history = context.read<HistoryStore>();
    showWorkoutNotesSheet(
      context,
      initial: session.notes,
      save: (text) => saveHistoryNotes(history, session.id, text),
      onCleared: (previous) {
        if (!mounted) return;
        setState(() {
          _clearedNotes = previous;
          _removed = null;
          _changed = null;
          _added = null;
        });
      },
    );
  }

  /// A freeform, past or imported workout's own name, in the routine
  /// builder's rename sheet; blank goes back to "Freeform workout".
  void _rename(WorkoutSession session) {
    final history = context.read<HistoryStore>();
    final fallback = tr('Freeform workout');
    showRenameSheet(
      context,
      title: tr('Rename workout'),
      label: tr('Workout name'),
      initial: sessionTitle(context, session),
      maxLength: 60, // as Save as routine's name
      problem: (_) => null,
      // The default title is not stored, so it stays in the app's language.
      save: (name) => history.updateName(session.id, name == fallback ? null : name),
      failed: tr('Couldn\'t rename the workout. Try again.'),
    );
  }

  Future<void> _undo(RemovedHistorySet removed) async {
    try {
      await context.read<HistoryStore>().restoreSet(removed);
    } catch (e) {
      debugPrint('Undo set delete: $e');
      if (mounted) setState(() => _dateError = tr('Couldn\'t put the set back. Try again.'));
    }
  }

  /// "Date and time" (F59, it was "Change date" only): the workout's date,
  /// the time it started and its length, in a sheet of their own
  /// ([showWorkoutTimingSheet]); its sets move with it.
  void _changeDate(WorkoutSession session) {
    setState(() => _dateError = null);
    showWorkoutTimingSheet(context, session);
  }

  /// [entries] (a card's, in set-number order, as [_inOrder] puts them) a
  /// set at a time.
  static List<List<SetEntry>> _bySet(List<SetEntry> entries) {
    final groups = <List<SetEntry>>[];
    for (final s in entries) {
      if (groups.isNotEmpty && groups.last.first.setNumber == s.setNumber) {
        groups.last.add(s);
      } else {
        groups.add([s]);
      }
    }
    return groups;
  }

  /// [child] (set [group]'s rows), swiped toward the start to delete it when
  /// [swipe]: the workout's red, its bin at the end edge, and "Delete set"
  /// for a screen reader.
  Widget _swipeable(List<SetEntry> group, String name, {required bool swipe, required Widget child}) {
    if (!swipe) return child;
    final p = context.palette;
    return Dismissible(
      key: ValueKey(group.first.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 16),
        color: p.danger.withValues(alpha: 0.3),
        child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
      ),
      onDismissed: (_) => _swipeDelete(group, name),
      child: Semantics(
        container: true,
        customSemanticsActions: {
          CustomSemanticsAction(label: tr('Delete set')): () => _swipeDelete(group, name),
        },
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.watch<LibraryStore>();
    final history = context.watch<HistoryStore>();
    final session = history.find(widget.session.id) ?? widget.session;
    final sets = [
      for (final s in history.setsFor(session.id))
        if (!_hiding.contains(s.id)) s,
    ];
    final canSwipe = session.isFinished && !session.isDeleted;
    // A set or an exercise forgotten can be added, as a set corrected (F51).
    final canAdd = session.isFinished && !session.isDeleted;
    // The workout's records, marked on their sets (F53).
    final records = session.isFinished ? _recordEntries(history, library, session) : const <String>{};
    final rules = context.watchVolumeRules();
    // One block per card, in the order they were done: the same exercise
    // twice is two blocks, each numbered from 1; a superset's blocks
    // together in a bracket (logging.md §15.5).
    final cards = RoutineChangeSet.cardsInGroupOrder(sets);
    final byCard = <CardKey, List<SetEntry>>{for (final card in cards) card: []};
    for (final s in sets) {
      byCard[s.card]!.add(s);
    }
    final groupOf = RoutineChangeSet.supersetsByCard(sets);
    final tags = Supersets.tags([for (final card in cards) groupOf[card]]);
    Widget block(CardKey card, List<SetEntry> entries) {
      final exercise = library.find(card.exerciseId);
      // The exercise's own unit (its KG header in the workout), else
      // Settings'.
      final shownIn = exercise?.unitOverride ?? unit;
      final rows = _inOrder(entries, exercise);
      final names = _setNames(rows);
      // One width for the block's labels, the widest one's in this language
      // and text size ("المجموعة 10" is wider than 48 dp): a label never
      // wraps, and the values line up from row to row.
      final labelWidth = math.max(
          48.0, names.values.map((n) => _SetRow.labelWidthOf(context, n.label)).fold(0.0, math.max) + 8);
      return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.md),
            _ExerciseHeading(
              exercise: exercise,
              // Its page (Summary: its chart and records), as from a
              // workout's card, the library and Trends.
              onOpen: exercise == null
                  ? null
                  : exercise.id == widget.fromExerciseId
                      ? () => Navigator.pop(context)
                      : () => openExerciseDetail(context, exercise),
            ),
            const SizedBox(height: 6),
            // A set at a time (both sides of a single-side one together),
            // swiped away as in the workout.
            for (final group in _bySet(rows))
              _swipeable(
                group,
                names[group.first.setNumber]!.name,
                swipe: canSwipe && group.length < sets.length,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, s) in group.indexed)
                      _SetRow(
                        // As the workout's table: the set's letter or
                        // number on its first side only, the pair read as
                        // one set.
                        label: i > 0 ? '' : names[s.setNumber]!.label,
                        labelWidth: labelWidth,
                        record: records.contains(s.id),
                        side: s.side,
                        // "100 kg × 5", "12 reps", "0:45", "5 km · 25:00".
                        value: exercise == null
                            ? '${shownIn.format(s.actualWeight)} × ${s.actualReps}'
                            : setSummary(s, exercise, shownIn),
                        effort: s.rpe != null ? tr('RPE {0}', [formatNumber(s.rpe!)]) : s.effort?.label,
                        onTap: () => _edit(s, shownIn, exercise, names[s.setNumber]!.name),
                      ),
                  ],
                ),
              ),
            if (canAdd && exercise != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: AdaptiveTextButton(
                    label: tr('Add set'),
                    semanticsLabel: tr('Add set to {0}', [exercise.displayName]),
                    onPressed: () => _addSet(session, entries, shownIn, exercise),
                  ),
                ),
              ),
          ],
        );
    }
    final blocks = <Widget>[];
    for (var i = 0; i < cards.length; i++) {
      final tag = tags[i];
      if (tag == null) {
        blocks.add(block(cards[i], byCard[cards[i]]!));
        continue;
      }
      final members = [for (var k = i; k < i + tag.members; k++) block(cards[k], byCard[cards[k]]!)];
      blocks.add(_SupersetBracket(tag: tag, children: members));
      i += tag.members - 1;
    }

    final repeat = !(context.read<LiveWorkout?>()?.onScreen ?? false);
    final content = SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(sessionTitle(context, session), style: Theme.of(context).textTheme.titleLarge)),
              // Only where the stored name is the one shown: a routine's
              // workout is titled by the routine (renamed in its builder).
              if (session.isFinished &&
                  !session.isDeleted &&
                  !widget.fromSummary &&
                  (session.routineId == null || session.isImported))
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: tr('Rename workout'),
                  onPressed: () => _rename(session),
                ),
            ],
          ),
          const SizedBox(height: 4),
          _DateLine(
            text: '${workoutDayTime(session.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context))} · '
                '${formatWorkoutLength(session.durationSeconds)}',
            // Logged on the wrong day (a late finish, a backfill).
            action: session.isFinished && !widget.fromSummary
                ? AdaptiveTextButton(label: tr('Date and time'), onPressed: () => _changeDate(session))
                : null,
          ),
          if (session.isFinished) Text(_totals(history, session, sets, rules, unit), style: context.secondaryText),
          if (_dateError != null) InlineError(_dateError!),
          // Do it again, or keep it as a plan (roadmap P3 item 13), at the
          // top: under a long workout's sets they were a screen away. Not
          // again while a workout's screen is up under this sheet (opened
          // from an exercise's History in a workout): a second workout
          // screen would stack on the first, and the lock screen's
          // actions follow one at a time (`LiveWorkout`). Once saved as a
          // routine, the sheet says so in place of the button: the screen's
          // snackbar would be under this sheet.
          if (session.isFinished && !widget.fromSummary) ...[
            const SizedBox(height: AppSpacing.md),
            if (repeat || _savedAs == null)
              Row(
                children: [
                  if (repeat)
                    Expanded(
                      child: GlassButton(
                        label: tr('Repeat workout'),
                        icon: Icons.replay_rounded,
                        expand: true,
                        onPressed: () {
                          // The navigator outlives this sheet.
                          final host = Navigator.of(context).context;
                          Navigator.pop(context);
                          startWorkout(host, repeat: session);
                        },
                      ),
                    ),
                  if (repeat && _savedAs == null) const SizedBox(width: AppSpacing.md),
                  if (_savedAs == null)
                    Expanded(
                      child: GlassButton(
                        label: tr('Save as routine'),
                        icon: Icons.bookmark_add_outlined,
                        expand: true,
                        onPressed: () async {
                          final routine = await showSaveAsRoutineSheet(context, session);
                          if (routine != null && mounted) setState(() => _savedAs = routine);
                        },
                      ),
                    ),
                ],
              ),
            if (_savedAs case final saved?) ...[
              if (repeat) const SizedBox(height: AppSpacing.md),
              SavedAsRoutineLine(routine: saved),
            ],
          ],
          const SizedBox(height: AppSpacing.md),
          Text(canAdd ? tr('Tap a set to correct it, or add one.') : tr('Tap a set to correct it.'),
              style: Theme.of(context).textTheme.bodySmall),
          // The lifter's notes, and an import's (the other app's workout and
          // exercise notes, sets this version can't store): editable on a
          // finished workout (H13).
          if (session.isFinished || (session.notes?.trim().isNotEmpty ?? false)) ...[
            const SizedBox(height: AppSpacing.md),
            WorkoutNotesTile(
              notes: session.notes,
              onEdit: session.isFinished && !session.isDeleted ? () => _editNotes(session) : null,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          ...blocks,
          // Not while a workout's screen is up under this sheet, as Repeat.
          if (canAdd && repeat) ...[
            const SizedBox(height: AppSpacing.md),
            GlassButton(
              label: tr('Add exercise'),
              icon: Icons.add_rounded,
              expand: true,
              onPressed: () => _addExercise(session, sets, unit),
            ),
          ],
          if (!widget.fromSummary) ...[
            const SizedBox(height: AppSpacing.xl),
            GlassButton(
              label: tr('Delete workout'),
              icon: Icons.delete_outline_rounded,
              color: p.dangerText,
              expand: true,
              onPressed: () async {
                // A finished workout goes with no question first (owner, UX
                // round 1: Undo and Recently deleted are the ways back). One
                // not finished would be deleted for good
                // (HistoryStore.deleteSession), so that one still asks.
                if (!session.isFinished || session.isDeleted) {
                  final ok = await confirmDialog(
                    context,
                    title: tr('Delete workout?'),
                    message: tr('It moves to Recently deleted, where you can restore it for {0} days.', [SessionRepository.deletedRetention.inDays]),
                  );
                  if (!ok || !context.mounted) return;
                }
                final history = context.read<HistoryStore>();
                final messenger = ScaffoldMessenger.of(context);
                Navigator.pop(context);
                await history.deleteSession(session.id);
                // Recently deleted restores it too, for 30 days.
                showUndoSnack(
                  messenger,
                  tr('Workout moved to Recently deleted.'),
                  undo: () => history.restoreSession(session.id),
                );
              },
            ),
          ],
        ],
      ),
    );
    final removed = _removed;
    final cleared = _clearedNotes;
    final changed = _changed;
    final added = _added;
    return UndoBannerSlot(
      // In view at the sheet's bottom edge, however far it is scrolled.
      banner: added != null
          ? UndoBanner(
              key: ObjectKey(added),
              message: tr('Set {0} of {1} added',
                  [added.first.setNumber, library.find(added.first.exerciseId)?.displayName ?? tr('the exercise')]),
              onUndo: () async {
                try {
                  final now = history.setsFor(session.id).where((s) => s.id == added.first.id).firstOrNull;
                  if (now != null) await history.deleteSet(now);
                } catch (e) {
                  debugPrint('Undo set add: $e');
                  if (mounted) setState(() => _dateError = tr('Couldn\'t delete the set. Try again.'));
                }
              },
              onDone: () {
                if (mounted && identical(_added, added)) setState(() => _added = null);
              },
            )
          : changed != null
          ? UndoBanner(
              key: ObjectKey(changed),
              message: tr('Set {0} of {1} changed', [changed.setNumber, library.find(changed.exerciseId)?.displayName ?? tr('the exercise')]),
              onUndo: () async {
                try {
                  await history.updateSet(changed);
                } catch (e) {
                  debugPrint('Undo set change: $e');
                  if (mounted) setState(() => _dateError = tr('Couldn\'t put the set back. Try again.'));
                }
              },
              onDone: () {
                if (mounted && identical(_changed, changed)) setState(() => _changed = null);
              },
            )
          : removed != null
          ? UndoBanner(
              key: ObjectKey(removed),
              // A single-side set goes whole (HistoryStore.deleteSet): it says so.
              message: () {
                final name = library.find(removed.entries.first.exerciseId)?.displayName ?? tr('the exercise');
                return removed.entries.length > 1
                    ? tr('{0} of {1} deleted (both sides)', [_removedName, name])
                    : tr('{0} of {1} deleted', [_removedName, name]);
              }(),
              onUndo: () => _undo(removed),
              onDone: () {
                if (mounted && identical(_removed, removed)) setState(() => _removed = null);
              },
            )
          : cleared != null
              ? UndoBanner(
                  key: ValueKey(('notes', cleared)),
                  message: tr('Workout note cleared'),
                  onUndo: () async {
                    final error = await saveHistoryNotes(history, session.id, cleared);
                    if (error != null && mounted) setState(() => _dateError = error);
                  },
                  onDone: () {
                    if (mounted && identical(_clearedNotes, cleared)) setState(() => _clearedNotes = null);
                  },
                )
              : null,
      child: content,
    );
  }
}

/// One set in History's workout: "Set 2", its side, what it holds and its
/// effort, tapped to correct it. A 48 dp row, as the workout's
/// ([SetTable.rowHeight]); at large text its label and side go on a line
/// above the value, which one line at 200% can't hold beside them.
class _SetRow extends StatelessWidget {
  const _SetRow({
    required this.label,
    required this.labelWidth,
    this.record = false,
    required this.side,
    required this.value,
    required this.effort,
    required this.onTap,
  });

  final String label;

  /// The block's label column ([labelWidthOf] its widest label).
  final double labelWidth;

  /// It broke a record: the medal in its label's place, as in the
  /// workout's table, and "Set 1, personal record" for a screen reader.
  final bool record;
  final Side? side;
  final String value;

  /// "RPE 8" or the effort's word; null when none was given.
  final String? effort;
  final VoidCallback onTap;

  static const _labelStyle = TextStyle(fontSize: 13);

  /// How wide [label] is on one line, at the text size and in the language
  /// of [context].
  static double labelWidthOf(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: DefaultTextStyle.of(context).style.merge(_labelStyle)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final small = _labelStyle.copyWith(color: p.textSecondary);
    final tail = [
      if (effort != null) Text(effort!, style: small),
      const SizedBox(width: 6),
      Icon(Icons.edit_outlined, size: 16, color: p.textTertiary),
    ];
    final Widget row;
    if (isLargeText(context)) {
      final named = side == null || label.isEmpty ? (side?.label ?? label) : '$label · ${side!.label}';
      final heading = Text(named, style: _labelStyle.copyWith(color: p.textTertiary));
      row = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (record)
            Semantics(
              label: tr('{0}, personal record', [named]),
              excludeSemantics: true,
              child: Row(children: [const PrMedal(size: 18), const SizedBox(width: 4), Flexible(child: heading)]),
            )
          else
            heading,
          Row(children: [Expanded(child: Text(value)), ...tail]),
        ],
      );
    } else {
      row = Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: record
                ? Semantics(
                    // A pair's second side has no number to name (F247).
                    label: label.isEmpty ? tr('Personal record') : tr('{0}, personal record', [label]),
                    child: const Align(alignment: AlignmentDirectional.centerStart, child: PrMedal(size: 18)),
                  )
                : Text(label, maxLines: 1, softWrap: false, style: _labelStyle.copyWith(color: p.textTertiary)),
          ),
          if (side != null)
            SizedBox(width: 44, child: Text(side!.label, maxLines: 1, softWrap: false, style: small)),
          Expanded(child: Text(value)),
          ...tail,
        ],
      );
    }
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadii.sm),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Align(alignment: AlignmentDirectional.centerStart, child: row),
        ),
      ),
    );
  }
}

/// A superset's blocks in History's workout (logging.md §15.5's bracket):
/// its pill ("Superset A", "Circuit B") over them and the group's rail down
/// their start edge, the letter with the colour (hevy-reference §7.5).
class _SupersetBracket extends StatelessWidget {
  const _SupersetBracket({required this.tag, required this.children});

  final SupersetTag tag;
  final List<Widget> children;

  /// The bracket around a superset's blocks (for tests).
  static const bracketKey = ValueKey('history-superset-bracket');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Container(
        key: bracketKey,
        padding: const EdgeInsetsDirectional.only(start: AppSpacing.md),
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: p.supersetColor(tag.index), width: SupersetRail.width)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(alignment: AlignmentDirectional.centerStart, child: SupersetPill(tag: tag, group: true)),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// One card's sets in the order to read them: by set, a single-side set's
/// weaker side first (the exercise's), else the side logged first.
List<SetEntry> _inOrder(List<SetEntry> sets, Exercise? exercise) {
  final weaker = exercise?.weakerSide;
  final indexed = [...sets.indexed]..sort((a, b) {
      final (ia, x) = a;
      final (ib, y) = b;
      final bySet = x.setNumber.compareTo(y.setNumber);
      if (bySet != 0) return bySet;
      if (weaker != null && x.side != y.side) return x.side == weaker ? -1 : (y.side == weaker ? 1 : 0);
      if (x.loggedAt case final at? when y.loggedAt != null && at != y.loggedAt) return at.compareTo(y.loggedAt!);
      return ia.compareTo(ib);
    });
  return [for (final (_, s) in indexed) s];
}

/// Each set of one card by its number: its [label] on the line, as the
/// workout's table shows it (normal sets numbered among themselves, W W 1
/// 2 F 3), and its [name] for the edit sheet and the delete's Undo.
Map<int, ({String label, String name})> _setNames(List<SetEntry> sets) {
  final types = {for (final s in sets) s.setNumber: s.setType};
  var n = 0;
  return {
    for (final k in types.keys.toList()..sort())
      k: switch (types[k]!) {
        SetType.normal => (label: tr('Set {0}', [++n]), name: tr('Set {0}', [n])),
        final t => (label: t.badge!, name: t.label),
      },
  };
}

/// An exercise's name over its sets, beside its thumbnail; "Exercise" for
/// one no longer in the library. The whole row is one 48 dp target that
/// opens the exercise ([onOpen]), labelled for a screen reader, with a
/// chevron that tells it from the set rows' pencils.
class _ExerciseHeading extends StatelessWidget {
  const _ExerciseHeading({required this.exercise, this.onOpen});
  final Exercise? exercise;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final e = exercise;
    final name = Text(e?.displayName ?? tr('Exercise'), style: const TextStyle(fontWeight: FontWeight.w700));
    if (e == null) return name;
    return Semantics(
      button: true,
      label: tr('Details for {0}', [e.displayName]),
      excludeSemantics: true,
      onTap: onOpen,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        onTap: onOpen,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              ExerciseThumb(exercise: e, size: 32, excludeFromSemantics: true),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: name),
              if (onOpen != null) Icon(Icons.chevron_right_rounded, size: 18, color: context.palette.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The detail's date and length, with Date and time beside it, or under it
/// at large text ([isLargeText]).
class _DateLine extends StatelessWidget {
  const _DateLine({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final line = Text(text, style: context.secondaryText);
    if (action == null) return line;
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [line, action!],
      );
    }
    return Row(children: [Expanded(child: line), action!]);
  }
}

/// Correct or delete a set in a finished workout. Completes with the set
/// deleted, when it was (and its workout stays). A change kept as the sheet
/// closed without Save goes to [onClosedChange] (the set as it was, and the
/// write), or why it couldn't be kept to [onClosedProblem].
Future<RemovedHistorySet?> _editSet(
  BuildContext context,
  SetEntry set,
  WeightUnit unit,
  Exercise? exercise,
  String name, {
  void Function(SetEntry before, Future<void> saved)? onClosedChange,
  ValueChanged<String>? onClosedProblem,
}) {
  return showGlassSheet<RemovedHistorySet>(
    context,
    builder: (_) => _EditSetForm(
      set: set,
      unit: unit,
      exercise: exercise,
      name: name,
      onClosedChange: onClosedChange,
      onClosedProblem: onClosedProblem,
    ),
  );
}

/// A set's fields in History (H13), as it was logged: reps and weight, a
/// time (a hold), a distance and a time (a run). A set logged before its
/// exercise's tracking changed shows what it holds (logging.md §14.6).
///
/// With [adding], a set to add (F51): its entries (both sides of a
/// single-side set, which take the same values), measured as the exercise
/// is now, saved with "Add set" (completing with them) and nothing kept
/// when closed, as a sheet that names something new keeps nothing.
class _EditSetForm extends StatefulWidget {
  const _EditSetForm({
    required this.set,
    required this.unit,
    this.exercise,
    required this.name,
    this.adding,
    this.onClosedChange,
    this.onClosedProblem,
  });
  final SetEntry set;
  final WeightUnit unit;
  final Exercise? exercise;
  final List<SetEntry>? adding;

  /// "Set 2" or "Warm-up", as its line in History names it.
  final String name;

  /// See [_editSet].
  final void Function(SetEntry before, Future<void> saved)? onClosedChange;
  final ValueChanged<String>? onClosedProblem;

  @override
  State<_EditSetForm> createState() => _EditSetFormState();
}

class _EditSetFormState extends State<_EditSetForm> {
  final _form = GlobalKey<FormState>();
  // An exercise's first set added starts empty.
  late final _blank = widget.adding != null && widget.set.actualReps == 0 && widget.set.actualWeight == 0;
  late final _reps = TextEditingController(text: _blank ? '' : '${widget.set.actualReps}');
  late final _weight =
      TextEditingController(text: _blank ? '' : formatNumber(widget.unit.fromKg(widget.set.actualWeight)));
  late final _time = TextEditingController(
      text: (widget.set.durationSeconds ?? 0) > 0 ? formatClock(widget.set.durationSeconds!) : '');
  late final _distance = TextEditingController(
      text: (widget.set.distanceM ?? 0) > 0 ? formatDistanceValue(widget.set.distanceM!, widget.unit) : '');
  late double? _rpe = widget.set.rpe;
  late Effort? _effort = widget.set.effort;

  /// The fields as the sheet opened, to tell a change from none.
  late final _opened = _values;
  (String, String, String, String, double?, Effort?) get _values =>
      (_reps.text, _weight.text, _time.text, _distance.text, _rpe, _effort);

  /// Save or Delete ran: nothing is left to keep when the sheet closes.
  bool _finished = false;

  /// Read while the sheet is up, for the save as it closes.
  late HistoryStore _history;

  @override
  void initState() {
    super.initState();
    _opened; // before any typing
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _history = context.read<HistoryStore>();
  }

  /// The set has two sides (a single-side exercise's L and R rows).
  bool get _bothSides => context
      .read<HistoryStore>()
      .setsFor(widget.set.sessionId)
      .where((s) => s.card == widget.set.card && s.setNumber == widget.set.setNumber)
      .length > 1;

  /// How this set was logged: by reps, or by its time and distance. One
  /// being added goes by the exercise as it is.
  ExerciseTracking get _tracking {
    final own = widget.exercise?.tracking ?? ExerciseTracking.weightReps;
    if (widget.adding != null) return own;
    final s = widget.set;
    if (s.actualReps > 0) return own.usesReps ? own : ExerciseTracking.weightReps;
    if ((s.distanceM ?? 0) > 0) return ExerciseTracking.cardio;
    return own.usesReps ? ExerciseTracking.duration : own;
  }

  /// Closed with the X, a drag or a tap outside: a changed value is kept,
  /// as the workout's keypad and its notes sheets keep theirs (one rule for
  /// closing a sheet; the owner, 12 Oct: "writing weights doesn't save
  /// automatically"). The workout's sheet offers its Undo, or says why it
  /// couldn't be kept.
  @override
  void dispose() {
    if (!_finished && widget.adding == null && _values != _opened) {
      final problem = _problem();
      if (problem != null) {
        // After this frame: the tree is locked while the sheet goes.
        final say = widget.onClosedProblem;
        final message = tr('Set {0} not changed: {1}', [widget.set.setNumber, problem]);
        if (say != null) Future.microtask(() => say(message));
      } else {
        final history = _history;
        final edited = _edited();
        // After this frame: the tree is locked while the sheet goes.
        widget.onClosedChange?.call(widget.set, Future.microtask(() => history.updateSet(edited)));
      }
    }
    _reps.dispose();
    _weight.dispose();
    _time.dispose();
    _distance.dispose();
    super.dispose();
  }

  /// What the fields' checks say, the first that fails; null when the set
  /// can be saved. The form's own validators, run without the form (gone by
  /// the time the sheet's state is).
  String? _problem() {
    final t = _tracking;
    return [
      if (t.usesDistance) _checkDistance(_distance.text),
      if (t.usesDuration) _checkTime(_time.text),
      if (t.usesReps) Validators.positiveInt(_reps.text),
      if (t.usesWeight)
        t.weightIsOptional && _weight.text.trim().isEmpty ? null : Validators.nonNegativeDouble(_weight.text),
    ].nonNulls.firstOrNull;
  }

  /// The set ([base], else the one opened) with the fields' values.
  SetEntry _edited([SetEntry? base]) {
    final t = _tracking;
    final seconds = t.usesDuration ? _parseTime(_time.text) : null;
    final km = t.usesDistance ? Validators.parseDouble(_distance.text) : null;
    return (base ?? widget.set).copyWith(
      actualReps: t.usesReps ? int.parse(_reps.text.trim()) : 0,
      actualWeight: t.usesWeight && _weight.text.trim().isNotEmpty
          ? widget.unit.toKg(Validators.parseDouble(_weight.text)!)
          : 0,
      durationSeconds: () => seconds != null && seconds > 0 ? seconds : null,
      distanceM: () => km != null && km > 0 ? metersFrom(km, widget.unit) : null,
      rpe: () => _rpe,
      effort: () => _effort,
    );
  }

  /// "45", "1:30" or "1:02:03" as seconds; null when it isn't a time.
  static int? _parseTime(String text) {
    final parts = text.trim().split(':');
    if (parts.isEmpty || parts.length > 3 || parts.any((p) => int.tryParse(p) == null)) return null;
    return parts.fold<int>(0, (total, p) => total * 60 + int.parse(p));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    _finished = true;
    if (widget.adding case final entries?) {
      final added = [for (final e in entries) _edited(e)];
      try {
        await history.addSets(added);
      } catch (e) {
        _finished = false;
        debugPrint('Set add: $e');
        if (mounted) setState(() => _addError = tr('Couldn\'t add the set. Try again.'));
        return;
      }
      nav.pop(added);
      return;
    }
    try {
      await history.updateSet(_edited());
    } catch (_) {
      _finished = false;
      rethrow;
    }
    nav.pop();
  }

  /// Why the set couldn't be added.
  String? _addError;

  String? _checkTime(String? v) {
    final text = v?.trim() ?? '';
    if (text.isEmpty) {
      return _tracking == ExerciseTracking.cardio && _distance.text.trim().isNotEmpty ? null : tr('Enter a time');
    }
    final s = _parseTime(text);
    if (s == null) return tr('Like 45, 1:30 or 1:02:03');
    if (s < 1) return tr('At least 1 second');
    final max = _tracking == ExerciseTracking.cardio
        ? ExerciseTracking.maxDurationSeconds
        : ActiveSessionController.maxHoldSeconds;
    if (s > max) return tr('Too long');
    return null;
  }

  String? _checkDistance(String? v) {
    final text = v?.trim() ?? '';
    if (text.isEmpty) return _time.text.trim().isNotEmpty ? null : tr('Enter a distance or a time');
    final d = Validators.parseDouble(text);
    if (d == null || d < 0) return tr('Enter a number');
    if (metersFrom(d, widget.unit) > ExerciseTracking.maxDistanceM) return tr('Too far');
    return null;
  }

  /// Delete, with Undo rather than a question first (owner feedback, UX
  /// round 1): Undo puts the set back as it was, its later sets numbered as
  /// before (in the workout's sheet, which would cover a snackbar). A
  /// workout's only set takes the workout to Recently deleted: both sheets
  /// close, and the snackbar's Undo brings it back.
  Future<void> _delete() async {
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    _finished = true;
    final removed = await history.deleteSet(widget.set);
    if (!removed.workout) {
      nav.pop(removed);
      return;
    }
    nav.pop();
    nav.pop(); // the workout's sheet
    showUndoSnack(
      messenger,
      tr('Workout moved to Recently deleted.'),
      undo: () => history.restoreSet(removed),
    );
  }

  /// One of the set's fields: a tap selects what it holds, so the first
  /// key replaces the old value (as the workout's keypad does); Next goes
  /// on to the next field, and Done on the last saves (Android's keyboard;
  /// iOS's number pad has the app's Done bar instead).
  Widget _field(
    TextEditingController c, {
    required bool last,
    required TextInputType keyboardType,
    required List<TextInputFormatter> formatters,
    required String label,
    String? hint,
    required FormFieldValidator<String> validator,
  }) {
    return TextFormField(
      controller: c,
      keyboardType: keyboardType,
      inputFormatters: formatters,
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      onTap: () => c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length),
      onFieldSubmitted: last ? (_) => _save() : null,
      decoration: InputDecoration(labelText: label, hintText: hint),
      validator: validator,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9]'))];
    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final tracking = _tracking;
    // In the workout's order (its dock and table, and the row tapped: "100 kg
    // × 5"): the load first where it is part of the set (weight × reps,
    // assisted); else the set's own value first and the optional added
    // weight after it, as the dock has "Reps · Add weight".
    final weightFirst = tracking.usesReps && !tracking.weightIsOptional;
    Widget weight(bool last) => _field(
          _weight,
          last: last,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          formatters: decimal,
          label: switch (tracking) {
            ExerciseTracking.assisted => tr('Assistance ({0})', [widget.unit.label]),
            ExerciseTracking.weightReps => tr('Weight ({0})', [widget.unit.label]),
            _ => tr('Added weight ({0})', [widget.unit.label]),
          },
          validator: tracking.weightIsOptional
              ? (v) => (v?.trim().isEmpty ?? true) ? null : Validators.nonNegativeDouble(v)
              : Validators.nonNegativeDouble,
        );
    Widget reps(bool last) => _field(_reps,
        last: last,
        keyboardType: TextInputType.number,
        formatters: digits,
        label: tr('Reps'),
        validator: (v) => Validators.positiveInt(v));
    final fields = <Widget Function(bool last)>[
      if (tracking.usesDistance)
        (last) => _field(_distance,
            last: last,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            formatters: decimal,
            label: tr('Distance ({0})', [distanceUnitLabel(widget.unit)]),
            validator: _checkDistance),
      if (tracking.usesDuration)
        (last) => _field(_time,
            last: last,
            keyboardType: TextInputType.datetime,
            formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9:]'))],
            label: tr('Time'),
            hint: '1:30',
            validator: _checkTime),
      if (tracking.usesWeight && weightFirst) weight,
      if (tracking.usesReps) reps,
      if (tracking.usesWeight && !weightFirst) weight,
    ];
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              switch (widget.set.side) {
                _ when (widget.adding?.length ?? 0) > 1 => tr('{0}, both sides', [widget.name]),
                null => widget.name,
                Side.left => tr('{0}, left side', [widget.name]),
                Side.right => tr('{0}, right side', [widget.name]),
              },
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, f) in fields.indexed) ...[
                  if (i > 0) const SizedBox(width: AppSpacing.md),
                  Expanded(child: f(i == fields.length - 1)),
                ],
              ],
            ),
            // The workout's effort picker, in the scale chosen in Settings.
            if (scale != EffortScale.off) ...[
              const SizedBox(height: AppSpacing.md),
              Text(tr('Effort'), style: TextStyle(color: p.textSecondary)),
              EffortPicker(
                scale: scale,
                rpe: _rpe,
                effort: _effort,
                setName: tr('set {0}', [widget.set.setNumber]),
                onInfo: () => showEffortGuide(context, scale),
                onChanged: (rpe, effort) => setState(() {
                  _rpe = rpe;
                  _effort = effort;
                }),
              ),
            ],
            if (_addError != null) ...[const SizedBox(height: AppSpacing.md), InlineError(_addError!)],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(label: widget.adding == null ? tr('Save set') : tr('Add set'), onPressed: _save),
            if (widget.adding == null) ...[
              const SizedBox(height: AppSpacing.md),
              GlassButton(
                // Both sides of a single-side set go (HistoryStore.deleteSet),
                // as in the workout: the button says so, not only the title's side.
                label: _bothSides ? tr('Delete set {0} (both sides)', [widget.set.setNumber]) : tr('Delete set'),
                icon: Icons.delete_outline_rounded,
                color: p.dangerText,
                expand: true,
                onPressed: _delete,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
