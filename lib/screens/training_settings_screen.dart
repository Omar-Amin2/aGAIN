import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/level_presets.dart';
import '../config/training_limits.dart';
import '../data/starter_programs.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/gym_profile.dart';
import '../services/demo_service.dart';
import '../services/level_advisor.dart';
import '../services/program_installer.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/pro_gate.dart';
import '../widgets/program_sheets.dart' show startPlan;
import '../widgets/rename_sheet.dart';
import '../widgets/settings_primitives.dart';
import '../widgets/undo_snack.dart';
import '../widgets/glass.dart';
import '../widgets/level_up_card.dart';
import '../l10n/l10n.dart';
import '../services/upsell_policy.dart';
import 'trends_screen.dart' show showGoalForm;
import '../config/pro_features.dart';

/// Opens Training settings (`'/settings/training'`), scrolled to [focus]'s
/// switch and marking it when one is given: a "Show" link on a hidden
/// control comes here.
Future<void> openTrainingSettings(BuildContext context, {Feature? focus}) =>
    Navigator.of(context).pushNamed(AppRoutes.trainingSettings, arguments: {'focus': ?focus});

/// The [Feature] a `{'focus': …}` argument names: the feature itself or its
/// name; null for anything else.
Feature? focusFrom(Object? value) => value is Feature ? value : Feature.fromName(value);

/// Switching to [to]: the switch sheet first ([LevelSwitchSheet], what
/// appears and what is hidden, with an optional "Also start" a program),
/// and only on Switch the new level, then the program when ticked. Says
/// how it went in a snackbar. True when the level changed. Training
/// settings' level control and the summary's level-up card ("Preview &
/// switch") both come here.
Future<bool> confirmLevelSwitch(BuildContext context, ExperienceLevel to) async {
  final training = context.read<TrainingProfile>();
  final settings = context.read<SettingsController>();
  final from = training.effectiveLevel;
  if (to == from) return false;
  // Taken now: the summary's level-up card can be gone by the time an
  // install fails.
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  // A screen reader's snackbar with an action waits for it (undo_snack).
  final reader = MediaQuery.accessibleNavigationOf(context);
  final change = LevelChange.between(from, to,
      overrides: training.overrides,
      effortPicked: settings.effortScalePicked,
      ownRest: training.ownRest);
  final routines = context.read<RoutineStore>();
  final offer = StarterPrograms.recommend(to, training.daysPerWeek, training.equipment,
          withPro: context.read<ProController>().earlyAccessUsable)
      .first;
  final choice = await showGlassSheet<LevelSwitchChoice>(context,
      builder: (_) => LevelSwitchSheet(
            change: change,
            program: routines.activeProgram?.templateId == offer.id ? null : offer,
          ));
  if (choice == null || !context.mounted) return false;
  await training.setLevel(to);
  if (!context.mounted) return true;
  final program = choice.alsoStart;
  if (program == null) {
    showSnack(context, tr('You\'re on {0} now.', [to.label]));
    return true;
  }
  final installer = ProgramInstaller(
    routines: routines,
    findExercise: context.read<LibraryStore>().find,
    prefetch: context.read<DemoService>().prefetch,
  );
  try {
    await installer.install(program, settings.unit);
    if (!context.mounted) return true;
    showSnack(context, tr('You\'re on {0} now, with {1} in your routines.', [to.label, program.name]));
  } catch (e) {
    debugPrint('${program.id} not started: $e');
    // Training can't offer it again: the level is already this one, so the
    // switch sheet (the only offer) won't open. Try again is that plan's own
    // preview and install (startPlan), which says how it went.
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(tr('You\'re on {0} now. {1} couldn\'t be set up. Or add it from Routines › Create › Starter plan.',
            [to.label, program.name])),
        duration: const Duration(seconds: 10),
        persist: reader,
        action: SnackBarAction(
          label: tr('Try again'),
          onPressed: () {
            final at = context.mounted ? context : nav.context;
            if (at.mounted) unawaited(startPlan(at, program));
          },
        ),
      ));
  }
  return true;
}

/// Your level and what it shows (roadmap §4.9): the level, days a week and
/// equipment, the weight steps of your gym, how sets are rated, the six
/// features a level is a preset of, and "Reset to level defaults".
///
/// A level is a preset, not a mode: switching shows what will appear and
/// disappear first, keeps every switch you set by hand, and changes nothing
/// in your routines or history. Route `'/settings/training'`, arguments
/// `{'focus': Feature}` ([openTrainingSettings]).
class TrainingSettingsScreen extends StatelessWidget {
  const TrainingSettingsScreen({super.key, this.focus});

  /// The switch to scroll to and mark when the screen opens.
  final Feature? focus;

  @override
  Widget build(BuildContext context) {
    final body = _TrainingBody(focus: focus);
    return GlassScaffold(appBar: AppBar(title: Text(tr('Training'))), body: body);
  }
}

