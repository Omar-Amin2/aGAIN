import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/experience_level.dart';
import '../models/routine.dart';
import '../services/next_workout.dart';
import '../services/stats_service.dart';
import '../services/workout_estimate.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../state/up_next_pick.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/coach_checkin_card.dart';
import '../widgets/coach_program_card.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/home_nudges.dart';
import '../widgets/pro_offer_cards.dart';
import '../widgets/settings_button.dart';
import '../widgets/pro_status.dart';
import '../widgets/program_sheets.dart';
import '../widgets/session_tile.dart';
import '../widgets/training_max_raise_sheet.dart' show CycleDoneHint;
import '../widgets/volume_context.dart';
import '../widgets/sync_widgets.dart';
import '../widgets/undo_snack.dart';
import 'main_shell.dart';
import 'nutrition_screen.dart' show NutritionHomeCard;
import 'routine_builder_screen.dart';
import 'trends_screen.dart' show TrendsSection;
import 'workout_launcher.dart';
import '../l10n/l10n.dart';

/// Screen 3: what to do today (Hevy's Workout tab, without the feed). Up
/// next (the running program's next day, or one the lifter picks with
/// "Change"; with no program running, a prompt to start one, owner 4 Dec),
/// a freeform start, this week, and recent activity. The routine list itself is the Routines tab. A workout under
/// way is the workout bar's, above the tab bar on every tab (UX round 2),
/// not a banner here.
///
/// By level (roadmap §4.9): a Beginner gets a weekly-goal bar for this
/// week, freeform as a link, and a card to pick a starter plan while none
/// is running and they haven't hidden it (its ×, for a Beginner on their
/// own routines); Intermediate and Advanced get freeform as a button. Every
/// level has the Change sheet (owner, 13 Oct: Beginners had none, so it
/// seemed to disappear). Each action is
/// named as everywhere else (owner feedback, UX round 2): "Start freeform
/// workout", "Create a routine", "Browse starter plans".
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// The routine picked with "Change" ([UpNextPickStore], saved so it
  /// outlives the app being closed), the newest finished workout when it
  /// was picked, and the program running then: finishing another workout,
  /// or starting (or ending) a program, brings the rotation back. A new
  /// program then starts on its first day, as its start said (the merge's
  /// review: a pick from before it had kept Up next on another day).
  /// The Routines tab marks the same one ([offeredNext]).
  NextWorkout? _upNext(RoutineStore routines, HistoryStore history, Set<String> withExercises) {
    final store = context.read<SettingsController>().upNextPick;
    final pick = store.read();
    // Moved on (another workout, another program, the routine gone or
    // emptied): the pick goes for good, so undoing that doesn't bring it
    // back either.
    if (pick != null && !pick.holds(routines, history, withExercises)) store.clear();
    return offeredNext(routines, history, withExercises, pick: pick);
  }

  /// What Up next is with no pick: the running program's next day, or the
  /// routine in rotation. Nothing but the answer, so the Change sheet can
  /// ask too.
  NextWorkout? _suggested(RoutineStore routines, HistoryStore history, Set<String> withExercises) =>
      offeredNext(routines, history, withExercises);

  Future<void> _change(Routine current, Set<String> withExercises) async {
    final routines = context.read<RoutineStore>();
    final history = context.read<HistoryStore>();
    final store = context.read<SettingsController>().upNextPick;
    // The sheet marks what the plan or the rotation would do, so a stray
    // pick can be taken back without remembering it.
    final suggested = _suggested(routines, history, withExercises)?.routine;
    final program = routines.activeProgram;
    final chosen = await showGlassSheet<Routine>(
      context,
      builder: (_) => _ChangeSheet(
        routines: [
          for (final r in routines.routines)
            if (withExercises.contains(r.id)) r,
        ],
        current: current,
        lastDone: NextWorkout.lastDoneByRoutine(history.sessions),
        suggestedId: suggested?.id,
        suggestedNote: suggested == null
            ? null
            : program != null && suggested.programId == program.id
                ? tr('Next in {0}', [program.name])
                : tr('Next in order'),
      ),
    );
    if (chosen == null || !mounted) return;
    if (chosen.id == suggested?.id) {
      // Back to the plan: no pick left to keep.
      await store.clear();
    } else {
      await store.save(UpNextPick(
        routineId: chosen.id,
        afterSessionId: history.sessions.firstOrNull?.id,
        programId: program?.id,
      ));
    }
    if (mounted) setState(() {});
  }

  /// The compact plan card's ×: hidden for good on this phone, with Undo
  /// (owner, UX round 1: "there should be an undo for removing anything"),
  /// saying where the plans still are.
  Future<void> _hidePlanCard() async {
    final store = context.read<SettingsController>().planCard;
    final messenger = ScaffoldMessenger.of(context);
    await store.hide();
    if (mounted) setState(() {});
    showUndoSnack(
      messenger,
      tr('Hidden. Starter plans stay in Routines › Create.'),
      undo: () async {
        await store.show();
        if (mounted) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = context.select<SettingsController, String>((s) => s.displayName);
    final routines = context.watch<RoutineStore>();
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final beginner = context.select<TrainingProfile, bool>(
        (t) => t.effectiveLevel == ExperienceLevel.beginner);
    final now = DateTime.now();

    final firstName = name.split(' ').first;
    final withExercises = {
      for (final r in routines.routines)
        if (routines.itemsFor(r.id).isNotEmpty) r.id,
    };
    final next = _upNext(routines, history, withExercises);
    final recent = history.sessions.take(5).toList();
    final firstWeekday = context.select<SettingsController, int>((s) => s.weekStart);
    final weekStart = StatsService.startOfWeek(now, firstWeekday: firstWeekday);
    final thisWeek = history.sessions.where((s) => !s.date.isBefore(weekStart));
    // Bodyweight work counts the body weight of its day (logging.md §17).
    final rules = context.watchVolumeRules();
    final weekVolume = thisWeek.fold<double>(
        0, (v, s) => v + StatsService.totalVolume(history.setsFor(s.id), rules: rules, on: s.date));

    final noData = routines.routines.isEmpty &&
        history.sessions.isEmpty &&
        history.inProgress.isEmpty;
    // A Beginner without a plan is offered one, until they hide the card
    // (a fresh install's first card can't be: it is their way in).
    final offerPlan = beginner && routines.activeProgram == null;
    final planCardHidden = context.read<SettingsController>().planCard.hidden;

    // Freeform: a button for Intermediate and Advanced, a link for
    // Beginners, whose way in is a plan. One name for it (Trends' and the
    // first run's are the same).
    final Widget freeform = beginner
        ? Center(
            child: AdaptiveTextButton(
              label: tr(kStartFreeformLabel),
              onPressed: () => startWorkout(context),
            ),
          )
        : GlassButton(
            label: tr(kStartFreeformLabel),
            icon: Icons.bolt_rounded,
            expand: true,
            onPressed: () => startWorkout(context),
          );

    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        ScreenHeader(
          title: firstName.isEmpty ? tr('Hello') : tr('Hi, {0}', [firstName]),
          subtitle: DateFormat.MMMMEEEEd().format(now),
          // The cloud-off icon shows only after a day of failed backups. A
          // tablet's gear is the rail's alone: two on one screen read as two
          // different settings (one home per action, UX round 2).
          actions: [const SyncTroubleButton(), if (!context.useNavRail) const SettingsButton()],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A routine the builder lost to the app being closed (F69).
              const UnsavedRoutineCard(),
              // Pro in one line, not a card (owner, 18 Oct).
              const ProHomeRow(margin: EdgeInsets.only(bottom: AppSpacing.md)),
              const HomeNudges(),
              // A program a coach sent, until started or put off (Not now).
              const CoachProgramCard(home: true),
              // A check-in a coach asked for, until it is sent.
              const CoachCheckinCard(),
              // Once per install, right after onboarding (ProOffers).
              const ProWelcomeOffer(),
              if (noData) ...[
                if (beginner) ...[
                  const _StarterPlanCard(prominent: true),
                  const SizedBox(height: AppSpacing.sm),
                  Center(
                    child: AdaptiveTextButton(
                      label: tr(kCreateRoutineLabel),
                      onPressed: () => openRoutineBuilder(context),
                    ),
                  ),
                  freeform,
                  const NutritionHomeCard(top: AppSpacing.md),
                ] else ...[
                  EmptyState(
                    icon: Icons.fitness_center_rounded,
                    title: tr('Let\'s build your first routine'),
                    message:
                        tr('Group the exercises you do together, set your targets, and start logging in a tap.'),
                    actionLabel: tr(kCreateRoutineLabel),
                    onAction: () => openRoutineBuilder(context),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  freeform,
                  const SizedBox(height: AppSpacing.sm),
                  Center(
                    child: AdaptiveTextButton(
                      label: tr(kBrowseStarterPlansLabel),
                      onPressed: () => choosePlan(context),
                    ),
                  ),
                  const NutritionHomeCard(top: AppSpacing.md),
                ],
              ] else
                // Tablets: plan on the left, recent activity on the right.
                AdaptiveSplit(
                  breakpoint: 820,
                  startFlex: 5,
                  endFlex: 4,
                  start: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(
                        tr('Up next'),
                        // Every level (owner, 13 Oct): a Beginner's plan
                        // says what's next, but they can still swap a day.
                        trailing: next != null &&
                                !next.needsExercises &&
                                withExercises.length > 1
                            ? AdaptiveTextButton(
                                label: tr('Change'),
                                onPressed: () => _change(next.routine, withExercises),
                              )
                            : null,
                      ),
                      if (next != null)
                        _UpNextCard(next: next)
                      // Routines, but no program running: Up next is the
                      // running program's alone (offeredNext), so it asks
                      // for one; any day starts from the Routines tab.
                      else if (routines.routines.isNotEmpty && routines.activeProgram == null)
                        EmptyState(
                          icon: AppIcons.program,
                          title: tr('No program running'),
                          message: tr('Start one of your programs and Up next shows its next day. '
                              'Any day starts from Routines.'),
                          actionLabel: tr('Choose a program'),
                          onAction: () => MainShell.goTo(context, AppTab.routines),
                        )
                      else
                        EmptyState(
                          icon: Icons.list_alt_rounded,
                          title: tr('No routines yet'),
                          message: tr('Save your go-to workouts as routines to start them in one tap.'),
                          actionLabel: tr(kCreateRoutineLabel),
                          onAction: () => openRoutineBuilder(context),
                        ),
                      SizedBox(height: beginner ? AppSpacing.xs : AppSpacing.md),
                      freeform,
                      if (offerPlan && !planCardHidden) ...[
                        const SizedBox(height: AppSpacing.md),
                        _StarterPlanCard(prominent: false, onHide: _hidePlanCard),
                      ],
                      SectionLabel(
                        tr('This week'),
                        // The tiles stay read-only, as Trends' own are; the
                        // weekly chart is a link away, as Recent activity's
                        // whole list is. A Beginner's bar opens the goal.
                        trailing: beginner
                            ? null
                            : AdaptiveTextButton(
                                label: tr('See trends'),
                                onPressed: () => MainShell.openTrends(context, TrendsSection.overview),
                              ),
                      ),
                      if (beginner)
                        _WeeklyGoalBar(done: thisWeek.length)
                      else
                        Row(
                          children: [
                            Expanded(
                              child: StatTile(
                                label: tr('Workouts'),
                                value: '${thisWeek.length}',
                                icon: Icons.event_available_rounded,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: StatTile(
                                label: tr('{0} lifted', [unit.label]),
                                value: formatCompact(unit.fromKg(weekVolume)),
                                icon: Icons.stacked_bar_chart_rounded,
                              ),
                            ),
                          ],
                        ),
                      // The nutrition targets, once set (owner, 18 Oct).
                      const NutritionHomeCard(top: AppSpacing.md),
                    ],
                  ),
                  end: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(
                        tr('Recent activity'),
                        trailing: recent.isEmpty
                            ? null
                            : AdaptiveTextButton(
                                label: tr('See all'),
                                onPressed: () => MainShell.openProgress(context, ProgressSegment.history),
                              ),
                      ),
                      if (recent.isEmpty)
                        GlassPanel(
                          child: Text(
                            // Beside Up next on a tablet, not under it: no "above".
                            tr('No workouts logged yet. Finished workouts show up here.'),
                            style: context.secondaryText,
                          ),
                        )
                      else
                        for (final s in recent) SessionTile(session: s),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The routine to do next: for a program day, the program and which day it
/// is; its name; "5 exercises · about 45 min · Last done Tue"; what it
/// works and holds; and Start. A routine with no exercises offers to add
/// some instead. A tap anywhere else on the card opens the routine, as a
/// routine card's on the Routines tab does; only Start starts.
///
/// At large text (over 130%) the name stops growing at 130% and the
/// exercise list goes, so Start stays on screen at 200% (the facts line and
/// what it works stay).
class _UpNextCard extends StatelessWidget {
  const _UpNextCard({required this.next});
  final NextWorkout next;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final routine = next.routine;
    final store = context.watch<RoutineStore>();
    final items = store.itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final training = context.watch<TrainingProfile>();
    final exercises = items.map((i) => library.find(i.exerciseId)).nonNulls.toList();
    final groups = exercises.map((e) => e.muscleGroup).toSet();
    final estimate = WorkoutEstimate.labelFor(items, library: library, training: training);
    // Only the plan running says which day this is; an ended one's days
    // are routines like any other.
    final program = store.findProgram(routine.programId);
    final days = program == null || !program.isActive
        ? const <Routine>[]
        : store.routinesIn(program.id);
    final day = days.indexWhere((r) => r.id == routine.id);
    final facts = [
      plural(items.length, 'exercise'),
      ?estimate,
      lastDoneLabel(next.lastDone),
    ].join(' · ');
    final large = isLargeText(context);

    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      onTap: () => openRoutineBuilder(context, routine: routine),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (program != null && day >= 0 && days.isNotEmpty) ...[
            Text(
              tr('{0} · routine {1} of {2}', [program.name, day + 1, days.length]),
              style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          // 5/3/1's first week after a cycle, before the maxes go up (F253).
          CycleDoneHint(routine: routine),
          // Held at 130%, as the summary's score is held: at 200% it was two
          // 80 pt lines that pushed Start below the fold. Still two lines,
          // for long names and Arabic ones.
          Text(routine.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
              style: AppType.title(40, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          Text(facts, style: context.secondaryText),
          if (groups.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [for (final g in groups) MuscleTag(g)],
            ),
          ],
          // A secondary line, dropped at large text as the banner's hint and
          // the header's totals are; the routine itself is a tap away.
          if (exercises.isNotEmpty && !large) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              exercises.map((e) => e.displayName).join(listComma),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.secondaryText.copyWith(fontSize: 13),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          if (next.needsExercises)
            GlassButton(
              label: tr('Add exercises to start'),
              icon: Icons.add_rounded,
              expand: true,
              onPressed: () => openRoutineBuilder(context, routine: routine),
            )
          else
            PrimaryButton(
              label: tr('Start workout'),
              icon: Icons.play_arrow_rounded,
              onPressed: () => startWorkout(context, routine: routine),
            ),
        ],
      ),
    );
  }
}

/// A Beginner's this week: "1 of 3 workouts" and a bar. The goal is their
/// weekly goal ([GoalStore.weekly], which Training settings' days slider
/// moves while it equals the days), or the days a week they answered when
/// they have none. A tap opens Trends › Goals, where the goal is changed
/// (ux.md's This week).
class _WeeklyGoalBar extends StatelessWidget {
  const _WeeklyGoalBar({required this.done});

  /// Workouts finished this week.
  final int done;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final weekly = context.watch<GoalStore>().weekly;
    final days = context.select<TrainingProfile, int>((t) => t.daysPerWeek);
    final target = weekly == null ? days : weekly.targetValue.round().clamp(1, 14);
    final label = tr('{0} of {1}', [done, plural(target, 'workout')]);
    final met = done >= target;
    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      onTap: () => MainShell.openTrends(context, TrendsSection.goals),
      child: Semantics(
        // Whole sentences, so Arabic has no English fragment in it.
        label: met ? tr('This week: {0}, goal met', [label]) : tr('This week: {0}', [label]),
        hint: tr('Opens your goals'),
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(met ? Icons.check_circle_rounded : Icons.event_available_rounded,
                    size: 20, color: met ? p.success : p.textSecondary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(label,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (done / target).clamp(0.0, 1.0),
                minHeight: 8,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A starter plan for a Beginner who runs none (roadmap §4.9): the picker,
/// recommended plans first, then the plan and Start. [prominent] is a
/// fresh install's first card; otherwise a compact one under Up next, which
/// a lifter on their own routines can hide with its × ([onHide]).
class _StarterPlanCard extends StatelessWidget {
  const _StarterPlanCard({required this.prominent, this.onHide});

  final bool prominent;
  final VoidCallback? onHide;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Through tr() here, as literals, so the catalog test sees them.
    final title = tr('Start with a plan');
    final message = tr(
        'Ready-made workouts for your first months, with the weights to start at. Up next follows the plan.');
    if (prominent) {
      return GlassPanel(
        padding: const EdgeInsets.all(AppSpacing.cardInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: AppType.title(28, color: p.textPrimary)),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(message, style: context.secondaryText),
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              label: tr(kBrowseStarterPlansLabel),
              icon: AppIcons.starterPlan,
              onPressed: () => choosePlan(context),
            ),
          ],
        ),
      );
    }
    // As the level card's: the × at the end, its text kept off that edge.
    return GlassPanel(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.xs, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ExcludeSemantics(child: Icon(AppIcons.starterPlan, color: p.accentText)),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              IconButton(
                tooltip: tr('Hide'),
                icon: Icon(Icons.close_rounded, color: p.textSecondary),
                onPressed: onHide,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
            child: Text(message, style: context.secondaryText),
          ),
          const SizedBox(height: AppSpacing.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: GlassButton(
              label: tr(kBrowseStarterPlansLabel),
              icon: AppIcons.starterPlan,
              onPressed: () => choosePlan(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Change": pick another routine for Up next. Picking doesn't start it,
/// so a stray tap never opens a workout. The routine Up next would be with
/// no pick says so ("Next in Starter Full Body", or "Next in order" for the
/// lifter's own rotation); picking it again drops the pick.
class _ChangeSheet extends StatelessWidget {
  const _ChangeSheet({
    required this.routines,
    required this.current,
    required this.lastDone,
    this.suggestedId,
    this.suggestedNote,
  });

  final List<Routine> routines;
  final Routine current;
  final Map<String, DateTime> lastDone;

  /// The routine Up next would be with no pick, and what its row says.
  final String? suggestedId;
  final String? suggestedNote;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Up next'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: AppSpacing.xs),
        Text(tr('Choose the routine to start from Home.'), style: context.secondaryText),
        const SizedBox(height: AppSpacing.sm),
        Flexible(
          // Rows paint their ink on this, above the sheet's glass.
          child: Material(
            type: MaterialType.transparency,
            child: RadioGroup<String>(
              groupValue: current.id,
              onChanged: (id) => Navigator.of(context).pop(store.find(id)),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in routines)
                    RadioListTile<String>.adaptive(
                      value: r.id,
                      contentPadding: EdgeInsets.zero,
                      title: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        if (r.id == suggestedId) ?suggestedNote,
                        lastDoneLabel(lastDone[r.id]),
                        plural(store.itemsFor(r.id).length, 'exercise'),
                      ].join(' · ')),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
