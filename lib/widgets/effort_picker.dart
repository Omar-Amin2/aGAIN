import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/rpe_guide.dart';
import '../models/experience_level.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// One set's effort rating in [scale]'s terms, as a slider: RPE 6–10 in
/// half points, RIR 0–4+ (stored as RPE 10 − RIR), or Easy/Good/Hard
/// (stored as `effort`, never as RPE). The workout's effort row and the
/// History edit sheet both use it.
///
/// Dragging along it, or tapping a number, calls [onChanged] with the new
/// rating when the finger lifts. The bar is [height] tall and each number
/// at least [minChipWidth] wide; the row fits a 320 dp phone with
/// [onInfo]'s ⓘ (see [fitsInfo]).
class EffortPicker extends StatefulWidget {
  const EffortPicker({
    super.key,
    required this.scale,
    required this.rpe,
    required this.effort,
    required this.setName,
    required this.onChanged,
    this.enabled = true,
    this.onInfo,
  }) : assert(scale != EffortScale.off, 'Nothing to pick with effort off');

  final EffortScale scale;
  final double? rpe;
  final Effort? effort;

  /// "set 2", so a screen reader says which set a chip rates
  /// ("RPE for set 2: 8").
  final String setName;

  /// The new rating: an RPE, an effort, or neither (cleared).
  final void Function(double? rpe, Effort? effort) onChanged;

  final bool enabled;

  /// Opens the guide; null leaves the ⓘ out of the row.
  final VoidCallback? onInfo;

  static const minChipWidth = 44.0;

  /// The bar's height: a 48 dp target (44 pt on iOS, 48 on Android).
  static const height = 48.0;

  /// The ⓘ in the row.
  static const infoWidth = 48.0;

  /// Segments in [scale]'s bar.
  static int chipCount(EffortScale scale) => switch (scale) {
    EffortScale.rpe => 5,
    EffortScale.rir => 5,
    EffortScale.simple => 3,
    EffortScale.off => 0,
  };

  /// Whether [scale]'s chips at [minChipWidth] and the ⓘ at [infoWidth]
  /// fit [width].
  static bool fitsInfo(EffortScale scale, double width) => width >= chipCount(scale) * minChipWidth + infoWidth;

  @override
  State<EffortPicker> createState() => _EffortPickerState();
}

class _EffortPickerState extends State<EffortPicker> {
  /// The stop under the finger while it is down; null otherwise.
  int? _drag;
  double? _fingerX;

  /// The stops along the bar: RPE in half points (6, 6½ … 10), RIR 0–4+,
  /// or Easy / Good / Hard. [_Stop.marked] ones have their number shown.
  List<_Stop> _stops() {
    switch (widget.scale) {
      case EffortScale.rpe:
        return [
          for (var i = 0; i <= 8; i++)
            () {
              final v = 6 + i / 2;
              final whole = v == v.roundToDouble();
              final n = v.floor();
              return _Stop(
                label: whole ? '$n' : '$n½',
                semantic: tr('RPE for {0}: {1}', [widget.setName, whole ? '$n' : '$n.5']),
                rpe: v,
                marked: whole,
              );
            }(),
        ];
      case EffortScale.rir:
        return [
          for (final r in const [0, 1, 2, 3, 4])
            _Stop(
              label: r == 4 ? '4+' : '$r',
              semantic: tr('Reps in reserve for {0}: {1}', [widget.setName, r == 4 ? tr('4 or more') : '$r']),
              rpe: 10.0 - r,
            ),
        ];
      case EffortScale.simple:
        return [
          for (final e in Effort.values)
            _Stop(label: e.label, semantic: tr('Effort for {0}: {1}', [widget.setName, e.label]), effort: e),
        ];
      case EffortScale.off:
        return const [];
    }
  }

  int? _selected(List<_Stop> stops) {
    final rpe = widget.rpe;
    for (var i = 0; i < stops.length; i++) {
      final s = stops[i];
      if (widget.scale == EffortScale.simple) {
        if (s.effort != null && s.effort == widget.effort) return i;
      } else if (rpe != null) {
        // 4+ RIR covers anything easier.
        if (s.rpe == rpe || (widget.scale == EffortScale.rir && i == stops.length - 1 && rpe < 6)) return i;
      }
    }
    return null;
  }

