import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/experience_level.dart';
import '../../screens/settings_screen.dart' show SettingsPageScaffold;
import '../../services/prefill_policy.dart';
import '../../services/rest_permission_flow.dart' show kRestAlertsTitle;
import '../../state/active_session_controller.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../rest_timer_settings.dart';
import '../../l10n/l10n.dart';

/// The list's "Workout settings" (H11, Hevy's §2.15 sheet, scoped to ours),
/// in two parts. First the app's settings, the same as in Settings: how
/// sets are rated, what rows pre-fill from, rest alerts (with what the
/// phone allows them, never its prompt), the one-line rest bar (H7's
/// "Compact rest bar"), Rest timer's whole page (sound, vibration, the lock
/// screen, the times) over the workout, and keeping the screen awake (H22,
/// in Settings › Workout too). Then "This screen": the plates on the bar
/// and the set dock folded to its Log row, how the workout screen was left
/// (`session.*`, which a backup leaves out), each also switched where it
/// is. All apply to this workout at once.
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

/// "Keep screen awake" (`settings.keepScreenAwake`), here and in Settings ›
/// Workout.
const keepScreenAwakeTitle = 'Keep screen awake';
const keepScreenAwakeDetail = 'The screen stays on while a workout is open';

class _WorkoutSettings extends StatelessWidget {
  const _WorkoutSettings();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final c = context.read<ActiveSessionController>();
    Widget heading(String title, String detail) => Padding(
          padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.sm),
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
          toggle(tr(kRestAlertsTitle), tr('Even with the phone locked'), settings.restAlerts, settings.setRestAlerts),
          // With notifications not allowed, it says so (and blocked, offers
          // the phone's settings), never with the OS prompt.
          const RestAlertStatusLine(),
          toggle(tr(compactRestBarTitle), tr(compactRestBarDetail), settings.compactRestBar, settings.setCompactRestBar),
          const _RestTimerRow(),
          toggle(tr(keepScreenAwakeTitle), tr(keepScreenAwakeDetail), settings.keepScreenAwake,
              settings.setKeepScreenAwake),
          // Not in Settings: how this screen was left, each switched where
          // it is too.
          const SizedBox(height: AppSpacing.lg),
          heading(tr('This screen'),
              tr('Remembered on this phone. Tapping the plates, or the arrow beside Log, switches them too.')),
          toggle(tr('Draw the plates on the bar'), tr('On barbell lifts; off shows them as one line'),
              settings.platesExpanded, settings.setPlatesExpanded),
          toggle(tr(compactDockTitle), tr(compactDockDetail), settings.compactDock, settings.setCompactDock),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}

/// "Rest timer ›": Settings › Rest timer over the workout
/// ([RestTimerSettings.inWorkout]), for the sound, vibration and lock-screen
/// switches a lifter wants on the gym floor; Back comes back to the sheet,
/// the workout and its rest going on underneath.
class _RestTimerRow extends StatelessWidget {
  const _RestTimerRow();

  void _open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (context) => SettingsPageScaffold(
          title: tr('Rest timer'),
          child: ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xxl,
            ),
            children: [
              // Changing "Default rest" doesn't change this exercise's.
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
                child: Text(tr('For every workout. This exercise\'s rest is on its card.'),
                    style: context.secondaryText),
              ),
              const RestTimerSettings(inWorkout: true),
            ],
          ),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // A ListTile as the switches are: 48 dp at least, a button to screen
    // readers, and the chevron turns with the text in Arabic.
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Rest timer')),
        subtitle: Text(tr('Sound, vibration, lock screen'), style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
        trailing: Icon(Icons.chevron_right_rounded, color: p.textSecondary),
        onTap: () => _open(context),
      ),
    );
  }
}
