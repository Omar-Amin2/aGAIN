import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/onboarding_questions.dart';
import '../../data/starter_programs.dart';
import '../../models/exercise.dart';
import '../../models/experience_level.dart';
import '../../models/goal.dart';
import '../../models/routine.dart';
import '../../services/demo_service.dart';
import '../../services/next_workout.dart';
import '../../services/program_installer.dart';
import '../../services/rest_permission_flow.dart';
import '../../services/training_max_raise.dart';
import '../../state/goal_store.dart';
import '../../state/history_store.dart';
import '../../state/library_store.dart';
import '../../state/nutrition_profile.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/unit_default.dart';
import '../../utils/units.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/program_sheets.dart' show askTrainingMaxes, kBrowseStarterPlansLabel;
import '../backup_screen.dart' show kRestorePrompt, openRestoreChoice;
import '../import/workout_import_screen.dart' show kImportLabel, openWorkoutImport;
import '../nutrition_screen.dart' show openNutrition;
import '../program_picker_screen.dart';
import '../routine_builder_screen.dart';
import '../workout_launcher.dart';
import 'onboarding_frame.dart';
import '../../l10n/l10n.dart';

/// Onboarding's last page (`'/onboarding/plan'`, arguments `{'answers':
/// Map}`): the plan the answers recommend, the units, the rest alert switch, and
/// how to start (roadmap §4.5).
///
/// - Beginners and Intermediates see their program's card and two equal
///   choices: start its first workout now, or start at the gym later.
///   "Other plans" opens the program picker; "Change answers" goes back to
///   a fresh question 1.
/// - Experienced lifters run their own plan: an empty workout, their own
///   routine, or a program they pick.
/// - A lifter who brought routines of their own (the Strong / Hevy import,
///   from Welcome or this page), at any level, sees those first, with the
///   same two choices for the one Up next would start; the plan the
///   answers recommend waits behind "Browse starter plans".
///
/// Start installs the program (in one transaction: if it fails nothing
/// changes, and a snackbar says so), adds a weekly goal of the days
/// answered unless there is one (not for Advanced), asks for rest alerts if
/// the switch is on, finishes onboarding at the answered level, goes back
/// to the tabs and opens the workout. "I'll start at the gym", which ends
/// on Home, first offers the nutrition targets once, as an optional last
/// step (Skip goes on). Nothing stands between a Start and its workout
/// (roadmap §4.5's tap budget): the start-now and own-way paths leave the
/// targets to Home's card after the first workout (`Nudge.nutrition`). An
/// experienced lifter's own way (an empty workout, their routine) leaves
/// the ask to the first workout. Nothing here mentions a price.
///
/// Switching (P7): an experienced lifter's page also offers the Strong /
/// Hevy import, which brings their history before they go on here, and
/// both pages "Restore from a backup", which finishes onboarding as the
/// backup's lifter and goes back to the tabs.
class PlanPreviewPage extends StatefulWidget {
  const PlanPreviewPage({super.key});

  @override
  State<PlanPreviewPage> createState() => _PlanPreviewPageState();
}

class _PlanPreviewPageState extends State<PlanPreviewPage> {
  /// The window height from which the two Start buttons are pinned under
  /// the page: every phone (they are portrait only); a split screen or a
  /// foldable's cover screen keeps them in the scroll, never one of them.
  static const _pinFrom = 560.0;

  bool _read = false;
  late ExperienceLevel _level;

  /// Whether the days and equipment were asked (not for Advanced).
  late bool _asked;
  late int _days;
  late EquipmentAccess _equipment;

  /// The plan shown; null is an Advanced lifter's own log.
  ProgramTemplate? _program;
  late WeightUnit _unit;
  bool _unitPicked = false;
  late bool _alerts;
  bool _busy = false;

