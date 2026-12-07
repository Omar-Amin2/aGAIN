import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../models/workout_session.dart';
import '../services/health_exporter.dart';
import '../state/history_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'glass.dart';
import 'session_tile.dart' show sessionTitle;
import 'settings_primitives.dart';
import '../l10n/l10n.dart';

/// Settings' "Save workouts to Apple Health" (roadmap P8, opt-in): shown
/// only where the phone has a health store the build can write to. On asks
/// the system once; a refusal leaves it off and says where to change it.
/// Access turned off later in the Health app leaves the switch on, so saving
/// picks up again once it is back, and the line under it says so (F274).
class HealthSettingsSection extends StatefulWidget {
  const HealthSettingsSection({super.key, this.showSectionLabel = true});

  final bool showSectionLabel;

  @override
  State<HealthSettingsSection> createState() => _HealthSettingsSectionState();
}

class _HealthSettingsSectionState extends State<HealthSettingsSection> with WidgetsBindingObserver {
  HealthExport? _health;
  bool _busy = false;

  /// Whether the app may write now: read on opening and on each return to
  /// the app (from the Health app, say). Null until known.
  bool? _canWrite;

  /// The earlier workouts going: how many went, of how many.
  (int, int)? _adding;

  /// How many the last [_addEarlier] added.
  int? _added;

  @override
  void initState() {
    super.initState();
    _health = context.read<HealthExport?>();
    WidgetsBinding.instance.addObserver(this);
    _checkAccess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAccess();
  }

  Future<void> _checkAccess() async {
    final ok = await _health?.refreshAccess();
    if (mounted && ok != null) setState(() => _canWrite = ok);
  }

  Future<void> _toggle(bool on) async {
    final health = _health!;
    setState(() => _busy = true);
    final now = await health.setEnabled(on);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (now) _canWrite = true;
    });
    if (on && !now) {
      showSnack(context,
          tr('{0} said no. Allow it in the Health app: Sharing › Apps › {1}.', [health.exporter.name, AppInfo.name]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final health = _health;
    if (health == null) return const SizedBox.shrink();
    // The answer the hub's line has too (HealthExport.available).
    return ValueListenableBuilder<bool>(
      valueListenable: health.available,
      builder: (context, available, _) => available ? _section(context, health) : const SizedBox.shrink(),
    );
  }

  Widget _section(BuildContext context, HealthExport health) {
    final p = context.palette;
    final earlierWidgets = health.enabled && _canWrite == true ? _earlier(context, health) : const <Widget>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showSectionLabel) SectionLabel(health.exporter.name),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile.adaptive(
                  contentPadding: const EdgeInsetsDirectional.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  title: Text(
                    tr('Save workouts to {0}', [health.exporter.name]),
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5),
                  ),
                  subtitle: health.enabled && _canWrite == false
                      // A warning, not an error: nothing is lost, what finishes
                      // meanwhile waits here.
                      ? Text(
                          tr('Access is off in the Health app, so workouts wait here. Allow it: Sharing › Apps › {0}.',
                              [AppInfo.name]),
                          style: context.secondaryText.copyWith(color: p.warningText),
                        )
                      : null,
                  value: health.enabled,
                  onChanged: _busy ? null : _toggle,
                ),
                if (earlierWidgets.isNotEmpty) ...[
                  Divider(height: 1, color: p.glassBorder),
                  ...earlierWidgets,
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// "Add your earlier workouts (24)": History from before the switch, when
  /// the lifter asks, and offered until it all went (F276). Then how many
  /// went, while the page is open.
  List<Widget> _earlier(BuildContext context, HealthExport health) {
    final adding = _adding;
    final earlier = adding != null || health.backfilled
        ? const <WorkoutSession>[]
        : health.earlier(context.read<HistoryStore>().sessions);
    return [
      if (_added case final n? when n > 0 && adding == null)
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          child: Text(tr('Added {0} to {1}.', [plural(n, 'workout'), health.exporter.name]), style: context.secondaryText),
        ),
      if (adding != null || earlier.isNotEmpty)
        SettingsRow(
          title: tr('Add your earlier workouts ({0})', [adding?.$2 ?? earlier.length]),
          subtitle: adding == null ? null : tr('{0} of {1}', [adding.$1, adding.$2]),
          showChevron: false,
          trailing: adding == null
              ? const Icon(Icons.add_rounded)
              : const SizedBox.square(dimension: 20, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
          onTap: adding == null ? () => _addEarlier(earlier) : null,
        ),
    ];
  }

  Future<void> _addEarlier(List<WorkoutSession> earlier) async {
    final workouts = [
      // Oldest first, as they happened, each under History's title. Health
      // keeps no sets or volume (AppDelegate's saveWorkout), so none here.
      for (final s in earlier.reversed) HealthWorkout.of(s, title: sessionTitle(context, s)),
    ];
    setState(() => _adding = (0, workouts.length));
    final done = await _health!.backfill(workouts, onEach: (n) {
      if (mounted) setState(() => _adding = (n, workouts.length));
    });
    if (!mounted) return;
    setState(() {
      _adding = null;
      _added = done;
    });
  }
}

/// Under a workout's summary: a quiet line when it didn't reach the health
/// app, and nothing when it did, as nearly every time (F274). It is told
/// when the send is over, so the summary never waits for it.
class HealthMissLine extends StatelessWidget {
  const HealthMissLine({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final health = context.read<HealthExport?>();
    if (health == null) return const SizedBox.shrink();
    return ValueListenableBuilder<Map<String, bool>>(
      valueListenable: health.unsent,
      builder: (context, unsent, _) {
        final accessOff = unsent[sessionId];
        if (accessOff == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: Text(
            accessOff
                ? tr('Not saved to {0} yet: access is off. Allow it in the Health app (Sharing › Apps › {1}), then come back.',
                    [health.exporter.name, AppInfo.name])
                : tr('Not saved to {0} yet. It goes the next time you open the app.', [health.exporter.name]),
            style: context.secondaryText,
          ),
        );
      },
    );
  }
}
