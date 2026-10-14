import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../screens/pro_screen.dart';
import '../services/upsell_policy.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'charts.dart';
import 'common.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// Wraps a Pro-only control or panel.
///
/// With Pro, [child] shows as is. Without it, the child gets a PRO badge
/// and a tap opens the Pro screen for [feature] (`/pro` with
/// `{'feature': name}`), or [locked] shows instead: [ProGate.panel] lists
/// what the feature can do. Never a blurred copy of the user's own data
/// (roadmap §5.1).
///
/// [place] says where it is. Pro never appears in a workout, the routine
/// builder, onboarding or History (roadmap §5.3): there a gate is a bug.
/// Debug builds assert, both on [place] and on the screens above it; a
/// release build shows nothing to a free user rather than an upsell.
class ProGate extends StatelessWidget {
  const ProGate({
    super.key,
    required this.feature,
    required this.place,
    required this.child,
    this.locked,
  });

  /// A free user sees [ProLockedPanel] (what [feature] can do) in place of
  /// [child].
  ProGate.panel({super.key, required this.feature, required this.place, required this.child})
    : locked = ProLockedPanel(feature: feature);

  final ProFeature feature;
  final UpsellPlace place;
  final Widget child;
  final Widget? locked;

  /// Screens (by widget type) where Pro must never show. Checked in debug
  /// builds only, since release builds may obfuscate type names.
  static const forbiddenScreens = {
    'ActiveSessionScreen',
    'RoutineBuilderScreen',
    'HistoryScreen',
    'SessionTile',
    'SessionDetailScreen',
    'WorkoutSummaryScreen',
    'FinishSummaryScreen',
    // Onboarding: P1's Welcome today, P5's `Onboarding*` pages later.
    'WelcomeScreen',
    // The lifter's data, free forever (FreePromise): Settings › Data and
    // the screens it opens.
    'DataSettingsSection',
    'BackupScreen',
    'WorkoutImportScreen',
    'RecentlyDeletedScreen',
    // P2's progress photos: the lifter's own (body) photos.
    'ProgressPhotosScreen',
  };
  static const forbiddenScreenPrefixes = ['Onboarding'];

  static bool isForbiddenScreen(String typeName) =>
      forbiddenScreens.contains(typeName) || forbiddenScreenPrefixes.any(typeName.startsWith);

  /// The nearest forbidden screen above [context], or null.
  static String? forbiddenAncestor(BuildContext context) {
    String? found;
    context.visitAncestorElements((e) {
      final name = e.widget.runtimeType.toString();
      if (isForbiddenScreen(name)) {
        found = name;
        return false;
      }
      return true;
    });
    return found;
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      if (!UpsellPolicy.allowsProGate(place)) {
        throw FlutterError(
          'ProGate(${feature.name}) at ${place.name}: Pro never appears there (roadmap §5.3).',
        );
      }
      final screen = forbiddenAncestor(context);
      if (screen != null) {
        throw FlutterError(
          'ProGate(${feature.name}) inside $screen: Pro never appears there (roadmap §5.3).',
        );
      }
      return true;
    }());
    final isPro = context.select<ProController, bool>((p) => p.isPro);
    if (isPro) return child;
    if (!UpsellPolicy.allowsProGate(place)) return const SizedBox.shrink();
    return locked ?? _LockedControl(feature: feature, child: child);
  }
}

/// The child, untouchable, with a PRO badge; a tap opens Pro.
class _LockedControl extends StatelessWidget {
  const _LockedControl({required this.feature, required this.child});
  final ProFeature feature;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void open() => ProScreen.push(context, feature: feature);
    return Semantics(
      button: true,
      label: tr('{0}, Pro', [tr(feature.title)]),
      onTapHint: tr('see Pro'),
      onTap: open,
      excludeSemantics: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AbsorbPointer(child: child),
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(borderRadius: BorderRadius.circular(AppRadii.md), onTap: open),
            ),
          ),
          const PositionedDirectional(top: 6, end: 6, child: IgnorePointer(child: ProBadge())),
        ],
      ),
    );
  }
}

/// The small "PRO" tag: yellow plate, dark text (about 8:1 contrast).
class ProBadge extends StatelessWidget {
  const ProBadge({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: tr('Pro'),
    excludeSemantics: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: PlateColors.yellow,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          tr('PRO'),
          style: TextStyle(
            color: PlateColors.rubber,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
        ),
      ),
    ),
  );
}

/// A Pro feature that is free until Pro goes on sale ([EarlyAccess]): the
/// PRO badge and "Free for now"; once sales open, the PRO badge alone.
class EarlyAccessBadge extends StatelessWidget {
  const EarlyAccessBadge({super.key});

  @override
  Widget build(BuildContext context) => context.select<ProController, bool>((p) => p.salesOpen)
      ? const ProBadge()
      : Semantics(
    label: tr('Pro, {0}', [tr(EarlyAccess.badge).toLowerCase()]),
    excludeSemantics: true,
    // Wraps at large text rather than running off a narrow row.
    child: Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const ProBadge(),
        Text(
          tr(EarlyAccess.badge),
          style: TextStyle(color: context.palette.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

/// What a Pro feature can do, for a free user: a plain list and a way to
/// see Pro. Nothing of the user's own data, blurred or otherwise.
class ProLockedPanel extends StatelessWidget {
  const ProLockedPanel({super.key, required this.feature});
  final ProFeature feature;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const ProBadge(),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  tr(feature.title),
                  style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(tr(feature.summary), style: TextStyle(color: p.textSecondary, height: 1.35)),
          const SizedBox(height: AppSpacing.md),
          for (final point in feature.points) ProPoint(tr(point)),
          const SizedBox(height: AppSpacing.sm),
          GlassButton(
            label: tr('See what Pro adds'),
            icon: Icons.arrow_forward_rounded,
            expand: true,
            onPressed: () => ProScreen.push(context, feature: feature),
          ),
        ],
      ),
    );
  }
}

