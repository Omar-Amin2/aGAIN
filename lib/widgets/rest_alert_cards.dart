import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_info.dart';
import '../services/nudge_queue.dart';
import '../services/rest_alert_service.dart' show RestAlerts;
import '../services/rest_permission_flow.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/app_platform.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// The cards about rest alerts (roadmap §3.12): asking for them before
/// the first set ([RestPermissionCard]), and explaining late ones
/// ([LateRestAlertsCard]) and blocked ones ([BlockedRestAlertsCard]) after
/// the workout.

/// "Hear when rest is over, even with your phone locked." at the top of a
/// workout, before any set is logged (the screen takes it away with the
/// first one, so nothing asks mid-set), while rest alerts are on and the
/// lifter hasn't been asked ([RestPermissionFlow], at most once per
/// install, shared with P5's onboarding switch).
///
/// [Allow] shows the OS prompt. Then, on Android 12+ with exact alarms off,
/// the same card offers the second step, "Exact timing (recommended)",
/// which opens Alarms & reminders, once. A lifter asked before (onboarding,
/// or a workout that started without this step) gets that step alone at
/// the top of the next workout. [Not now] closes either step for good.
///
/// It is [Nudge.restPermission], critical, so the no-nagging caps let it
/// show in the workout.
class RestPermissionCard extends StatefulWidget {
  const RestPermissionCard({super.key});

  @override
  State<RestPermissionCard> createState() => _RestPermissionCardState();
}

enum _Step { none, ask, exact }

class _RestPermissionCardState extends State<RestPermissionCard> {
  _Step _step = _Step.none;

  /// A prompt or a settings page is up: the buttons wait.
  bool _busy = false;

  RestPermissionFlow? get _flow => context.read<RestPermissionFlow?>();

  @override
  void initState() {
    super.initState();
    final flow = _flow;
    final settings = context.read<SettingsController>();
    if (flow == null || !settings.nudges.mayShow(NudgeScreen.activeSession, Nudge.restPermission)) return;
    if (flow.shouldOffer) {
      _step = _Step.ask;
    } else if (settings.restAlerts && !flow.declined) {
      // Put away with Not now: not back as its second step either. Worked
      // out before the screen opened when it could be, so the card is in
      // the first frame and the list never moves for it.
      final ahead = flow.takeExactStepAhead();
      if (ahead == null) {
        _offerExact(flow);
      } else if (ahead) {
        _step = _Step.exact;
      }
    }
  }

