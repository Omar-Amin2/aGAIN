import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/pro_features.dart';
import '../models/body_measurement.dart';
import '../state/body_store.dart';
import '../state/pro_controller.dart';
import '../state/progress_photo_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/interactive_line_chart.dart';
import '../widgets/inbody_scans_card.dart';
import '../widgets/measurement_sheet.dart';
import 'nutrition_screen.dart';
import '../services/upsell_policy.dart';
import '../widgets/pro_gate.dart';
import 'progress_photos_screen.dart';
import '../l10n/l10n.dart';

/// Opens Measures ([AppRoutes.body]) on [kind]'s chart; body weight unless
/// told otherwise.
Future<void> openBodyScreen(BuildContext context, {MeasurementKind? kind}) =>
    Navigator.of(context).pushNamed(AppRoutes.body, arguments: {'kind': ?kind});

/// Measures (`/body`, logging.md §16.2, hevy-reference §4.5 and H21): body
/// weight and the tape measurements. Once Pro is on sale a free lifter logs
/// body weight and waist ([EarlyAccess]): the other kinds' chips say Pro and
/// still show what was logged, and their empty card offers Pro, not a Log
/// that would open on body weight.
///
/// The top card charts the kind picked in the chips under it (body weight
/// first), with its latest value and date, the change over the range and
/// a 4M / 1Y / All choice. Under it, that kind's history, newest first:
/// tap an entry to correct it, swipe it away to delete it (with Undo). An
/// entry logged with a progress photo shows a photo button that opens it.
/// "Log measurement" adds one (the floating button on Android, the bar's +
/// on iOS). Values show in Settings' unit, kg or lb and cm or in, and are
/// stored metric (§16.4). Under the chips, before the history, the
/// nutrition targets ([NutritionTargetsCard]), which follow the latest
/// weigh-in: below the chart most visits are for, and one short row while
/// they aren't set up.
///
/// It is also the Progress tab's Measures page ([BodyScreen.tab], owner,
/// 17 Oct): the same content without a screen of its own; the tab's header
/// has the photos and iOS's "+", the shell Android's floating button, and
/// both log through [BodyScreenState.log]. This screen stays for Settings'
/// body weight row, whose Back comes back to Settings.
class BodyScreen extends StatefulWidget {
  const BodyScreen({super.key, this.initialKind = MeasurementKind.weight}) : inTab = false;

  /// The Progress tab's page: the content alone, on body weight.
  const BodyScreen.tab({super.key})
      : initialKind = MeasurementKind.weight,
        inTab = true;

  /// The route's arguments: `{'kind': MeasurementKind?}`.
  factory BodyScreen.fromArguments(Map<Object?, Object?> args) =>
      BodyScreen(initialKind: args['kind'] as MeasurementKind? ?? MeasurementKind.weight);

  final MeasurementKind initialKind;

  /// The Progress tab's page, not a screen of its own.
  final bool inTab;

  @override
  State<BodyScreen> createState() => BodyScreenState();
}

class BodyScreenState extends State<BodyScreen> {
  late MeasurementKind _kind = widget.initialKind;
  ChartRange _range = ChartRange.fourMonths;

  /// "Log measurement": the sheet, on the kind charted.
  Future<void> log() async =>
      _after(await showMeasurementSheet(context, kind: _kind, allowAnother: true), edited: false);

  /// Charts [kind] (Trends' Body weight card opening the tab's page).
  void showKind(MeasurementKind kind) {
    if (kind != _kind) setState(() => _kind = kind);
  }

  Future<void> _edit(BodyMeasurement m) async =>
      _after(await showMeasurementSheet(context, editing: m), edited: true);

  void _after(MeasurementSheetResult? result, {required bool edited}) {
    if (result == null || !mounted) return;
    if (result.deleted) {
      deleteMeasurementWithUndo(context, result.measurement);
      return;
    }
    // The chart follows what was just logged.
    setState(() => _kind = result.measurement.kind);
    announceMeasurementSaved(context, result, edited: edited);
  }

