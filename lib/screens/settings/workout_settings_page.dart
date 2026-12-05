import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/experience_level.dart';
import '../../models/feature.dart';
import '../../models/goal.dart';
import '../../services/prefill_policy.dart';
import '../../state/goal_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/common.dart';
import '../../widgets/effort_picker.dart' show showEffortGuide;
import '../../widgets/glass.dart';
import '../../widgets/session/workout_settings_sheet.dart' show keepScreenAwakeTitle;
import '../../widgets/settings_primitives.dart';
import '../../widgets/week_start_setting.dart';
import '../trends_screen.dart' show showGoalForm;
import 'gym_settings_page.dart';
import 'rest_alerts_settings_page.dart';

const _subheading = TextStyle(fontWeight: FontWeight.w600, fontSize: 15);

String effortScaleLabel(EffortScale scale) => switch (scale) {
      EffortScale.rpe => tr('RPE'),
      EffortScale.rir => tr('RIR'),
      EffortScale.simple => tr('Feel'),
      EffortScale.off => tr('Off'),
    };

/// Toggle row for a [Feature] inside [WorkoutSettingsPage].
class FeatureSwitchTile extends StatelessWidget {
  const FeatureSwitchTile({
    super.key,
    required this.feature,
    required this.on,
    required this.onChanged,
    this.marked = false,
    this.note,
    this.contentPadding,
  });

  final Feature feature;
  final String? note;
  final bool on;
  final bool marked;
  final ValueChanged<bool> onChanged;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subtitleText = [
      if (feature.description case final d? when d.isNotEmpty) d,
      ?note,
    ].join('\n');
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 400),
      color: marked ? p.accent.withValues(alpha: 0.16) : Colors.transparent,
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile.adaptive(
          contentPadding: contentPadding,
          title: Text(feature.title, style: _subheading),
          subtitle: subtitleText.isEmpty
              ? null
              : Text(
                  subtitleText,
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
          value: on,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// Workout settings page under Settings › Workout.
///
/// Organizes all workout, logging, progression, routine-builder, and weekly
/// schedule preferences into 5 domain cards, leaving only Gyms & equipment and
/// Rest & alerts as dedicated sub-screens. When [focus] is provided, scrolls to
/// and highlights that feature switch.
class WorkoutSettingsPage extends StatefulWidget {
  const WorkoutSettingsPage({super.key, this.focus});

  final Feature? focus;

  @override
  State<WorkoutSettingsPage> createState() => _WorkoutSettingsPageState();
}

class _WorkoutSettingsPageState extends State<WorkoutSettingsPage> {
  late final GlobalKey? _focusKey = widget.focus == null ? null : GlobalKey();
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
      final row = _focusKey?.currentContext;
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

  Key? _keyFor(Feature f) => widget.focus == f ? _focusKey : null;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(tr('Your gym')),
          const GymSettingsEntry(),

          SectionLabel(tr('During a workout')),
          _DuringWorkoutCard(marked: _marked, keyFor: _keyFor),

          SectionLabel(tr('Weights & progression')),
          _WeightsProgressionCard(marked: _marked, keyFor: _keyFor),

          SectionLabel(tr('Routine builder')),
          _RoutineBuilderCard(marked: _marked, keyFor: _keyFor),

          SectionLabel(tr('Schedule & trends')),
          _ScheduleTrendsCard(marked: _marked, keyFor: _keyFor),
        ],
      ),
    );
  }
}

class _DuringWorkoutCard extends StatelessWidget {
  const _DuringWorkoutCard({required this.marked, required this.keyFor});

  final Feature? marked;
  final Key? Function(Feature) keyFor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final divider = Divider(height: AppSpacing.xl, color: p.glassBorder);
    final switchDivider = Divider(height: 1, color: p.glassBorder);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _RateEachSetControl(),
          divider,
          _FeatureRow(
            key: keyFor(Feature.setTypePicker),
            feature: Feature.setTypePicker,
            marked: marked == Feature.setTypePicker,
          ),
          switchDivider,
          _FeatureRow(
            key: keyFor(Feature.formCues),
            feature: Feature.formCues,
            marked: marked == Feature.formCues,
          ),
          switchDivider,
          const _KeepScreenAwakeRow(),
          switchDivider,
          const _RestAlertsRow(),
        ],
      ),
    );
  }
}

class _WeightsProgressionCard extends StatelessWidget {
  const _WeightsProgressionCard({required this.marked, required this.keyFor});