/// One line of a feature list.
class ProPoint extends StatelessWidget {
  const ProPoint(this.text, {super.key, this.icon = Icons.check_rounded});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: TextStyle(color: p.textPrimary, height: 1.35)),
          ),
        ],
      ),
    );
  }
}

/// The one unsolicited upsell: a dismissible Insights+ tile for Trends,
/// shown only when [UpsellPolicy.mayShowTrendsTile] allows it.
class ProTrendsTile extends StatefulWidget {
  const ProTrendsTile({super.key, required this.finishedWorkouts, this.inWorkout = false});

  final int finishedWorkouts;
  final bool inWorkout;

  @override
  State<ProTrendsTile> createState() => _ProTrendsTileState();
}

class _ProTrendsTileState extends State<ProTrendsTile> {
  var _dismissed = false;
  var _recorded = false;

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final show =
        !_dismissed &&
        pro.upsell.mayShowTrendsTile(
          finishedWorkouts: widget.finishedWorkouts,
          isPro: pro.isPro,
          inWorkout: widget.inWorkout,
        );
    if (!show) return const SizedBox.shrink();
    if (!_recorded) {
      _recorded = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => pro.upsell.recordShown(UpsellPlace.trends),
      );
    }
    final p = context.palette;
    const feature = ProFeature.insightsPlus;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.sm,
      ),
      onTap: () => ProScreen.push(context, feature: feature),
      child: Row(
        children: [
          const ProBadge(),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(feature.title),
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                ),
                Text(tr(feature.summary), style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ],
            ),
          ),
          IconButton(
            tooltip: tr('Not now'),
            icon: Icon(Icons.close_rounded, color: p.textSecondary),
            onPressed: () {
              setState(() => _dismissed = true);
              pro.upsell.dismissTrendsTile();
            },
          ),
        ],
      ),
    );
  }
}

/// "Your Pro preview ends Friday": shown in Trends two days before the end
/// (no push notification, money.md §1.4).
class ProPreviewBanner extends StatelessWidget {
  const ProPreviewBanner({super.key, this.margin = EdgeInsets.zero});

  /// Space around the banner, only while it shows.
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final end = pro.previewEndsAt;
    if (!pro.previewEndingSoon || end == null) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: margin,
      child: GlassPanel(
        onTap: () => ProScreen.push(context),
        child: Row(
          children: [
            Icon(Icons.hourglass_bottom_rounded, color: p.accent),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                tr('Your Pro preview ends {0}. Nothing you made will be locked.', [DateFormat.EEEE().format(end)]),
                style: TextStyle(color: p.textPrimary, height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [range] as a chart may show it: a year or all time only with
/// `ProController.allTimeCharts` ([full]), else the free 4 months.
ChartRange chartRangeFor(ChartRange range, {required bool full}) =>
    full || !range.isPro ? range : ChartRange.fourMonths;

/// The 4M / 1Y / All choice under a chart (`FreeCharts`). With
/// `ProController.allTimeCharts` it is a plain choice. Without, a year and
/// all time open Pro for Insights+, with a line saying so; where Pro never
/// shows ([upsell] false: an exercise opened from a workout or the routine
/// builder, roadmap §5.3) the choice gives way to "Last 4 months".
class ChartRangeControl extends StatelessWidget {
  const ChartRangeControl({
    super.key,
    required this.selected,
    required this.onChanged,
    this.upsell = true,
  });

  final ChartRange selected;
  final ValueChanged<ChartRange> onChanged;
  final bool upsell;

  @override
  Widget build(BuildContext context) {
    final full = context.select<ProController, bool>((p) => p.allTimeCharts);
    final shown = chartRangeFor(selected, full: full);
    final control = GlassSegmented<ChartRange>(
      values: ChartRange.values,
      selected: shown,
      labelOf: (r) => r.label,
      onChanged: (r) => full || !r.isPro
          ? onChanged(r)
          : ProScreen.push(context, feature: ProFeature.insightsPlus),
    );
    if (full) return control;
    final window = tr('Charts show the last {0} months.', ['${FreeCharts.months}']);
    if (!upsell) return Text(window, style: context.secondaryText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        control,
        const SizedBox(height: AppSpacing.xs),
        Text('$window ${tr('A year and all time come with Pro.')}',
            style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// Under a long-range chart in Trends while charts are windowed
/// (`ProController.allTimeCharts` false): how far back it reaches, and a
/// way to see Pro. Nothing otherwise. Trends only: Pro never shows in a
/// workout (roadmap §5.3).
class ChartWindowNote extends StatelessWidget {
  const ChartWindowNote({super.key});

  @override
  Widget build(BuildContext context) {
    if (context.select<ProController, bool>((p) => p.allTimeCharts)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.xs,
        children: [
          Text(
            '${tr('Charts show the last {0} months.', ['${FreeCharts.months}'])} '
            '${tr('A year and all time come with Pro.')}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          AdaptiveTextButton(
            label: tr('See Pro'),
            onPressed: () => ProScreen.push(context, feature: ProFeature.insightsPlus),
          ),
        ],
      ),
    );
  }
}
