import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';

const _subheading = TextStyle(fontWeight: FontWeight.w600, fontSize: 15);

/// Centralized unit defaults under Settings › Units.
class UnitsSettingsPage extends StatelessWidget {
  const UnitsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final divider = Divider(height: AppSpacing.xl, color: p.glassBorder);

    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      children: [
        SectionLabel(tr('Preset')),
        GlassPanel(
          child: GlassSegmented<UnitPreset>(
            values: UnitPreset.values,
            selected: settings.unitPreset,
            labelOf: (preset) => switch (preset) {
              UnitPreset.metric => tr('Metric'),
              UnitPreset.imperial => tr('Imperial'),
              UnitPreset.custom => tr('Custom'),
            },
            onChanged: (preset) {
              if (preset == UnitPreset.metric) {
                settings.applyUnitPreset(WeightUnit.kg);
              } else if (preset == UnitPreset.imperial) {
                settings.applyUnitPreset(WeightUnit.lb);
              }
            },
          ),
        ),
        SectionLabel(tr('Training')),
        GlassPanel(
          child: _UnitRow<WeightUnit>(
            title: tr('Workout weights'),
            subtitle: tr('Gyms and exercises can override this'),
            values: WeightUnit.values,
            selected: settings.unit,
            labelOf: (u) => u.label,
            longLabelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
            onChanged: settings.setUnit,
          ),
        ),
        SectionLabel(tr('Body & measures')),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _UnitRow<WeightUnit>(
                title: tr('Body weight'),
                values: WeightUnit.values,
                selected: settings.bodyWeightUnit,
                labelOf: (u) => u.label,
                longLabelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
                onChanged: settings.setBodyWeightUnit,
              ),
              divider,
              _UnitRow<LengthUnit>(
                title: tr('Height'),
                values: LengthUnit.values,
                selected: settings.heightUnit,
                labelOf: (u) => u.heightLabel,
                onChanged: settings.setHeightUnit,
              ),
              divider,
              _UnitRow<LengthUnit>(
                title: tr('Body measurements'),
                subtitle: tr('Waist, chest, arms and more'),
                values: LengthUnit.values,
                selected: settings.tapeUnit,
                labelOf: (u) => u.label,
                onChanged: settings.setTapeUnit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UnitRow<T> extends StatelessWidget {
  const _UnitRow({
    required this.title,
    this.subtitle,
    required this.values,
    required this.selected,
    required this.labelOf,
    this.longLabelOf,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final String Function(T)? longLabelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final titleWidget = Text(title, style: _subheading);
    final subtitleWidget = subtitle == null ? null : Text(subtitle!, style: context.secondaryText);
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          titleWidget,
          if (subtitleWidget != null) ...[
            const SizedBox(height: 2),
            subtitleWidget,
          ],
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<T>(
            values: values,
            selected: selected,
            labelOf: longLabelOf ?? labelOf,
            shortLabelOf: longLabelOf == null ? null : labelOf,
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
              titleWidget,
              if (subtitleWidget != null) ...[
                const SizedBox(height: 2),
                subtitleWidget,
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 140,
          child: GlassSegmented<T>(
            values: values,
            selected: selected,
            labelOf: labelOf,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
