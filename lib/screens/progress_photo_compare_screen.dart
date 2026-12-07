import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../models/body_measurement.dart';
import '../models/progress_photo.dart';
import '../state/body_store.dart';
import '../state/progress_photo_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/progress_photo_image.dart';
import '../l10n/l10n.dart';

/// Shows progress photos [a] and [b] side by side (H21), the older first.
Future<void> openPhotoCompare(BuildContext context, String a, String b) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ProgressPhotoCompareScreen(firstId: a, secondId: b)),
    );

/// The weigh-in that goes with [photo]: the one it was logged with
/// (`ProgressPhoto.measurementIds`), else the nearest in time, before or
/// after; null when there is no weigh-in at all.
BodyMeasurement? weighInForPhoto(ProgressPhoto photo, BodyStore body) {
  for (final id in photo.measurementIds) {
    final m = body.find(id);
    if (m != null && m.kind == MeasurementKind.weight) return m;
  }
  return body.nearestWeighIn(photo.takenAt);
}

/// "81.1 kg", with the weigh-in's day when it isn't the photo's:
/// "81.1 kg · weighed Oct 1". "No weigh-in" without one.
String weighInText(ProgressPhoto photo, BodyMeasurement? weighIn, WeightUnit unit) {
  if (weighIn == null) return tr('No weigh-in');
  final value = MeasurementKind.weight.format(weighIn.value, unit);
  if (DateUtils.isSameDay(weighIn.measuredAt, photo.takenAt)) return value;
  return tr('{0} · weighed {1}', [value, DateFormat.MMMd().format(weighIn.measuredAt)]);
}

/// The photo viewer's line: "Body weight 81.1 kg · weighed Oct 1", or
/// nothing before the first weigh-in.
class PhotoWeighInLine extends StatelessWidget {
  const PhotoWeighInLine({super.key, required this.photo});

  final ProgressPhoto photo;

  @override
  Widget build(BuildContext context) {
    final body = context.watch<BodyStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.bodyWeightUnit);
    final weighIn = weighInForPhoto(photo, body);
    if (weighIn == null) return const SizedBox.shrink();
    return Text(tr('Body weight {0}', [weighInText(photo, weighIn, unit)]), style: context.secondaryText);
  }
}

/// How the compare shows the two photos.
enum CompareMode {
  sideBySide('Side by side'),
  slider('Slider');

  const CompareMode(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Two progress photos, before and after (H21, ux.md §5.13): side by side,
/// or one over the other with a slider that moves the line between them.
/// Each has its date and the weigh-in nearest to it, and the top says how
/// far apart they are, in days and in body weight.
class ProgressPhotoCompareScreen extends StatefulWidget {
  const ProgressPhotoCompareScreen({super.key, required this.firstId, required this.secondId});

  final String firstId;
  final String secondId;

  @override
  State<ProgressPhotoCompareScreen> createState() => _ProgressPhotoCompareScreenState();
}

class _ProgressPhotoCompareScreenState extends State<ProgressPhotoCompareScreen> {
  CompareMode _mode = CompareMode.sideBySide;

  /// Where the line between the two sits in the slider, from 0 (all after)
  /// to 1 (all before).
  double _split = 0.5;

  @override
  Widget build(BuildContext context) {
    final store = context.read<ProgressPhotoStore>();
    final body = context.watch<BodyStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.bodyWeightUnit);
    return ValueListenableBuilder(
      valueListenable: store.listenable(keys: [widget.firstId, widget.secondId]),
      builder: (context, _, _) {
        final a = store.find(widget.firstId);
        final b = store.find(widget.secondId);
        if (a == null || b == null) {
          return GlassScaffold(
            appBar: AppBar(title: Text(tr('Compare'))),
            body: ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                EmptyState(
                  icon: Icons.image_not_supported_outlined,
                  title: tr('A photo is gone'),
                  message: tr('One of the two photos was deleted. Go back and pick another.'),
                ),
              ],
            ),
          );
        }
        // Before is the older; two of one moment keep the order picked.
        final (before, after) = b.takenAt.isBefore(a.takenAt) ? (b, a) : (a, b);
        final beforeWeight = weighInForPhoto(before, body);
        final afterWeight = weighInForPhoto(after, body);
        return GlassScaffold(
          appBar: AppBar(title: Text(tr('Compare'))),
          body: LayoutBuilder(builder: (context, constraints) {
            // The pictures take most of the height, and never less than a
            // usable size: at large text the page scrolls instead.
            final imageHeight = math.max(240.0, constraints.maxHeight * 0.6);
            return ListView(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
              children: [
                GlassSegmented<CompareMode>(
                  values: CompareMode.values,
                  selected: _mode,
                  labelOf: (m) => m.label,
                  onChanged: (m) => setState(() => _mode = m),
                ),
                const SizedBox(height: AppSpacing.md),
                _Summary(
                  before: before,
                  after: after,
                  beforeWeight: beforeWeight,
                  afterWeight: afterWeight,
                  unit: unit,
                ),
                const SizedBox(height: AppSpacing.md),
                if (_mode == CompareMode.sideBySide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _Pane(
                          label: tr('Before'),
                          photo: before,
                          weighIn: beforeWeight,
                          unit: unit,
                          maxHeight: imageHeight,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: _Pane(
                          label: tr('After'),
                          photo: after,
                          weighIn: afterWeight,
                          unit: unit,
                          maxHeight: imageHeight,
                        ),
                      ),
                    ],
                  )
                else ...[
                  _Wipe(
                    before: before,
                    after: after,
                    split: _split,
                    maxHeight: imageHeight,
                    onSplit: (v) => setState(() => _split = v),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Slider.adaptive(
                    value: _split,
                    label: tr('Before {0}%', [(_split * 100).round()]),
                    semanticFormatterCallback: (v) => tr('{0}% before', [(v * 100).round()]),
                    onChanged: (v) => setState(() => _split = v),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _Caption(tr('Before'), before, beforeWeight, unit)),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: _Caption(tr('After'), after, afterWeight, unit, end: true),
                      ),
                    ],
                  ),
                ],
              ],
            );
          }),
        );
      },
    );
  }
}