  @override
  Widget build(BuildContext context) {
    final body = context.watch<BodyStore>();
    final photos = context.read<ProgressPhotoStore>();
    final (unit, length) = context.select<SettingsController, (WeightUnit, LengthUnit)>(
      (s) => (s.bodyWeightUnit, s.tapeUnit),
    );
    // Selected, so Pro bought from here unlocks the kinds on the way back.
    final locked = !context.select<ProController, bool>((p) => p.earlyAccessUsable);
    final onSale = context.select<ProController, bool>((p) => p.salesOpen);
    final ios = AppPlatform.isIOS;
    // In the tab the list ends clear of the bar and the shell's floating
    // button (Android); its own screen clears its button.
    final end = !widget.inTab ? 96.0 : navClearance(context) + (ios ? AppSpacing.lg : 56 + AppSpacing.lg);
    final content = !body.isLoaded
        ? const SizedBox.shrink()
        : body.isEmpty
            ? ListView(
                padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, widget.inTab ? end : AppSpacing.lg),
                children: [
                  EmptyState(
                    icon: AppIcons.measures,
                    title: tr('No measurements yet'),
                    message: !onSale
                        ? tr('Log your body weight to chart it here, and your body fat, waist, chest, arms and more when you measure them. Body weight and waist are free; the rest are Pro, free for now.')
                        : locked
                            ? tr('Log your body weight to chart it here, and your waist when you measure it. Body fat, chest, arms and more are Pro.')
                            : tr('Log your body weight to chart it here, and your body fat, waist, chest, arms and more when you measure them.'),
                    // The bar's + is small on iOS; Android has the button.
                    actionLabel: ios ? tr('Log measurement') : null,
                    onAction: ios ? log : null,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  const InBodyScansCard(),
                  const SizedBox(height: AppSpacing.md),
                  const NutritionTargetsCard(),
                ],
              )
            // The history follows the photo box too: a photo linked or
            // deleted elsewhere adds or drops its button.
            : ValueListenableBuilder(
                valueListenable: photos.listenable(),
                builder: (context, _, _) => _content(context, body, photos, unit, length, locked: locked, end: end),
              );
    if (widget.inTab) return content;
    return GlassScaffold(
      appBar: AppBar(
        title: Text(tr('Measures')),
        actions: [
          // The photos beside the measurements (Hevy's Measures has them),
          // empty page included; Trends' body card has them too.
          if (photos.canSave || photos.length > 0)
            IconButton(
              icon: Icon(AppIcons.photos),
              tooltip: tr('Progress photos'),
              onPressed: () => Navigator.of(context).pushNamed(AppRoutes.progressPhotos),
            ),
          if (ios)
            IconButton(icon: Icon(AppIcons.add), tooltip: tr('Log measurement'), onPressed: log),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      floatingActionButton: ios
          ? null
          : FloatingActionButton.extended(
              onPressed: log,
              icon: Icon(AppIcons.add),
              label: Text(tr('Log measurement')),
            ),
      body: content,
    );
  }

  /// What to chart, from the card's title (owner, 22 Oct: eleven chips in
  /// three rows, and as many again once everything is measured): what has
  /// been measured first, each with its latest value, then the rest under
  /// "Not measured yet" (a scan's own kinds only once logged: before that
  /// the InBody card offers them). Marked Pro, but still the chart's: what
  /// was logged stays theirs to see and edit (decisions, 13 Oct).
  Future<void> _pick(BodyStore body, {required bool locked}) async {
    final settings = context.read<SettingsController>();
    final unit = settings.bodyWeightUnit;
    final length = settings.tapeUnit;
    final measured = [
      for (final k in MeasurementKind.values)
        if (body.latest(k) != null) k,
    ];
    final rest = [
      for (final k in MeasurementKind.values)
        if (body.latest(k) == null && !k.scanOnly) k,
    ];
    final picked = await showGlassSheet<MeasurementKind>(
      context,
      builder: (ctx) {
        final p = ctx.palette;
        Widget row(MeasurementKind k) {
          final latest = body.latest(k);
          final label = locked && EarlyAccess.isProMeasurement(k) ? tr('{0} · Pro', [k.label]) : k.label;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 48,
            title: Text(label, style: TextStyle(fontWeight: k == _kind ? FontWeight.w700 : FontWeight.w500)),
            trailing: latest == null
                ? (k == _kind ? Icon(Icons.check_rounded, color: p.accentText) : null)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(k.format(latest.value, unit, length: length), style: TextStyle(color: p.textSecondary)),
                      if (k == _kind) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Icon(Icons.check_rounded, color: p.accentText),
                      ],
                    ],
                  ),
            selected: k == _kind,
            onTap: () => Navigator.pop(ctx, k),
          );
        }

        return SheetPullToClose(
          child: SingleChildScrollView(
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr('Chart'), style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: AppSpacing.sm),
                  for (final k in measured) row(k),
                  if (rest.isNotEmpty) ...[
                    if (measured.isNotEmpty) const SizedBox(height: AppSpacing.md),
                    SectionLabel(tr('Not measured yet')),
                    for (final k in rest) row(k),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) setState(() => _kind = picked);
  }

  Widget _content(BuildContext context, BodyStore body, ProgressPhotoStore photos, WeightUnit unit, LengthUnit length,
      {required bool locked, required double end}) {
    final history = body.history(_kind);
    // The InBody card above the history: after a long history it was out of
    // sight (owner, 19 Oct).
    // Each linked measurement's photo whose file is there, read once (the
    // newest, as `photoForMeasurement` picks).
    final photoOf = <String, String>{};
    for (final photo in photos.photos) {
      if (photo.measurementIds.isEmpty || photos.fileOf(photo) == null) continue;
      for (final id in photo.measurementIds) {
        photoOf.putIfAbsent(id, () => photo.id);
      }
    }
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0),
          sliver: SliverList.list(children: [
            _ChartCard(
              kind: _kind,
              history: history,
              unit: unit,
              length: length,
              // A year or all time only with Pro once it is on sale (FreeCharts).
              range: chartRangeFor(_range,
                  full: context.select<ProController, bool>((p) => p.allTimeCharts)),
              onRange: (r) => setState(() => _range = r),
              onLog: log,
              onPick: () => _pick(body, locked: locked),
              locked: locked && EarlyAccess.isProMeasurement(_kind),
            ),
            const SizedBox(height: AppSpacing.md),
            const InBodyScansCard(),
            const SizedBox(height: AppSpacing.md),
            const NutritionTargetsCard(),
            if (history.isNotEmpty) SectionLabel(tr('{0} history', [_kind.label])),
          ]),
        ),
        SliverPadding(
          // Clear of the floating button at the end.
          padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, end),
          sliver: SliverList.separated(
            itemCount: history.length,
            separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
            itemBuilder: (context, i) {
              final m = history[i];
              final older = i + 1 < history.length ? history[i + 1] : null;
              return _HistoryRow(
                key: ValueKey(m.id),
                measurement: m,
                change: older == null ? null : m.value - older.value,
                unit: unit,
                length: length,
                photoId: photoOf[m.id],
                onTap: () => _edit(m),
                onDelete: () => deleteMeasurementWithUndo(context, m),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The chart of one kind over [range]: the latest value and its date, the
/// change since the first entry in range (and for body weight the change
/// over 30 days, logging.md §16.2, as Trends' card has it), the line, and
/// the range choice.
class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.kind,
    required this.history,
    required this.unit,
    required this.length,
    required this.range,
    required this.onRange,
    required this.onLog,
    required this.onPick,
    this.locked = false,
  });

  final MeasurementKind kind;

  /// Newest first.
  final List<BodyMeasurement> history;
  final WeightUnit unit;
  final LengthUnit length;
  final ChartRange range;
  final ValueChanged<ChartRange> onRange;
  final VoidCallback onLog;

  /// The title's tap: what to chart.
  final VoidCallback onPick;

  /// Logging [kind] is Pro for this lifter (on sale, without Pro).
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = kind.label.toLowerCase();
    final proLine = tr('Logging {0} is Pro. Body weight and waist stay free.', [name]);
    // "Body weight ▾": what the card charts, and the way to another.
    Widget title(TextStyle style) => Semantics(
          button: true,
          label: tr('Chart: {0}, change', [kind.label]),
          excludeSemantics: true,
          child: InkWell(
            onTap: onPick,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(kind.label, style: style)),
                  Icon(Icons.arrow_drop_down_rounded, color: style.color ?? p.textPrimary),
                ],
              ),
            ),
          ),
        );
    if (history.isEmpty) {
      return GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(alignment: AlignmentDirectional.centerStart, child: title(Theme.of(context).textTheme.titleLarge!)),
            if (locked) ...[
              // Not "Log chest": the sheet would open on body weight.
              Text(proLine, style: context.secondaryText),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: tr('See what Pro adds'), onPressed: () => ProGate.open(context, from: UpsellPlace.measures)),
            ] else ...[
              Text(tr('No {0} entries yet. Log one and it charts here.', [name]), style: context.secondaryText),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: tr('Log {0}', [name]), icon: Icons.add, onPressed: onLog),
            ],
          ],
        ),
      );
    }
    final now = clock.now();
    final latest = history.first;
    final from = range.start(now);
    final shown = [
      for (final m in history.reversed)
        if (from == null || !m.measuredAt.isBefore(from)) m,
    ];
    final rangeLine = _changeLine(shown, now);
    final recent = kind == MeasurementKind.weight && history.length > 1
        ? RecentChange.of(history, now: now)
        : null;
    final recentLine = recent == null ? null : recentChangeText(recent, unit, length: length);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: title(TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600, fontSize: 16)),
          ),
          // Hevy's headline: the value, and its day in the accent.
          MergeSemantics(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: AppSpacing.sm,
              children: [
                Text(kind.format(latest.value, unit, length: length), style: AppType.numeral(32, color: p.textPrimary)),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    _day(latest.measuredAt, now),
                    style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          Text(rangeLine, style: context.secondaryText),
          if (recentLine != null && recentLine != rangeLine) Text(recentLine, style: context.secondaryText),
          if (locked) Text(proLine, style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          if (shown.isEmpty)
            SizedBox(
              height: SparkLine.minHeight,
              child: Center(
                child: Text(tr('No {0} entries in {1}.', [name, range.spoken]),
                    textAlign: TextAlign.center, style: context.secondaryText),
              ),
            )
          else
            InteractiveLineChart(
              dates: [for (final m in shown) m.measuredAt],
              values: [for (final m in shown) kind.toDisplay(m.value, unit, length: length)],
              rangeStart: from ?? shown.first.measuredAt,
              rangeEnd: now,
              metric: kind.label,
              formatDate: _short,
              formatTooltipDate: (date) => DateFormat.yMMMd().format(date),
              formatValue: (value) => kind.format(kind.fromDisplay(value, unit, length: length), unit, length: length),
              formatAxisValue: (value, interval) =>
                  '${formatLineChartNumber(value, interval)}${kind.displayUnit(unit, length: length).isEmpty ? '' : ' ${kind.displayUnit(unit, length: length)}'}',
              interactionHint: tr('Tap a point to see its value.'),
              semanticLabel: _spoken(shown),
              emptyText: tr('No {0} entries in {1}.', [name, range.spoken]),
            ),
          const SizedBox(height: AppSpacing.md),
          ChartRangeControl(selected: range, onChanged: onRange, place: UpsellPlace.measures),
        ],
      ),
    );
  }

  /// "−1.3 kg since Aug 19", "First entry in the last 4 months", or the
  /// latest entry's age when none is in range.
  String _changeLine(List<BodyMeasurement> shown, DateTime now) {
    if (shown.isEmpty) return tr('Latest entry before {0}', [range.spoken]);
    if (shown.length == 1) return tr('One entry in {0}', [range.spoken]);
    final change = kind.formatChange(shown.last.value - shown.first.value, unit, length: length);
    return tr('{0} since {1}', [change, _short(shown.first.measuredAt)]);
  }

  /// The chart in words: "Body weight over the last 4 months, 4 entries:
  /// from 82.4 kg on Aug 19 to 81.1 kg on Sep 30, lowest 81.1 kg, highest
  /// 82.4 kg".
  String _spoken(List<BodyMeasurement> shown) {
    final values = [for (final m in shown) m.value];
    final lo = values.reduce((a, b) => a < b ? a : b);
    final hi = values.reduce((a, b) => a > b ? a : b);
    final first = shown.first, last = shown.last;
    final count = plural(shown.length, 'entry');
    return tr('{0} over {1}, {2}: from {3} on {4} to {5} on {6}, lowest {7}, highest {8}', [kind.label, range.spoken, count, kind.format(first.value, unit, length: length), _short(first.measuredAt), kind.format(last.value, unit, length: length), _short(last.measuredAt), kind.format(lo, unit, length: length), kind.format(hi, unit, length: length)]);
  }
}

