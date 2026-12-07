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
    final settings = context.read<SettingsController>();
    final (unitPreset, unit, bodyWeightUnit, heightUnit, tapeUnit) =
        context.select<SettingsController, (UnitPreset, WeightUnit, WeightUnit, LengthUnit, LengthUnit)>(
      (s) => (s.unitPreset, s.unit, s.bodyWeightUnit, s.heightUnit, s.tapeUnit),
    );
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GlassSegmented<WeightUnit>(
                values: WeightUnit.values,
                selected: switch (unitPreset) {
                  UnitPreset.metric => WeightUnit.kg,
                  UnitPreset.imperial => WeightUnit.lb,
                  UnitPreset.custom => null,
                },
                labelOf: (u) => u == WeightUnit.kg ? tr('Metric') : tr('Imperial'),
                onChanged: settings.applyUnitPreset,
              ),
              if (unitPreset == UnitPreset.custom) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  tr('Custom · mixed units selected below'),
                  style: context.secondaryText.copyWith(color: p.accentText),
                ),
              ],
            ],
          ),
        ),
        SectionLabel(tr('Training')),
        GlassPanel(
          child: _UnitRow<WeightUnit>(
            title: tr('Workout weights'),
            subtitle: tr('Gyms and exercises can override this'),
            values: WeightUnit.values,
            selected: unit,
            labelOf: (u) => u.label,
            longLabelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
            onChanged: settings.setWorkoutWeightUnit,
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
                selected: bodyWeightUnit,
                labelOf: (u) => u.label,
                longLabelOf: (u) => u == WeightUnit.kg ? tr('Kilograms (kg)') : tr('Pounds (lb)'),
                onChanged: settings.setBodyWeightUnit,
              ),
              divider,
              _UnitRow<LengthUnit>(
                title: tr('Height'),
                values: LengthUnit.values,
                selected: heightUnit,
                labelOf: (u) => u.heightLabel,
                onChanged: settings.setHeightUnit,
              ),
              divider,
              _UnitRow<LengthUnit>(
                title: tr('Body measurements'),
                subtitle: tr('Waist, chest, arms and more'),
                values: LengthUnit.values,
                selected: tapeUnit,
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