/// "39 days apart · −1.3 kg", in one line over the photos.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.before,
    required this.after,
    required this.beforeWeight,
    required this.afterWeight,
    required this.unit,
  });

  final ProgressPhoto before;
  final ProgressPhoto after;
  final BodyMeasurement? beforeWeight;
  final BodyMeasurement? afterWeight;
  final WeightUnit unit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final days = calendarDaysBetween(before.takenAt, after.takenAt);
    final apart = days == 0 ? tr('Taken the same day') : tr('{0} apart', [plural(days, 'day')]);
    final bw = beforeWeight, aw = afterWeight;
    final change = bw == null || aw == null || bw.id == aw.id
        ? null
        : MeasurementKind.weight.formatChange(aw.value - bw.value, unit);
    return Text(
      change == null ? apart : tr('{0} · {1} body weight', [apart, change]),
      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 16),
    );
  }
}

/// A photo with its label, date and weigh-in, for side by side.
class _Pane extends StatelessWidget {
  const _Pane({
    required this.label,
    required this.photo,
    required this.weighIn,
    required this.unit,
    required this.maxHeight,
  });

  final String label;
  final ProgressPhoto photo;
  final BodyMeasurement? weighIn;
  final WeightUnit unit;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final date = DateFormat.yMMMd().format(photo.takenAt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.md),
              child: LayoutBuilder(
                builder: (context, c) => ProgressPhotoImage(
                  photo: photo,
                  cacheWidth: (c.maxWidth * MediaQuery.devicePixelRatioOf(context)).ceil(),
                  semanticLabel: tr('{0}: progress photo, {1}', [label, date]),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        _Caption(label, photo, weighIn, unit),
      ],
    );
  }
}

/// "Before", the date and the weigh-in under a photo.
class _Caption extends StatelessWidget {
  const _Caption(this.label, this.photo, this.weighIn, this.unit, {this.end = false});

  final String label;
  final ProgressPhoto photo;
  final BodyMeasurement? weighIn;
  final WeightUnit unit;

  /// Aligned to the end (the slider's end-side photo).
  final bool end;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final align = end ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final textAlign = end ? TextAlign.end : TextAlign.start;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: align,
        children: [
          Text(label,
              textAlign: textAlign,
              style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
          Text(DateFormat.yMMMd().format(photo.takenAt),
              textAlign: textAlign,
              style: TextStyle(color: p.textPrimary, fontSize: 15, fontWeight: FontWeight.w600)),
          Text(weighInText(photo, weighIn, unit), textAlign: textAlign, style: context.secondaryText),
        ],
      ),
    );
  }
}

/// The two photos in one frame: before on the start side of the line and
/// after on the end side, the line at [split] of the width from the start.
/// Right to left it mirrors, as the slider under it and the captions do, so
/// the thumb and the line move together and Before sits over its caption.
/// Dragging across the picture moves the line too; the slider is the
/// accessible way.
class _Wipe extends StatelessWidget {
  const _Wipe({
    required this.before,
    required this.after,
    required this.split,
    required this.maxHeight,
    required this.onSplit,
  });

  final ProgressPhoto before;
  final ProgressPhoto after;
  final double split;
  final double maxHeight;
  final ValueChanged<double> onSplit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: AspectRatio(
          aspectRatio: 3 / 4,
          child: LayoutBuilder(builder: (context, c) {
            final width = c.maxWidth;
            final cacheWidth = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
            void drag(Offset local) {
              final f = local.dx / width;
              onSplit((rtl ? 1 - f : f).clamp(0.0, 1.0));
            }

            return ExcludeSemantics(
              // The slider below says it in words; the picture is the same
              // two photos the captions name.
              child: GestureDetector(
                onHorizontalDragStart: (d) => drag(d.localPosition),
                onHorizontalDragUpdate: (d) => drag(d.localPosition),
                onTapDown: (d) => drag(d.localPosition),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ProgressPhotoImage(photo: after, cacheWidth: cacheWidth),
                      ClipRect(
                        clipper: _StartOf(split, rtl: rtl),
                        child: ProgressPhotoImage(photo: before, cacheWidth: cacheWidth),
                      ),
                      PositionedDirectional(
                        start: (width * split - 1.5).clamp(0.0, width - 3),
                        top: 0,
                        bottom: 0,
                        child: Container(width: 3, color: p.selectionEdge),
                      ),
                      PositionedDirectional(top: AppSpacing.sm, start: AppSpacing.sm, child: _Tag(tr('Before'))),
                      PositionedDirectional(top: AppSpacing.sm, end: AppSpacing.sm, child: _Tag(tr('After'))),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

/// Keeps [fraction] of the width from the start: the left, or the right
/// with [rtl].
class _StartOf extends CustomClipper<Rect> {
  const _StartOf(this.fraction, {required this.rtl});
  final double fraction;
  final bool rtl;

  @override
  Rect getClip(Size size) => rtl
      ? Rect.fromLTWH(size.width * (1 - fraction), 0, size.width * fraction, size.height)
      : Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  // The direction too: a language switch with the screen open moves it.
  @override
  bool shouldReclip(_StartOf old) => old.fraction != fraction || old.rtl != rtl;
}

/// "Before" or "After" on the picture, white on a dark pill so it reads on
/// any photo.
class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xB3000000),
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(text,
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      );
}