/// What switching from one level to another changes, worked out from the
/// two presets and what the lifter set by hand: the switch sheet's copy.
class LevelChange {
  LevelChange._({
    required this.from,
    required this.to,
    required this.shown,
    required this.hidden,
    required this.effortFrom,
    required this.effortTo,
    required this.newItemTargets,
    required this.restTo,
    required this.summaryScoreTo,
    required this.customCount,
  });

  /// From [from] to [to] for a lifter with [overrides] (their flags set by
  /// hand, `TrainingProfile.overrides`), [effortPicked] when they chose how
  /// to rate sets themselves, and [ownRest] for the rest defaults they set
  /// (`TrainingProfile.ownRest`). What the lifter set stays, so it is never
  /// listed as changing.
  factory LevelChange.between(
    ExperienceLevel from,
    ExperienceLevel to, {
    Map<Feature, bool> overrides = const {},
    bool effortPicked = false,
    ({int? compound, int? other}) ownRest = (compound: null, other: null),
  }) {
    bool on(ExperienceLevel l, Feature f) => overrides[f] ?? LevelPresets.isOn(l, f);
    final before = LevelPresets.defaultsFor(from);
    final after = LevelPresets.defaultsFor(to);
    // What the builder gives at that level: its numbers, shaped by Advanced
    // targets as it will be on (an override stays).
    String targets(ExperienceLevel l, LevelDefaults d) {
      final advanced = on(l, Feature.builderAdvanced);
      final big = d.newItemLabel(bigLift: true, advancedTargets: advanced);
      final other = d.newItemLabel(bigLift: false, advancedTargets: advanced);
      return big == other ? big : tr('{0} for big lifts and {1} for the rest', [big, other]);
    }

    (int, int) rest(LevelDefaults d) =>
        (ownRest.compound ?? d.restCompoundSeconds, ownRest.other ?? d.restOtherSeconds);
    return LevelChange._(
      from: from,
      to: to,
      shown: [for (final f in diffOrder) if (!on(from, f) && on(to, f)) f],
      hidden: [for (final f in diffOrder) if (on(from, f) && !on(to, f)) f],
      effortFrom: effortPicked ? null : before.effortScale,
      effortTo: effortPicked || before.effortScale == after.effortScale ? null : after.effortScale,
      newItemTargets: targets(from, before) == targets(to, after) ? null : targets(to, after),
      restTo: rest(before) == rest(after) ? null : rest(after),
      summaryScoreTo: before.summaryScore == after.summaryScore ? null : after.summaryScore,
      customCount: overrides.length + (effortPicked ? 1 : 0),
    );
  }

  /// The order features are listed in, the builder's first.
  static const diffOrder = [
    Feature.builderAdvanced,
    Feature.restControls,
    Feature.setTypePicker,
    Feature.strengthCharts,
    Feature.formCues,
    Feature.autoApplyProgression,
  ];

  final ExperienceLevel from;
  final ExperienceLevel to;

  /// Features that appear, and features that are hidden (never deleted).
  /// A feature the lifter set by hand stays as they set it, so it is in
  /// neither.
  final List<Feature> shown;
  final List<Feature> hidden;

  /// How sets are rated before and after, when that changes (null when it
  /// doesn't, or when the lifter picked a scale, which stays).
  final EffortScale? effortFrom;
  final EffortScale? effortTo;

  /// What a new routine exercise starts at on [to] ("3 × 6–10 for big lifts
  /// and 3 × 8–12 for the rest"); null when it is the same.
  final String? newItemTargets;

  /// The rest for new exercises on [to], after big lifts and after the
  /// rest, in seconds; null when it is the same (or the lifter's own).
  final (int compound, int other)? restTo;

  /// Whether summaries show the score on [to]; null when that doesn't
  /// change.
  final bool? summaryScoreTo;

  /// The lifter's own settings, which stay: their flag overrides, and a
  /// rating scale they picked.
  final int customCount;

  static String _list(List<Feature> features) => features.map((f) => f.shortName).join(listComma);

  /// "You'll see: rep ranges, RPE, rest per exercise, strength charts."
  String? get shownLine => shown.isEmpty ? null : tr('You\'ll see: {0}.', [_list(shown)]);

  /// "Hidden, not deleted: form tips."
  String? get hiddenLine => hidden.isEmpty ? null : tr('Hidden, not deleted: {0}.', [_list(hidden)]);

  /// "Rate sets in RPE instead of Easy / Good / Hard.", or to a Beginner
  /// "Rate sets as Easy / Good / Hard instead of RPE."
  String? get effortLine {
    final to = effortTo;
    if (to == null) return null;
    if (to == EffortScale.off) return tr('Sets aren\'t rated.');
    final from = effortFrom!;
    final rate = tr('Rate sets {0}', [effortScaleWords(to)]);
    return from == EffortScale.off ? '$rate.' : tr('{0} instead of {1}.', [rate, effortScaleName(from)]);
  }

