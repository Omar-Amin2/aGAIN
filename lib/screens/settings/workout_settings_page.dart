import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/experience_level.dart';
import '../../services/prefill_policy.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/common.dart';
import '../../widgets/effort_picker.dart' show showEffortGuide;
import '../../widgets/glass.dart';
import '../../widgets/session/workout_settings_sheet.dart' show keepScreenAwakeTitle;
import '../../widgets/week_start_setting.dart';
import '../training_settings_screen.dart';

/// Workout settings page under Settings › Workout.
class WorkoutSettingsPage extends StatelessWidget {
  const WorkoutSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: [
          SectionLabel(tr('Logging')),
          const _LoggingCard(),
          SectionLabel(tr('Training setup')),
          const TrainingSettingsEntry(),
          SectionLabel(tr('Calendar')),
          const GlassPanel(child: WeekStartSetting()),
        ],
      );
}

class _LoggingCard extends StatelessWidget {
  const _LoggingCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    const subheading = TextStyle(fontWeight: FontWeight.w600, fontSize: 15);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Weight units'), style: subheading),
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<WeightUnit>(
            values: WeightUnit.values,
            selected: settings.unit,
            labelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
            shortLabelOf: (u) => u.label,
            onChanged: settings.setUnit,
          ),
          const SizedBox(height: AppSpacing.lg),
          _RateEachSetControl(
            scale: settings.effortScale,
            onChanged: settings.setEffortScale,
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(tr('Pre-fill sets from'), style: subheading),
          const SizedBox(height: 2),
          Text(
            tr('What a routine\'s sets start at: your last workout, or its targets.'),
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<PrefillFrom>(
            values: PrefillFrom.values,
            selected: settings.prefillFrom,
            labelOf: prefillFromLabel,
            onChanged: settings.setPrefillFrom,
          ),
          Divider(height: AppSpacing.xl, color: p.glassBorder),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(tr(keepScreenAwakeTitle), style: subheading),
              value: settings.keepScreenAwake,
              onChanged: settings.setKeepScreenAwake,
            ),
          ),
          Divider(height: 1, color: p.glassBorder),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Count body weight in volume'), style: subheading),
              subtitle: Text(
                tr('Includes body weight on pull-ups, dips & push-ups.'),
                style: context.secondaryText,
              ),
              value: settings.bodyweightInVolume,
              onChanged: settings.setBodyweightInVolume,
            ),
          ),
        ],
      ),
    );
  }
}

class _RateEachSetControl extends StatelessWidget {
  const _RateEachSetControl({
    required this.scale,
    required this.onChanged,
  });

  final EffortScale scale;
  final ValueChanged<EffortScale> onChanged;

  static const _scales = [
    EffortScale.rpe,
    EffortScale.rir,
    EffortScale.simple,
    EffortScale.off,
  ];

  @override
  Widget build(BuildContext context) {
    final title = Text(tr('Rate each set'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15));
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