/// [c] in words (logging.md §16.2): "−0.8 kg in 30 days", "−5 kg since
/// Jan 1, 2025" when the entry compared with isn't about 30 days old,
/// "Your first weigh-in", or "No weigh-in in the last 30 days".
String recentChangeText(RecentChange c, WeightUnit unit, {LengthUnit? length}) {
  final kind = c.latest.kind;
  final weight = kind == MeasurementKind.weight;
  final days = c.window.inDays;
  if (c.isFirst) return weight ? tr('Your first weigh-in') : tr('Your first entry');
  if (c.isStale) return weight ? tr('No weigh-in in the last {0} days', [days]) : tr('No entry in the last {0} days', [days]);
  final change = kind.formatChange(c.delta!, unit, length: length);
  return c.spansWindow
      ? tr('{0} in {1} days', [change, days])
      : tr('{0} since {1}', [change, _short(c.before!.measuredAt)]);
}

/// "Oct 1"; with the year when it isn't this year's.
String _short(DateTime d) =>
    d.year == clock.now().year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);

/// "Today", "Yesterday", else [_short].
String _day(DateTime d, DateTime now) {
  final days = calendarDaysBetween(d, now);
  return switch (days) {
    0 => tr('Today'),
    1 => tr('Yesterday'),
    _ => _short(d),
  };
}