  final Feature? marked;
  final Key? Function(Feature) keyFor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final divider = Divider(height: AppSpacing.xl, color: p.glassBorder);
    final switchDivider = Divider(height: 1, color: p.glassBorder);
    final showOwnRoutines = context.select<TrainingProfile, bool>(
      (t) => t.effectiveLevel != ExperienceLevel.beginner,
    );
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AppWeightUnitsRow(),
          divider,
          const _BodyweightVolumeRow(),
          divider,
          const _PrefillFromControl(),
          divider,
          if (showOwnRoutines) ...[
            const _SuggestOwnRoutinesRow(),
            switchDivider,
          ],
          _AutoApplyProgressionRow(
            focusKey: keyFor(Feature.autoApplyProgression),
            marked: marked == Feature.autoApplyProgression,
          ),
        ],
      ),
    );
  }
}

class _RoutineBuilderCard extends StatelessWidget {
  const _RoutineBuilderCard({required this.marked, required this.keyFor});

  final Feature? marked;
  final Key? Function(Feature) keyFor;

  @override
  Widget build(BuildContext context) {
    final switchDivider = Divider(height: 1, color: context.palette.glassBorder);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FeatureRow(
            key: keyFor(Feature.builderAdvanced),
            feature: Feature.builderAdvanced,
            marked: marked == Feature.builderAdvanced,
          ),
          switchDivider,
          _FeatureRow(
            key: keyFor(Feature.restControls),
            feature: Feature.restControls,
            marked: marked == Feature.restControls,
          ),
        ],
      ),
    );
  }
}

class _ScheduleTrendsCard extends StatelessWidget {
  const _ScheduleTrendsCard({required this.marked, required this.keyFor});

  final Feature? marked;
  final Key? Function(Feature) keyFor;

  @override
  Widget build(BuildContext context) {
    final divider = Divider(height: AppSpacing.xl, color: context.palette.glassBorder);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _DaysPerWeekControl(),
          divider,
          const WeekStartSetting(),
          divider,
          _FeatureRow(
            key: keyFor(Feature.strengthCharts),
            feature: Feature.strengthCharts,
            marked: marked == Feature.strengthCharts,
          ),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    super.key,
    required this.feature,
    required this.marked,
    this.note,
  });

  final Feature feature;
  final bool marked;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final on = context.select<TrainingProfile, bool>((t) => t.isOn(feature));
    return FeatureSwitchTile(
      feature: feature,
      on: on,
      marked: marked,
      note: note,
      contentPadding: EdgeInsets.zero,
      onChanged: (value) => context.read<TrainingProfile>().setFlag(feature, value),
    );
  }
}

class _KeepScreenAwakeRow extends StatelessWidget {
  const _KeepScreenAwakeRow();

  @override
  Widget build(BuildContext context) {
    final awake = context.select<SettingsController, bool>((s) => s.keepScreenAwake);
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(tr(keepScreenAwakeTitle), style: _subheading),
        value: awake,
        onChanged: context.read<SettingsController>().setKeepScreenAwake,
      ),
    );
  }
}

class _BodyweightVolumeRow extends StatelessWidget {
  const _BodyweightVolumeRow();

  @override
  Widget build(BuildContext context) {
    final on = context.select<SettingsController, bool>((s) => s.bodyweightInVolume);
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Body weight in volume'), style: _subheading),
        subtitle: Text(
          tr('Add body weight on pull-ups & dips'),
          style: context.secondaryText,
        ),
        value: on,
        onChanged: context.read<SettingsController>().setBodyweightInVolume,
      ),
    );
  }
}

class _PrefillFromControl extends StatelessWidget {
  const _PrefillFromControl();

  @override
  Widget build(BuildContext context) {
    final prefill = context.select<SettingsController, PrefillFrom>((s) => s.prefillFrom);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Pre-fill sets'), style: _subheading),
        const SizedBox(height: AppSpacing.sm),
        GlassSegmented<PrefillFrom>(
          values: PrefillFrom.values,
          selected: prefill,
          labelOf: prefillFromLabel,
          onChanged: context.read<SettingsController>().setPrefillFrom,
        ),
      ],
    );
  }
}

class _SuggestOwnRoutinesRow extends StatelessWidget {
  const _SuggestOwnRoutinesRow();

  @override
  Widget build(BuildContext context) {
    final suggest = context.select<TrainingProfile, bool>((t) => t.suggestOwnRoutines ?? false);
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Custom routine suggestions'), style: _subheading),
        subtitle: Text(
          tr('Weight targets for routines you build'),
          style: context.secondaryText,
        ),
        value: suggest,
        onChanged: context.read<TrainingProfile>().setSuggestOwnRoutines,
      ),
    );
  }
}

class _AutoApplyProgressionRow extends StatelessWidget {
  const _AutoApplyProgressionRow({required this.focusKey, required this.marked});

  final Key? focusKey;
  final bool marked;

  @override
  Widget build(BuildContext context) {
    final simpleEffort = context.select<TrainingProfile, bool>(
      (t) => t.effortScale == EffortScale.simple,
    );
    return _FeatureRow(
      key: focusKey,
      feature: Feature.autoApplyProgression,
      marked: marked,
      note: simpleEffort
          ? tr('First workout calibrates from ratings.')
          : null,
    );
  }
}

