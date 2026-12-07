import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/level_presets.dart';
import '../config/rest_limits.dart';
import '../data/summary_bands.dart';
import '../db/repositories/session_repository.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/goal.dart';
import '../models/rest_plan.dart';
import '../models/routine.dart';
import '../models/exercise_tracking.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../services/level_advisor.dart';
import '../services/next_time.dart';
import '../services/nudge_queue.dart';
import '../services/pr_service.dart' show PlusSetResult;
import '../services/progression_service.dart';
import '../services/routine_change_set.dart';
import '../services/session_planner.dart';
import '../services/stats_service.dart';
import '../services/workout_summary.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/health_settings.dart';
import '../widgets/level_up_card.dart';
import '../widgets/next_time_list.dart';
import '../widgets/rest_alert_cards.dart';
import '../widgets/save_as_routine.dart';
import '../widgets/session/pr_chip.dart';
import '../widgets/session/pr_toast.dart';
import '../widgets/session_tile.dart';
import '../widgets/training_max_raise_sheet.dart' show CycleDoneLine;
import '../widgets/volume_context.dart';
import '../widgets/workout_notes.dart';
import '../widgets/workout_timing.dart' show showWorkoutTimingSheet;
import '../utils/date_grouping.dart' show workoutDayTime;
import '../l10n/l10n.dart';
import 'trends_screen.dart' show showGoalForm;

/// The workout summary (roadmap P3 item 7, Lab 2's result screen): it takes
/// the finished workout's place, so Back and Done both go Home.
///
/// Route `'/workout-summary'` (`AppRoutes.workoutSummary`), arguments
/// `{'sessionId': id}`, plus `'plan'` ([SessionPlan]) from the workout
/// screen for the routine's change set ([WorkoutSummaryScreen.arguments]).
/// It reads the workout from the stores when it opens and keeps no
/// controller: the workout screen is gone by then.
///
/// Top to bottom: the workout's number and name, the score with its band
/// (routines only, and not for Advanced lifters, whose deloads and planned
/// light days a completion score would misjudge: `LevelDefaults.summaryScore`,
/// roadmap §4.3), duration · sets · volume against the last time, the
/// workout's notes ("Add workout note", H13), the records (one per
/// exercise), "Next time" (each lift's next suggestion,
/// worked out once the workout is saved, §4.7) with, when progression
/// applies itself, the routine targets it moved and Undo (§4.4), the
/// one-time question about suggestions on the lifter's own routines, then
/// the routine's change set or, for a freeform workout, "Save as routine",
/// and last at most one nudge (never in the workout itself): the level-up
/// card ([LevelUpCard], §4.10) or, once, the card about rest alerts that
/// came late during a workout ([LateRestAlertsCard]). Done stays at the
/// bottom.
class WorkoutSummaryScreen extends StatefulWidget {
  const WorkoutSummaryScreen({super.key});

  static const routeName = '/workout-summary';

  /// The route arguments for the summary of workout [sessionId]. [plan] is
  /// the workout's tables at the finish (see [SessionPlan]).
  static Map<String, Object> arguments(String sessionId, {SessionPlan? plan}) =>
      <String, Object>{'sessionId': sessionId, 'plan': ?plan};

  @override
  State<WorkoutSummaryScreen> createState() => _WorkoutSummaryScreenState();
}

class _WorkoutSummaryScreenState extends State<WorkoutSummaryScreen> {
  bool _ready = false;
  WorkoutSummary? _summary;
  RoutineChangeSet? _changes;

  /// The workout's routine and its items as they were when the summary
  /// opened; null and empty for a freeform workout.
  Routine? _routine;
  List<RoutineExercise> _items = const [];

  /// The workout's tables at the finish, and the sets the summary was last
  /// worked out from: a set corrected from "See all sets" works it out
  /// again ([_onHistory]).
  SessionPlan? _plan;
  List<SetEntry> _builtFrom = const [];
  HistoryStore? _history;

  /// The goals this workout met (F96): a weekly one's line, a 1RM one's on
  /// its exercise's record. Worked out once, as the rest is.
  List<Goal> _goalsMet = const [];

  /// The routine has a finished workout dated after this one (a past
  /// workout logged after a later one, F58): its change set would rewrite
  /// the routine from an older session, so it isn't offered.
  bool _superseded = false;

  /// "Next time", once worked out; null until then, or when it couldn't be.
  List<NextTimeEntry>? _nextTime;

  /// The change set has been saved, or the routine kept as it was: "Next
  /// time" now goes by the routine as it is, not as it was when the
  /// summary opened.
  bool _changesSaved = false;

  /// The items whose targets "Next time" left to the change set's replace
  /// (an exercise switched in for them), by id: if the change set is saved
  /// without it, the routine keeps their exercise, and its target follows
  /// "Next time" as every other lift's does.
  Set<String> _heldBack = const {};

  /// Progression applies itself (`Feature.autoApplyProgression`): the
  /// routine's targets follow "Next time", with an undo line.
  bool _autoTargets = false;

  /// The targets line: null until a target moved.
  TargetsLineState? _targets;

  /// The targets moved (what the line names and Undo puts back), and those
  /// a failed write left to try again.
  List<TargetUpdate> _updates = const [];
  List<TargetUpdate> _pending = const [];

  /// Whether "Want weight suggestions on your own routines?" shows, and
  /// its answer once given.
  bool _askOwnRoutines = false;
  bool? _ownRoutinesAnswer;

  /// Whether "Start workouts at the suggestions from now on?" shows (F234),
  /// and its answer once given.
  bool _offerAutoSuggestions = false;
  bool? _autoSuggestionsAnswer;

  /// The workouts in a row that took every suggestion with Use before the
  /// summary offers to use them automatically (F234: "the last 2-3").
  static const _autoSuggestionsAfter = 3;

  /// The level-up card's readiness, when the card shows.
  LevelReadiness? _levelUp;

  /// The summary's writes to the routine (the targets, their Undo, the
  /// change set) run one after another, each against the routine as the
  /// one before left it.
  Future<void> _writes = Future.value();

  /// The routine's change-set card, asked when leaving ([_leave]).
  final _changeSet = GlobalKey<_ChangeSetCardState>();