  /// "New routine exercises start at 3 × 5–8 @ RPE 8 for big lifts and
  /// 3 × 8–12 for the rest."
  String? get newItemLine =>
      newItemTargets == null ? null : tr('New routine exercises start at {0}.', [newItemTargets]);

  /// "Rest for new exercises: 3:00 after big lifts, 2:00 after the rest."
  String? get restLine => switch (restTo) {
        null => null,
        (final big, final other) when big == other =>
          tr('Rest for new exercises: {0}.', [formatDuration(big)]),
        (final big, final other) =>
          tr('Rest for new exercises: {0} after big lifts, {1} after the rest.', [formatDuration(big), formatDuration(other)]),
      };

  /// Whether workout summaries keep their score.
  String? get summaryLine => switch (summaryScoreTo) {
        null => null,
        false => tr('Workout summaries leave out the score.'),
        true => tr('Workout summaries show the score again.'),
      };

  /// "Your 2 custom settings stay; routines and history don't change."
  String get keptLine => switch (customCount) {
        0 => tr('Routines and history don\'t change.'),
        1 => tr('Your 1 custom setting stays; routines and history don\'t change.'),
        final n => tr('Your {0} custom settings stay; routines and history don\'t change.', [n]),
      };
}

/// How [scale] reads after "Rate sets": "in RPE", "by reps in reserve",
/// "as Easy / Good / Hard".
String effortScaleWords(EffortScale scale) => switch (scale) {
      EffortScale.rpe => tr('in RPE'),
      EffortScale.rir => tr('by reps in reserve'),
      EffortScale.simple => tr('as Easy / Good / Hard'),
      EffortScale.off => tr('not at all'),
    };

/// [scale] after "instead of": "RPE", "reps in reserve", "Easy / Good /
/// Hard".
String effortScaleName(EffortScale scale) => switch (scale) {
      EffortScale.rpe => tr('RPE'),
      EffortScale.rir => tr('reps in reserve'),
      EffortScale.simple => tr('Easy / Good / Hard'),
      EffortScale.off => tr('no rating'),
    };

/// [scale] as the effort control names it.
String effortScaleLabel(EffortScale scale) => switch (scale) {
      EffortScale.rpe => tr('RPE'),
      EffortScale.rir => tr('RIR'),
      EffortScale.simple => tr('Feel'),
      EffortScale.off => tr('Off'),
    };

class _TrainingBody extends StatefulWidget {
  const _TrainingBody({required this.focus});

  final Feature? focus;

  @override
  State<_TrainingBody> createState() => _TrainingBodyState();
}

class _TrainingBodyState extends State<_TrainingBody> {
  /// The switch rows, to scroll the focused one into view.
  final Map<Feature, GlobalKey> _rowKeys = {for (final f in Feature.values) f: GlobalKey()};

  /// The row marked for the lifter's eye after a focused open; it fades
  /// after [_markFor].
  Feature? _marked;
  Timer? _unmark;