class _RestAlertsRow extends StatelessWidget {
  const _RestAlertsRow();

  @override
  Widget build(BuildContext context) {
    final (timersOn, alertsOn) = context.select<SettingsController, (bool, bool)>(
      (s) => (s.restTimersEnabled, s.restAlerts),
    );
    final (compound, other) = context.select<TrainingProfile, (int, int)>(
      (t) => (t.restCompoundSeconds, t.restOtherSeconds),
    );
    final alertsText = alertsOn ? tr('Alerts on') : tr('Alerts off');
    final summary = timersOn
        ? '${formatDuration(compound)} / ${formatDuration(other)} · $alertsText'
        : '${tr('Off')} · $alertsText';
    return SettingsRow(
      padding: const EdgeInsetsDirectional.symmetric(vertical: AppSpacing.md),
      title: tr('Rest timer & alerts'),
      subtitle: summary,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/settings/alerts'),
          builder: (_) => SettingsPageScaffold(
            title: tr('Rest & alerts'),
            child: const RestAlertsSettingsPage(),
          ),
        ),
      ),
    );
  }
}

class _AppWeightUnitsRow extends StatelessWidget {
  const _AppWeightUnitsRow();

  @override
  Widget build(BuildContext context) {
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final onChanged = context.read<SettingsController>().setUnit;
    final title = Text(tr('Weight units'), style: _subheading);
    final subtitle = Text(
      tr('App default'),
      style: context.secondaryText,
    );
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: 2),
          subtitle,
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<WeightUnit>(
            values: WeightUnit.values,
            selected: unit,
            labelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
            shortLabelOf: (u) => u.label,
            onChanged: onChanged,
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: 2),
              subtitle,
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 140,
          child: GlassSegmented<WeightUnit>(
            values: WeightUnit.values,
            selected: unit,
            labelOf: (u) => u.label,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _DaysPerWeekControl extends StatelessWidget {
  const _DaysPerWeekControl();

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
    final days = context.select<TrainingProfile, int>((t) => t.daysPerWeek);
    final goal = context.select<GoalStore, Goal?>((g) => g.weekly);
    final caption = TextStyle(color: p.textSecondary, fontSize: 13);
    String daysLabel(int d) => tr('{0} a week', [plural(d, 'day')]);
    final ownGoal = goal != null && goal.targetValue.round() != days;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(child: Text(tr('Days per week'), style: _subheading)),
              Text(
                plural(days, 'day'),
                style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        Text(
          ownGoal
              ? tr('Matches plans to your schedule ({0} goal)', [plural(goal.targetValue.round(), 'workout')])
              : tr('Sets your weekly goal and plans'),
          style: caption,
        ),
        if (ownGoal)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AdaptiveTextButton(
              label: tr('Edit weekly goal'),
              onPressed: () => showGoalForm(context, goal: goal),
            ),
          ),
        MergeSemantics(
          child: Semantics(
            label: tr('Days per week'),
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
      ],
    );
  }
}

class _RateEachSetControl extends StatelessWidget {
  const _RateEachSetControl();

  static const _scales = [
    EffortScale.rpe,
    EffortScale.rir,
    EffortScale.simple,
    EffortScale.off,
  ];

  @override
  Widget build(BuildContext context) {
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final onChanged = context.read<SettingsController>().setEffortScale;
    final title = Text(tr('Rate each set'), style: _subheading);
    final guide = scale == EffortScale.off
        ? null
        : AdaptiveTextButton(
            label: switch (scale) {
              EffortScale.rir => tr('RIR guide'),
              EffortScale.simple => tr('Effort guide'),
              _ => tr('RPE guide'),
            },
            onPressed: () => showEffortGuide(context, scale),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (guide != null && isLargeText(context)) ...[
          title,
          Align(alignment: AlignmentDirectional.centerStart, child: guide),
        ] else
          Row(
            children: [
              Expanded(child: title),
              ?guide,
            ],
          ),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, c) {
            final style = DefaultTextStyle.of(context).style.copyWith(fontWeight: FontWeight.w600);
            var widest = 0.0;
            for (final s in _scales) {
              final painter = TextPainter(
                text: TextSpan(text: effortScaleLabel(s), style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              widest = math.max(widest, painter.width);
              painter.dispose();
            }
            final fits = !isLargeText(context) &&
                widest + AppSpacing.md <= (c.maxWidth - 8) / _scales.length;
            if (fits) {
              return GlassSegmented<EffortScale>(
                values: _scales,
                selected: scale,
                labelOf: effortScaleLabel,
                onChanged: onChanged,
              );
            }
            return Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final s in _scales)
                  GlassChip(
                    label: effortScaleLabel(s),
                    selected: s == scale,
                    onTap: () => onChanged(s),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