  /// The how-to pictures still downloading for [_program]; null when none
  /// are (they ship with the app, or are already on the phone).
  Future<void>? _downloading;
  int _downloadFrames = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_read) return;
    _read = true;
    final args = ModalRoute.of(context)!.settings.arguments as Map? ?? const {};
    final answers = (args['answers'] as Map?) ?? const {};
    final training = context.read<TrainingProfile>();
    final settings = context.read<SettingsController>();
    _level =
        ExperienceLevel.fromName(answers[OnboardingKeys.level]) ?? ExperienceLevel.intermediate;
    _asked = _level != ExperienceLevel.advanced;
    final days = answers[OnboardingKeys.days];
    _days = days is int
        ? days.clamp(TrainingProfile.minDaysPerWeek, TrainingProfile.maxDaysPerWeek)
        : training.daysPerWeek;
    _equipment = EquipmentAccess.fromName(answers[OnboardingKeys.equipment]) ?? training.equipment;
    _program = _asked ? StarterPrograms.recommend(_level, _days, _equipment).first : null;
    // Their own routines come first: a starter plan would take Up next.
    if (_ownRoutines(context.read<RoutineStore>()).isNotEmpty) _program = null;
    _alerts = settings.restAlerts;
    _unit = settings.unit;
    if (!settings.unitChosen) {
      // kg until the phone's locale and time zone are read.
      _unit = WeightUnit.kg;
      UnitDefault.device(locale: View.of(context).platformDispatcher.locale).then((unit) {
        if (mounted && !_unitPicked) setState(() => _unit = unit);
      });
    }
    _fetchPictures();
  }

  /// Starts downloading [_program]'s how-to pictures that aren't on the
  /// phone, and shows a line while they are.
  void _fetchPictures() {
    final program = _program;
    if (program == null) return;
    final demos = context.read<DemoService>();
    final exercises = _exercisesOf(program);
    final missing = demos.missingFrames(exercises);
    if (missing.isEmpty) {
      _downloading = null;
      return;
    }
    _downloadFrames = missing.length;
    late final Future<void> download;
    download = demos
        .prefetch(exercises)
        .catchError((Object e) {
          debugPrint('How-to pictures: $e');
        })
        .whenComplete(() {
          if (mounted && identical(_downloading, download)) setState(() => _downloading = null);
        });
    _downloading = download;
  }

  /// The lifter's own routines that can start (in no program, or filed in
  /// one that never ran: [RoutineStore.ownProgramIds]; with exercises), in
  /// their order.
  static List<Routine> _ownRoutines(RoutineStore store) {
    final own = store.ownProgramIds;
    return [
      for (final r in store.routines)
        if ((r.programId == null || own.contains(r.programId)) && store.itemsFor(r.id).isNotEmpty) r,
    ];
  }

  List<Exercise> _exercisesOf(ProgramTemplate program) {
    final library = context.read<LibraryStore>();
    return [for (final id in program.exerciseIds) ?library.find(id)];
  }

  List<PlannedDay> _plan(ProgramTemplate program) => ProgramInstaller.plan(
    program,
    unit: _unit,
    findExercise: context.read<LibraryStore>().find,
    takenNames: context.read<RoutineStore>().routines.map((r) => r.name),
  );

  ProgramInstaller _installer() {
    final library = context.read<LibraryStore>();
    return ProgramInstaller(
      routines: context.read<RoutineStore>(),
      findExercise: library.find,
      prefetch: context.read<DemoService>().prefetch,
    );
  }

  Future<void> _pickProgram() async {
    final picked =
        await pickProgram(context, level: _level, days: _days, equipment: _equipment, onboarding: true);
    if (picked == null || !mounted) return;
    setState(() => _program = picked);
    _fetchPictures();
  }

  /// The answers worth keeping: the unit, and the days and equipment when
  /// they were asked.
  Future<void> _saveAnswers() async {
    final settings = context.read<SettingsController>();
    final training = context.read<TrainingProfile>();
    await settings.setUnit(_unit);
    if (_asked) {
      await training.setDaysPerWeek(_days);
      await training.setEquipment(_equipment);
    }
  }

  /// "Alert when rest ends": on keeps rest alerts on and, with [ask],
  /// asks for notifications now (once per install, [RestPermissionFlow]);
  /// off turns rest alerts off. Without [ask] the first workout asks, on
  /// P4's `RestPermissionCard` before its first set. Asked here, that card
  /// stays away, or offers only its "Exact timing" step where that applies.
  Future<void> _settleAlerts({required bool ask}) async {
    final settings = context.read<SettingsController>();
    final permissions = context.read<RestPermissionFlow>();
    try {
      if (!_alerts) {
        await settings.setRestAlerts(false);
        return;
      }
      if (!settings.restAlerts) await settings.setRestAlerts(true);
      if (ask) await permissions.run();
    } catch (e) {
      // The plan still starts; alerts just may not show.
      debugPrint('Rest alerts: $e');
    }
  }

  /// A weekly goal of the days answered, unless the lifter has one.
  Future<void> _addWeeklyGoal() async {
    final goals = context.read<GoalStore>();
    if (goals.goals.any((g) => g.type == GoalType.weeklySessionCount)) return;
    try {
      await goals.add(type: GoalType.weeklySessionCount, targetValue: _days.toDouble());
    } catch (e) {
      debugPrint('Weekly goal: $e');
    }
  }

  /// Installs [program] and finishes onboarding; with [now], opens its
  /// first workout. A plan from training maxes (5/3/1) asks for them first,
  /// as from Home, in the unit shown; backing out starts nothing.
  Future<void> _startProgram(ProgramTemplate program, {required bool now}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    // The tabs' navigator, which outlives this page.
    final navContext = nav.context;
    final messenger = ScaffoldMessenger.of(context);
    final training = context.read<TrainingProfile>();
    final maxes = await askTrainingMaxes(context, program, _unit);
    if (!mounted) return;
    if (maxes == null) {
      setState(() => _busy = false);
      return;
    }
    final InstalledProgram installed;
    try {
      installed = await _installer().install(program, _unit, trainingMaxes: maxes);
    } catch (e) {
      debugPrint('Plan not set up: $e');
      if (mounted) setState(() => _busy = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t set up your plan. Try again.'))));
      return;
    }
    if (!mounted) return;
    await _saveAnswers();
    if (!mounted) return;
    if (_level != ExperienceLevel.advanced) await _addWeeklyGoal();
    if (!mounted) return;
    // Asked here, so the prompt is answered before the plan's first rest.
    await _settleAlerts(ask: true);
    // Only on the way to Home: nothing stands between "Start" and the
    // workout (roadmap §4.5).
    if (!now) await _offerNutrition();
    await training.completeOnboarding(level: _level, planChosen: true);
    nav.popUntil((r) => r.isFirst);
    if (now && navContext.mounted) unawaited(startWorkout(navContext, routine: installed.first));
  }

  /// Without a program (an Advanced lifter's own log, or the lifter's own
  /// routines): finishes onboarding, with the weekly goal of the days
  /// answered (Q2 says so; not for Advanced, and not with [goal] off), then
  /// [then] on the tabs. The OS prompt waits for the first workout, so
  /// nothing stands between "Start freeform workout" and the workout
  /// (roadmap §4.5: 3 taps); there is no plan whose first rest it has to
  /// come before.
  Future<void> _ownWay(void Function(BuildContext navContext) then, {bool goal = true}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    final navContext = nav.context;
    final training = context.read<TrainingProfile>();
    await _saveAnswers();
    if (!mounted) return;
    if (goal && _asked) await _addWeeklyGoal();
    if (!mounted) return;
    await _settleAlerts(ask: false);
    // Skip ([goal] off) chose nothing.
    await training.completeOnboarding(level: _level, planChosen: goal);
    nav.popUntil((r) => r.isFirst);
    if (navContext.mounted) then(navContext);
  }

  /// Skip, here: no program, goal or prompt, but what the page shows is
  /// kept, as on the questions: the level, the days and equipment, the
  /// unit and the alert switch. Nothing follows it on the tabs.
  Future<void> _skip() => _ownWay((_) {}, goal: false);

  /// The last, optional step (owner, 13 Oct): daily calorie and macro
  /// targets, offered once. Skip, Back and Continue all go on. Only on
  /// "I'll start at the gym": a path that opens a workout or the builder
  /// leaves [NutritionProfile.offered] unset, for Home's card.
  Future<void> _offerNutrition() async {
    if (!mounted) return;
    final nutrition = context.read<NutritionProfile>();
    if (nutrition.offered || nutrition.isSetUp) return;
    await openNutrition(context, onboarding: true);
  }

  /// "Restore from a backup", from a file or the account
  /// (`openRestoreChoice`): a restore finishes onboarding (the backup's
  /// lifter is past it), so the questions and this page go too, before a
  /// restore that couldn't finish says so (`openBackupScreen`). The same
  /// after a backup chosen on the import by mistake (`openWorkoutImport`),
  /// and back from an account that brought workouts down.
  Future<void> _restore() => openRestoreChoice(context, onRestored: _onRestored());

  void Function(NavigatorState nav) _onRestored() {
    final training = context.read<TrainingProfile>();
    return (nav) {
      if (training.isOnboarded) nav.popUntil((r) => r.isFirst);
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final program = _program;
    final days = program == null ? const <PlannedDay>[] : _plan(program);
    // Watched: an Import from this page brings them while it is open.
    final own = _ownRoutines(context.watch<RoutineStore>());
    final sessions = context.watch<HistoryStore>().sessions;
    // The one Home's Up next would start (after an import, the day after
    // the last one done), not merely the first.
    final next = own.isEmpty
        ? null
        : NextWorkout.resolve(
            routines: own,
            withExercises: {for (final r in own) r.id},
            sessions: sessions,
            now: DateTime.now(),
          )?.routine;
    // The two ways to start, on the first screenful (Q2's Continue is
    // pinned the same way), not under the card, the units and the switch.
    final pin = (program != null || next != null) && MediaQuery.sizeOf(context).height >= _pinFrom;
    return OnboardingFrame(
      step: kOnboardingSteps - 1,
      // Not mid-install: a program would be left on a lifter who skipped.
      onSkip: _skip,
      skipEnabled: !_busy,
      bottom: pin
          ? Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.gutter,
                AppSpacing.sm,
                AppSpacing.gutter,
                AppSpacing.lg,
              ),
              child: program != null
                  ? _programPair(program, days, gap: AppSpacing.sm)
                  : _routinePair(next!, gap: AppSpacing.sm),
            )
          : null,
      children: [
        Semantics(
          header: true,
          child: Text(
            program != null
                ? tr('Your plan is ready')
                : next != null
                ? tr('Your routines')
                : tr('Your log, your way'),
            style: AppType.title(28, color: p.textPrimary),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          program != null
              ? _summary(program, days)
              : next != null
              ? tr('Up next follows your own routines. Start the next one now, or at the gym.')
              : tr('You run your own program. Log a workout now, build your routine, or pick one of ours to follow.'),
          style: context.secondaryText,
        ),
        const SizedBox(height: AppSpacing.sm),
        if (program == null && next != null) ...[
          _RoutinesPanel(routines: own),
          const SizedBox(height: AppSpacing.md),
        ],
        if (program != null)
          _ProgramCard(program: program, days: days, unit: _unit),
        const SizedBox(height: AppSpacing.sm),
        // The units and the alert switch, one compact row each (owner, 21
        // Oct: a short plan page).
        Row(
          children: [
            Expanded(child: Text(tr('Weight units'), style: const TextStyle(fontWeight: FontWeight.w600))),
            SizedBox(
              width: 150,
              child: GlassSegmented<WeightUnit>(
                values: WeightUnit.values,
                selected: _unit,
                labelOf: (u) => u.label,
                onChanged: (u) => setState(() {
                  _unit = u;
                  _unitPicked = true;
                }),
              ),
            ),
          ],
        ),
        MergeSemantics(
          child: InkWell(
            onTap: () => setState(() => _alerts = !_alerts),
            child: Row(
              children: [
                Expanded(child: Text(tr(kRestAlertsTitle), style: const TextStyle(fontWeight: FontWeight.w600))),
                Switch.adaptive(value: _alerts, onChanged: (on) => setState(() => _alerts = on)),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (program != null)
          ..._programActions(program, days, ownRoutines: own.isNotEmpty, pinned: pin)
        else if (next != null)
          ..._routineActions(next, pinned: pin)
        else
          ..._ownActions(),
      ],
    );
  }

  /// Start now and start at the gym, [gap] apart, pinned or in the scroll:
  /// one builder, so the two copies can't drift apart. Equal weight:
  /// starting now and starting later are both a fine first step.
  Widget _startPair({
    required String start,
    required VoidCallback? onStart,
    required VoidCallback? onLater,
    required double gap,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // One main button (owner, 21 Oct): starting now is the next step,
      // and Home is the plain way to leave it for later.
      PrimaryButton(label: start, icon: Icons.play_arrow_rounded, onPressed: onStart),
      SizedBox(height: gap),
      GlassButton(label: tr(kGoHomeLabel), expand: true, height: 54, onPressed: onLater),
      if (_downloading != null) ...[
        SizedBox(height: gap),
        _DownloadingLine(frames: _downloadFrames),
      ],
    ],
  );

  /// The plan in one line: its name, the days a week answered and about how
  /// long a workout takes.
  String _summary(ProgramTemplate program, List<PlannedDay> days) {
    final first = days.isEmpty ? null : days.first;
    final minutes = first == null ? 0 : (first.estimate.inSeconds / 300).round() * 5;
    return [
      tr(program.name),
      if (_asked) tr('{0} days a week', [_days]) else plural(days.length, 'routine'),
      if (minutes > 0) tr('about {0} min', [minutes]),
    ].join(' · ');
  }

  Widget _programPair(ProgramTemplate program, List<PlannedDay> days, {required double gap}) {
    final first = days.isEmpty ? null : tr(days.first.name);
    return _startPair(
      start: first == null ? tr('Start') : tr('Start {0} now', [first]),
      onStart: first == null || _busy ? null : () => _startProgram(program, now: true),
      onLater: first == null || _busy ? null : () => _startProgram(program, now: false),
      gap: gap,
    );
  }

  /// [next] of the lifter's own routines now or at the gym (no program, so
  /// Up next stays theirs).
  Widget _routinePair(Routine next, {required double gap}) => _startPair(
    start: tr('Start {0} now', [next.name]),
    onStart: _busy ? null : () => _ownWay((nav) => unawaited(startWorkout(nav, routine: next))),
    onLater: _busy ? null : () => _ownWay((_) {}),
    gap: gap,
  );

  /// The plan's links, under its Start pair unless that is [pinned].
  List<Widget> _programActions(
    ProgramTemplate program,
    List<PlannedDay> days, {
    required bool ownRoutines,
    required bool pinned,
  }) {
    return [
      if (!pinned) ...[_programPair(program, days, gap: AppSpacing.md), const SizedBox(height: AppSpacing.md)],
      Wrap(
        alignment: WrapAlignment.center,
        spacing: AppSpacing.lg,
        children: [
          AdaptiveTextButton(label: tr('Other plans'), onPressed: _busy ? null : _pickProgram),
          if (ownRoutines)
            AdaptiveTextButton(
              label: tr('Back to my routines'),
              onPressed: _busy ? null : () => setState(() => _program = null),
            ),
          AdaptiveTextButton(
            label: _asked || ownRoutines ? tr('Change answers') : tr('Back to my own log'),
            onPressed: _busy
                ? null
                : _asked || ownRoutines
                ? () => restartOnboarding(context)
                : () => setState(() => _program = null),
          ),
          // Restore lives on Welcome's "I already have an account" (owner,
          // 21 Oct), so a plan's page stays one screen. A plan shown
          // after an import keeps it, as the own-routines page does.
          if (ownRoutines) AdaptiveTextButton(label: tr(kRestorePrompt), onPressed: _busy ? null : _restore),
        ],
      ),
    ];
  }

  /// The lifter's own routines: their Start pair (unless [pinned]), and
  /// the rest behind links.
  List<Widget> _routineActions(Routine next, {required bool pinned}) => [
    if (!pinned) ...[_routinePair(next, gap: AppSpacing.md), const SizedBox(height: AppSpacing.md)],
    Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpacing.lg,
      children: [
        AdaptiveTextButton(label: tr(kBrowseStarterPlansLabel), onPressed: _busy ? null : _pickProgram),
        if (!_asked)
          AdaptiveTextButton(
            label: tr(kStartFreeformLabel),
            onPressed: _busy ? null : () => _ownWay((nav) => unawaited(startWorkout(nav))),
          ),
        AdaptiveTextButton(
          label: tr('Change answers'),
          onPressed: _busy ? null : () => restartOnboarding(context),
        ),
        AdaptiveTextButton(label: tr(kRestorePrompt), onPressed: _busy ? null : _restore),
      ],
    ),
  ];

  List<Widget> _ownActions() => [
    PrimaryButton(
      label: tr(kStartFreeformLabel),
      icon: Icons.play_arrow_rounded,
      onPressed: _busy ? null : () => _ownWay((nav) => unawaited(startWorkout(nav))),
    ),
    const SizedBox(height: AppSpacing.md),
    GlassButton(
      label: tr(kCreateRoutineLabel),
      icon: Icons.edit_note_rounded,
      expand: true,
      onPressed: _busy ? null : () => _ownWay((nav) => unawaited(openRoutineBuilder(nav))),
    ),
    const SizedBox(height: AppSpacing.md),
    GlassButton(
      label: tr(kBrowseStarterPlansLabel),
      icon: Icons.view_list_rounded,
      expand: true,
      onPressed: _busy ? null : _pickProgram,
    ),
    const SizedBox(height: AppSpacing.md),
    // Coming from another app: their history first, then on from here.
    GlassButton(
      label: tr(kImportLabel),
      icon: Icons.upload_file_rounded,
      expand: true,
      onPressed: _busy ? null : () => openWorkoutImport(context, onRestored: _onRestored()),
    ),
    const SizedBox(height: AppSpacing.md),
    Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpacing.lg,
      children: [
        AdaptiveTextButton(
          label: tr('Change answers'),
          onPressed: _busy ? null : () => restartOnboarding(context),
        ),
        AdaptiveTextButton(label: tr(kRestorePrompt), onPressed: _busy ? null : _restore),
      ],
    ),
  ];
}

/// The lifter's own routines, by name: three, then how many more. Their
/// names are theirs, so not translated.
class _RoutinesPanel extends StatelessWidget {
  const _RoutinesPanel({required this.routines});

  final List<Routine> routines;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final more = routines.length - 3;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in routines.take(3))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  ExcludeSemantics(child: Icon(Icons.fitness_center_rounded, size: 18, color: p.accentText)),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                ],
              ),
            ),
          if (more > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(tr('+{0} more', [more]), style: context.secondaryText),
            ),
        ],
      ),
    );
  }
}