  static const _markFor = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    final focus = widget.focus;
    if (focus == null) return;
    _marked = focus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rowKeys[focus]?.currentContext;
      if (!mounted || row == null) return;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      Scrollable.ensureVisible(
        row,
        alignment: 0.3,
        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
    });
    _unmark = Timer(_markFor, () {
      if (mounted) setState(() => _marked = null);
    });
  }

  @override
  void dispose() {
    _unmark?.cancel();
    super.dispose();
  }

  Future<void> _switchLevel(ExperienceLevel to) => confirmLevelSwitch(context, to);

  Future<void> _reset() async {
    final training = context.read<TrainingProfile>();
    final settings = context.read<SettingsController>();
    final level = training.effectiveLevel;
    final count = training.overrides.length + (settings.effortScalePicked ? 1 : 0);
    final ok = await confirmDialog(
      context,
      title: tr('Reset to {0} defaults?', [level.label]),
      // Whole sentences for 1 and n, as [LevelChange.keptLine]: a count
      // phrase passed in as {0} stays English in Arabic.
      message: count == 1
          ? tr('Your 1 custom setting goes back to what {0} shows. Routines and history don\'t change.', [level.label])
          : tr('Your {0} custom settings go back to what {1} shows. Routines and history don\'t change.', [count, level.label]),
      confirmLabel: tr('Reset'),
      destructive: false,
    );
    if (!ok || !mounted) return;
    await training.resetOverrides();
    await settings.clearEffortScale();
    if (!mounted) return;
    showSnack(context, tr('Back to {0} defaults.', [level.label]));
  }

  /// How ready the lifter is for the next level (§4.9's readiness line,
  /// `LevelAdvisor`), from their finished workouts and routines: worked
  /// out again whenever either changes, nothing stored. Null at Advanced.
  LevelReadiness? _readiness(BuildContext context) {
    final training = context.watch<TrainingProfile>();
    final history = context.watch<HistoryStore>();
    final routines = context.watch<RoutineStore>();
    return training.readiness(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      items: [for (final r in routines.routines) ...routines.itemsFor(r.id)],
      now: clock.now(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final training = context.watch<TrainingProfile>();
    final settings = context.watch<SettingsController>();
    final level = training.effectiveLevel;
    final overrides = training.overrides;
    final custom = overrides.length + (settings.effortScalePicked ? 1 : 0);
    final readiness = _readiness(context);
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, AppSpacing.xxl),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(tr('Your level')),
          GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassSegmented<ExperienceLevel>(
                  values: ExperienceLevel.values,
                  selected: level,
                  labelOf: (l) => l.label,
                  onChanged: _switchLevel,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(level.blurb, style: context.secondaryText),
                if (readiness != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    levelReadinessLine(readiness,
                        nameOf: (id) => context.watch<LibraryStore>().find(id)?.displayName ?? tr('Exercise')),
                    style: TextStyle(color: context.palette.accentText, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(levelRuleText(readiness),
                      style: TextStyle(color: context.palette.textTertiary, fontSize: 13)),
                ],
              ],
            ),
          ),
          SectionLabel(tr('Gyms & equipment')),
          const _GymsAndEquipmentCard(),
          SectionLabel(tr('Schedule & progression')),
          const _ScheduleAndProgressionCard(),
          SectionLabel(tr('Workout & builder features')),
          GlassPanel(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final f in LevelChange.diffOrder)
                  FeatureSwitchTile(
                    key: _rowKeys[f],
                    feature: f,
                    level: level,
                    on: training.isOn(f),
                    custom: overrides.containsKey(f),
                    marked: _marked == f,
                    // Turning it off ends a first workout's calibration too,
                    // which needs the simple scale (F234).
                    note: f == Feature.autoApplyProgression && training.effortScale == EffortScale.simple
                        ? tr('With Easy / Good / Hard, a first workout finds your weight from your ratings.')
                        : null,
                    onChanged: (on) => training.setFlag(f, on),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AdaptiveTextButton(
              label: tr('Reset to {0} defaults', [level.label]),
              onPressed: custom == 0 ? null : _reset,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset),
            child: Text(
              switch (custom) {
                0 => tr('Everything follows {0}.', [level.label]),
                1 => tr('1 custom setting: it stays when you switch level.'),
                final n => tr('{0} custom settings: they stay when you switch level.', [n]),
              },
              style: context.secondaryText,
            ),
          ),
        ],
      ),
    );
  }
}

const _subheadingStyle = TextStyle(fontWeight: FontWeight.w600, fontSize: 15);

/// Gyms, equipment access, and weight steps for the active gym.
class _GymsAndEquipmentCard extends StatelessWidget {
  const _GymsAndEquipmentCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final training = context.watch<TrainingProfile>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final salesOpen = context.select<ProController, bool>((c) => c.salesOpen);
    final caption = TextStyle(color: p.textSecondary, fontSize: 13);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (salesOpen) ...[
            const _GymsRow(),
            const SizedBox(height: AppSpacing.lg),
          ],
          Text(tr('Equipment'), style: _subheadingStyle),
          Text(tr('Picks the plans and swaps that fit what you train with.'), style: caption),
          // With gyms, what follows is the gym in use's: a switch above
          // changes it, so the rows say whose they are.
          if (training.gyms.where((g) => g.id == training.activeGymId).firstOrNull case final gym?)
            Text(tr('{0}\'s equipment and steps.', [gym.name]), style: caption),
          const SizedBox(height: AppSpacing.sm),
          // The starter plans' names for them ("Full gym", not "Gym" beside
          // the gyms above). Three segments when the longest fits; chips
          // that wrap when it doesn't (a small phone, large text, Arabic),
          // so none is cut to "No equipm…".
          LayoutBuilder(builder: (context, c) {
            final style = DefaultTextStyle.of(context).style.copyWith(fontWeight: FontWeight.w600);
            var widest = 0.0;
            for (final e in EquipmentAccess.values) {
              final label = TextPainter(
                text: TextSpan(text: e.label, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              widest = math.max(widest, label.width);
              label.dispose();
            }
            if (widest + AppSpacing.md <= (c.maxWidth - 8) / EquipmentAccess.values.length) {
              return GlassSegmented<EquipmentAccess>(
                values: EquipmentAccess.values,
                selected: training.equipment,
                labelOf: (e) => e.label,
                onChanged: training.setEquipment,
              );
            }
            return Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final e in EquipmentAccess.values)
                  GlassChip(label: e.label, selected: e == training.equipment, onTap: () => training.setEquipment(e)),
              ],
            );
          }),
          const SizedBox(height: AppSpacing.lg),
          Text(tr('Weight steps'), style: _subheadingStyle),
          Text(tr('How far a suggested weight moves, and the workout\'s − and +.'), style: caption),
          const SizedBox(height: AppSpacing.sm),
          if (unit == WeightUnit.kg) ...[
            _StepRow(
              label: tr('Dumbbells'),
              options: StepPrefs.dumbbellOptions,
              selected: training.dumbbellStepKg,
              onChanged: training.setDumbbellStepKg,
            ),
            const SizedBox(height: AppSpacing.sm),
            _StepRow(
              label: tr('Machines and cables'),
              options: StepPrefs.machineOptions,
              selected: training.machineStepKg,
              onChanged: training.setMachineStepKg,
            ),
          ] else
            // Fixed in pounds, as §4.4's lb column has no choice (P5 p5a1);
            // switching the whole app to kilograms for a step is advice
            // nobody takes.
            Text(
              tr('In pounds, dumbbells move 5 lb and machines and cables 10 lb.'),
              style: context.secondaryText,
            ),
        ],
      ),
    );
  }
}