  void _commit(_Stop s) => widget.onChanged(s.rpe, s.effort);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final stops = _stops();
    final selected = _selected(stops);
    final marks = [
      for (var i = 0; i < stops.length; i++)
        if (stops[i].marked) i,
    ];
    final n = stops.length;
    final enabled = widget.enabled;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final bar = LayoutBuilder(
      builder: (context, constraints) {
        const inset = 3.0;
        final width = constraints.maxWidth;
        final inner = width - 2 * inset;
        final thumb = inner / marks.length;
        double left(int i) => inset + (n < 2 ? 0 : i / (n - 1)) * (inner - thumb);
        int nearest(double x) {
          final f = ((x - inset - thumb / 2) / math.max(1, inner - thumb)).clamp(0.0, 1.0);
          return (f * (n - 1)).round();
        }

        // Right to left in Arabic: 6 at the right, as the numbers read.
        final rtl = Directionality.of(context) == TextDirection.rtl;
        void move(double dx) {
          final x = rtl ? width - dx : dx;
          final i = nearest(x);
          if (i != _drag) HapticFeedback.selectionClick();
          setState(() {
            _drag = i;
            _fingerX = x;
          });
        }

        // The gesture went to something else (a swipe down on the panel):
        // nothing was picked.
        void drop() {
          if (_drag == null) return;
          setState(() {
            _drag = null;
            _fingerX = null;
          });
        }

        void release() {
          final i = _drag;
          if (i == null) return;
          drop();
          _commit(stops[i]);
        }

        final shown = _drag ?? selected;
        final dragging = _fingerX != null;
        final thumbLeft = dragging
            ? (_fingerX! - thumb / 2).clamp(inset, width - inset - thumb)
            : shown == null
            ? inset
            : left(shown);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The numbers and the slider node speak for it.
          excludeFromSemantics: true,
          onTapDown: enabled ? (d) => move(d.localPosition.dx) : null,
          onTapUp: enabled ? (_) => release() : null,
          onTapCancel: enabled ? drop : null,
          onHorizontalDragStart: enabled ? (d) => move(d.localPosition.dx) : null,
          onHorizontalDragUpdate: enabled ? (d) => move(d.localPosition.dx) : null,
          onHorizontalDragEnd: enabled ? (_) => release() : null,
          child: Stack(
            children: [
              for (final i in marks)
                PositionedDirectional(
                  start: left(i),
                  width: thumb,
                  top: 0,
                  bottom: 0,
                  child: () {
                    // A half point just above this number speaks as it.
                    final half = i + 1 < n && !stops[i + 1].marked && selected == i + 1;
                    final s = half ? stops[i + 1] : stops[i];
                    return Semantics(
                      button: true,
                      enabled: enabled,
                      selected: selected == i || half,
                      label: s.semantic,
                      onTap: enabled ? () => _commit(stops[i]) : null,
                      excludeSemantics: true,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              stops[i].label,
                              maxLines: 1,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                fontFeatures: const [FontFeature.tabularFigures()],
                                color: enabled ? p.textSecondary : p.textDisabled,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }(),
                ),
              if (shown != null)
                AnimatedPositionedDirectional(
                  duration: dragging || reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  start: thumbLeft,
                  width: thumb,
                  top: inset,
                  bottom: inset,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: AnimatedScale(
                        scale: dragging && !reduceMotion ? 1.06 : 1,
                        duration: const Duration(milliseconds: 120),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color.alphaBlend(p.accent.withValues(alpha: 0.3), p.cardSurface),
                            border: Border.all(color: p.selectionEdge, width: 1.4),
                            borderRadius: BorderRadius.circular(AppRadii.md - 3),
                          ),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Text(
                                  stops[shown].label,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 17,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );

    // A slider (workout-ui): drag along it, or tap a number; it rates on
    // release. A screen reader steps it up and down too.
    final step = selected ?? -1;
    final slider = Opacity(
      // Nothing to rate yet: it reads as off (owner, 12 Oct).
      opacity: enabled ? 1 : 0.5,
      child: Semantics(
        container: true,
        slider: true,
        value: selected == null ? null : stops[selected].label,
        increasedValue: selected == null || step >= n - 1 ? null : stops[step + 1].label,
        decreasedValue: selected == null || step <= 0 ? null : stops[step - 1].label,
        onIncrease: enabled && selected != null && step < n - 1 ? () => _commit(stops[step + 1]) : null,
        onDecrease: enabled && selected != null && step > 0 ? () => _commit(stops[step - 1]) : null,
        child: Container(
          height: EffortPicker.height,
          decoration: BoxDecoration(
            color: p.textPrimary.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          child: bar,
        ),
      ),
    );
    final info = widget.onInfo;
    if (info == null) return slider;
    return Row(
      children: [
        Expanded(child: slider),
        SizedBox(
          width: EffortPicker.infoWidth,
          child: IconButton(
            tooltip: effortInfoTooltip(widget.scale),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: EffortPicker.infoWidth, minHeight: EffortPicker.height),
            icon: Icon(Icons.info_outline_rounded, size: 20, color: p.textSecondary),
            onPressed: info,
          ),
        ),
      ],
    );
  }
}

/// The ⓘ's tooltip for [scale]: "What is RPE?".
String effortInfoTooltip(EffortScale scale) => switch (scale) {
  EffortScale.rir => tr('What is RIR?'),
  EffortScale.simple => tr('What do the ratings mean?'),
  _ => tr('What is RPE?'),
};

/// What a rating means, said in reps left ("2 reps left" for RPE 8), for
/// the line above the slider; null with nothing picked.
String? effortMeaning(EffortScale scale, double? rpe, Effort? effort) {
  if (scale == EffortScale.simple) {
    return switch (effort) {
      Effort.easy => tr('Plenty left'),
      Effort.good => tr('{0} reps left', ['2–3']),
      Effort.hard => tr('{0} reps left', ['0–1']),
      null => null,
    };
  }
  if (rpe == null) return null;
  final left = 10 - rpe;
  if (left <= 0) return tr('No reps left');
  if (left >= 4) return tr('{0} reps left', ['4+']);
  if (left == 1) return tr('1 rep left');
  if (left == left.roundToDouble()) return tr('{0} reps left', ['${left.round()}']);
  // Half a point: between two counts ("1–2 reps left").
  return tr('{0} reps left', ['${left.floor()}–${left.ceil()}']);
}

class _Stop {
  const _Stop({required this.label, required this.semantic, this.rpe, this.effort, this.marked = true});

  final String label;
  final String semantic;
  final double? rpe;
  final Effort? effort;

  /// Its number is printed on the bar (a half point is not).
  final bool marked;
}

/// What [scale]'s ratings mean, from `lib/data/rpe_guide.dart`.
Future<void> showEffortGuide(BuildContext context, EffortScale scale) {
  final p = context.palette;
  Widget row(String value, String meaning) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(
          width: 64,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, style: AppType.numeral(24, color: p.accentLarge)),
          ),
        ),
        Expanded(
          child: Text(meaning, style: TextStyle(color: p.textSecondary, fontSize: 15)),
        ),
      ],
    ),
  );
  final title = switch (scale) {
    EffortScale.rir => tr('RIR: how many reps were left?'),
    EffortScale.simple => tr('How did that set feel?'),
    _ => tr('RPE: how hard was that set?'),
  };
  final rows = scale == EffortScale.simple
      ? [...simpleEffortGuide.map((r) => row(tr(r['label']! as String), tr(r['meaning']! as String)))]
      : [
          ...rpeGuide.map(
            (r) => row(r[scale == EffortScale.rir ? 'rir' : 'rpe']! as String, tr(r['meaning']! as String)),
          ),
        ];
  return showGlassSheet<void>(
    context,
    builder: (ctx) => SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            tr(effortGuideIntro[scale.name] ?? ''),
            style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4),
          ),
          const SizedBox(height: AppSpacing.lg),
          ...rows,
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
        ],
      ),
    ),
  );
}
