import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/feature.dart';
import '../services/rest_alert_service.dart';
import '../services/rest_permission_flow.dart';
import '../state/live_workout.dart';
import '../state/rest_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/app_platform.dart';
import 'buttons.dart';
import 'common.dart';
import 'feature_gate.dart';
import 'glass.dart';
import 'rest_plan_strip.dart';
import 'session/workout_settings_sheet.dart' show compactRestBarDetail, compactRestBarTitle;

/// What "Before next exercise" does after an exercise's last set
/// (`training.restBeforeNextSeconds`): the rest between its sets (no key),
/// none (0), or a time of its own.
enum _NextMode { same, off, custom }

/// What the OS lets rest alerts do, as the status line under "Alert when
/// rest ends" says it.
enum _AlertStatus {
  /// The OS can't say (the alert service didn't start): no line.
  unknown,
  allowed,

  /// Asked before and refused, or turned off since: only the phone's
  /// settings can turn them on again (the OS never asks twice).
  blocked,

  /// Off because nobody asked yet (Android 13+, iOS before the prompt).
  notAsked,
}

/// Settings › Rest timer (roadmap §3.12, above Appearance), in this order:
///
/// 1. **Rest timer**, the master switch (`settings.restTimersEnabled`).
///    Rows 2–7 are greyed out while it is off. Turned off mid-rest, the
///    rest under way ends and its alert goes: a minimised workout's through
///    `LiveWorkout`, a rest an earlier run left through
///    [applyRestSwitchesToLeftRest].
/// 2. **Default rest** for new routine exercises and freeform workouts:
///    one value for Beginners (`Feature.restControls` off), "Big lifts"
///    and "Other exercises" otherwise (`training.restCompoundSeconds`,
///    `training.restOtherSeconds`).
/// 3. **Warm-up rest** (`training.warmupRestSeconds`).
/// 4. **Before next exercise**: Same as sets (no key) / Off (0) / Custom.
/// 5. **Alert when rest ends** (`settings.restAlerts`), with a status line
///    from [RestAlerts.refreshPermissions]: allowed, blocked in the phone's
///    settings (with a way there), or not asked yet (with [Allow], through
///    [RestPermissionFlow], so the prompt is still offered at most once
///    across this row, the workout's card and onboarding).
/// 6. **Exact timing**, Android only ([AppPlatform.isAndroid]) and only
///    where the phone has the switch: the one place besides the cards that
///    opens Alarms & reminders ([RestPermissionFlow.requestExact]).
/// 7. **Lock-screen countdown** (`settings.restLockScreen`), Android only:
///    the countdown is an Android notification; iOS has none before P8's
///    Live Activity.
/// 8. **Compact rest bar** (`settings.compactRestBar`, hevy-reference H7):
///    the workout's rest as one line. Never greyed out: a rest started by
///    hand with the timer off shows in the panel too.
///
/// Each value opens the shared rest picker ([showRestPicker]: the
/// `RestStepper(allowOff)`, the presets and Done), as a builder box does.
///
/// The permissions are read when the section opens and again whenever the
/// app comes back ([WidgetsBindingObserver]), e.g. from the phone's
/// settings after "Open settings".
class RestTimerSettings extends StatefulWidget {
  const RestTimerSettings({super.key});

  @override
  State<RestTimerSettings> createState() => _RestTimerSettingsState();
}

class _RestTimerSettingsState extends State<RestTimerSettings> with WidgetsBindingObserver {
  /// What the OS allowed when last read; null until the first read is back.
  RestPermissionStatus? _status;

  /// Only the newest read is shown, however the reads finish.
  int _reads = 0;

  /// A prompt or a settings page is up: the buttons wait.
  bool _busy = false;

