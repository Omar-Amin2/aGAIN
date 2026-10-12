import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/week_start.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// Settings' "Week starts on" row: Saturday, Sunday or Monday, for History's
/// weeks, Trends' weekly volume and weekly goals.
class WeekStartSetting extends StatelessWidget {
  const WeekStartSetting({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final weekStart = context.select<SettingsController, int>((s) => s.weekStart);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Week starts on'), style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(tr('For History, weekly volume and weekly goals.'),
            style: TextStyle(color: p.textSecondary, fontSize: 13)),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(builder: (context, c) {
          // Full day names when the longest fits its segment; "Sat" and so
          // on on a narrow phone or at a large text size.
          final style = DefaultTextStyle.of(context).style.copyWith(fontWeight: FontWeight.w600);
          final longest = TextPainter(
            text: TextSpan(text: WeekStart.label(DateTime.saturday), style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final segment = (c.maxWidth - 8) / WeekStart.options.length;
          final full = longest.width + AppSpacing.md <= segment;
          longest.dispose();
          return GlassSegmented<int>(
            values: WeekStart.options,
            selected: weekStart,
            labelOf: full ? WeekStart.label : WeekStart.shortLabel,
            onChanged: context.read<SettingsController>().setWeekStart,
          );
        }),
      ],
    );
  }
}