/// Weekly training frequency, weekly goal shortcut, and own-routine progression.
class _ScheduleAndProgressionCard extends StatelessWidget {
  const _ScheduleAndProgressionCard();

  /// Stores [days], and moves the weekly goal with it while the goal still
  /// equals the days it was ([GoalStore.followDaysPerWeek]): onboarding
  /// made it from the days answer, and Home's week bar counts towards it.
  static void _setDays(BuildContext context, int days) {
    final training = context.read<TrainingProfile>();
    final from = training.daysPerWeek;
    if (days == from) return;
    unawaited(training.setDaysPerWeek(days));
    unawaited(context.read<GoalStore>().followDaysPerWeek(from: from, to: days).catchError((Object e) {
      debugPrint('Weekly goal not moved: $e');
      return false;
    }));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final training = context.watch<TrainingProfile>();
    final goal = context.watch<GoalStore>().weekly;
    final days = training.daysPerWeek;
    final caption = TextStyle(color: p.textSecondary, fontSize: 13);
    String daysLabel(int d) => tr('{0} a week', [plural(d, 'day')]);
    final ownGoal = goal != null && goal.targetValue.round() != days;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The slider below says both to a screen reader.
          ExcludeSemantics(
            child: Row(
              children: [
                Expanded(child: Text(tr('Days a week'), style: _subheadingStyle)),
                Text(
                  plural(days, 'day'),
                  style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          Text(
            ownGoal
                ? tr('For the plans that fit. Your weekly goal of {0} is your own.', [plural(goal.targetValue.round(), 'workout')])
                : tr('For your weekly goal and the plans that fit it.'),
            style: caption,
          ),
          // Trends' own goal form, here: a link to the Trends tab can't
          // switch tabs from a pushed page.
          if (ownGoal)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AdaptiveTextButton(
                label: tr('Edit weekly goal'),
                onPressed: () => showGoalForm(context, goal: goal),
              ),
            ),
          // One node: "Days a week, 4 days a week". The values are given
          // here because CupertinoSlider (iOS) ignores the label and
          // semanticFormatterCallback and reads a percentage; a value set
          // on the merged parent wins over the slider's own.
          MergeSemantics(
            child: Semantics(
              label: tr('Days a week'),
              value: daysLabel(days),
              increasedValue: daysLabel(math.min(days + 1, TrainingProfile.maxDaysPerWeek)),
              decreasedValue: daysLabel(math.max(days - 1, TrainingProfile.minDaysPerWeek)),
              child: Material(
                type: MaterialType.transparency,
                child: Slider.adaptive(
                  min: TrainingProfile.minDaysPerWeek.toDouble(),
                  max: TrainingProfile.maxDaysPerWeek.toDouble(),
                  divisions: TrainingProfile.maxDaysPerWeek - TrainingProfile.minDaysPerWeek,
                  value: days.toDouble(),
                  semanticFormatterCallback: (v) => daysLabel(v.round()),
                  onChanged: (v) => _setDays(context, v.round()),
                ),
              ),
            ),
          ),
          // Beginners always get suggestions; for the other levels a
          // routine of their own (or an imported one) suggests only once
          // they say so (§4.7), here or on a workout's summary.
          if (training.effectiveLevel != ExperienceLevel.beginner) ...[
            Divider(height: AppSpacing.lg, color: p.glassBorder),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tr('Suggestions on your own routines'),
                  style: DefaultTextStyle.of(context).style.merge(_subheadingStyle),
                ),
                subtitle: Text(
                  tr('The next weight for each lift of routines you build or import, from your last workouts. Programs always suggest.'),
                  style: caption,
                ),
                value: training.suggestOwnRoutines ?? false,
                onChanged: training.setSuggestOwnRoutines,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One weight step: its equipment, then the two steps it can take.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.label,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final List<double> options;
  final double selected;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final control = GlassSegmented<double>(
      values: options,
      selected: selected,
      labelOf: (kg) => '${formatNumber(kg)} kg',
      onChanged: onChanged,
    );
    // At large text the label goes above a full-width control, as Trends'
    // and History's rows stack: 168 dp would cut "2.5 kg".
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [Text(label), const SizedBox(height: AppSpacing.xs), control],
      );
    }
    return Row(
      children: [
        Expanded(child: Text(label)),
        SizedBox(width: 168, child: control),
      ],
    );
  }
}

/// One [Feature]'s switch: its name, what it shows, and the level's default
/// ("Beginner default: off"), noting when the lifter set it by hand.
class FeatureSwitchTile extends StatelessWidget {
  const FeatureSwitchTile({
    super.key,
    required this.feature,
    required this.level,
    required this.on,
    required this.custom,
    required this.onChanged,
    this.marked = false,
    this.note,
  });