  /// The custom "Before next exercise" time in use before Same as sets or
  /// Off was picked, so going back to Custom brings it back.
  int? _lastCustom;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the phone's settings (or anywhere): they may have changed.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final alerts = context.read<RestAlerts?>();
    if (alerts == null) return;
    final read = ++_reads;
    RestPermissionStatus status;
    try {
      status = await alerts.refreshPermissions();
    } catch (e) {
      debugPrint('Couldn\'t read the rest alert permissions: $e');
      status = RestPermissionStatus.unknown;
    }
    if (!mounted || read != _reads) return;
    setState(() => _status = status);
  }

  /// Runs a step that shows a prompt or a settings page, then reads the
  /// permissions again.
  Future<void> _ask(Future<void> Function() step) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await step();
    } catch (e) {
      debugPrint('Rest alert permission: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _refresh();
  }

  /// The OS prompt, unless it was offered before (anywhere) or alerts are
  /// off: the flow decides, and marks it offered.
  Future<void> _allowNotifications() => _ask(() async {
    await context.read<RestPermissionFlow?>()?.run();
  });

  Future<void> _openNotificationSettings() => _ask(() async {
    await context.read<RestAlerts?>()?.openNotificationSettings();
  });

  Future<void> _allowExact() => _ask(() async {
    await context.read<RestPermissionFlow?>()?.requestExact();
  });

  Future<void> _setTimers(bool on) async {
    await context.read<SettingsController>().setRestTimersEnabled(on);
    await _settleLeftRest();
  }

  Future<void> _setAlerts(bool on) async {
    final settings = context.read<SettingsController>();
    final flow = context.read<RestPermissionFlow?>();
    await settings.setRestAlerts(on);
    await _settleLeftRest();
    // Turned on by the lifter and never asked (a card put away with Not
    // now asked nothing): the prompt belongs here.
    if (on && mounted && flow != null && !flow.asked) await _allowNotifications();
  }

  /// A rest an earlier run left (the app closed mid-rest, its workout not
  /// opened since) has no timer to follow the switches; a minimised one's
  /// follows them through `LiveWorkout`.
  Future<void> _settleLeftRest() async {
    if (!mounted || (context.read<LiveWorkout?>()?.keeping ?? false)) return;
    final alerts = context.read<RestAlerts?>();
    if (alerts == null) return;
    final settings = context.read<SettingsController>();
    await applyRestSwitchesToLeftRest(
      alerts: alerts,
      store: settings.rest,
      timersEnabled: settings.restTimersEnabled,
      alertsEnabled: settings.restAlerts,
    );
  }

  /// Blocked only once the OS prompt has been shown: before that (never
  /// asked, or the workout's card put away with Not now) the phone has
  /// nothing to turn on, so the line offers the prompt.
  _AlertStatus _alertStatus(SettingsController settings) {
    final allowed = _status?.notifications;
    if (allowed == null) return _AlertStatus.unknown;
    if (allowed) return _AlertStatus.allowed;
    return settings.rest.permissionAsked ? _AlertStatus.blocked : _AlertStatus.notAsked;
  }

  void _setNextMode(TrainingProfile training, _NextMode mode) {
    final current = training.restBeforeNextSeconds;
    if (current != null && current > RestLimits.off) _lastCustom = current;
    switch (mode) {
      case _NextMode.same:
        training.setRestBeforeNextSeconds(null);
      case _NextMode.off:
        training.setRestBeforeNextSeconds(RestLimits.off);
      case _NextMode.custom:
        // The time last chosen here, else at least a big lift's rest:
        // moving to the next station takes longer than a set does.
        final seed = _lastCustom ?? training.restCompoundSeconds;
        training.setRestBeforeNextSeconds(seed > RestLimits.off ? seed : RestLimits.fallback);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final training = context.watch<TrainingProfile>();
    final perKind = context.feature(Feature.restControls);
    final on = settings.restTimersEnabled;
    final alertsOn = settings.restAlerts;
    final before = training.restBeforeNextSeconds;
    final nextMode = before == null
        ? _NextMode.same
        : before <= RestLimits.off
        ? _NextMode.off
        : _NextMode.custom;
    final compound = training.restCompoundSeconds;
    final other = training.restOtherSeconds;
    final android = AppPlatform.isAndroid;
    final exact = _status?.exact;
    final detail = TextStyle(fontSize: 13, color: on ? p.textSecondary : p.textDisabled);
    final heading = TextStyle(fontWeight: FontWeight.w600, color: on ? null : p.textDisabled);

    Widget gap([double h = AppSpacing.md]) => SizedBox(height: h);

    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. The master switch.
          _Switch(
            title: 'Rest timer',
            subtitle: on
                ? 'Starts by itself after each set you log'
                : 'Off: no rest starts by itself. The hourglass in a workout still starts one.',
            value: on,
            onChanged: _setTimers,
          ),
          gap(AppSpacing.sm),

          // 2. Default rest.
          if (perKind) ...[
            Text('Default rest', style: heading),
            const SizedBox(height: 2),
            Text('For new routines and freeform workouts.', style: detail),
            _RestValueRow(
              label: 'Big lifts',
              detail: 'Squats, presses, rows and other compound lifts',
              seconds: compound,
              pickerTitle: 'Default rest for big lifts',
              // A default of Off would leave the header's hourglass with
              // nothing to start (design/rest.md §7: a plain stepper).
              allowOff: false,
              enabled: on,
              onChanged: (v) => training.setRest(compound: v),
            ),
            _RestValueRow(
              label: 'Other exercises',
              seconds: other,
              pickerTitle: 'Default rest for other exercises',
              allowOff: false,
              enabled: on,
              onChanged: (v) => training.setRest(other: v),
            ),
          ] else ...[
            _RestValueRow(
              label: 'Default rest',
              emphasis: true,
              detail: 'For new routines and freeform workouts',
              seconds: other,
              pickerTitle: 'Default rest',
              allowOff: false,
              enabled: on,
              // One value: big lifts rest the same.
              onChanged: (v) => training.setRest(compound: v, other: v),
            ),
            // Hidden doesn't mean deleted (roadmap §4.1): a big-lift rest
            // set before (at another level) still applies, so it shows.
            if (compound != other)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Text('Big lifts rest ${restText(compound)}. Changing this sets both.', style: detail),
              ),
          ],

          // 3. Warm-up rest.
          _RestValueRow(
            label: 'Warm-up rest',
            emphasis: true,
            detail: 'After a warm-up set, and never longer than the rest between sets',
            seconds: training.warmupRestSeconds,
            pickerTitle: 'Warm-up rest',
            enabled: on,
            onChanged: training.setWarmupRestSeconds,
          ),
          gap(),

          // 4. Before next exercise.
          Text('Before next exercise', style: heading),
          const SizedBox(height: 2),
          Text('After an exercise\'s last set.', style: detail),
          gap(AppSpacing.sm),
          _NextModePicker(selected: nextMode, onChanged: on ? (m) => _setNextMode(training, m) : null),
          if (nextMode == _NextMode.custom)
            _RestValueRow(
              label: 'Rest',
              seconds: before!,
              semanticLabel: 'Rest before the next exercise',
              pickerTitle: 'Rest before the next exercise',
              allowOff: false,
              enabled: on,
              onChanged: training.setRestBeforeNextSeconds,
            ),
          gap(AppSpacing.sm),

          // 5. The alert, and what the phone allows it.
          _Switch(
            title: 'Alert when rest ends',
            subtitle: 'Even with the phone locked',
            value: alertsOn,
            onChanged: on ? _setAlerts : null,
          ),
          if (on && alertsOn) _alertLine(settings),

          // 6. Exact timing: Android 12+, where the phone has the switch.
          if (android && exact != null) ...[
            gap(AppSpacing.sm),
            _ExactRow(allowed: exact, enabled: on && alertsOn, busy: _busy, onAllow: _allowExact),
          ],

          // 7. The lock-screen countdown (an Android notification).
          if (android) ...[
            gap(AppSpacing.sm),
            _Switch(
              title: 'Lock-screen countdown',
              subtitle: 'The time left in your rest, on the lock screen',
              value: settings.restLockScreen,
              onChanged: on ? settings.setRestLockScreen : null,
            ),
          ],

          // 8. The workout's rest panel as Hevy's one line (H7).
          gap(AppSpacing.sm),
          _Switch(
            title: compactRestBarTitle,
            subtitle: compactRestBarDetail,
            value: settings.compactRestBar,
            onChanged: settings.setCompactRestBar,
          ),
        ],
      ),
    );
  }

  Widget _alertLine(SettingsController settings) {
    final p = context.palette;
    return switch (_alertStatus(settings)) {
      _AlertStatus.unknown => const SizedBox.shrink(),
      _AlertStatus.allowed => _StatusLine(
        icon: Icons.check_circle_outline_rounded,
        iconColor: p.successText,
        text: 'Notifications are on for this app.',
      ),
      _AlertStatus.blocked => _StatusLine(
        icon: Icons.notifications_off_outlined,
        iconColor: p.warningText,
        text: 'Blocked in the phone\'s settings, so rest alerts won\'t show.',
        action: 'Open settings',
        onAction: _busy ? null : _openNotificationSettings,
      ),
      _AlertStatus.notAsked => _StatusLine(
        icon: Icons.notifications_none_rounded,
        iconColor: p.accentText,
        text: 'Not asked yet. Allow notifications to hear it with the phone locked.',
        action: 'Allow',
        onAction: _busy ? null : _allowNotifications,
      ),
    };
  }
}