  /// "Next time" worked out again after the change set was answered, and
  /// the targets it moves: leaving waits for it.
  Future<void> _nextTimeRun = Future.value();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    // Worked out once: applying the change set mustn't move the score it
    // was offered under.
    final args = ModalRoute.of(context)?.settings.arguments;
    final map = args is Map ? args : const {};
    final id = map['sessionId'];
    final plan = map['plan'];
    if (id is! String) return;
    final history = context.read<HistoryStore>();
    final routines = context.read<RoutineStore>();
    final session = history.sessionById(id);
    if (session == null) return;
    final sets = history.setsFor(id);
    final routine = routines.find(session.routineId);
    final items = routine == null ? const <RoutineExercise>[] : routines.itemsFor(routine.id);
    _plan = plan is SessionPlan ? plan : null;
    _items = [...items];
    _summary = _summaryOf(session, sets);
    _goalsMet = StatsService.goalsMetBy(
      goals: context.read<GoalStore?>()?.goals ?? const [],
      session: session,
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      firstWeekday: context.read<SettingsController>().weekStart,
    );
    _builtFrom = sets;
    _history = history..addListener(_onHistory);
    final training = context.read<TrainingProfile>();
    _autoTargets = training.isOn(Feature.autoApplyProgression);
    if (routine != null) {
      _routine = routine;
      _superseded = history.sessions
          .any((s) => s.routineId == routine.id && s.id != session.id && s.date.isAfter(session.date));
      _changes = _changeSetOf(sets);
      _askOwnRoutines = _shouldAskOwnRoutines(training, sets);
      if (_askOwnRoutines) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          training.markSuggestOwnRoutinesAsked().catchError((Object e) {
            debugPrint('Couldn\'t note the suggestions question: $e');
          });
        });
      }
      _offerAutoSuggestions = _noteSuggestionsUsed(training);
      unawaited(_loadNextTime(applyTargets: _autoTargets));
    }
    // One question at a time: the level-up card waits for another summary.
    if (!_askOwnRoutines && !_offerAutoSuggestions) _levelUp = _levelUpFor(training, history, routines);
  }

  @override
  void dispose() {
    _history?.removeListener(_onHistory);
    super.dispose();
  }

  /// The summary of [session] with [sets], against the routine as it was
  /// when the summary opened ([_items]): a change set or targets saved
  /// since never moves the score it was offered under.
  WorkoutSummary _summaryOf(WorkoutSession session, List<SetEntry> sets) {
    final history = context.read<HistoryStore>();
    final library = context.read<LibraryStore>();
    return WorkoutSummary.build(
      session: session,
      sets: sets,
      items: [..._items],
      history: history.sessions,
      setsBySession: history.setsBySession,
      plan: _plan,
      // The volume the workout's header showed, and History's for it.
      rules: context.readVolumeRules(),
      // As the workout measured them: assisted reps by reps alone.
      isAssisted: (id) => library.find(id)?.tracking == ExerciseTracking.assisted,
    );
  }

  /// The routine's change set from [sets]; null when nothing changed.
  RoutineChangeSet? _changeSetOf(List<SetEntry> sets) {
    final routine = _routine;
    if (routine == null || _superseded) return null;
    final training = context.read<TrainingProfile>();
    final library = context.read<LibraryStore>();
    var changes = RoutineChangeSet.compute(
      routine: routine,
      items: [..._items],
      sets: sets,
      plan: _plan,
      restFor: (exerciseId) => training.restFor(library.find(exerciseId)),
    );
    // Their targets follow "Next time" instead of today's sets.
    if (_autoTargets) changes = changes.withoutTargets(_progressing(_items, training, library));
    return changes.isEmpty ? null : changes;
  }

  /// A set of this workout corrected, added or deleted from "See all sets":
  /// the volume, the records, the score's count and "vs last time" follow,
  /// and so do the change set while it is unanswered (a fixed typo is no
  /// longer offered as the new target) and "Next time" with the targets it
  /// moves. Its last set deleted sends the workout to Recently deleted
  /// (both sheets close, the snackbar has Undo): back Home then.
  void _onHistory() {
    final summary = _summary;
    final history = _history;
    if (summary == null || history == null || !mounted) return;
    if (history.sessionById(summary.session.id) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _done();
      });
      return;
    }
    // A set left as it was keeps its entry (HistoryStore.applyEdit): only a
    // set changed, added or gone counts, not the notes or Save as routine.
    final sets = history.setsFor(summary.session.id);
    final before = _builtFrom;
    // Its date and time changed from the Duration tile (F59): the length
    // and the date line show what was saved.
    final stored = history.sessionById(summary.session.id)!;
    final retimed =
        stored.date != summary.session.date || stored.durationSeconds != summary.session.durationSeconds;
    if (!retimed && sets.length == before.length && sets.indexed.every((e) => identical(e.$2, before[e.$1]))) {
      return;
    }
    _builtFrom = sets;
    final card = _changeSet.currentState;
    setState(() {
      // The workout as it opened: a freeform one saved as a routine here
      // keeps its summary.
      final session = retimed
          ? summary.session.copyWith(date: stored.date, durationSeconds: stored.durationSeconds)
          : summary.session;
      _summary = _summaryOf(session, sets);
      if (!_changesSaved && !(card?.saving ?? false)) _changes = _changeSetOf(sets);
    });
    if (_routine != null) unawaited(_loadNextTime(applyTargets: _autoTargets));
  }

  /// The ids of [items] that progression moves at the lifter's level (a
  /// rule other than none).
  static Set<String> _progressing(List<RoutineExercise> items, TrainingProfile training, LibraryStore library) => {
        for (final item in items)
          if (library.find(item.exerciseId) case final exercise?
              when ProgressionService.resolveRule(
                    item: item,
                    exercise: exercise,
                    level: training.effectiveLevel,
                    suggestOwnRoutines: training.suggestOwnRoutines,
                  ) !=
                  ProgressionRule.none)
            item.id,
      };

  /// Roadmap §4.7: an Intermediate or Advanced lifter who hasn't been asked
  /// is asked once, on the first summary where the answer changes
  /// something: a routine with an exercise that follows the level (no rule
  /// of its own, as in the routines they build or import) done today.
  bool _shouldAskOwnRoutines(TrainingProfile training, List<SetEntry> sets) {
    if (training.effectiveLevel == ExperienceLevel.beginner || training.suggestOwnRoutinesAsked) return false;
    final done = {
      for (final s in sets)
        if (s.setType.countsTowardTarget) s.exerciseId,
    };
    return _items.any((i) => i.progression == null && done.contains(i.exerciseId));
  }

  /// What this workout did with the suggestions it offered, noted for
  /// the offer to use them automatically (F234), and whether to make it:
  /// once, to an Intermediate or Advanced lifter who took every one with
  /// Use in their last [_autoSuggestionsAfter] workouts, with it still off
  /// (a Beginner who pressed Undo has it on), and not beside the
  /// own-routines question (one question at a time).
  bool _noteSuggestionsUsed(TrainingProfile training) {
    final taken = [for (final e in _plan?.exercises ?? const <PlannedExercise>[]) ?e.suggestionUsed];
    final all = !taken.contains(false);
    final run = taken.isEmpty ? training.suggestionsUsedRun : (all ? training.suggestionsUsedRun + 1 : 0);
    final offer = !_askOwnRoutines &&
        run >= _autoSuggestionsAfter &&
        training.effectiveLevel != ExperienceLevel.beginner &&
        !training.isOn(Feature.autoApplyProgression) &&
        !training.autoSuggestionsOffered;
    // After the frame: they tell the profile's listeners.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (taken.isNotEmpty) await training.noteSuggestionsUsed(all: all);
        if (offer) await training.markAutoSuggestionsOffered();
      } catch (e) {
        debugPrint('Couldn\'t note the suggestions used: $e');
      }
    });
    return offer;
  }

  /// The level-up card's readiness when it may show now (§4.10): the rule
  /// holds, its spacing allows it, and it is the summary's one nudge (the
  /// late rest-alert card goes first when it is due).
  LevelReadiness? _levelUpFor(TrainingProfile training, HistoryStore history, RoutineStore routines) {
    final now = clock.now();
    final readiness = training.readiness(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      items: [for (final r in routines.routines) ...routines.itemsFor(r.id)],
      now: now,
    );
    if (readiness == null || !LevelAdvisor.mayPrompt(readiness, training.levelUpState, now: now)) {
      return null;
    }
    final nudges = context.read<SettingsController>().nudges;
    final candidates = [
      if (nudges.isRequested(Nudge.lateRestAlerts)) Nudge.lateRestAlerts,
      if (nudges.isRequested(Nudge.blockedRestAlerts)) Nudge.blockedRestAlerts,
      Nudge.levelUp,
    ];
    return nudges.pick(NudgeScreen.workoutSummary, candidates).contains(Nudge.levelUp) ? readiness : null;
  }

  /// Works out "Next time" from the history with this workout in it
  /// ([SessionPlanner.load], the read the next workout starts with) and,
  /// with [applyTargets], moves the routine's targets to it. A failed read
  /// leaves the list out.
  ///
  /// It goes by the routine the next workout will use: until the change
  /// set is saved, an item the workout switched to another exercise
  /// (Replace exercise) is that exercise, as the change set's replace
  /// (ticked) makes it, and its target is the replace's, not moved here;
  /// once the change set is saved, by the routine as saved.
  ///
  /// With [only] (item id → exercise id), the targets moved are those of
  /// these items, while they still have that exercise.
  Future<void> _loadNextTime({required bool applyTargets, Map<String, String>? only}) async {
    final summary = _summary;
    final routine = _routine;
    if (summary == null || routine == null) return;
    final repo = context.read<SessionRepository>();
    final library = context.read<LibraryStore>();
    final settings =
        context.read<TrainingProfile>().progressionSettings(context.read<SettingsController>().workoutUnit);
    final replaces = {
      if (!_changesSaved)
        for (final c in _changes?.changes ?? const <RoutineChange>[])
          if (c.kind == RoutineChangeKind.replace && c.itemId != null) c.itemId!: c,
    };
    final items = _changesSaved
        ? context.read<RoutineStore>().itemsFor(routine.id)
        : [for (final i in _items) replaces[i.id]?.applyTo(i) ?? i];
    final deloadDays = SessionPlanner.deloadDaysIn(context.read<RoutineStore>());
    final List<NextTimeEntry> entries;
    try {
      final plans = await SessionPlanner.load(repo,
          items: items, library: library.byId, settings: settings, deloadDays: deloadDays);
      entries = NextTime.entries(items: items, plans: plans, sessionId: summary.session.id);
    } catch (e) {
      debugPrint('No "Next time" for ${summary.session.id}: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _nextTime = entries);
    if (!applyTargets) return;
    if (only == null) _heldBack = replaces.keys.toSet();
    await _applyTargets(NextTime.targetUpdates(entries.where(
        (e) => only == null ? !replaces.containsKey(e.item.id) : only[e.item.id] == e.exerciseId)));
  }

  /// The change set was saved, or the routine kept as it was: "Next time"
  /// again, by the routine as it is now (an exercise replaced or kept, its
  /// targets).
  void _changesUpdated() {
    _changesSaved = true;
    // A replace left unticked: the routine kept the exercise, so its
    // target follows "Next time" now.
    final kept = {
      if (_autoTargets)
        for (final i in _items)
          if (_heldBack.contains(i.id)) i.id: i.exerciseId,
    };
    _heldBack = const {};
    _nextTimeRun = _loadNextTime(applyTargets: kept.isNotEmpty, only: kept);
  }

  /// Runs [write] after the summary's other writes to the routine.
  Future<T> _serial<T>(Future<T> Function() write) {
    final run = _writes.then((_) => write());
    _writes = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Moves the routine's targets ([updates]) in one transaction, and says
  /// so on the targets line (§4.4: never silently). Targets moved before
  /// (a second "Next time" after Turn on) stay on the line.
  Future<void> _applyTargets(List<TargetUpdate> updates) async {
    final routine = _routine;
    if (routine == null || updates.isEmpty) return;
    final store = context.read<RoutineStore>();
    final before = _targets == TargetsLineState.updated ? _updates : const <TargetUpdate>[];
    setState(() {
      _pending = updates;
      _targets = TargetsLineState.saving;
    });
    try {
      final applied = await _serial(() => NextTime.save(store, routine, updates));
      if (!mounted) return;
      final moved = {for (final u in [...before, ...applied]) u.itemId: u}.values.toList();
      setState(() {
        _updates = moved;
        _pending = const [];
        _targets = moved.isEmpty ? null : TargetsLineState.updated;
      });
    } catch (e) {
      debugPrint('Targets of ${routine.id} not updated: $e');
      if (!mounted) return;
      if (before.isEmpty) {
        setState(() => _targets = TargetsLineState.failed);
        return;
      }
      // Those moved before stay moved, with their Undo. The line has no
      // retry in this state, so the snackbar has it: a retry from here
      // merges both batches (before = what moved), and Undo covers both.
      setState(() => _targets = TargetsLineState.updated);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(tr('Couldn\'t update the other targets.')),
          duration: const Duration(seconds: 10),
          persist: MediaQuery.accessibleNavigationOf(context),
          action: SnackBarAction(
            label: tr('Try again'),
            onPressed: () {
              if (mounted && _targets == TargetsLineState.updated) unawaited(_applyTargets(updates));
            },
          ),
        ));
    }
  }

  /// The targets line's Undo: the targets go back, where nothing changed
  /// them since.
  Future<void> _undoTargets() async {
    final routine = _routine;
    if (routine == null || _targets != TargetsLineState.updated) return;
    final store = context.read<RoutineStore>();
    final view = View.maybeOf(context);
    setState(() => _targets = TargetsLineState.saving);
    try {
      await _serial(() => NextTime.save(store, routine, _updates, undoing: true));
      if (!mounted) return;
      setState(() => _targets = TargetsLineState.undone);
      if (view != null) {
        unawaited(SemanticsService.sendAnnouncement(view, tr('Targets back as they were'), Directionality.of(context)));
      }
    } catch (e) {
      debugPrint('Targets of ${routine.id} not put back: $e');
      if (!mounted) return;
      setState(() => _targets = TargetsLineState.updated);
      showSnack(context, tr('Couldn\'t undo the targets. Please try again.'));
    }
  }

  /// The answer to "Want weight suggestions on your own routines?": stored,
  /// and with Turn on, "Next time" worked out again with them.
  Future<void> _answerOwnRoutines(bool on) async {
    setState(() => _ownRoutinesAnswer = on);
    try {
      await context.read<TrainingProfile>().setSuggestOwnRoutines(on);
    } catch (e) {
      debugPrint('Suggestions answer not stored: $e');
      return;
    }
    if (on && mounted) await _loadNextTime(applyTargets: _autoTargets);
  }

  /// The answer to "Start workouts at the suggestions from now on?" (F234):
  /// Turn on is Training settings' "Use suggestions automatically", from
  /// the next workout (this summary's targets were offered as they were).
  Future<void> _answerAutoSuggestions(bool on) async {
    setState(() => _autoSuggestionsAnswer = on);
    if (!on) return;
    try {
      await context.read<TrainingProfile>().setFlag(Feature.autoApplyProgression, true);
    } catch (e) {
      debugPrint('Suggestions answer not stored: $e');
    }
  }

  /// A reached 1RM goal's "Set next target": its sheet, on the next round
  /// step above it ([StatsService.nextOneRepMaxTarget]).
  void _nextTarget(Goal reached) {
    final history = context.read<HistoryStore>();
    final unit = context.read<SettingsController>().workoutUnit;
    final goal = context.read<GoalStore>().goals.where((g) => g.id == reached.id).firstOrNull ?? reached;
    final best = StatsService.goalProgress(
      goal: goal,
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      now: clock.now(),
    ).current;
    unawaited(showGoalForm(context,
        goal: goal, suggestedTarget: StatsService.nextOneRepMaxTarget(goal.targetValue, best, unit)));
  }

  /// "See all sets": the workout's sheet, its sets to correct.
  void _showSets(WorkoutSession session) => unawaited(showSessionDetail(context, session, fromSummary: true));

  /// The Duration tile: History's "Date and time" (F59), so a workout left
  /// open after its last set gets its length fixed where it shows.
  void _editTiming(WorkoutSession session) {
    final stored = context.read<HistoryStore>().sessionById(session.id);
    if (stored != null) unawaited(showWorkoutTimingSheet(context, stored));
  }

  /// The 1RM goals met, by the exercise whose record row says so.
  Map<String, Goal> _oneRepMaxGoals(WorkoutSummary summary) {
    final recorded = {for (final r in summary.records) r.exerciseId};
    return {
      for (final g in _goalsMet)
        if (g.type == GoalType.targetOneRepMax && recorded.contains(g.targetExerciseId)) g.targetExerciseId!: g,
    };
  }

  /// Lab 2's restart: back to Home, with everything above it closed.
  void _done() => Navigator.of(context).popUntil(ModalRoute.withName('/'));

  /// Leaving would drop changes ticked on the routine's card that were
  /// neither saved nor kept.
  bool get _pendingChanges =>
      _changeSet.currentState?.pending ?? (_changes?.defaultSelection.isNotEmpty ?? false);

  /// Done, and Back: Home ([_done]). The routine's ticked changes, when
  /// nobody answered them, are asked about first: the card is shown once
  /// and sits far down the summary, so leaving never drops them unseen.
  /// Update routine or Keep routine as is, then Home; closing the question stays here.
  /// An update already saving is waited for instead; one that fails stays
  /// here, its card in view with its error.
  Future<void> _leave() async {
    final card = _changeSet.currentState;
    if (card != null && card.pending) {
      var ok = true;
      if (card.saving) {
        ok = await card.update();
      } else {
        final update = await showGlassSheet<bool>(
          context,
          builder: (_) => _LeaveQuestion(routine: card.routineName, lines: card.selectedLines),
        );
        if (update == null || !mounted) return;
        if (update) {
          ok = await card.update();
        } else {
          card.keep();
        }
      }
      if (!mounted) return;
      if (!ok) {
        unawaited(Scrollable.ensureVisible(card.context, alignment: 0.5, duration: const Duration(milliseconds: 250)));
        return;
      }
      // What the answer moves ("Next time"'s targets) before the summary goes.
      await _nextTimeRun;
      if (!mounted) return;
    }
    _done();
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final banded = context.select<TrainingProfile, bool>(
        (t) => LevelPresets.defaultsFor(t.effectiveLevel).summaryScore);
    // Back (and iOS's swipe) asks about ticked changes as Done does
    // ([_leave]), as the routine builder's Back does about its edits.
    return PopScope(
      canPop: !_pendingChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: GlassScaffold(
        // Not a lazy list: the cards keep their state (a routine saved, the
        // changes ticked) however far they scroll away.
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: summary == null
                ? [_Headline(title: tr('Workout saved'), subtitle: null, number: null)]
                : [
                    _Headline(
                      title: sessionTitle(context, summary.session),
                      subtitle:
                          workoutDayTime(summary.session.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context)),
                      number: summary.workoutNumber,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    if (summary.score != null && banded) ...[
                      _ScoreHero(score: summary.score!),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    _Stats(summary: summary, onDuration: () => _editTiming(summary.session)),
                    const SizedBox(height: AppSpacing.sm),
                    // The sets themselves, to check and correct (a typo's
                    // volume and record): the summary follows.
                    GlassButton(
                      label: tr('See all sets'),
                      icon: Icons.format_list_bulleted_rounded,
                      expand: true,
                      onPressed: () => _showSets(summary.session),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _SummaryNotes(sessionId: summary.session.id),
                    HealthMissLine(sessionId: summary.session.id),
                    if (summary.records.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xl),
                      _Records(
                        records: summary.records,
                        goals: _oneRepMaxGoals(summary),
                        onNextTarget: _nextTarget,
                        onSeeAllSets: () => _showSets(summary.session),
                      ),
                    ],
                    // Earned, as the records are: not a nudge, so the summary
                    // keeps its one (roadmap P3 item 10).
                    if (_goalsMet.where((g) => !_oneRepMaxGoals(summary).containsValue(g)).toList()
                        case final goals when goals.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.md),
                      _GoalsMet(goals: goals, session: summary.session, onNextTarget: _nextTarget),
                    ],
                    if (summary.plusSets.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xl),
                      _PlusSets(results: summary.plusSets),
                    ],
                    if (_nextTime case final entries? when entries.isNotEmpty)
                      NextTimeList(
                        entries: entries,
                        footer: _targets == null
                            ? null
                            : TargetsLine(
                                state: _targets!,
                                updates: _updates,
                                onUndo: _undoTargets,
                                onRetry: () => _applyTargets(_pending),
                              ),
                      ),
                    CycleDoneLine(routineId: summary.session.routineId, sessionId: summary.session.id),
                    if (_askOwnRoutines) ...[
                      const SizedBox(height: AppSpacing.xl),
                      OwnRoutineSuggestionsCard(
                        routineName: _routine!.name,
                        answer: _ownRoutinesAnswer,
                        onAnswer: _answerOwnRoutines,
                      ),
                    ],
                    if (_offerAutoSuggestions) ...[
                      const SizedBox(height: AppSpacing.xl),
                      AutoSuggestionsCard(
                        workouts: _autoSuggestionsAfter,
                        answer: _autoSuggestionsAnswer,
                        onAnswer: _answerAutoSuggestions,
                      ),
                    ],
                    if (_changes != null) ...[
                      const SizedBox(height: AppSpacing.xl),
                      _ChangeSetCard(
                        key: _changeSet,
                        changes: _changes!,
                        serial: _serial,
                        onSaved: _changesUpdated,
                        onPendingChanged: () {
                          if (mounted) setState(() {});
                        },
                        // The exercises it put back follow "Next time" again,
                        // as a replace left unticked does.
                        onUndone: (replaced) {
                          _heldBack = replaced;
                          _changesUpdated();
                        },
                      ),
                    ],
                    if (summary.isFreeform) ...[
                      const SizedBox(height: AppSpacing.xl),
                      _SaveAsRoutineCard(session: summary.session),
                    ],
                    if (_levelUp case final readiness?) ...[
                      const SizedBox(height: AppSpacing.xl),
                      LevelUpCard(
                        readiness: readiness,
                        nameOf: (id) => context.read<LibraryStore>().find(id)?.displayName ?? tr('Exercise'),
                      ),
                    ],
                    if (_levelUp == null) ...[const LateRestAlertsCard(), const BlockedRestAlertsCard()],
                  ],
          ),
        ),
        bottom: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: PrimaryButton(label: tr('Done'), icon: Icons.check_rounded, onPressed: _leave),
        ),
      ),
    );
  }
}