  final Feature feature;

  /// A line after its description, for what it does with the lifter's
  /// other settings.
  final String? note;

  /// The level whose default the subtitle names.
  final ExperienceLevel level;
  final bool on;

  /// Set by hand: an override of [level]'s preset.
  final bool custom;

  /// Tinted for a moment: the row Training settings was opened on.
  final bool marked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final preset = LevelPresets.isOn(level, feature);
    final defaultLine = custom
        ? tr('{0} default: {1} · changed by you', [level.label, preset ? tr('on') : tr('off')])
        : tr('{0} default: {1}', [level.label, preset ? tr('on') : tr('off')]);
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 400),
      color: marked ? p.accent.withValues(alpha: 0.16) : Colors.transparent,
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile.adaptive(
          title: Text(feature.title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            '${feature.description}${note == null ? '' : '\n$note'}\n$defaultLine',
            style: TextStyle(color: p.textTertiary, fontSize: 12.5),
          ),
          isThreeLine: true,
          value: on,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// What the switch sheet decided: switch, and start [alsoStart] too when it
/// is set. Cancel pops null.
typedef LevelSwitchChoice = ({ProgramTemplate? alsoStart});

/// The edge of the switch sheet's "Also start …" box: [AppPalette.controlBorder]
/// while unticked (2 dp, Material's width; 1.5 on iOS, near its 1 dp hairline),
/// none once ticked, where the fill marks it.
WidgetStateBorderSide offerSide(AppPalette p, TargetPlatform platform) =>
    WidgetStateBorderSide.resolveWith((states) => states.contains(WidgetState.selected)
        ? const BorderSide(width: 0, color: Colors.transparent)
        : BorderSide(
            color: p.controlBorder,
            width: platform == TargetPlatform.iOS || platform == TargetPlatform.macOS ? 1.5 : 2,
          ));

/// The confirm sheet a level change opens: what appears and what is hidden,
/// that the lifter's own settings stay and nothing in the database changes,
/// an optional "Also start [program]", then Switch or Cancel. Pops a
/// [LevelSwitchChoice] to switch, null to stay.
class LevelSwitchSheet extends StatefulWidget {
  const LevelSwitchSheet({super.key, required this.change, this.program});

  final LevelChange change;

  /// The new level's starter program for the lifter's days and equipment
  /// (`StarterPrograms.recommend`), offered unticked; null offers none (it
  /// is the program running already).
  final ProgramTemplate? program;

  @override
  State<LevelSwitchSheet> createState() => _LevelSwitchSheetState();
}

class _LevelSwitchSheetState extends State<LevelSwitchSheet> {
  bool _alsoStart = false;

  /// "Also start Starter Full Body": the program's days join the routines,
  /// and the lifter's own stay. Off until ticked.
  Widget? _programOffer(BuildContext context) {
    final program = widget.program;
    if (program == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: GlassPanel(
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          child: CheckboxListTile.adaptive(
            value: _alsoStart,
            onChanged: (on) => setState(() => _alsoStart = on ?? false),
            // Unticked, the box's own edge is all there is to see: iOS's
            // default in dark mode is grey at 20% (about 1.2:1 on the glass),
            // so it takes the app's control edge, 3:1 or more on every
            // surface (`contrast_test`). Ticked, the fill shows it.
            side: offerSide(context.palette, Theme.of(context).platform),
            title: Text(tr('Also start {0}', [program.name]),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              tr('Its {0} are added; yours stay.', [plural(program.days.length, 'routine')]),
              style: context.secondaryText,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final change = widget.change;
    final to = change.to;
    Widget line(IconData icon, String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: Icon(icon, size: 20, color: color ?? p.textSecondary)),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text(text)),
            ],
          ),
        );
    final offer = _programOffer(context);
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(tr('Switch to {0}?', [to.label]), style: AppType.title(24, color: p.textPrimary)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(to.blurb, style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          if (change.shownLine case final shown?)
            line(Icons.visibility_outlined, shown, color: p.accentText),
          if (change.hiddenLine case final hidden?) line(Icons.visibility_off_outlined, hidden),
          if (change.effortLine case final effort?) line(Icons.speed_rounded, effort),
          if (change.newItemLine case final items?) line(Icons.playlist_add_rounded, items),
          if (change.restLine case final rest?) line(Icons.timer_outlined, rest),
          if (change.summaryLine case final summary?) line(Icons.flag_outlined, summary),
          line(Icons.lock_outline_rounded, change.keptLine),
          ?offer,
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(
            label: tr('Switch to {0}', [to.label]),
            height: 48,
            onPressed: () => Navigator.of(context)
                .pop<LevelSwitchChoice>((alsoStart: _alsoStart ? widget.program : null)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: tr('Cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

/// Settings' entry to Training settings: "Level, gyms & equipment" with the
/// live level, active gym profile name, and equipment access.
class TrainingSettingsEntry extends StatelessWidget {
  const TrainingSettingsEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final training = context.watch<TrainingProfile>();
    final level = training.effectiveLevel;
    final flags = training.overrides.length;
    final picked = context.select<SettingsController, bool>((s) => s.effortScalePicked);
    final custom = flags + (picked ? 1 : 0);
    final levelSummary = custom == 0 ? level.label : tr('{0} · {1} custom', [level.label, custom]);
    final activeGym = training.gyms.where((g) => g.id == training.activeGymId).firstOrNull;
    final salesOpen = context.select<ProController, bool>((c) => c.salesOpen);
    final gymName = activeGym?.name ?? (salesOpen ? tr('My gym') : null);
    final summary = [
      levelSummary,
      ?gymName,
      training.equipment.label,
    ].join(' · ');
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: SettingsRow(
        icon: Icons.fitness_center_rounded,
        title: tr('Level, gyms & equipment'),
        subtitle: summary,
        onTap: () => openTrainingSettings(context),
      ),
    );
  }
}

/// Settings › Training › Gyms (Pro's gym profiles): one chip per gym, the
/// one in use selected. Another gym's chip switches to it in one tap
/// (roadmap §5.1); "Manage gyms" (and the selected chip) renames or
/// forgets any of them; "Add a gym" keeps one more. Without Pro, the gym in
/// use keeps working and another gym's chip shows its equipment to read
/// ([_view]); switching is Pro's. Today's equipment and steps belong to the
/// gym in use, and the Equipment caption says whose they are.
class _GymsRow extends StatelessWidget {
  const _GymsRow();

  Widget _specsRows(
    BuildContext context, {
    required EquipmentAccess equipment,
    required double dumbbellKg,
    required double machineKg,
    required WeightUnit unit,
  }) {
    final p = context.palette;
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(color: p.textSecondary))),
            Text(value, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
          ]),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(tr('Equipment'), equipment.label),
        if (unit == WeightUnit.kg) ...[
          row(tr('Dumbbells'), '${formatNumber(dumbbellKg)} kg'),
          row(tr('Machines and cables'), '${formatNumber(machineKg)} kg'),
        ] else
          Text(
            tr('In pounds, dumbbells move 5 lb and machines and cables 10 lb.'),
            style: TextStyle(color: p.textSecondary),
          ),
      ],
    );
  }

  /// Opens details for the default single gym ("My gym") so its active chip is
  /// never rendered as a disabled low-contrast grey pill.
  Future<void> _showCurrentGym(BuildContext context) => showGlassSheet<void>(
        context,
        builder: (sheet) {
          final p = sheet.palette;
          final training = sheet.read<TrainingProfile>();
          final unit = sheet.read<SettingsController>().unit;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('My gym'), style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              _specsRows(
                sheet,
                equipment: training.equipment,
                dumbbellKg: training.dumbbellStepKg,
                machineKg: training.machineStepKg,
                unit: unit,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                tr('Your equipment and weight steps below apply to this gym.'),
                style: TextStyle(color: p.textSecondary, height: 1.35),
              ),
              const SizedBox(height: AppSpacing.md),
              GlassButton(
                label: tr('Add a gym'),
                expand: true,
                onPressed: () {
                  Navigator.of(sheet).pop();
                  _add(context);
                },
              ),
            ],
          );
        },
      );

