import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../screens/pro_screen.dart';
import '../services/pro_offers.dart';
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
///
/// Every tap that opens the Pro screen goes through [ProGate.open], which
/// checks its place the same way (audit D4).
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
    : locked = ProLockedPanel(feature: feature, place: place);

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
    // Not the progress photos screen: the photos moved to Pro (decisions.md,
    // 12 Oct), and its Add photos opens Pro once Pro is on sale.
  };
  static const forbiddenScreenPrefixes = ['Onboarding'];

  static bool isForbiddenScreen(String typeName) =>
      forbiddenScreens.contains(typeName) || forbiddenScreenPrefixes.any(typeName.startsWith);

  /// Opens the Pro screen, on [feature] when one was tapped, for the lifter's
  /// own tap at [from]: the one way into Pro (pro_gate_test fails a
  /// [ProScreen.push] anywhere else). Never at a place Pro doesn't appear
  /// ([UpsellPolicy.neverPlaces]) or inside one of [forbiddenScreens]: a
  /// debug build asserts, a release build opens nothing.
  ///
  /// [source] is the moment that opened it (a badge's tap, or Settings, by
  /// default), for the store's per-moment counts; [reason] the line the
  /// screen opens with ("See all 9 months of your Bench press"), and
  /// [exerciseId] the lift its chart from the lifter's log shows.
  static Future<void> open(
    BuildContext context, {
    required UpsellPlace from,
    ProFeature? feature,
    ProEntry? source,
    String? reason,
    String? exerciseId,
  }) {
    assert(() {
      if (!UpsellPolicy.mayOpenProScreen(from)) {
        throw FlutterError('Pro opened from ${from.name}: Pro never appears there (roadmap §5.3).');
      }
      final screen = forbiddenAncestor(context);
      if (screen != null) {
        throw FlutterError('Pro opened inside $screen: Pro never appears there (roadmap §5.3).');
      }
      return true;
    }());
    if (!UpsellPolicy.mayOpenProScreen(from)) return Future.value();
    return ProScreen.push(
      context,
      feature: feature,
      source: source ?? (from == UpsellPlace.settings && feature == null ? ProEntry.settings : ProEntry.badge),
      reason: reason,
      exerciseId: exerciseId,
    );
  }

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
    return locked ?? _LockedControl(feature: feature, place: place, child: child);
  }
}

/// The child, untouchable, with a PRO badge; a tap opens Pro.
class _LockedControl extends StatelessWidget {
  const _LockedControl({required this.feature, required this.place, required this.child});
  final ProFeature feature;
  final UpsellPlace place;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void open() => ProGate.open(context, from: place, feature: feature);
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

/// The small "PRO" tag, the same pill everywhere (a locked control, a
/// locked panel, Settings' looks, the Pro screen, Home's Pro row): a tint
/// of the 25 kg plate's red with dark red text, light red on the dark
/// palettes ([AppPalette.proTagFill]; owner, 18 Oct: the yellow plate read
/// as a sticker, not a mark).
///
/// It marks what Pro adds for someone without it, so it hides for a lifter
/// who has Pro (audit D8), except where [alsoForPro] says it is their own
/// (the Pro screen's status, Home's Pro row).
class ProBadge extends StatelessWidget {
  const ProBadge({super.key, this.alsoForPro = false});

  /// Shown with Pro too: the Pro screen's status says which Pro this is.
  final bool alsoForPro;

  @override
  Widget build(BuildContext context) {
    if (!alsoForPro && context.select<ProController?, bool>((p) => p?.isPro ?? false)) {
      return const SizedBox.shrink();
    }
    final p = context.palette;
    return Semantics(
      label: tr('Pro'),
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.proTagFill,
          border: Border.all(color: p.proTagEdge, width: 0.75),
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          child: Text(
            tr('PRO'),
            style: TextStyle(
              color: p.proTagText,
              fontSize: 10.5,
              height: 1.25,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
            ),
          ),
        ),
      ),
    );
  }
}

/// A Pro feature that is free until Pro goes on sale ([EarlyAccess]): the
/// PRO badge and "Free for now"; once sales open, the PRO badge alone. With
/// Pro, nothing (D8).
class EarlyAccessBadge extends StatelessWidget {
  const EarlyAccessBadge({super.key});

  @override
  Widget build(BuildContext context) => context.select<ProController, bool>((p) => p.isPro)
      ? const SizedBox.shrink()
      : context.select<ProController, bool>((p) => p.salesOpen)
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
  const ProLockedPanel({super.key, required this.feature, required this.place});
  final ProFeature feature;