/// Leaving the summary with the routine's ticked changes unanswered
/// ([_WorkoutSummaryScreenState._leave]): "Update Legs?", what is ticked,
/// and the card's two answers ([_RoutineChoice]). Completes with true for
/// Update routine, false for Keep routine as is; closing it (its X, a drag, a tap outside) stays on the
/// summary, changing nothing.
class _LeaveQuestion extends StatelessWidget {
  const _LeaveQuestion({required this.routine, required this.lines});

  final String routine;

  /// The ticked changes, as the card words them.
  final List<String> lines;

  static const _shown = 3;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Update {0}?', [routine]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          for (final line in lines.take(_shown))
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Text(line, style: TextStyle(color: p.textPrimary)),
            ),
          if (lines.length > _shown)
            Text(tr('+{0} more', [lines.length - _shown]), style: TextStyle(color: p.textSecondary)),
          const SizedBox(height: AppSpacing.lg),
          _RoutineChoice(
            onUpdate: () => Navigator.pop(context, true),
            onKeep: () => Navigator.pop(context, false),
          ),
        ],
      ),
    );
  }
}

/// The workout's notes (H13: Hevy's save page has them), written in the
/// workout or here, as History has them now: "Add workout note" while
/// there are none.
class _SummaryNotes extends StatelessWidget {
  const _SummaryNotes({required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final notes = context.select<HistoryStore, String?>((h) => h.sessionById(sessionId)?.notes);
    return WorkoutNotesTile(
      notes: notes,
      onEdit: () {
        final history = context.read<HistoryStore>();
        showWorkoutNotesSheet(
          context,
          initial: history.sessionById(sessionId)?.notes,
          save: (text) => saveHistoryNotes(history, sessionId, text),
        );
      },
    );
  }
}

/// "Workout #12", the workout's name and when it was.
class _Headline extends StatelessWidget {
  const _Headline({required this.title, required this.subtitle, required this.number});