/// One entry: its value, day and note, the change from the entry before
/// it, and a button for the photo it was logged with. Tap to edit; swipe
/// left, or a screen reader's Delete action, to delete it with Undo.
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    super.key,
    required this.measurement,
    required this.change,
    required this.unit,
    required this.length,
    required this.photoId,
    required this.onTap,
    required this.onDelete,
  });

  final BodyMeasurement measurement;

  /// From the entry before it, in stored units; null for the first.
  final double? change;
  final WeightUnit unit;
  final LengthUnit length;

  /// The linked progress photo whose file is there.
  final String? photoId;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final m = measurement;
    final kind = m.kind;
    final date = DateFormat.yMMMd().format(m.measuredAt);
    final note = m.note;
    final change = this.change;
    final photoId = this.photoId;
    return Dismissible(
      key: ValueKey('dismiss-${m.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: AppSpacing.lg),
        decoration: BoxDecoration(
          color: p.danger.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: Icon(AppIcons.delete, color: p.dangerText),
      ),
      onDismissed: (_) => onDelete(),
      // The swipe's action on the row's own button, which a screen reader
      // focuses (on a wrapper it reached only an unlabelled node).
      child: GlassPanel(
        radius: AppRadii.md,
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.cardInset, AppSpacing.sm, AppSpacing.sm, AppSpacing.sm),
        onTap: onTap,
        customSemanticsActions: {CustomSemanticsAction(label: tr('Delete entry')): onDelete},
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(kind.format(m.value, unit, length: length), style: AppType.numeral(22, color: p.textPrimary)),
                    Text(date, style: context.secondaryText),
                    if (note != null)
                      Text(note, style: TextStyle(color: p.textPrimary, fontSize: 14)),
                  ],
                ),
              ),
              if (change != null) ...[
                const SizedBox(width: AppSpacing.sm),
                Text(kind.formatChange(change, unit, length: length), style: context.secondaryText),
              ],
              if (photoId != null)
                IconButton(
                  icon: Icon(AppIcons.photos),
                  tooltip: tr('Open the progress photo'),
                  onPressed: () => openProgressPhoto(context, photoId),
                )
              else
                const SizedBox(width: AppSpacing.sm),
            ],
          ),
        ),
      ),
    );
  }
}