  /// [gym]'s equipment and steps, read-only: after Pro ends gym profiles
  /// stay readable (money.md §1.2; nothing the lifter made is locked), and
  /// switching to one opens Pro from here, at the lifter's own tap.
  Future<void> _view(BuildContext context, GymProfile gym) => showGlassSheet<void>(
        context,
        builder: (sheet) {
          final p = sheet.palette;
          final unit = sheet.read<SettingsController>().unit;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(gym.name, style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              _specsRows(
                sheet,
                equipment: gym.equipment,
                dumbbellKg: gym.dumbbellKg,
                machineKg: gym.machineKg,
                unit: unit,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(tr('Switching to {0} is Pro. Its equipment stays as you set it.', [gym.name]),
                  style: TextStyle(color: p.textSecondary, height: 1.35)),
              const SizedBox(height: AppSpacing.md),
              GlassButton(
                label: tr('See what Pro adds'),
                expand: true,
                onPressed: () {
                  Navigator.of(sheet).pop();
                  ProGate.open(context, from: UpsellPlace.settings, feature: ProFeature.gymProfiles);
                },
              ),
            ],
          );
        },
      );

  static String? _problem(String raw, List<GymProfile> gyms, {String? except}) {
    final name = raw.trim();
    if (name.isEmpty) return tr('Give the gym a name.');
    if (name.length > GymProfile.maxName) return tr('That name is too long.');
    if (gyms.any((g) => g.id != except && g.name.toLowerCase() == name.toLowerCase())) {
      return tr('You have a gym called that.');
    }
    return null;
  }

