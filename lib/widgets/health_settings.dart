import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../services/health_exporter.dart';
import '../theme/app_palette.dart';
import 'common.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// Settings' "Save workouts to Apple Health" (roadmap P8, opt-in): shown
/// only where the phone has a health store the build can write to. On asks
/// the system once; a refusal leaves it off and says where to change it.
class HealthSettingsSection extends StatefulWidget {
  const HealthSettingsSection({super.key});

  @override
  State<HealthSettingsSection> createState() => _HealthSettingsSectionState();
}

class _HealthSettingsSectionState extends State<HealthSettingsSection> {
  HealthExport? _health;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _health = context.read<HealthExport?>();
  }

  Future<void> _toggle(bool on) async {
    final health = _health!;
    setState(() => _busy = true);
    final now = await health.setEnabled(on);
    if (!mounted) return;
    setState(() => _busy = false);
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
              subtitle: Text(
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