  final String title;
  final String? subtitle;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (number != null)
            Text(
              tr('Workout #{0}', [number]),
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700, fontSize: 14),
            ),
          Text(title, style: AppType.title(32, color: p.textPrimary)),
          if (subtitle != null) Text(subtitle!, style: TextStyle(color: p.textSecondary)),
        ],
      ),
    );
  }
}

/// The score, sized from the screen's height, its band, and the scale of
/// every band ([summaryBands], rendered with `...map`).
class _ScoreHero extends StatelessWidget {
  const _ScoreHero({required this.score});

  final WorkoutScore score;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final band = summaryBandFor(score.score);
    final size = (MediaQuery.sizeOf(context).height * 0.12).clamp(56.0, 120.0);
    final sets = tr('{0} of {1}', [score.done, plural(score.planned, 'planned set')]);
    return GlassPanel(
      strong: true,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: tr('Score {0} percent. {1}. {2} done.', [score.score, tr(bandLabel(band)), sets]),
            excludeSemantics: true,
            child: Column(
              children: [
                // Sized from the screen's height (Lab 2's MediaQuery
                // fraction), not scaled again with the text: at 200% it would
                // fill the screen.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${score.score}%',
                    textScaler: TextScaler.noScaling,
                    style: AppType.numeral(size, color: p.accentText),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  tr(bandLabel(band)),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 18),
                ),
                Text(
                  tr('{0} done', [sets]),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...summaryBands.map((b) {
                  final active = identical(b, band);
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        children: [
                          Container(
                            height: 6,
                            decoration: BoxDecoration(
                              color: active ? p.accentLarge : p.glassBorder,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            b['range'] as String,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: active ? p.accentText : p.textSecondary,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Duration, sets, and volume against the last time this routine was done.
class _Stats extends StatelessWidget {
  const _Stats({required this.summary, this.onDuration});

  final WorkoutSummary summary;

  /// A tap on Duration: its date and time to correct (F59).
  final VoidCallback? onDuration;

  @override
  Widget build(BuildContext context) {
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final change = summary.volumeChangePercent;
    final vsLast = change == null
        ? null
        : change == 0
        ? tr('Same as last time')
        : tr('{0}{1}% vs last time', [change > 0 ? '+' : '−', change.abs()]);
    // Three tiles side by side while their words fit; one under another
    // for large text, so "Duration" never breaks mid-word.
    final wide = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    final length = formatWorkoutLength(summary.session.durationSeconds);
    final stats = [
      _Stat(
        icon: Icons.timer_outlined,
        value: length,
        label: tr('Duration'),
        wide: wide,
        onTap: onDuration,
        tapLabel: tr('Duration {0}. Change', [length]),
      ),
      _Stat(
        icon: Icons.format_list_numbered_rounded,
        value: '${summary.sets}',
        label: tr('Sets'),
        wide: wide,
      ),
      _Stat(
        icon: Icons.fitness_center_rounded,
        value: formatCompact(unit.fromKg(summary.volume)),
        label: tr('Volume ({0})', [unit.label]),
        note: vsLast,
        wide: wide,
      ),
    ];
    if (wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, s) in stats.indexed) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            s,
          ],
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, s) in stats.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(child: s),
          ],
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.value,
    required this.label,
    this.note,
    this.wide = false,
    this.onTap,
    this.tapLabel,
  });

  final IconData icon;
  final String value;
  final String label;

  /// A line under the label ("+4% vs last time").
  final String? note;

  /// One full-width line (large text): label at the start, value at the end.
  final bool wide;

  /// A tap changes it, which [tapLabel] says ("Duration 45 min. Change").
  final VoidCallback? onTap;
  final String? tapLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final number = Text(value, style: AppType.numeral(28, color: p.textPrimary));
    final words = [
      Text(label, style: TextStyle(color: p.textSecondary, fontSize: 12)),
      if (note != null)
        Text(
          note!,
          style: TextStyle(color: p.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
        ),
    ];
    // A pencil says it can be changed.
    final edit = onTap == null ? null : Icon(Icons.edit_outlined, size: 14, color: p.textSecondary);
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.md),
      onTap: onTap,
      child: Semantics(
        label: onTap != null ? tapLabel : '$label: $value${note == null ? '' : ', $note'}',
        excludeSemantics: true,
        child: wide
            ? Row(
                children: [
                  Icon(icon, size: 18, color: p.textSecondary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: words),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  number,
                  if (edit != null) ...[const SizedBox(width: AppSpacing.sm), edit],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [Icon(icon, size: 18, color: p.textSecondary), const Spacer(), ?edit]),
                  const SizedBox(height: AppSpacing.xs),
                  FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: number),
                  ...words,
                ],
              ),
      ),
    );
  }
}