  Future<void> _add(BuildContext context) async {
    final training = context.read<TrainingProfile>();
    if (!context.read<ProController>().isPro) {
      await ProGate.open(context, from: UpsellPlace.settings, feature: ProFeature.gymProfiles);
      return;
    }
    await showRenameSheet(
      context,
      title: tr('Add a gym'),
      label: tr('Gym name'),
      initial: '',
      maxLength: GymProfile.maxName,
      problem: (raw) => _problem(raw, training.gyms),
      save: (name) => training.addGym(name, firstName: tr('My gym')),
      failed: tr('Couldn\'t add the gym. Try again.'),
    );
  }

  /// "Manage gyms": every gym, the one in use marked, then what to do with
  /// the one picked (rename it, or forget it unless it is in use). Its
  /// menu acts on the gym it opened from, not on others from the selected
  /// chip. Each chooser closes before anything acts, so Forget's Undo
  /// shows on this screen. Not Pro's: gyms stay readable after Pro ends
  /// (money.md §1.2).
  Future<void> _manage(BuildContext context) async {
    final training = context.read<TrainingProfile>();
    final messenger = ScaffoldMessenger.of(context);
    final all = training.gyms;
    final active = training.activeGymId;
    final id = await showAdaptiveChooser<String>(
      context,
      title: tr('Gyms'),
      options: [
        for (final g in all)
          ChooserOption(
            value: g.id,
            label: g.name,
            icon: Icons.fitness_center_rounded,
            detail: g.id == active ? tr('In use') : null,
          ),
      ],
    );
    if (id == null || !context.mounted) return;
    final gym = all.firstWhere((g) => g.id == id);
    final action = await showAdaptiveChooser<String>(
      context,
      title: gym.name,
      options: [
        ChooserOption(value: 'rename', label: tr('Rename {0}', [gym.name]), icon: Icons.edit_outlined),
        if (id != active)
          ChooserOption(value: 'forget', label: tr('Forget {0}', [gym.name]), icon: Icons.delete_outline_rounded),
      ],
    );
    if (action == null || !context.mounted) return;
    if (action == 'rename') {
      await showRenameSheet(
        context,
        title: tr('Rename gym'),
        label: tr('Gym name'),
        initial: gym.name,
        maxLength: GymProfile.maxName,
        problem: (raw) => _problem(raw, all, except: gym.id),
        save: (name) => training.renameGym(gym.id, name),
      );
      return;
    }
    // Undo, not a confirm (owner, UX round 1: "an undo for removing
    // anything"), and it puts back exactly what went: the whole list in
    // its order and the gym in use.
    await training.removeGym(id);
    showUndoSnack(messenger, tr('Deleted "{0}".', [gym.name]), undo: () => training.restoreGyms(all, active));
  }

  Widget _activeChip(BuildContext context, String label, VoidCallback onTap) {
    final p = context.palette;
    return ChoiceChip(
      avatar: Icon(Icons.check_rounded, size: 18, color: p.textPrimary),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w700, color: p.textPrimary),
      ),
      selected: true,
      onSelected: (_) => onTap(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final training = context.watch<TrainingProfile>();
    final isPro = context.select<ProController, bool>((c) => c.isPro);
    final gyms = training.gyms;
    final active = training.activeGymId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(tr('Gyms'), style: _subheadingStyle),
            if (!isPro) ...[
              const SizedBox(width: AppSpacing.sm),
              const ProBadge(),
            ],
          ],
        ),
        Text(tr('Each gym keeps its equipment and weight steps. Switch when you train somewhere else.'),
            style: TextStyle(color: p.textSecondary, fontSize: 13)),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            if (gyms.isEmpty)
              _activeChip(context, tr('My gym'), () => _showCurrentGym(context))
            else
              for (final g in gyms)
                if (g.id == active)
                  _activeChip(context, g.name, () => _manage(context))
                else
                  GlassChip(
                    label: g.name,
                    selected: false,
                    onTap: isPro ? () => training.switchGym(g.id) : () => _view(context, g),
                  ),
            if (gyms.length < GymProfile.max)
              GlassChip.action(label: tr('Add a gym'), onTap: () => _add(context)),
            if (gyms.isNotEmpty) GlassChip.action(label: tr('Manage gyms'), onTap: () => _manage(context)),
          ],
        ),
      ],
    );
  }
}
