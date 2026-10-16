import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../services/health_exporter.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// Settings' "Save workouts to Apple Health" (roadmap P8, opt-in): shown
/// only where the phone has a health store the build can write to. On asks
/// the system once; a refusal leaves it off and says where to change it.
/// Access turned off later in the Health app leaves the switch on, so saving
/// picks up again once it is back, and the line under it says so (F274).
class HealthSettingsSection extends StatefulWidget {
  const HealthSettingsSection({super.key});

  @override
  State<HealthSettingsSection> createState() => _HealthSettingsSectionState();
}

class _HealthSettingsSectionState extends State<HealthSettingsSection> with WidgetsBindingObserver {
  HealthExport? _health;
  bool _busy = false;

  /// Whether the app may write now: read on opening and on each return to
  /// the app (from the Health app, say). Null until known.
  bool? _canWrite;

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
    final ok = await _health?.exporter.canWrite();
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(health.exporter.name),
        GlassPanel(
          child: Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              activeTrackColor: p.success,
              title: Text(tr('Save workouts to {0}', [health.exporter.name]),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: health.enabled && _canWrite == false
                  // A warning, not an error: nothing is lost, what finishes
                  // meanwhile waits here.
                  ? Text(
                      tr('Access is off in the Health app, so workouts wait here. Allow it: Sharing › Apps › {0}.',
                          [AppInfo.name]),
                      style: context.secondaryText.copyWith(color: p.warningText),
                    )
                  : Text(
                      tr('Each workout you finish, with its time, as strength training. Your sets stay in the app.'),
                      style: context.secondaryText,
                    ),
              value: health.enabled,
              onChanged: _busy ? null : _toggle,
            ),
          ),
        ),
      ],
    );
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
