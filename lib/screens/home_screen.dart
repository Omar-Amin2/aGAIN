import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/experience_level.dart';
import '../models/routine.dart';
import '../services/next_workout.dart';
import '../services/stats_service.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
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
import '../widgets/buttons.dart';
import '../widgets/coach_checkin_card.dart';
import '../widgets/coach_program_card.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/home/home_muscles.dart';
import '../widgets/home/home_week.dart';
import '../widgets/home/start_workout_sheet.dart';
import '../widgets/home_nudges.dart';
import '../widgets/pro_offer_cards.dart';
import '../widgets/settings_button.dart';
import '../widgets/pro_status.dart';
import '../widgets/program_sheets.dart';
import '../widgets/volume_context.dart';
import '../widgets/sync_widgets.dart';
import '../widgets/undo_snack.dart';
import 'main_shell.dart';
import 'nutrition_screen.dart' show NutritionHomeCard;
import 'routine_builder_screen.dart';
import 'trends_screen.dart' show TrendsSection;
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
  /// Home's Start workout, which opens [showStartWorkoutSheet].
  static const startKey = ValueKey('home-start-workout');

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
          for (final r in routines.ownRoutines)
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
      await store.save(
        UpNextPick(routineId: chosen.id, afterSessionId: history.sessions.firstOrNull?.id, programId: program?.id),
      );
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

  /// The day the card under the week shows; today until another is
  /// picked.
  DateTime? _picked;

  @override
  Widget build(BuildContext context) {
    final name = context.select<SettingsController, String>((s) => s.displayName);
    final routines = context.watch<RoutineStore>();
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final beginner = context.select<TrainingProfile, bool>((t) => t.effectiveLevel == ExperienceLevel.beginner);
    final daysPerWeek = context.select<TrainingProfile, int>((t) => t.daysPerWeek);
    final weekly = context.watch<GoalStore>().weekly;
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);

    final firstName = name.split(' ').first;
    final withExercises = {
      for (final r in routines.routines)
        if (routines.itemsFor(r.id).isNotEmpty) r.id,
    };
    final next = _upNext(routines, history, withExercises);
    final firstWeekday = context.select<SettingsController, int>((s) => s.weekStart);
    final weekStart = StatsService.startOfWeek(now, firstWeekday: firstWeekday);
    final days = [for (var i = 0; i < 7; i++) DateTime(weekStart.year, weekStart.month, weekStart.day + i)];
    final thisWeek = history.sessions.where((s) => !s.date.isBefore(weekStart)).toList();
    final trained = {for (final s in thisWeek) DateUtils.dateOnly(s.date)};
    // A day picked last week (the app left open overnight) goes back to today.
    final picked = _picked;
    final selected = picked != null && days.contains(picked) && !picked.isAfter(today) ? picked : today;
    final onDay = history.sessions.where((s) => DateUtils.isSameDay(s.date, selected)).toList();
    // Bodyweight work counts the body weight of its day (logging.md §17).
    final rules = context.watchVolumeRules();
    final weekVolume = thisWeek.fold<double>(
      0,
      (v, s) => v + StatsService.totalVolume(history.setsFor(s.id), rules: rules, on: s.date),
    );
    final streak = weekStreak(history.sessions.map((s) => s.date), now: now, firstWeekday: firstWeekday);
    // The weekly goal, or a Beginner's days a week until they set one.
    final goal = weekly != null
        ? weekly.targetValue.round().clamp(1, 14)
        : beginner
        ? daysPerWeek
        : null;

    final noData = routines.routines.isEmpty && history.sessions.isEmpty && history.inProgress.isEmpty;
    // A Beginner without a plan is offered one, until they hide the card
    // (a fresh install's first card can't be: it is their way in).
    final offerPlan = beginner && routines.activeProgram == null;
    final planCardHidden = context.read<SettingsController>().planCard.hidden;

    // Cards that come and go (a nudge, a coach's program or check-in, Pro):
    // under the stats (workout-ui), so the week, today and Start are
    // always where the eye lands first.
    const extras = [
      // A routine the builder lost to the app being closed (F69).
      UnsavedRoutineCard(),
      // A program a coach sent, until started or put off (Not now).
      CoachProgramCard(home: true),
      // A check-in a coach asked for, until it is sent.
      CoachCheckinCard(),
      HomeNudges(),
      // Once per install, right after onboarding (ProOffers).
      ProWelcomeOffer(),
      // Pro in one line, not a card (owner, 18 Oct).
      ProHomeRow(margin: EdgeInsets.only(top: AppSpacing.sm)),
    ];

    // Home (workout-ui): the week as bubbles, the picked day's card, one
    // Start that asks how, then three numbers. Big type, few words.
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
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Wider than the cards, so each day keeps a 48 dp target on
                // a 360 dp phone.
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, 0),
                  child: HomeWeekStrip(
                    days: days,
                    today: today,
                    selected: selected,
                    trained: trained,
                    onSelect: (d) => setState(() => _picked = d),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: AppSpacing.md),
                      if (noData && beginner)
                        const _StarterPlanCard(prominent: true)
                      // Routines, but no program running: Up next is the
                      // running program's alone (offeredNext), so today asks
                      // for one; any day starts from the Programs tab.
                      else if (selected == today &&
                          onDay.isEmpty &&
                          next == null &&
                          routines.routines.isNotEmpty &&
                          routines.activeProgram == null)
                        EmptyState(
                          icon: AppIcons.program,
                          title: tr('No program running'),
                          message: tr('Start one of your programs and Up next shows its next day. '
                              'Any day starts from Programs.'),
                          actionLabel: tr('Choose a program'),
                          onAction: () => MainShell.goTo(context, AppTab.routines),
                        )
                      else
                        HomeDayCard(
                          day: selected,
                          today: today,
                          sessions: onDay,
                          next: next,
                          // Every level (owner, 13 Oct): a Beginner's plan says
                          // what's next, but they can still swap a day.
                          onChange: next != null && !next.needsExercises && withExercises.length > 1
                              ? () => _change(next.routine, withExercises)
                              : null,
                        ),
                      const SizedBox(height: AppSpacing.md),
                      // The page's one solid button: every way into a workout
                      // is behind it (showStartWorkoutSheet).
                      PrimaryButton(
                        key: HomeScreen.startKey,
                        label: tr('Start workout'),
                        icon: Icons.play_arrow_rounded,
                        height: 60,
                        onPressed: () => showStartWorkoutSheet(context, next: next),
                      ),
                      if (!noData) ...[
                        const SizedBox(height: AppSpacing.lg),
                        HomeStats(
                          streak: streak,
                          workouts: thisWeek.length,
                          goal: goal,
                          volume: weekVolume,
                          unit: unit,
                          onOpen: () => MainShell.openTrends(
                            context,
                            goal != null ? TrendsSection.goals : TrendsSection.overview,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        HomeMuscles(
                          weekStart: weekStart,
                          now: now,
                          onOpen: () => MainShell.openTrends(context, TrendsSection.overview),
                        ),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      const _Extras(children: extras),
                      if (offerPlan && !planCardHidden && !noData) ...[
                        const SizedBox(height: AppSpacing.md),
                        _StarterPlanCard(prominent: false, onHide: _hidePlanCard),
                      ],
                      // The nutrition targets, once set (owner, 18 Oct).
                      const NutritionHomeCard(top: AppSpacing.md),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Home's cards that come and go, under Up next, each a [AppSpacing.md]
/// apart; nothing at all when none shows (each is empty then).
class _Extras extends StatelessWidget {
  const _Extras({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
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
      'Ready-made workouts for your first months, with the weights to start at. Up next follows the plan.',
    );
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
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.cardInset, AppSpacing.sm, AppSpacing.xs, AppSpacing.md),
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
                      subtitle: Text(
                        [
                          if (r.id == suggestedId) ?suggestedNote,
                          lastDoneLabel(lastDone[r.id]),
                          plural(store.itemsFor(r.id).length, 'exercise'),
                        ].join(' · '),
                      ),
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