/// A switch row as the rest of Settings has them; [onChanged] null greys
/// it out.
class _Switch extends StatelessWidget {
  const _Switch({required this.title, required this.subtitle, required this.value, required this.onChanged});

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onChanged != null;
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        activeTrackColor: p.success,
        title: Text(title),
        subtitle: Text(subtitle, style: TextStyle(color: enabled ? p.textSecondary : p.textDisabled, fontSize: 12.5)),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// One rest time: what it is for, and its value in a box that opens the
/// rest picker (the stepper, the presets, Done). One button to a screen
/// reader: "Big lifts, 2 minutes, change".
class _RestValueRow extends StatelessWidget {
  const _RestValueRow({
    required this.label,
    required this.seconds,
    required this.pickerTitle,
    required this.onChanged,
    this.detail,
    this.semanticLabel,
    this.allowOff = true,
    this.enabled = true,
    this.emphasis = false,
  });

  final String label;

  /// A setting of its own (bold, as the section's other headings), not one
  /// of a heading's values ("Big lifts" under "Default rest").
  final bool emphasis;
  final String? detail;
  final int seconds;
  final String pickerTitle;

  /// What a screen reader names it, when [label] alone doesn't say.
  final String? semanticLabel;
  final bool allowOff;
  final bool enabled;
  final ValueChanged<int> onChanged;