  /// Step 2, when it applies on this phone.
  Future<void> _offerExact(RestPermissionFlow flow) async {
    final bool needed;
    try {
      needed = await flow.needsExactStep();
    } catch (e) {
      debugPrint('Couldn\'t check exact alarms: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _step = needed ? _Step.exact : _Step.none);
  }

  Future<void> _run(Future<void> Function(RestPermissionFlow flow) action) async {
    final flow = _flow;
    if (flow == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action(flow);
    } catch (e) {
      debugPrint('Rest alert permission: $e');
      if (mounted) setState(() => _step = _Step.none);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _allow() => _run((flow) async {
        final outcome = await flow.run();
        if (!mounted) return;
        if (outcome == RestPermissionOutcome.denied) {
          setState(() => _step = _Step.none);
          // Both platforms' in-app sound is a notification too (H22). The
          // way back in: Open settings goes straight to the phone's page.
          // Not persisted (an action's default) unless a screen reader is
          // on: the messenger is the app's, and this would follow the
          // lifter off.
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              content: Text(tr('Notifications are off, so rest alerts won\'t sound, in the app or with the phone locked. Settings › Workout › Rest & alerts can turn them on.')),
              duration: const Duration(seconds: 8),
              persist: MediaQuery.maybeAccessibleNavigationOf(context) ?? false,
              action: SnackBarAction(label: tr('Open settings'), onPressed: flow.openSettings),
            ));
          return;
        }
        if (outcome == RestPermissionOutcome.granted) {
          await _offerExact(flow);
        } else {
          setState(() => _step = _Step.none);
        }
      });

  void _notNow() => _run((flow) async {
        await flow.decline();
        if (mounted) setState(() => _step = _Step.none);
      });

  void _allowExact() => _run((flow) async {
        await flow.requestExact();
        if (mounted) setState(() => _step = _Step.none);
      });

  void _notNowExact() => _run((flow) async {
        await flow.declineExact();
        if (mounted) setState(() => _step = _Step.none);
      });

  @override
  Widget build(BuildContext context) {
    return switch (_step) {
      _Step.none => const SizedBox.shrink(),
      _Step.ask => _AlertCard(
          icon: Icons.notifications_active_outlined,
          text: tr('Hear when rest is over, even with your phone locked.'),
          busy: _busy,
          onAllow: _allow,
          onNotNow: _notNow,
        ),
      _Step.exact => _AlertCard(
          icon: Icons.alarm_on_outlined,
          text: tr('Exact timing (recommended): alerts can be minutes late without it.'),
          busy: _busy,
          onAllow: _allowExact,
          onNotNow: _notNowExact,
        ),
    };
  }
}

/// The permission card's look: an icon and one line, then [Not now] and
/// [Allow] (tonal: the dock's Log stays the one red, §7.1).
class _AlertCard extends StatelessWidget {
  const _AlertCard({
    required this.icon,
    required this.text,
    required this.busy,
    required this.onAllow,
    required this.onNotNow,
  });

  final IconData icon;
  final String text;
  final bool busy;
  final VoidCallback onAllow;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        // In the scrolling list: solid, like the cards around it.
        blur: false,
        strong: true,
        padding: const EdgeInsetsDirectional.fromSTEB(
            AppSpacing.cardInset, AppSpacing.md, AppSpacing.sm, AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(text, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 15)),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.sm,
              children: [
                TextButton(
                  onPressed: busy ? null : onNotNow,
                  style: TextButton.styleFrom(foregroundColor: p.textSecondary),
                  child: Text(tr('Not now')),
                ),
                GlassButton(label: tr('Allow'), color: p.accentText, onPressed: busy ? null : onAllow),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      ),
    );
  }
}

/// A phone maker's battery setting that holds back alarms, and the way
/// round it (roadmap §3.12): the makers whose battery savers are known to
/// delay alarms most.
@immutable
class BatteryTip {
  const BatteryTip({required this.maker, required this.brands, required this.tip});

  /// As the card names it: "Oppo / Realme".
  final String maker;

  /// Lower-case `Build.MANUFACTURER` / brand names it covers.
  final List<String> brands;

  /// The catalog's English, the app's name as {0}: shown through `tr`.
  final String tip;

  static const all = [
    BatteryTip(
      maker: 'Xiaomi',
      brands: ['xiaomi', 'redmi', 'poco'],
      tip: 'Settings › Apps › {0} › Battery saver: No restrictions. Turn on Autostart too.',
    ),
    BatteryTip(
      maker: 'Oppo / Realme',
      brands: ['oppo', 'realme'],
      tip: 'Settings › Battery › App battery management › {0}: allow background activity and '
          'auto launch.',
    ),
    BatteryTip(
      maker: 'Tecno, Infinix, itel',
      brands: ['tecno', 'infinix', 'itel', 'transsion'],
      tip: 'Phone Master › App management: let {0} auto-start and run in the background.',
    ),
    BatteryTip(
      maker: 'Samsung',
      brands: ['samsung'],
      tip: 'Settings › Battery › Background usage limits: add {0} to Never sleeping apps.',
    ),
  ];

  /// The tips for [manufacturer] (from the device, when the app knows
  /// it), or all of them when it doesn't or the maker isn't one of these.
  static List<BatteryTip> forManufacturer(String? manufacturer) {
    final m = manufacturer?.trim().toLowerCase();
    if (m == null || m.isEmpty) return all;
    final mine = all.where((t) => t.brands.any(m.contains)).toList();
    return mine.isEmpty ? all : mine;
  }
}

/// "Rest alerts were late on this phone." on the workout summary, once,
/// after a rest alert was found still waiting well past its time
/// ([RestPermissionFlow.noteLateAlert] asked [NudgeQueue] for it; never in
/// the workout). It offers [Allow exact timing] where exact alarms are off
/// (Android 12+), and on Android the battery settings of the makers known
/// to hold alarms back ([BatteryTip]). Shown once: it is resolved when it
/// appears, and it is the day's one nudge.
///
/// [manufacturer] narrows the tips to the phone's maker; the app reads no
/// device info yet, so all of them show. Below them, on Android, a link to
/// dontkillmyapp.com ([dontKillMyAppUrl]), which keeps the steps for every
/// maker up to date (roadmap §3.12, waiting for `url_launcher` until P7).
class LateRestAlertsCard extends StatefulWidget {
  const LateRestAlertsCard({super.key, this.manufacturer, this.openUrl});

