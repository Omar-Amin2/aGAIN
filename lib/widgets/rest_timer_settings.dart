import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/feature.dart';
import '../services/live_activity_service.dart';
import '../services/rest_alert_service.dart';
import '../services/rest_permission_flow.dart';
import '../state/live_workout.dart';
import '../state/rest_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/app_platform.dart';
import 'adaptive.dart' show AdaptiveTextButton;
import 'buttons.dart';
import 'common.dart';
import 'feature_gate.dart';
import 'glass.dart';
import 'rest_plan_strip.dart';
import 'session/workout_settings_sheet.dart' show compactRestBarTitle;
import 'settings_primitives.dart';
import '../l10n/l10n.dart';

/// What "Before next exercise" does after an exercise's last set
/// (`training.restBeforeNextSeconds`): the rest between its sets (no key),
/// none (0), or a time of its own.
enum _NextMode { same, off, custom }

/// Which of [RestTimerSettings]' rows a page shows (owner, 22 Oct: the
/// rest-over sound was "buried under workout"): Settings › Workout has the
/// timer and its times ([times]: rows 1–4 and 10), Settings › Sounds &
/// alerts what the end of a rest does ([alerts]: rows 5–9), and the
/// workout's own sheet all of them.
enum RestRows { all, times, alerts }

/// iOS's row 9 ([RestTimerSettings]): the workout's lock-screen card.
const liveActivityTitle = 'Live Activity';
const liveActivityDetail = 'Your exercise, the next set and the rest countdown on the lock screen and in the '
    'Dynamic Island, with Complete set, −15, +15 and Skip on iOS 17 and later';

/// The rest timer's settings (roadmap §3.12), in this order, split between
/// two Settings pages by [rows]:
///
/// 1. **Rest timer**, the master switch (`settings.restTimersEnabled`).
///    Rows 2–4 are greyed out while it is off: with the timer off the
///    hourglass always starts [RestLimits.fallback], so they change no rest.
///    Rows 5–10 stay live, since a rest started by hand alerts, buzzes and
///    shows on the lock screen as they say. Turned off mid-rest, the rest
///    under way ends and its alert goes: a minimised workout's through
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
/// 6. **Sound** (`settings.restSound`, roadmap P7): a sheet of the five
///    bundled tones, the phone's own sound and none. A tap picks one and
///    plays it through the alert's own notification ([RestAlerts.previewSound];
///    H22: never an audio session). Greyed out with alerts off.
/// 7. **Vibrate** (`settings.restVibrate`): the timer's buzz in the app and,
///    on Android, the alert's channel. iOS vibrates its alerts as its own
///    settings say, which the subtitle tells. Then **Play on silent mode**
///    (`settings.restOnSilent`, [RestAlertSound.onSilent]): the sound on
///    the alarm stream (Android) or played by the app itself (iOS), over
///    the lifter's music without stopping it.
/// 8. **Exact timing**, Android only ([AppPlatform.isAndroid]) and only
///    where the phone has the switch: the one place besides the cards that
///    opens Alarms & reminders ([RestPermissionFlow.requestExact]).
/// 9. **The lock screen** (`settings.restLockScreen`). Android: the
///    "Workout on the lock screen", an ongoing notification for the whole
///    workout as iOS's card shows it: the next set and the rest counting
///    down with Complete set, +15 and Skip, or the workout's time with
///    Complete set; never greyed out either. With notifications off for the
///    app (blocked, or never asked), its status line says nothing shows,
///    with a way to the app's notification page.
///    iOS: the workout's "Live Activity" (P8), the card on the
///    lock screen and in the Dynamic Island with the exercise, the next set
///    and the rest countdown or the workout's time, and from iOS 17 Complete
///    set, −15, +15 and Skip; never greyed out, since it shows the workout with
///    the timer off too. Its status line says when the phone has Live
///    Activities off for the app (with a way to its page in Settings) or has
///    none (before iOS 16.1).
/// 10. **Compact rest bar** (`settings.compactRestBar`, hevy-reference H7):
///    the workout's rest as one line. Never greyed out: a rest started by
///    hand with the timer off shows in the panel too.
///
/// Each value opens the shared rest picker ([showRestPicker]: the
/// `RestStepper(allowOff)`, the presets and Done), as a builder box does.
///
/// The permissions are read when the section opens and again whenever the
/// app comes back ([WidgetsBindingObserver]), e.g. from the phone's
/// settings after "Open settings".
///
/// [inWorkout]: opened over a workout, from its Workout settings: nothing
/// shows the OS prompt there ([RestAlertStatusLine]), and the workout on
/// screen follows the switches itself.
class RestTimerSettings extends StatefulWidget {
  const RestTimerSettings({super.key, this.inWorkout = false, this.rows = RestRows.all});