  /// Where it shows, for its way to Pro ([ProGate.open]).
  final UpsellPlace place;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final showBadge = !context.select<ProController?, bool>((p) => p?.isPro ?? false);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (showBadge) ...[
                const ProBadge(),
                const SizedBox(width: AppSpacing.sm),
              ],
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
            onPressed: () => ProGate.open(context, from: place, feature: feature),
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

/// [range] as a chart may show it: a year or all time only with
/// `ProController.allTimeCharts` ([full]), else the free 4 months.
ChartRange chartRangeFor(ChartRange range, {required bool full}) =>
    full || !range.isPro ? range : ChartRange.fourMonths;

/// The 4M / 1Y / All choice under a chart (`FreeCharts`). With
/// `ProController.allTimeCharts` it is a plain choice. Without, a year and
/// all time open Pro for Insights+ ([ProGate.open] from [place]), with a
/// line saying so; where Pro never shows ([place] null: an exercise opened
/// from a workout or the routine builder, roadmap §5.3) the choice gives
/// way to "Charts show the last 4 months."
///
/// With [edge] (an exercise's chart whose history goes back further), the
/// line under it may offer all of it instead, "See all 9 months of your
/// Bench press" ([ProEntry.chartEdge], within [ProOffers]' caps), and Pro
/// opens on that lift's chart over all its months.
class ChartRangeControl extends StatelessWidget {
  const ChartRangeControl({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.place,
    this.edge,
  });

  final ChartRange selected;
  final ValueChanged<ChartRange> onChanged;
  final UpsellPlace? place;
  final ChartEdge? edge;

  @override
  Widget build(BuildContext context) {
    final full = context.select<ProController, bool>((p) => p.allTimeCharts);
    final shown = chartRangeFor(selected, full: full);
    final from = place;
    final e = edge != null && edge!.months > FreeCharts.months ? edge : null;
    final seeAll = e == null ? null : tr('See all {0} months of your {1}', ['${e.months}', e.exerciseName]);
    void openPro(UpsellPlace from) => ProGate.open(
      context,
      from: from,
      feature: ProFeature.insightsPlus,
      source: e == null ? null : ProEntry.chartEdge,
      reason: seeAll,
      exerciseId: e?.exerciseId,
    );
    final control = GlassSegmented<ChartRange>(
      values: ChartRange.values,
      selected: shown,
      labelOf: (r) => r.label,
      onChanged: (r) => full || !r.isPro || from == null ? onChanged(r) : openPro(from),
    );
    if (full) return control;
    final window = tr('Charts show the last {0} months.', ['${FreeCharts.months}']);
    if (from == null) return Text(window, style: context.secondaryText);
    final pro = context.read<ProController>();
    final offer = seeAll != null &&
        pro.proOffers.mayOffer(ProEntry.chartEdge, place: from, isPro: pro.isPro, salesOpen: pro.salesOpen);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        control,
        const SizedBox(height: AppSpacing.xs),
        if (offer)
          ProOfferShown(
            entry: ProEntry.chartEdge,
            place: from,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: AdaptiveTextButton(label: seeAll, onPressed: () => openPro(from)),
            ),
          )
        else
          Text('$window ${tr('A year and all time come with Pro.')}',
              style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// An exercise's chart at the free window: the lift, and how many months
/// its history covers ([ChartRangeControl.edge]).
class ChartEdge {
  const ChartEdge({required this.exerciseId, required this.exerciseName, required this.months});

  /// [exerciseId]'s history from [oldest] to [now], in calendar months
  /// counted inclusively (Mar to Oct is 8).
  factory ChartEdge.since(
    DateTime oldest, {
    required DateTime now,
    required String exerciseId,
    required String exerciseName,
  }) => ChartEdge(
    exerciseId: exerciseId,
    exerciseName: exerciseName,
    months: ChartRange.fourMonths.includes(oldest, now)
        ? FreeCharts.months
        : (now.year - oldest.year) * 12 + now.month - oldest.month + 1,
  );

  final String exerciseId;
  final String exerciseName;
  final int months;
}

/// A Pro offer on screen ([ProOffers]): recorded as shown after its first
/// frame, so the caps count it.
class ProOfferShown extends StatefulWidget {
  const ProOfferShown({super.key, required this.entry, required this.place, required this.child});

  final ProEntry entry;
  final UpsellPlace place;
  final Widget child;

  @override
  State<ProOfferShown> createState() => _ProOfferShownState();
}

class _ProOfferShownState extends State<ProOfferShown> {
  @override
  void initState() {
    super.initState();
    final offers = context.read<ProController>().proOffers;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      offers.recordShown(widget.entry, widget.place).catchError(
          (Object e) => debugPrint("Couldn't record the ${widget.entry.name} Pro offer: $e"));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Under a long-range chart in Trends with no range of its own while charts
/// are windowed (`ProController.allTimeCharts` false): how far back it
/// reaches, and a way to see Pro. Nothing otherwise. Trends only: Pro never
/// shows in a workout (roadmap §5.3).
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
            onPressed: () => ProGate.open(context, from: UpsellPlace.trends, feature: ProFeature.insightsPlus),
          ),
        ],
      ),
    );
  }
}
