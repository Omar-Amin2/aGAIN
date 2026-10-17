import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/experience_level.dart';
import '../../services/prefill_policy.dart';
import '../../services/rest_alert_service.dart' show RestAlerts;
import '../../services/rest_permission_flow.dart' show kRestAlertsTitle;
import '../../state/active_session_controller.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../../l10n/l10n.dart';

/// The list's "Workout settings" (H11, Hevy's §2.15 sheet, scoped to ours):
/// rest alerts, how sets are rated, what rows pre-fill from, the plates on
/// the bar, the one-line rest bar (H7's "Compact rest bar"), the set dock
/// folded to its Log row and keeping the screen awake (H22). They are the
/// app's settings, the same as in Settings, and apply to this workout at
/// once.
Future<void> showWorkoutSettings(BuildContext context, ActiveSessionController c) => showGlassSheet<void>(
      context,
      builder: (_) => ChangeNotifierProvider.value(value: c, child: const _WorkoutSettings()),
    );

/// "Compact rest bar" (`settings.compactRestBar`), here and in Settings ›
/// Rest timer.
const compactRestBarTitle = 'Compact rest bar';
const compactRestBarDetail = 'The rest as one line: −15, the time, +15, Skip';

/// The dock folded to its Log row (`session.compactDock`); the dock's own
/// ⌄ / ⌃ switches it too.
const compactDockTitle = 'Compact set controls';
const compactDockDetail = 'Only Log and Undo at the bottom; ✓ in the table logs too';

class _WorkoutSettings extends StatelessWidget {
  const _WorkoutSettings();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final c = context.read<ActiveSessionController>();
    Widget heading(String title, String detail) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(detail, style: TextStyle(fontSize: 13, color: p.textSecondary)),
            ],
          ),
        );
    Widget toggle(String title, String detail, bool value, ValueChanged<bool> onChanged) => Material(
          type: MaterialType.transparency,
          child: SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            activeTrackColor: p.success,
            title: Text(title),
            subtitle: Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
            value: value,
            onChanged: onChanged,
          ),
        );

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Workout settings'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('The same as in Settings; changes apply now.'), style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          heading(tr('Rate each set'), tr('RPE 6–10, reps in reserve, or Easy / Good / Hard.')),
          GlassSegmented<EffortScale>(
            values: const [EffortScale.rpe, EffortScale.rir, EffortScale.simple, EffortScale.off],
            selected: settings.effortScale,
            labelOf: (s) => switch (s) {
              EffortScale.rpe => tr('RPE'),
              EffortScale.rir => tr('RIR'),
              EffortScale.simple => tr('Feel'),
              EffortScale.off => tr('Off'),
            },
            onChanged: settings.setEffortScale,
          ),
          const SizedBox(height: AppSpacing.lg),
          heading(tr('Pre-fill sets from'), tr('What the rows you haven\'t logged show.')),
          GlassSegmented<PrefillFrom>(
            values: PrefillFrom.values,
            selected: settings.prefillFrom,
            labelOf: prefillFromLabel,
            onChanged: (from) {
              c.prefillFrom = from;
              settings.setPrefillFrom(from);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          _RestAlertsRow(toggle: toggle),
          toggle(tr('Draw the plates on the bar'), tr('On barbell lifts; off shows them as one line'),
              settings.platesExpanded, settings.setPlatesExpanded),
          toggle(tr(compactRestBarTitle), tr(compactRestBarDetail), settings.compactRestBar, settings.setCompactRestBar),
          toggle(tr(compactDockTitle), tr(compactDockDetail), settings.compactDock, settings.setCompactDock),
          toggle(tr('Keep screen awake'), tr('The screen stays on while a workout is open'),
              settings.keepScreenAwake, settings.setKeepScreenAwake),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}

/// "Alert when rest ends", and while the phone has notifications blocked
/// (read as the sheet opens, and again after Open settings) the line
/// Settings shows for it, with Open settings: where a lifter mid-workout
/// looks after a rest ended in silence, never shown unasked.
class _RestAlertsRow extends StatefulWidget {
  const _RestAlertsRow({required this.toggle});

  final Widget Function(String title, String detail, bool value, ValueChanged<bool> onChanged) toggle;

  @override
  State<_RestAlertsRow> createState() => _RestAlertsRowState();
}

class _RestAlertsRowState extends State<_RestAlertsRow> {
  /// The phone blocks the app's notifications (false or null: allowed, or
  /// it couldn't say).
  bool _blocked = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final alerts = context.read<RestAlerts?>();
    if (alerts == null) return;
    try {
      final status = await alerts.refreshPermissions();
      if (mounted) setState(() => _blocked = status.notifications == false);
    } catch (e) {
      debugPrint('Couldn\'t read the rest alert permissions: $e');
    }
  }

  Future<void> _openSettings() async {
    await context.read<RestAlerts?>()?.openNotificationSettings();
    if (mounted) await _read();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final blocked = _blocked && settings.restAlerts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.toggle(
          tr(kRestAlertsTitle),
          blocked ? tr('Blocked in the phone\'s settings, so rest alerts won\'t show.') : tr('Even with the phone locked'),
          settings.restAlerts,
          settings.setRestAlerts,
        ),
        if (blocked)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _openSettings,
              style: TextButton.styleFrom(foregroundColor: p.accentText, minimumSize: const Size(48, 48)),
              child: Text(tr('Open settings')),
            ),
          ),
      ],
    );
  }
}