  final String? manufacturer;

  /// Opens a web page in the browser; `url_launcher` unless a test says
  /// otherwise. Returns whether it opened.
  final Future<bool> Function(Uri url)? openUrl;

  /// The guide to the battery settings that hold alarms back, phone by
  /// phone.
  static final dontKillMyAppUrl = Uri.parse('https://dontkillmyapp.com/');

  @override
  State<LateRestAlertsCard> createState() => _LateRestAlertsCardState();
}

class _LateRestAlertsCardState extends State<LateRestAlertsCard> {
  bool _visible = false;

  /// Exact alarms are off on this phone: [Allow exact timing] applies.
  bool _exactDenied = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final nudges = context.read<SettingsController>().nudges;
    if (!nudges.isRequested(Nudge.lateRestAlerts) ||
        !nudges.mayShow(NudgeScreen.workoutSummary, Nudge.lateRestAlerts)) {
      return;
    }
    _visible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await nudges.recordShown(NudgeScreen.workoutSummary, Nudge.lateRestAlerts);
        await nudges.resolve(Nudge.lateRestAlerts);
      } catch (e) {
        debugPrint('Couldn\'t record the late-alert card: $e');
      }
    });
    _checkExact();
  }

  Future<void> _checkExact() async {
    final flow = context.read<RestPermissionFlow?>();
    if (flow == null) return;
    try {
      final denied = await flow.exactDenied();
      if (mounted) setState(() => _exactDenied = denied);
    } catch (e) {
      debugPrint('Couldn\'t check exact alarms: $e');
    }
  }

  Future<void> _allowExact() async {
    final flow = context.read<RestPermissionFlow?>();
    if (flow == null || _busy) return;
    setState(() => _busy = true);
    try {
      final allowed = await flow.requestExact();
      if (mounted) setState(() => _exactDenied = !allowed);
    } catch (e) {
      debugPrint('Couldn\'t open exact alarms: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openGuide() async {
    final open = widget.openUrl ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication);
    var opened = false;
    try {
      opened = await open(LateRestAlertsCard.dontKillMyAppUrl);
    } catch (e) {
      debugPrint('Couldn\'t open dontkillmyapp.com: $e');
    }
    if (!opened && mounted) showSnack(context, tr('Couldn\'t open dontkillmyapp.com. Try it in your browser.'));
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final p = context.palette;
    final android = !AppPlatform.isIOS;
    final small = TextStyle(color: p.textSecondary, fontSize: 13.5);
    // Its own gap above: when it isn't shown it takes no room at all.
    final card = GlassPanel(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.xs, AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.notifications_paused_outlined, color: p.warningText),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(tr('Rest alerts were late on this phone.'),
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              IconButton(
                tooltip: tr('Close'),
                icon: Icon(Icons.close_rounded, color: p.textSecondary),
                onPressed: () => setState(() => _visible = false),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
            child: Text(
              android
                  ? tr('The phone held back the alert at the end of a rest, most likely to save battery.')
                  : tr('The alert at the end of a rest came late. Check that notifications for {0} are on in Settings › Notifications, and that a Focus isn\'t holding them back.', [AppInfo.name]),
              style: small,
            ),
          ),
          if (_exactDenied) ...[
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                label: tr('Allow exact timing'),
                icon: Icons.alarm_on_outlined,
                color: p.accentText,
                onPressed: _busy ? null : _allowExact,
              ),
            ),
          ],
          if (android) ...[
            const SizedBox(height: AppSpacing.md),
            Text(tr('If it happens again, let {0} run in the background:', [AppInfo.name]),
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 13.5)),
            for (final tip in BatteryTip.forManufacturer(widget.manufacturer))
              Padding(
                padding: const EdgeInsetsDirectional.only(top: AppSpacing.xs, end: AppSpacing.md),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '${tip.maker}: ', style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                    TextSpan(text: tr(tip.tip, [AppInfo.name])),
                  ]),
                  style: small,
                ),
              ),
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _openGuide,
                style: TextButton.styleFrom(
                  foregroundColor: p.accentText,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(tr('Other phones: dontkillmyapp.com')),
              ),
            ),
          ],
        ],
      ),
    );
    return Padding(padding: const EdgeInsets.only(top: AppSpacing.xl), child: card);
  }
}