/// One personal record per exercise, each with Hevy's medal. A tap shows
/// every record it broke and what each beat (F261); a record that is a
/// typo is fixed from "See all sets" above, or in that sheet ([onSeeAllSets]).
/// A record that reached a 1RM goal ([goals], by exercise) says so, with
/// "Set next target" (F96).
class _Records extends StatelessWidget {
  const _Records({required this.records, this.goals = const {}, this.onNextTarget, this.onSeeAllSets});

  final List<ExerciseRecord> records;
  final Map<String, Goal> goals;
  final ValueChanged<Goal>? onNextTarget;
  final VoidCallback? onSeeAllSets;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final library = context.watch<LibraryStore>();
    // A Beginner's lead with what was on the bar, as the toast did (F262).
    final estimates = context.watch<TrainingProfile>().isOn(Feature.strengthCharts);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          records.length == 1 ? tr('Personal record') : tr('{0} personal records', [records.length]),
        ),
        for (final r in records)
          for (final top in [r.named(estimates: estimates).first]) ...[
          const SizedBox(height: AppSpacing.sm),
          GlassPanel(
            radius: AppRadii.md,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
            // A tap shows every record it broke, and what each beat (F261).
            child: Semantics(
              button: true,
              label:
                  tr('Personal record, {0}: {1}{2}', [library.find(r.exerciseId)?.displayName ?? tr('Exercise'), spokenRecord(top, unit), r.others > 0 ? tr(', and {0}', [plural(r.others, 'more record')]) : '']),
              onTapHint: tr('see what it beat'),
              onTap: () => _open(context, r, unit, estimates),
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _open(context, r, unit, estimates),
                child: Row(
                  children: [
                    const PrMedal(size: 28),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            library.find(r.exerciseId)?.displayName ?? tr('Exercise'),
                            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '${prRecordText(top, unit)}${r.others > 0 ? tr(' · +{0} more', [r.others]) : ''}',
                            style: TextStyle(
                              color: p.recordText,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: p.textTertiary),
                  ],
                ),
              ),
            ),
          ),
          if (goals[r.exerciseId] case final goal?) ...[
            const SizedBox(height: AppSpacing.xs),
            _GoalReached(goal: goal, onNextTarget: onNextTarget),
          ],
        ],
      ],
    );
  }

  void _open(BuildContext context, ExerciseRecord r, WeightUnit unit, bool estimates) => showPrSheet(
        context,
        exerciseName: context.read<LibraryStore>().find(r.exerciseId)?.displayName ?? tr('Exercise'),
        hits: r.hits.isEmpty ? [r.hit] : r.hits,
        unit: unit,
        estimates: estimates,
        onSeeAllSets: onSeeAllSets,
      );
}

