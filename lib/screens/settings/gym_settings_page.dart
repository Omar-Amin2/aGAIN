import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/pro_features.dart';
import '../../config/training_limits.dart';
import '../../l10n/l10n.dart';
import '../../models/experience_level.dart';
import '../../models/gym_profile.dart';
import '../../services/upsell_policy.dart';
import '../../state/pro_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/rename_sheet.dart';
import '../../widgets/settings_primitives.dart';
import '../../widgets/undo_snack.dart';

/// Opens Gyms & equipment (`'/settings/gyms'`).
Future<void> openGymSettings(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings/gyms'),
        builder: (_) => const GymSettingsScreen(),
      ),
    );

/// Settings › Workout entry row for Gyms & equipment.
class GymSettingsEntry extends StatelessWidget {
  const GymSettingsEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final training = context.watch<TrainingProfile>();
    final workoutUnit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final activeGym = training.gyms.where((g) => g.id == training.activeGymId).firstOrNull;
    final salesOpen = context.select<ProController, bool>((c) => c.salesOpen);
    final gymName = activeGym?.name ?? (salesOpen ? tr('My gym') : null);
    final unitText = training.gymUnit == null
        ? tr('{0} (app)', [workoutUnit.label])
        : workoutUnit.label;
    final summary = [
      ?gymName,
      training.equipment.label,
      unitText,
    ].join(' · ');
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: SettingsRow(
        icon: Icons.fitness_center_rounded,
        title: tr('Gyms & equipment'),
        subtitle: summary,
        onTap: () => openGymSettings(context),
      ),
    );
  }
}

/// Dedicated sub-screen for gym profiles, per-gym weight units, equipment
/// access, and weight steps (`'/settings/gyms'`).
class GymSettingsScreen extends StatelessWidget {
  const GymSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (appUnit, workoutUnit) = context.select<SettingsController, (WeightUnit, WeightUnit)>(
      (s) => (s.unit, s.workoutUnit),
    );
    final salesOpen = context.select<ProController, bool>((c) => c.salesOpen);
    final gymName = salesOpen
        ? context.select<TrainingProfile, String>((t) {
            final activeId = t.activeGymId;
            return t.gyms.where((g) => g.id == activeId).firstOrNull?.name ?? tr('My gym');
          })
        : null;

    return SettingsPageScaffold(
      title: tr('Gyms & equipment'),
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.gutter,
          AppSpacing.sm,
          AppSpacing.gutter,
          AppSpacing.xxl,
        ),
        children: [
          if (salesOpen) ...[
            SectionLabel(tr('Your gyms')),
            const GlassPanel(child: _GymsSection()),
          ],
          if (salesOpen)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: AppSpacing.cardInset,
                top: AppSpacing.lg,
                bottom: AppSpacing.sm,
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  Text(
                    tr('Gym setup'),
                    style: AppType.title(22, color: p.textPrimary),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      border: Border.all(color: p.accent.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      tr('For: {0}', [gymName!]),
                      style: TextStyle(color: p.accentText, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            )
          else
            SectionLabel(tr('Gym setup')),
          _GymSetupCard(
            appUnit: appUnit,
            effectiveUnit: workoutUnit,
            gymName: gymName,
          ),
        ],
      ),
    );
  }
}

enum _GymUnitChoice { appDefault, kg, lb }

class _GymSetupCard extends StatelessWidget {
  const _GymSetupCard({
    required this.appUnit,
    required this.effectiveUnit,
    this.gymName,
  });

  final WeightUnit appUnit;
  final WeightUnit effectiveUnit;
  final String? gymName;