/// The plan's days, each opening to its exercises, the weights line and
/// how it progresses (owner, 21 Oct: short, with no weight on every row).
class _ProgramCard extends StatefulWidget {
  const _ProgramCard({required this.program, required this.days, required this.unit});

  final ProgramTemplate program;
  final List<PlannedDay> days;
  final WeightUnit unit;

  @override
  State<_ProgramCard> createState() => _ProgramCardState();
}

class _ProgramCardState extends State<_ProgramCard> {
  int? _open;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final program = widget.program;
    if (widget.days.isEmpty) {
      return Text(tr('This plan\'s exercises aren\'t in your library.'), style: TextStyle(color: p.dangerText));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassPanel(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Column(
            children: [
              for (final (i, day) in widget.days.indexed) ...[
                if (i > 0) Divider(height: 1, color: p.glassBorder),
                _DayRow(
                  day: day,
                  unit: widget.unit,
                  open: _open == i,
                  onTap: () => setState(() => _open = _open == i ? null : i),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpacing.xs,
          children: [
            Text(
              program.trainingMaxLifts.isNotEmpty
                  ? tr('It asks your best lifts before the first workout.')
                  : widget.days.any((d) => d.items.any((i) => i.weightKg > 0))
                  ? tr('Start weights are set for you. Change them on the first set.')
                  : tr('You\'ll pick your weights on the first set.'),
              style: context.secondaryText,
            ),
            AdaptiveTextButton(
            label: tr('How it progresses'),
            onPressed: () => showGlassSheet<void>(
              context,
              builder: (sheet) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr('How it progresses'), style: Theme.of(sheet).textTheme.titleLarge),
                  const SizedBox(height: AppSpacing.sm),
                  Text(TrainingMaxRaise.progressIn(program.howItProgresses, widget.unit)),
                ],
              ),
            ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A day of the plan: its name and how many exercises, opening to them.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.day, required this.open, required this.onTap, required this.unit});

  final PlannedDay day;
  final WeightUnit unit;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(flex: 3, child: Text(tr(day.name), style: const TextStyle(fontWeight: FontWeight.w600))),
                  // At the end, beside its chevron, and wrapping at large text.
                  Expanded(
                    flex: 2,
                    child: Text(plural(day.items.length, 'exercise'), textAlign: TextAlign.end, style: context.secondaryText),
                  ),
                  ExcludeSemantics(
                    child: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: p.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in day.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(child: Text(item.exercise.displayName)),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            // The start weight where the plan sets one (a
                            // Beginner's), not "Your working weight" on
                            // every row (owner, 21 Oct).
                            item.weightKg > 0 || (item.setPlan?.usesTrainingMax ?? false)
                                ? '${item.targetLabel} · ${item.weightLabel(unit)}'
                                : item.targetLabel,
                            textAlign: TextAlign.end,
                            style: context.secondaryText,
                          ),
                        ),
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

/// The plan page's way to leave the plan for later, on Home (it was "I'll
/// start at the gym").
const kGoHomeLabel = 'Go to my home';

/// "Downloading how-to pictures (~2 MB)" while the plan's frames download.
class _DownloadingLine extends StatelessWidget {
  const _DownloadingLine({required this.frames});

  /// How many frames are downloading.
  final int frames;

  /// A dataset frame is about 64 KB.
  static const _bytesPerFrame = 64 * 1024;

  @override
  Widget build(BuildContext context) {
    final mb = frames * _bytesPerFrame / (1024 * 1024);
    final size = mb < 1 ? tr('<1 MB') : tr('~{0} MB', [mb.round()]);
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(tr('Downloading how-to pictures ({0})', [size]), style: context.secondaryText),
          ),
        ],
      ),
    );
  }
}