/// What each "+" set did against the routine's last workout (F252), after
/// the records: "Short of 5+: keep this training max next cycle", "10 reps
/// on the 5+ set, 1 rep more than last time". In words, so no colour has to
/// say a miss (§7.5).
class _PlusSets extends StatelessWidget {
  const _PlusSets({required this.results});

  final List<PlusSetResult> results;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final library = context.watch<LibraryStore>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(results.length == 1 ? tr('"+" set') : tr('"+" sets')),
        for (final r in results)
          for (final name in [library.find(r.exerciseId)?.displayName ?? tr('Exercise')]) ...[
            const SizedBox(height: AppSpacing.sm),
            GlassPanel(
              radius: AppRadii.md,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
              child: Semantics(
                container: true,
                label: tr('{0}: {1}', [name, spokenPlusSet(r, unit)]),
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                    Text(
                      plusSetText(r, unit),
                      style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ],
      ],
    );
  }
}

/// A 1RM goal this workout reached (F96): "Goal reached: 140 kg est. 1RM"
/// and its next step, "Set next target", under the words at large text (an
/// iOS button doesn't shrink at 200%).
class _GoalReached extends StatelessWidget {
  const _GoalReached({required this.goal, this.onNextTarget, this.name});

  final Goal goal;
  final ValueChanged<Goal>? onNextTarget;

  /// The exercise, when no record row above names it.
  final String? name;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final reached = tr('Goal reached: {0} est. 1RM', [unit.format(goal.targetValue)]);
    final words = Row(
      children: [
        Icon(Icons.verified_rounded, size: 20, color: p.success),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            name == null ? reached : tr('{0}: {1}', [name!, reached]),
            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
    final button = onNextTarget == null
        ? null
        : AdaptiveTextButton(label: tr('Set next target'), onPressed: () => onNextTarget!(goal));
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
      child: button == null
          ? words
          : isLargeText(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [words, Align(alignment: AlignmentDirectional.centerEnd, child: button)],
                )
              : Row(children: [Expanded(child: words), button]),
    );
  }
}

/// A weekly goal this workout met: "Weekly goal met: 4 of 4 workouts" ([done]
/// of [target], counted), or for a past week's workout "Goal met for the
/// week of Oct 5".
class _WeeklyGoalMet extends StatelessWidget {
  const _WeeklyGoalMet({required this.thisWeek, required this.done, required this.target, required this.week});

  final bool thisWeek;
  final int done;
  final String target;
  final DateTime week;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      radius: AppRadii.md,
      child: Row(
        children: [
          Icon(Icons.verified_rounded, color: p.success),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              thisWeek
                  ? tr('Weekly goal met: {0} of {1}', [done, target])
                  : tr('Goal met for the week of {0}', [DateFormat.MMMd().format(week)]),
              style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// The goals this workout met that no record row shows (F96): a weekly
/// goal ("Weekly goal met: 4 of 4 workouts", or the week a past workout
/// counts toward), or a 1RM goal whose exercise has no row.
class _GoalsMet extends StatelessWidget {
  const _GoalsMet({required this.goals, required this.session, this.onNextTarget});

  final List<Goal> goals;
  final WorkoutSession session;
  final ValueChanged<Goal>? onNextTarget;

  @override
  Widget build(BuildContext context) {
    final history = context.read<HistoryStore>();
    final library = context.read<LibraryStore>();
    final firstWeekday = context.select<SettingsController, int>((s) => s.weekStart);
    final week = StatsService.startOfWeek(session.date, firstWeekday: firstWeekday);
    final thisWeek = DateUtils.isSameDay(week, StatsService.startOfWeek(clock.now(), firstWeekday: firstWeekday));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, g) in goals.indexed) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          if (g.type == GoalType.weeklySessionCount)
            _WeeklyGoalMet(
              thisWeek: thisWeek,
              done: StatsService.sessionsInWeekOf(history.sessions, session.date, firstWeekday: firstWeekday),
              target: plural(g.targetValue.round(), 'workout'),
              week: week,
            )
          else
            _GoalReached(
              goal: g,
              onNextTarget: onNextTarget,
              name: library.find(g.targetExerciseId ?? '')?.displayName ?? tr('Exercise'),
            ),
        ],
      ],
    );
  }
}

enum _ChangeSetState { open, saving, updated, kept, undone }

/// "Update Legs? 3 changes" (roadmap P3 item 8): Hevy's choice, Update
/// routine or Keep routine as is ([_RoutineChoice]), over a collapsed list
/// of the changes as `CheckboxListTile`s, with what is ticked named under
/// the title ("Bench Press: 4 sets (was 3)"). The lifter's own edits start
/// ticked, derived ones (today's weight × reps) don't. Shown once: the
/// workout is never offered again.
///
/// Either answer can be changed while the summary is open (owner, testing
/// on iPhone: once kept there was no way back to updating): "Legs kept as
/// is · Update it" saves the ticked changes then, and an update can be
/// undone, as the targets line's can ("Legs updated · Undo"), Undo putting
/// back only what it wrote, and updated again. Each answer is written to
/// the routine as it is given; History has no summary to change it from.
class _ChangeSetCard extends StatefulWidget {
  const _ChangeSetCard({
    super.key,
    required this.changes,
    required this.serial,
    this.onSaved,
    this.onUndone,
    this.onPendingChanged,
  });

  final RoutineChangeSet changes;

  /// Runs a write after the summary's other writes to the routine (the
  /// targets line's), so each starts from what the one before saved.
  final Future<T> Function<T>(Future<T> Function() write) serial;

  /// Once the changes are saved, or the routine kept as it was: either
  /// way the routine is now what the next workout uses, and "Next time"
  /// follows it.
  final VoidCallback? onSaved;

  /// Once an update is undone, with the items whose replace it undid (by
  /// id): they have their own exercise again.
  final ValueChanged<Set<String>>? onUndone;

  /// When [_ChangeSetCardState.pending] may have changed.
  final VoidCallback? onPendingChanged;

  @override
  State<_ChangeSetCard> createState() => _ChangeSetCardState();
}

class _ChangeSetCardState extends State<_ChangeSetCard> {
  late final Set<String> _selected = widget.changes.defaultSelection;