  final bool inWorkout;
  final RestRows rows;

  @override
  State<RestTimerSettings> createState() => _RestTimerSettingsState();
}

class _RestTimerSettingsState extends State<RestTimerSettings> with WidgetsBindingObserver {
  /// What the OS allowed when last read; null until the first read is back.
  RestPermissionStatus? _status;

  /// iOS: whether the phone shows the app's Live Activities, when last
  /// read; [LiveActivityAvailability.unknown] until then.
  LiveActivityAvailability _cards = LiveActivityAvailability.unknown;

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
    unawaited(_refreshCards());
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

  /// Reads whether the phone shows the app's Live Activities (iOS).
  Future<void> _refreshCards() async {
    final service = context.read<LiveActivityService?>();
    if (service == null) return;
    final cards = await service.availability();
    if (mounted && cards != _cards) setState(() => _cards = cards);
  }

  Future<void> _openCardSettings() => _ask(() async {
    await context.read<LiveActivityService?>()?.openSettings();
  });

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
    await _settleLeftRest(timers: true);
  }

  Future<void> _setAlerts(bool on) async {
    final settings = context.read<SettingsController>();
    final flow = context.read<RestPermissionFlow?>();
    await settings.setRestAlerts(on);
    await _settleLeftRest();
    // Turned on by the lifter and never asked (a card put away with Not
    // now asked nothing): the prompt belongs here, but not over a workout.
    if (on && !widget.inWorkout && mounted && flow != null && !flow.asked) await _allowNotifications();
  }

  /// A rest an earlier run left (the app closed mid-rest, its workout not
  /// opened since) has no timer to follow the switches; a minimised one's
  /// follows them through `LiveWorkout`, and one on screen (this opened
  /// over it) through the workout screen. Only the timer switch itself
  /// ([timers]) ends it: with the timer off, a rest left is one started by
  /// hand, and the alert switch only takes its alarm down.
  Future<void> _settleLeftRest({bool timers = false}) async {
    if (!mounted) return;
    final live = context.read<LiveWorkout?>();
    if ((live?.keeping ?? false) || live?.onScreenId != null) return;
    final alerts = context.read<RestAlerts?>();
    if (alerts == null) return;
    final settings = context.read<SettingsController>();
    await applyRestSwitchesToLeftRest(
      alerts: alerts,
      store: settings.rest,
      timersEnabled: timers ? settings.restTimersEnabled : true,
      alertsEnabled: settings.restAlerts,
    );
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
    final ios = AppPlatform.isIOS;
    final exact = _status?.exact;
    final detail = TextStyle(fontSize: 13, color: on ? p.textSecondary : p.textDisabled);
    final heading = TextStyle(fontWeight: FontWeight.w600, color: on ? null : p.textDisabled);
    // A rest set here stays through a level change (decisions.md, P5), so
    // one that differs from the level's says so, with a way back. Compared
    // by value, not by "stored": a legacy install stores both, and a stored
    // value equal to the level's needs nothing said. Outside the value rows,
    // whose semantics are their label and time only.
    final level = training.effectiveLevel;
    final levelRest = training.levelRest;
    final ownRest = compound != levelRest.compound || other != levelRest.other;
    Widget levelDefault(int seconds) => Padding(
          padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.xs),
          child: Text(tr('{0} default: {1}', [level.label, restText(seconds)]), style: detail),
        );
    // Not "Reset to {level} defaults": that is Training's, for its switches
    // and scale (UX round 2: no two controls with one name).
    final useLevelRest = Align(
      alignment: AlignmentDirectional.centerStart,
      child: AdaptiveTextButton(
        label: tr('Use {0} rest', [level.label]),
        onPressed: on ? training.clearRest : null,
      ),
    );

    Widget gap([double h = AppSpacing.md]) => SizedBox(height: h);
    final times = widget.rows != RestRows.alerts;
    final alerts = widget.rows != RestRows.times;
    final showSectionHeaders = widget.rows == RestRows.all;

    final readinessItems = <PermissionReadinessItem>[
      if (alerts && !widget.inWorkout) ...[
        if (_status?.notifications == false && (alertsOn || (android && settings.restLockScreen)))
          if (alertsOn && !settings.rest.permissionAsked)
            PermissionReadinessItem(
              title: tr('Notifications'),
              detail: tr('Not asked yet. Allow notifications to hear it with the phone locked.'),
              actionLabel: tr('Allow'),
              onAction: _allowNotifications,
            )
          else
            PermissionReadinessItem(
              title: tr('Notifications'),
              detail: !alertsOn && android && settings.restLockScreen
                  ? tr('Notifications are off for this app, so the lock screen shows nothing.')
                  : tr('Blocked in the phone\'s settings, so rest alerts won\'t show.'),
              actionLabel: tr('Open settings'),
              onAction: _openNotificationSettings,
            ),
        if (android && alertsOn && exact == false)
          PermissionReadinessItem(
            title: tr('Exact timing'),
            detail: tr('Off: alerts can be minutes late.'),
            actionLabel: tr('Allow'),
            onAction: _allowExact,
          ),
        if (ios && settings.restLockScreen && _cards == LiveActivityAvailability.off)
          PermissionReadinessItem(
            title: tr(liveActivityTitle),
            detail: tr('Live Activities are off for this app in the phone\'s settings, so the lock screen shows none.'),
            actionLabel: tr('Open settings'),
            onAction: _openCardSettings,
          ),
      ],
    ];

    final timesCard = GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. The master switch.
          _Switch(
            title: tr('Rest timer'),
            subtitle: on
                ? tr('Starts by itself after each set you log')
                : tr('Off: no rest starts by itself. The hourglass in a workout still starts one, which alerts as Sounds & alerts says.'),
            value: on,
            onChanged: _setTimers,
          ),
          Divider(color: p.glassBorder, height: AppSpacing.lg),

          // 2. Default rest.
          if (perKind) ...[
            Text(tr('Default rest'), style: heading),
            const SizedBox(height: 2),
            Text(tr('For new routines and freeform workouts.'), style: detail),
            _RestValueRow(
              label: tr('Big lifts'),
              pickerSubtitle: tr('Squats, presses, rows and other compound lifts'),
              seconds: compound,
              pickerTitle: tr('Default rest for big lifts'),
              // A default of Off would leave the header's hourglass with
              // nothing to start (design/rest.md §7: a plain stepper).
              allowOff: false,
              enabled: on,
              onChanged: (v) => training.setRest(compound: v),
            ),
            if (compound != levelRest.compound) levelDefault(levelRest.compound),
            _RestValueRow(
              label: tr('Other exercises'),
              seconds: other,
              pickerTitle: tr('Default rest for other exercises'),
              allowOff: false,
              enabled: on,
              onChanged: (v) => training.setRest(other: v),
            ),
            if (other != levelRest.other) levelDefault(levelRest.other),
            if (ownRest) useLevelRest,
          ] else ...[
            _RestValueRow(
              label: tr('Default rest'),
              emphasis: true,
              detail: tr('For new routines and freeform workouts'),
              seconds: other,
              pickerTitle: tr('Default rest'),
              allowOff: false,
              enabled: on,
              // One value: big lifts rest the same.
              onChanged: (v) => training.setRest(compound: v, other: v),
            ),
            // Hidden doesn't mean deleted (roadmap §4.1): a big-lift rest
            // set before (at another level) still applies, so it shows.
            if (compound != other)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.xs),
                child: Text(tr('Big lifts rest {0}. Changing this sets both.', [restText(compound)]), style: detail),
              ),
            if (other != levelRest.other) levelDefault(levelRest.other),
            if (ownRest) useLevelRest,
          ],

          // 3. Warm-up rest.
          _RestValueRow(
            label: tr('Warm-up rest'),
            emphasis: true,
            pickerSubtitle: tr('After a warm-up set, and never longer than the rest between sets'),
            seconds: training.warmupRestSeconds,
            pickerTitle: tr('Warm-up rest'),
            enabled: on,
            onChanged: training.setWarmupRestSeconds,
          ),
          gap(),

          // 4. Before next exercise.
          Text(tr('Before next exercise'), style: heading),
          gap(AppSpacing.sm),
          _NextModePicker(selected: nextMode, onChanged: on ? (m) => _setNextMode(training, m) : null),
          if (nextMode == _NextMode.custom)
            _RestValueRow(
              label: tr('Rest'),
              seconds: before!,
              semanticLabel: tr('Rest before the next exercise'),
              pickerTitle: tr('Rest before the next exercise'),
              allowOff: false,
              enabled: on,
              onChanged: training.setRestBeforeNextSeconds,
            ),
          Divider(color: p.glassBorder, height: AppSpacing.lg),

          // 10. The workout's rest panel as Hevy's one line (H7).
          _Switch(
            title: tr(compactRestBarTitle),
            value: settings.compactRestBar,
            onChanged: settings.setCompactRestBar,
          ),
        ],
      ),
    );

    final alertsCard = GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 5. The alert, and what the phone allows it. 5–10 stay live with
          // the timer off: a rest started by hand uses them.
          _Switch(
            title: tr(kRestAlertsTitle),
            subtitle: tr('Even with the phone locked'),
            value: alertsOn,
            onChanged: _setAlerts,
          ),
          if (alertsOn && widget.inWorkout) const RestAlertStatusLine(),
          Divider(color: p.glassBorder, height: 1),

          // 6. The sound at the end of a rest.
          _SoundRow(
            sound: settings.restSound,
            enabled: alertsOn,
            onTap: () => showRestSoundPicker(context),
          ),
          Divider(color: p.glassBorder, height: 1),

          // 7. Vibration & silent mode.
          _Switch(
            title: tr('Vibrate'),
            subtitle: android
                ? tr('When rest is over, in the app and on the lock screen')
                : tr('When rest is over in the app. With the phone locked, iOS follows its Sounds & Haptics settings.'),
            value: settings.restVibrate,
            onChanged: settings.setRestVibrate,
          ),
          Divider(color: p.glassBorder, height: 1),
          _Switch(
            title: tr('Play on silent mode'),
            subtitle: android
                ? tr('Uses your alarm volume. Music keeps playing.')
                : tr('Uses your media volume. Music keeps playing. Not for the phone\'s default sound.'),
            value: settings.restOnSilent,
            // S-51: gated strictly on alertsOn so manual rests still work on silent.
            onChanged: alertsOn ? settings.setRestOnSilent : null,
          ),

          // 8. Exact timing when opened over a workout (Settings surfaces it in
          // the unified PermissionReadinessCard at the top).
          if (widget.inWorkout && android && exact != null) ...[
            Divider(color: p.glassBorder, height: 1),
            gap(AppSpacing.sm),
            _ExactRow(allowed: exact, enabled: alertsOn, busy: _busy, onAllow: _allowExact),
          ],
        ],
      ),
    );

    final lockScreenCard = GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (android) ...[
            _Switch(
              title: tr('Workout on the lock screen'),
              value: settings.restLockScreen,
              onChanged: settings.setRestLockScreen,
            ),
            if (widget.inWorkout && settings.restLockScreen && _status?.notifications == false)
              _lockScreenBlockedLine(),
          ] else if (ios) ...[
            _Switch(
              title: tr(liveActivityTitle),
              value: settings.restLockScreen,
              onChanged: settings.setRestLockScreen,
            ),
            if (settings.restLockScreen) _cardLine(),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (readinessItems.isNotEmpty) ...[
          PermissionReadinessCard(items: readinessItems),
          if (!showSectionHeaders) gap(AppSpacing.md),
        ],
        if (times) ...[
          if (showSectionHeaders && !widget.inWorkout) SectionLabel(tr('Rest timer')),
          timesCard,
        ],
        if (alerts) ...[
          if (showSectionHeaders) SectionLabel(tr('Sounds & alerts')),
          alertsCard,
          if (android || ios) ...[
            if (showSectionHeaders || widget.rows == RestRows.alerts) SectionLabel(tr('Lock screen')),
            lockScreenCard,
          ],
        ],
      ],
    );
  }

  /// The Live Activity row's status line: none while the phone shows them
  /// (or can't say). Outside a workout, `LiveActivityAvailability.off` is
  /// surfaced in the unified [PermissionReadinessCard] instead.
  Widget _cardLine() {
    final p = context.palette;
    return switch (_cards) {
      LiveActivityAvailability.on || LiveActivityAvailability.unknown => const SizedBox.shrink(),
      LiveActivityAvailability.off => widget.inWorkout
          ? _StatusLine(
              icon: Icons.info_outline_rounded,
              iconColor: p.warningText,
              text: tr('Live Activities are off for this app in the phone\'s settings, so the lock screen shows none.'),
              action: tr('Open settings'),
              onAction: _busy ? null : _openCardSettings,
            )
          : const SizedBox.shrink(),
      LiveActivityAvailability.unsupported => _StatusLine(
        icon: Icons.info_outline_rounded,
        iconColor: p.textSecondary,
        text: tr('Live Activities need iOS 16.1 or later.'),
      ),
    };
  }

  /// Android's lock-screen row with notifications off for the app (blocked,
  /// or never asked: the workout's card put away with Not now), where the
  /// phone shows nothing: the app's notification page turns them on either
  /// way.
  Widget _lockScreenBlockedLine() => _StatusLine(
        icon: Icons.notifications_off_outlined,
        iconColor: context.palette.warningText,
        text: tr('Notifications are off for this app, so the lock screen shows nothing.'),
        action: tr('Open settings'),
        onAction: _busy ? null : _openNotificationSettings,
      );
}

