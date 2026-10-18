import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/body_measurement.dart';
import '../models/inbody_scan.dart';
import '../services/photo_service.dart';
import '../state/body_store.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'inbody_scan_screen.dart';

/// Every InBody scan, newest first (decisions, 18 Oct): its day, its main
/// values and whether its sheet photo is on this phone; tap one to check,
/// correct or delete it. With Pro each also says how its skeletal muscle
/// and body fat mass moved since the scan before. Open to everyone: the
/// scans are the lifter's.
class InBodyScansScreen extends StatelessWidget {
  const InBodyScansScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scans = context.select<BodyStore, List<InBodyScan>>((b) => b.scans);
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final usable = context.select<ProController, bool>(inBodyScanUsable);
    final photos = context.read<PhotoService>();
    return GlassScaffold(
      appBar: AppBar(title: Text(tr('InBody scans'))),
      body: scans.isEmpty
          ? EmptyState(icon: AppIcons.measures, title: tr('No scans yet'), message: tr('A scan you save shows here.'))
          : ListView.separated(
              padding: const EdgeInsets.all(AppSpacing.lg),
              itemCount: scans.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
              itemBuilder: (context, i) {
                final scan = scans[i];
                final before = i + 1 < scans.length ? scans[i + 1] : null;
                return _ScanRow(
                  scan: scan,
                  before: usable ? before : null,
                  unit: unit,
                  hasPhoto: photos.sheetPhotoOf(scan.id) != null,
                );
              },
            ),
    );
  }
}

class _ScanRow extends StatelessWidget {
  const _ScanRow({required this.scan, required this.before, required this.unit, required this.hasPhoto});
  final InBodyScan scan;

  /// The scan before it, for the change; null without Pro or for the first.
  final InBodyScan? before;
  final WeightUnit unit;
  final bool hasPhoto;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final values = [
      for (final k in MeasurementKind.scan)
        if (scan.valueOf(k) case final v?) '${k.label} ${k.format(v, unit)}',
    ];
    final changes = [
      for (final k in [MeasurementKind.skeletalMuscle, MeasurementKind.bodyFatMass])
        if ((scan.valueOf(k), before?.valueOf(k)) case (final now?, final then?))
          '${k.label} ${k.formatChange(now - then, unit)}',
    ];
    return GlassPanel(
      radius: AppRadii.md,
      onTap: () => editInBodyScan(context, scan),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(DateFormat.yMMMd().add_jm().format(scan.measuredAt),
                    style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
                const SizedBox(height: AppSpacing.xs),
                Text(values.join(' · '), style: context.secondaryText),
                if (changes.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(tr('Since the scan before: {0}', [changes.join(' · ')]), style: TextStyle(color: p.accentText)),
                ],
              ],
            ),
          ),
          if (hasPhoto) ...[
            const SizedBox(width: AppSpacing.sm),
            Icon(AppIcons.photos, color: p.textSecondary, semanticLabel: tr('Sheet photo on this phone')),
          ],
        ],
      ),
    );
  }
}