  static const _subheadingStyle = TextStyle(fontWeight: FontWeight.w600, fontSize: 15);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final caption = TextStyle(color: p.textSecondary, fontSize: 13);
    final (gymUnit, equipment, dumbbellKg, machineKg) =
        context.select<TrainingProfile, (WeightUnit?, EquipmentAccess, double, double)>(
      (t) => (t.gymUnit, t.equipment, t.dumbbellStepKg, t.machineStepKg),
    );
    final training = context.read<TrainingProfile>();
    final selectedUnit = switch (gymUnit) {
      null => _GymUnitChoice.appDefault,
      WeightUnit.kg => _GymUnitChoice.kg,
      WeightUnit.lb => _GymUnitChoice.lb,
    };

    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Weight unit'), style: _subheadingStyle),
          const SizedBox(height: AppSpacing.sm),
          GlassSegmented<_GymUnitChoice>(
            values: _GymUnitChoice.values,
            selected: selectedUnit,
            labelOf: (c) => switch (c) {
              _GymUnitChoice.appDefault => tr('App ({0})', [appUnit.label]),
              _GymUnitChoice.kg => tr('Kilograms (kg)'),
              _GymUnitChoice.lb => tr('Pounds (lb)'),
            },
            shortLabelOf: (c) => switch (c) {
              _GymUnitChoice.appDefault => tr('App'),
              _GymUnitChoice.kg => WeightUnit.kg.label,
              _GymUnitChoice.lb => WeightUnit.lb.label,
            },
            onChanged: (c) => training.setGymUnit(switch (c) {
              _GymUnitChoice.appDefault => null,
              _GymUnitChoice.kg => WeightUnit.kg,
              _GymUnitChoice.lb => WeightUnit.lb,
            }),
          ),
          Divider(height: AppSpacing.xl, color: p.glassBorder),
          Text(tr('Equipment'), style: _subheadingStyle),
          const SizedBox(height: 2),
          Text(tr('Filters plans and exercise swaps'), style: caption),
          const SizedBox(height: AppSpacing.sm),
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
                selected: equipment,
                labelOf: (e) => e.label,
                onChanged: training.setEquipment,
              );
            }
            return Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final e in EquipmentAccess.values)
                  GlassChip(
                    label: e.label,
                    selected: e == equipment,
                    onTap: () => training.setEquipment(e),
                  ),
              ],
            );
          }),
          Divider(height: AppSpacing.xl, color: p.glassBorder),
          Text(tr('Weight steps'), style: _subheadingStyle),
          const SizedBox(height: 2),
          Text(tr('Increment size for suggestions and + / −'), style: caption),
          const SizedBox(height: AppSpacing.sm),
          if (effectiveUnit == WeightUnit.kg) ...[
            _StepRow(
              label: tr('Dumbbells'),
              options: StepPrefs.dumbbellOptions,
              selected: dumbbellKg,
              onChanged: training.setDumbbellStepKg,
            ),
            const SizedBox(height: AppSpacing.sm),
            _StepRow(
              label: tr('Machines and cables'),
              options: StepPrefs.machineOptions,
              selected: machineKg,
              onChanged: training.setMachineStepKg,
            ),
          ] else
            Text(
              tr('In pounds, dumbbells move 5 lb and machines and cables 10 lb.'),
              style: context.secondaryText,
            ),
        ],
      ),
    );
  }
}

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
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [Text(label), const SizedBox(height: AppSpacing.xs), control],
      );
    }
    return Row(
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(width: 168, child: control),
      ],
    );
  }
}

class _GymsSection extends StatelessWidget {
  const _GymsSection();

  Widget _specsRows(
    BuildContext context, {
    required EquipmentAccess equipment,
    required double dumbbellKg,
    required double machineKg,
    required WeightUnit effectiveUnit,
    WeightUnit? gymUnit,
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
        row(
          tr('Weight unit'),
          gymUnit == null ? tr('App ({0})', [effectiveUnit.label]) : gymUnit.label,
        ),
        row(tr('Equipment'), equipment.label),
        if (effectiveUnit == WeightUnit.kg) ...[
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

  Future<void> _showCurrentGym(BuildContext context) => showGlassSheet<void>(
        context,
        builder: (sheet) {
          final p = sheet.palette;
          final training = sheet.read<TrainingProfile>();
          final unit = sheet.read<SettingsController>().workoutUnit;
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
                effectiveUnit: unit,
                gymUnit: training.gymUnit,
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

  Future<void> _view(BuildContext context, GymProfile gym) => showGlassSheet<void>(
        context,
        builder: (sheet) {
          final p = sheet.palette;
          final appUnit = sheet.read<SettingsController>().unit;
          final effectiveUnit = gym.unit ?? appUnit;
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
                effectiveUnit: effectiveUnit,
                gymUnit: gym.unit,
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
    final appUnit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final gyms = training.gyms;
    final active = training.activeGymId;
    final canAdd = gyms.length < GymProfile.max;
    final actions = Wrap(
      spacing: AppSpacing.xs,
      children: [
        if (canAdd) AdaptiveTextButton(label: tr('Add a gym'), onPressed: () => _add(context)),
        if (gyms.isNotEmpty) AdaptiveTextButton(label: tr('Manage gyms'), onPressed: () => _manage(context)),
      ],
    );

    final titleRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            tr('Gyms'),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (!isPro) ...[
          const SizedBox(width: AppSpacing.sm),
          const ProBadge(),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isLargeText(context)) ...[
          titleRow,
          actions,
        ] else
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              titleRow,
              actions,
            ],
          ),
        Text(
          tr('Saves units, equipment & steps per gym'),
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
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
                  _activeChip(
                    context,
                    '${g.name} · ${(g.unit ?? appUnit).label}',
                    () => _manage(context),
                  )
                else
                  GlassChip(
                    label: '${g.name} · ${(g.unit ?? appUnit).label}',
                    selected: false,
                    onTap: isPro ? () => training.switchGym(g.id) : () => _view(context, g),
                  ),
          ],
        ),
      ],
    );
  }
}