/// A switch row as the rest of Settings has them; [onChanged] null greys
/// it out.
class _Switch extends StatelessWidget {
  const _Switch({required this.title, this.subtitle, required this.value, required this.onChanged});

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onChanged != null;
    final sub = subtitle;
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: enabled ? p.textPrimary : p.textDisabled,
          ),
        ),
        subtitle: sub == null
            ? null
            : Text(sub, style: TextStyle(color: enabled ? p.textSecondary : p.textDisabled, fontSize: 12.5)),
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
    this.pickerSubtitle,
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
  final String? pickerSubtitle;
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
      subtitle: pickerSubtitle ?? detail,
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
      label: tr('{0}, {1}, change', [semanticLabel ?? label, spokenRest(seconds)]),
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

/// "Sound": the sound the end of a rest makes, in a box that opens
/// [showRestSoundPicker]. One button to a screen reader: "Sound, Bell,
/// change".
class _SoundRow extends StatelessWidget {
  const _SoundRow({required this.sound, required this.enabled, required this.onTap});

  final RestSound sound;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.sm);
    final open = enabled ? onTap : null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: tr('Sound, {0}, change', [sound.label]),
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
                    child: Text(
                      tr('Sound'),
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: enabled ? p.textPrimary : p.textDisabled,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  // Flush with the switches' and the rest boxes' right edge.
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Flexible(
                          child: Text(
                            sound.label,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: enabled ? p.accentText : p.textDisabled,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: enabled ? p.textSecondary : p.textDisabled),
                      ],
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

/// The rest-over sound picker (Settings › Sounds & alerts › Sound, hevy-reference
/// H22): each sound as a radio row; a tap picks it at once and plays it
/// through the in-app alert's notification, so what is heard is what the
/// end of a rest will sound like. A tap on the sound already picked plays
/// it again, as Hevy's does. Done closes it.
Future<void> showRestSoundPicker(BuildContext context) =>
    showGlassSheet<void>(context, builder: (_) => const RestSoundPicker());

/// [showRestSoundPicker]'s sheet.
class RestSoundPicker extends StatefulWidget {
  const RestSoundPicker({super.key});

  @override
  State<RestSoundPicker> createState() => _RestSoundPickerState();
}

class _RestSoundPickerState extends State<RestSoundPicker> {
  /// The last preview couldn't play (notifications blocked, or the service
  /// didn't start): the sheet says why there was nothing to hear.
  bool _silent = false;

  /// [sound] picked, and played; null is the row already picked, tapped
  /// again (the rows are toggleable only so that tap reaches here: nothing
  /// is ever unpicked), which plays it again.
  Future<void> _pick(RestSound? sound) async {
    final settings = context.read<SettingsController>();
    final alerts = context.read<RestAlerts?>();
    await settings.setRestSound(sound ?? settings.restSound);
    final played = await alerts?.previewSound(settings.restAlertSound) ?? false;
    if (mounted) setState(() => _silent = !played);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selected = context.select<SettingsController, RestSound>((s) => s.restSound);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Rest-over sound'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(tr('Tap a sound to hear it.'), style: context.secondaryText),
        if (_silent) ...[
          const SizedBox(height: AppSpacing.sm),
          // Read out as it appears: the tap played nothing, and a screen
          // reader's focus stays on the row.
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(
              tr('Nothing to hear: rest alerts can\'t sound while notifications are off for this app.'),
              style: TextStyle(color: p.warningText, fontSize: 13),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        Flexible(
          // Rows paint their ink on this, above the sheet's glass.
          child: Material(
            type: MaterialType.transparency,
            child: RadioGroup<RestSound>(
              groupValue: selected,
              onChanged: _pick,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final sound in RestSound.values)
                    RadioListTile<RestSound>.adaptive(
                      value: sound,
                      // A tap on the row already picked calls onChanged
                      // with null (see _pick) instead of doing nothing.
                      toggleable: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(sound.label),
                      subtitle: Text(sound.detail),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

/// Same as sets / Off / Custom: a segmented button (Material 3's
/// `SegmentedButton`, through [GlassSegmented]), stacked where three
/// segments would cut "Same as sets" short.
class _NextModePicker extends StatelessWidget {
  const _NextModePicker({required this.selected, required this.onChanged});

  final _NextMode selected;
  final ValueChanged<_NextMode>? onChanged;

  static String _label(_NextMode m) => switch (m) {
    _NextMode.same => tr('Same as sets'),
    _NextMode.off => tr('Off'),
    _NextMode.custom => tr('Custom'),
  };

  // GlassSegmented measures: at 115% on a small phone as at 200%.
  @override
  Widget build(BuildContext context) => GlassSegmented<_NextMode>(
        values: _NextMode.values,
        selected: selected,
        labelOf: _label,
        onChanged: onChanged,
      );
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
        padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 1),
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
                alignment: AlignmentDirectional.centerStart,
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
            tr('Exact timing'),
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: enabled ? p.textPrimary : p.textDisabled),
          ),
          const SizedBox(height: 2),
          Text(
            allowed ? tr('On: alerts arrive on time.') : tr('Off: alerts can be minutes late.'),
            style: TextStyle(color: enabled ? p.textSecondary : p.textDisabled, fontSize: 12.5),
          ),
          if (!allowed) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                label: tr('Allow'),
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

/// What the phone allows rest alerts, as a line under a workout's "Alert
/// when rest ends" (the Workout settings sheet, and Rest timer opened from
/// it): the line Settings shows, read when it opens and again when the app
/// comes back, but never with the OS prompt, as nothing asks over a
/// workout (decisions.md, Settings › Rest timer item 5). Blocked offers the
/// phone's settings, the lifter's own tap; not asked yet says when it will
/// be. Nothing until the first read is back, or with alerts off.
class RestAlertStatusLine extends StatefulWidget {
  const RestAlertStatusLine({super.key});

  @override
  State<RestAlertStatusLine> createState() => _RestAlertStatusLineState();
}

class _RestAlertStatusLineState extends State<RestAlertStatusLine> with WidgetsBindingObserver {
  bool? _allowed;

  /// Only the newest read is shown, however the reads finish.
  int _reads = 0;
  bool _busy = false;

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
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final alerts = context.read<RestAlerts?>();
    if (alerts == null) return;
    final read = ++_reads;
    bool? allowed;
    try {
      allowed = (await alerts.refreshPermissions()).notifications;
    } catch (e) {
      debugPrint('Couldn\'t read the rest alert permissions: $e');
    }
    if (mounted && read == _reads) setState(() => _allowed = allowed);
  }

  Future<void> _openSettings() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await context.read<RestAlerts?>()?.openNotificationSettings();
    } catch (e) {
      debugPrint('Rest alert permission: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.watch<SettingsController>();
    final allowed = _allowed;
    if (!settings.restAlerts || allowed == null) return const SizedBox.shrink();
    if (allowed) {
      return _StatusLine(
        icon: Icons.check_circle_outline_rounded,
        iconColor: p.successText,
        text: tr('Notifications are on for this app.'),
      );
    }
    if (settings.rest.permissionAsked) {
      return _StatusLine(
        icon: Icons.notifications_off_outlined,
        iconColor: p.warningText,
        text: tr('Blocked in the phone\'s settings, so rest alerts won\'t show.'),
        action: tr('Open settings'),
        onAction: _busy ? null : _openSettings,
      );
    }
    // Never asked: the next workout's card asks before its first set,
    // unless the lifter put it away with Not now.
    final declined = context.read<RestPermissionFlow?>()?.declined ?? settings.rest.permissionDeclined;
    return _StatusLine(
      icon: Icons.notifications_none_rounded,
      iconColor: p.accentText,
      text: declined
          ? tr('Notifications aren\'t allowed yet, so rest alerts won\'t show with the phone locked. After this workout, allow them in Settings › Workout › Rest & alerts.')
          : tr('Notifications aren\'t allowed yet, so rest alerts won\'t show with the phone locked. You\'ll be asked at the start of your next workout.'),
    );
  }
}