/// "Rest alerts were blocked on this phone." on the workout summary, once
/// per install, after a rest ran out while the app was away with
/// notifications blocked in the phone's settings, so its alert never came
/// and the lifter may think the timer broke ([RestPermissionFlow.noteBlockedAlert]
/// asked [NudgeQueue] for it; never in the workout, and not on a day a late
/// alert's card shows). [Open settings] goes to the app's notification page;
/// [Turn off rest alerts] is for a lifter who chose silence. Shown once: it
/// is resolved when it appears, and it is the day's one nudge.
class BlockedRestAlertsCard extends StatefulWidget {
  const BlockedRestAlertsCard({super.key});

  @override
  State<BlockedRestAlertsCard> createState() => _BlockedRestAlertsCardState();
}

class _BlockedRestAlertsCardState extends State<BlockedRestAlertsCard> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    final nudges = context.read<SettingsController>().nudges;
    // The late alert's card first: one card a day.
    if (!nudges.isRequested(Nudge.blockedRestAlerts) ||
        nudges.isRequested(Nudge.lateRestAlerts) ||
        !nudges.mayShow(NudgeScreen.workoutSummary, Nudge.blockedRestAlerts)) {
      return;
    }
    unawaited(_showIfStillBlocked(nudges));
  }

  /// Asked for when a rest ended in silence, maybe workouts ago (the caps
  /// keep it to a free day): shown only if notifications are still off
  /// now. Allowed since, it is dropped unseen (owner, 25 Oct: it said
  /// "blocked" on a phone whose alerts work). When the phone can't say,
  /// it waits for another day.
  Future<void> _showIfStillBlocked(NudgeQueue nudges) async {
    final alerts = context.read<RestAlerts?>();
    bool? notifications;
    try {
      notifications = (await alerts?.refreshPermissions())?.notifications;
    } catch (e) {
      debugPrint('Couldn\'t read the rest alert permissions: $e');
    }
    if (!mounted) return;
    try {
      if (notifications == true) {
        await nudges.resolve(Nudge.blockedRestAlerts);
        return;
      }
      if (notifications == null) return;
      setState(() => _visible = true);
      await nudges.recordShown(NudgeScreen.workoutSummary, Nudge.blockedRestAlerts);
      await nudges.resolve(Nudge.blockedRestAlerts);
    } catch (e) {
      debugPrint('Couldn\'t record the blocked-alert card: $e');
    }
  }

  Future<void> _openSettings() async {
    try {
      await context.read<RestAlerts?>()?.openNotificationSettings();
    } catch (e) {
      debugPrint('Couldn\'t open the notification settings: $e');
    }
  }

  Future<void> _turnOff() async {
    await context.read<SettingsController>().setRestAlerts(false);
    if (mounted) setState(() => _visible = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final p = context.palette;
    final card = GlassPanel(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.cardInset, AppSpacing.sm, AppSpacing.xs, AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.notifications_off_outlined, color: p.warningText),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(tr('Rest alerts were blocked on this phone.'),
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              IconButton(
                tooltip: tr('Close'),
                icon: Icon(Icons.close_rounded, color: p.textSecondary),
                onPressed: () => setState(() => _visible = false),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
            child: Text(
              tr('Notifications for {0} are off in the phone\'s settings, so a rest ended without its sound.',
                  [AppInfo.name]),
              style: TextStyle(color: p.textSecondary, fontSize: 13.5),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              GlassButton(
                label: tr('Open settings'),
                icon: Icons.settings_outlined,
                color: p.accentText,
                onPressed: _openSettings,
              ),
              TextButton(
                onPressed: _turnOff,
                style: TextButton.styleFrom(foregroundColor: p.textSecondary, minimumSize: const Size(48, 48)),
                child: Text(tr('Turn off rest alerts')),
              ),
            ],
          ),
        ],
      ),
    );
    return Padding(padding: const EdgeInsets.only(top: AppSpacing.xl), child: card);
  }
}