  /// Worked out again from corrected sets: the ticks stay by change id, and
  /// a change new to the list starts as its kind does.
  @override
  void didUpdateWidget(_ChangeSetCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.changes, widget.changes)) return;
    final ids = {for (final c in widget.changes.changes) c.id};
    final before = {for (final c in oldWidget.changes.changes) c.id};
    _selected
      ..retainWhere(ids.contains)
      ..addAll(widget.changes.defaultSelection.difference(before));
  }
  _ChangeSetState _state = _ChangeSetState.open;
  int _saved = 0;
  String? _error;

  /// The routine's items just before and just after the update, and the
  /// changes it made: what Undo puts back.
  List<RoutineExercise> _before = const [];
  List<RoutineExercise> _after = const [];
  Set<String> _applied = const {};
  bool _undoing = false;

  Routine get _routine => widget.changes.routine;

  /// The update under way, while it saves.
  Future<bool>? _saving;

  String get routineName => _routine.name;

  /// Changes are ticked and neither saved nor kept (one saving counts):
  /// leaving the summary would drop them.
  bool get pending =>
      (_state == _ChangeSetState.open || _state == _ChangeSetState.saving) && _selected.isNotEmpty;

  bool get saving => _state == _ChangeSetState.saving;

  /// The ticked changes, worded as the card lists them.
  List<String> get selectedLines {
    final unit = context.read<SettingsController>().workoutUnit;
    final library = context.read<LibraryStore>();
    String name(String id) => library.find(id)?.displayName ?? tr('Exercise');
    return [
      for (final c in widget.changes.changes)
        if (_selected.contains(c.id)) _describe(c, name, unit),
    ];
  }

  /// Update: the ticked changes saved, also after Keep or an Undo (their
  /// "Update it"). Completes with whether they are (an update already
  /// saving is the one waited for).
  Future<bool> update() {
    if (_saving case final run?) return run;
    if (_selected.isEmpty || _state == _ChangeSetState.updated) {
      return Future.value(_state == _ChangeSetState.updated);
    }
    final run = _update();
    _saving = run;
    return run.whenComplete(() => _saving = null);
  }

  /// "Update it" once kept or undone: the ticked changes saved, or with
  /// none ticked the card open again to tick some.
  void _updateLater() {
    if (_selected.isEmpty) {
      setState(() => _state = _ChangeSetState.open);
      widget.onPendingChanged?.call();
    } else {
      unawaited(update());
    }
  }

  /// Keep routine as is: the routine stays as it is.
  void keep() {
    setState(() {
      _state = _ChangeSetState.kept;
      // Opened again ("Update it"), Details starts closed.
      _expanded = false;
    });
    widget.onSaved?.call();
    widget.onPendingChanged?.call();
  }

  Future<bool> _update() async {
    final store = context.read<RoutineStore>();
    setState(() {
      _state = _ChangeSetState.saving;
      _error = null;
    });
    try {
      final selected = {..._selected};
      final note = await widget.serial(() async {
        _before = store.itemsFor(_routine.id);
        final note = await widget.changes.save(store, selected);
        _after = store.itemsFor(_routine.id);
        return note;
      });
      _applied = selected;
      if (!mounted) return true;
      setState(() {
        _saved = _selected.length;
        _state = _ChangeSetState.updated;
        _expanded = false;
      });
      widget.onSaved?.call();
      widget.onPendingChanged?.call();
      // The rest times had nowhere to go (the routine was edited).
      if (note != null) showSnack(context, note);
      return true;
    } catch (_) {
      if (!mounted) return false;
      setState(() {
        _state = _ChangeSetState.open;
        _error = tr('Couldn\'t update {0}. Please try again.', [_routine.name]);
      });
      widget.onPendingChanged?.call();
      return false;
    }
  }

  /// The updated card's Undo: what the update wrote goes back, where
  /// nothing changed it since ([RoutineChangeSet.undo]).
  Future<void> _undo() async {
    if (_state != _ChangeSetState.updated || _undoing) return;
    final store = context.read<RoutineStore>();
    final view = View.maybeOf(context);
    final direction = Directionality.of(context);
    setState(() => _undoing = true);
    try {
      await widget.serial(() => widget.changes.undo(store, _before, _after));
      if (!mounted) return;
      setState(() {
        _undoing = false;
        _state = _ChangeSetState.undone;
      });
      widget.onUndone?.call({
        for (final c in widget.changes.changes)
          if (c.kind == RoutineChangeKind.replace && _applied.contains(c.id) && c.itemId != null) c.itemId!,
      });
      if (view != null) {
        unawaited(SemanticsService.sendAnnouncement(view, tr('{0} back as it was', [_routine.name]), direction));
      }
    } catch (e) {
      debugPrint('Changes to ${_routine.id} not undone: $e');
      if (!mounted) return;
      setState(() => _undoing = false);
      showSnack(context, tr('Couldn\'t undo the changes to {0}. Please try again.', [_routine.name]));
    }
  }

  /// "Bench Press: rest 2:00 (was 1:30)", or with per-set values and "→
  /// Next" when those changed: "Bench Press: rest 2:00 · 1 custom · then
  /// 2:30 (was 2:00)".
  String _describeRest(String ex, RoutineChange c, String Function(int) rest) {
    final from = c.fromRest;
    final to = c.toRest;
    if (from == null || to == null || from.withSet(1, to.defaultSeconds) == to) {
      return tr('{0}: rest {1} (was {2})', [ex, rest(c.to!), rest(c.from!)]);
    }
    String plan(RestPlan p) {
      final custom = p.customCount(RestLimits.max);
      final next = p.nextSeconds;
      return [
        rest(p.defaultSeconds),
        if (custom > 0) tr('{0} custom', [custom]),
        if (next != null) tr('then {0}', [rest(next)]),
      ].join(' · ');
    }

    return tr('{0}: rest {1} (was {2})', [ex, plan(to), plan(from)]);
  }

  /// "Supersets: Bench Press + Seated Cable Row (was none)", or "No
  /// supersets (was Bench Press + Seated Cable Row)"; groups of three or
  /// more are circuits, each listed as its exercises.
  String _describeSupersets(RoutineChange c, String Function(String) name) {
    String list(List<List<String>> groups) => groups.map((g) => g.map(name).join(' + ')).join('; ');
    final to = c.toSupersets ?? const [];
    final from = c.fromSupersets ?? const [];
    final now = to.isEmpty ? tr('No supersets') : tr('Supersets: {0}', [list(to)]);
    return tr('{0} (was {1})', [now, from.isEmpty ? tr('none') : list(from)]);
  }

  /// The ticked changes in a line ("Bench Press: 4 sets (was 3); Squat:
  /// 5 × 100 kg (was 5 × 95 kg) · +1 more"); null with none ticked.
  String? _summaryLine(String Function(String) name, WeightUnit unit) {
    final lines = [
      for (final c in widget.changes.changes)
        if (_selected.contains(c.id)) _describe(c, name, unit),
    ];
    if (lines.isEmpty) return null;
    final more = lines.length - _summaryShown;
    return lines.take(_summaryShown).join('; ') + (more > 0 ? tr(' · +{0} more', [more]) : '');
  }

  static const _summaryShown = 2;

  /// Details is open.
  bool _expanded = false;

  /// "Back Squat: 4 sets (was 3)". Words, not an arrow: the app's font
  /// has no arrow glyph, and a screen reader reads it as written.
  String _describe(RoutineChange c, String Function(String) name, WeightUnit unit) {
    final ex = name(c.exerciseId);
    String load(int reps, double kg) => '$reps × ${unit.format(kg)}';
    String rest(int s) => s == 0 ? tr('off') : formatDuration(s);
    return switch (c.kind) {
      RoutineChangeKind.added => () {
        final a = c.added!;
        return tr('Add {0}: {1} × {2} · {3}', [ex, a.targetSets, a.targetReps, unit.format(a.targetWeight)]);
      }(),
      RoutineChangeKind.setCount => tr('{0}: {1} (was {2})', [ex, plural(c.to!, 'set'), c.from]),
      RoutineChangeKind.warmups => tr('{0}: {1} (was {2})', [ex, plural(c.to!, 'warm-up'), c.from]),
      RoutineChangeKind.target =>
        tr('{0}: {1} (was {2})', [ex, load(c.toReps!, c.toWeightKg!), load(c.fromReps!, c.fromWeightKg!)]),
      RoutineChangeKind.rest => _describeRest(ex, c, rest),
      RoutineChangeKind.order => tr('Exercise order: {0}', [c.order!.map(name).join(listComma)]),
      RoutineChangeKind.superset => _describeSupersets(c, name),
      // A hold or a run planned by its time and distance (schema v6, once
      // the workout logs time): "5 km in 25:30", in the lifter's unit.
      RoutineChangeKind.replace => tr('Replace {0} with {1}: {2}', [ex, name(c.replacedBy!), c.toReps == 0 && (c.toDurationSeconds != null || c.toDistanceM != null) ? switch ((c.toDistanceM, c.toDurationSeconds)) {
              (final m?, final t?) => tr('{0} in {1}', [formatDistance(m, unit), formatDuration(t)]),
              (final m?, null) => formatDistance(m, unit),
              (null, final t) => formatDuration(t!),
            } : load(c.toReps!, c.toWeightKg!)]),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final library = context.watch<LibraryStore>();
    String name(String id) => library.find(id)?.displayName ?? tr('Exercise');
    final changes = widget.changes.changes;

    if (_state case _ChangeSetState.updated || _ChangeSetState.kept || _ChangeSetState.undone) {
      final updated = _state == _ChangeSetState.updated;
      // The other answer, as a button beside the words, or under them at
      // large text: Undo once updated, "Update it" once kept or undone.
      final onAction = updated ? (_undoing ? null : _undo) : _updateLater;
      final undo = Semantics(
        button: true,
        label: updated ? tr('Undo the day update') : tr('Update {0}', [_routine.name]),
        excludeSemantics: true,
        onTap: onAction,
        child: FilledButton.tonal(
          onPressed: onAction,
          style: summaryActionStyle(p),
          child: Text(updated ? tr('Undo') : tr('Update it'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      );
      final large = isLargeText(context);
      final line = Row(
        children: [
          Icon(
            switch (_state) {
              _ChangeSetState.updated => Icons.check_circle_rounded,
              _ChangeSetState.undone => Icons.undo_rounded,
              _ => Icons.bookmark_rounded,
            },
            color: updated ? p.successText : p.textSecondary,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                switch (_state) {
                  _ChangeSetState.updated => tr('{0} updated · {1} saved', [_routine.name, plural(_saved, 'change')]),
                  _ChangeSetState.undone => tr('{0} back as it was', [_routine.name]),
                  _ => tr('{0} kept as is', [_routine.name]),
                },
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          if (!large) ...[const SizedBox(width: AppSpacing.sm), undo],
        ],
      );
      return GlassPanel(
        radius: AppRadii.md,
        child: !large
            ? line
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [line, Align(alignment: AlignmentDirectional.centerEnd, child: undo)],
              ),
      );
    }

    final saving = _state == _ChangeSetState.saving;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      // The tiles' ink paints on this, above the glass.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Theme(
              // No divider lines on glass.
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                iconColor: p.textPrimary,
                collapsedIconColor: p.textPrimary,
                onExpansionChanged: (open) => setState(() => _expanded = open),
                title: Text(
                  tr('Update {0}?', [_routine.name]),
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // What Update routine would write, without opening
                    // Details; open, the list says it.
                    if (!_expanded)
                      if (_summaryLine(name, unit) case final summary?)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                          child: Text(summary, style: TextStyle(color: p.textPrimary)),
                        ),
                    Text(
                      tr('{0} · {1} selected · Details', [plural(changes.length, 'change'), _selected.length]),
                      style: TextStyle(color: p.textSecondary),
                    ),
                  ],
                ),
                children: [
                  // Why some start ticked and others don't (owner, 25 Oct:
                  // "why is some updates selected and others not?").
                  if (changes.any((c) => c.explicit) && changes.any((c) => !c.explicit))
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                      child: Text(
                        tr('What you changed is ticked. Weights from today\'s sets aren\'t, so a light workout '
                           'doesn\'t change your day. Tick any you want.'),
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                    )
                  else if (changes.every((c) => !c.explicit))
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                      child: Text(
                        tr('Weights from today\'s sets aren\'t ticked, so a light workout doesn\'t change your day. '
                           'Tick any you want.'),
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                    ),
                  ...changes.map(
                    (c) => CheckboxListTile(
                      value: _selected.contains(c.id),
                      onChanged: saving
                          ? null
                          : (on) {
                              setState(() {
                                if (on ?? false) {
                                  _selected.add(c.id);
                                } else {
                                  _selected.remove(c.id);
                                }
                              });
                              widget.onPendingChanged?.call();
                            },
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      // P2's checkbox theme: the selection edge, which reads on
                      // chalk where the plate yellow is 1.6:1.
                      title: Text(_describe(c, name, unit), style: TextStyle(color: p.textPrimary)),
                      subtitle: Text(
                        c.explicit ? tr('Changed in this workout') : tr('Most of today\'s sets'),
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                    ),
                  ),
                  for (final s in widget.changes.skipped)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                      child: Row(
                        children: [
                          // Lined up with the checkboxes' column.
                          SizedBox(
                            width: 48,
                            child: Icon(
                              Icons.remove_circle_outline_rounded,
                              size: 20,
                              color: p.textSecondary,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              tr('{0} skipped · stays in the day', [name(s.exerciseId)]),
                              style: TextStyle(color: p.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (_error != null) ...[InlineError(_error!), const SizedBox(height: AppSpacing.sm)],
            const SizedBox(height: AppSpacing.sm),
            _RoutineChoice(
              onUpdate: saving || _selected.isEmpty ? null : update,
              onKeep: saving ? null : keep,
            ),
          ],
        ),
      ),
    );
  }
}

/// The change set's two answers, Update routine and Keep routine as is, of
/// equal weight (owner: Keep was grey text that didn't read as a button):
/// the same button side by side, or stacked at large text. A null callback
/// greys its button out.
class _RoutineChoice extends StatelessWidget {
  const _RoutineChoice({required this.onUpdate, required this.onKeep});

  final VoidCallback? onUpdate;
  final VoidCallback? onKeep;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget button(String label, VoidCallback? onPressed) => FilledButton.tonal(
          onPressed: onPressed,
          style: summaryActionStyle(p),
          child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
        );
    final update = button(tr('Update day'), onUpdate);
    final keep = button(tr('Keep day as is'), onKeep);
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [update, const SizedBox(height: AppSpacing.sm), keep],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: keep),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: update),
      ],
    );
  }
}

/// "Save as routine" for a freeform workout; once saved, says so.
class _SaveAsRoutineCard extends StatefulWidget {
  const _SaveAsRoutineCard({required this.session});

  final WorkoutSession session;

  @override
  State<_SaveAsRoutineCard> createState() => _SaveAsRoutineCardState();
}

class _SaveAsRoutineCardState extends State<_SaveAsRoutineCard> {
  Routine? _saved;

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    return GlassPanel(
      radius: AppRadii.md,
      child: saved == null
          ? SaveAsRoutineForm(session: widget.session, onSaved: (r) => setState(() => _saved = r))
          : SavedAsRoutineLine(routine: saved),
    );
  }
}