  Future<void> _pick(BuildContext context) async {
    final pick = await showRestPicker(
      context,
      title: pickerTitle,
      subtitle: detail,
      seconds: seconds,
      allowOff: allowOff,
    );
    final value = pick?.seconds;
    if (value != null && value != seconds) onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.sm);
    final detail = this.detail;
    final open = enabled ? () => _pick(context) : null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '${semanticLabel ?? label}, ${spokenRest(seconds)}, change',
      onTap: open,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: open,
          borderRadius: br,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            color: enabled ? p.textPrimary : p.textDisabled,
                            fontWeight: emphasis ? FontWeight.w600 : null,
                          ),
                        ),
                        if (detail != null)
                          Text(
                            detail,
                            style: TextStyle(color: enabled ? p.textSecondary : p.textDisabled, fontSize: 12.5),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  ConstrainedBox(
                    constraints: BoxConstraints(minWidth: RestBox.size.width, minHeight: 40),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.glassFill,
                        borderRadius: br,
                        border: Border.all(color: enabled ? p.controlBorder : p.glassBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Text(
                          restText(seconds),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          style: AppType.numeral(18, color: enabled ? p.textPrimary : p.textDisabled),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Same as sets / Off / Custom: a segmented button (Material 3's
/// `SegmentedButton`, through [GlassSegmented]), or, at large text, where
/// three segments would cut "Same as sets" short, the same choice as chips
/// that wrap.
class _NextModePicker extends StatelessWidget {
  const _NextModePicker({required this.selected, required this.onChanged});

  final _NextMode selected;
  final ValueChanged<_NextMode>? onChanged;

  static String _label(_NextMode m) => switch (m) {
    _NextMode.same => 'Same as sets',
    _NextMode.off => 'Off',
    _NextMode.custom => 'Custom',
  };

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    if (!isLargeText(context)) {
      return GlassSegmented<_NextMode>(
        values: _NextMode.values,
        selected: selected,
        labelOf: _label,
        onChanged: onChanged,
      );
    }
    return Wrap(
      spacing: AppSpacing.sm,
      children: [
        for (final m in _NextMode.values)
          GlassChip(label: _label(m), selected: m == selected, onTap: onChanged == null ? null : () => onChanged(m)),
      ],
    );
  }
}

/// A line under a row saying what the phone allows, with what to do about
/// it when there is something.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.icon, required this.iconColor, required this.text, this.action, this.onAction});

  final IconData icon;
  final Color iconColor;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final action = this.action;
    // Read as one: "Blocked in the phone's settings…, Open settings".
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 18, color: iconColor),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(text, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                ),
              ],
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: GlassButton(label: action, color: p.accentText, onPressed: onAction),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Exact timing" (Android 12+): on, or off with [Allow], which opens
/// Alarms & reminders. Without it Android may hold the alert back by
/// minutes; the countdown on screen stays exact either way.
class _ExactRow extends StatelessWidget {
  const _ExactRow({required this.allowed, required this.enabled, required this.busy, required this.onAllow});

  final bool allowed;
  final bool enabled;
  final bool busy;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // As the switch rows' titles (ListTile's).
          Text(
            'Exact timing',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: enabled ? p.textPrimary : p.textDisabled),
          ),
          const SizedBox(height: 2),
          Text(
            allowed ? 'On: alerts arrive on time.' : 'Off: alerts can be minutes late.',
            style: TextStyle(color: enabled ? p.textSecondary : p.textDisabled, fontSize: 12.5),
          ),
          if (!allowed) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: GlassButton(
                label: 'Allow',
                icon: Icons.alarm_on_outlined,
                color: p.accentText,
                onPressed: enabled && !busy ? onAllow : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
