import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/rest_limits.dart';
import '../models/rest_plan.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';
import 'session/duration_sheet.dart' show spokenDuration;
import '../l10n/l10n.dart';

/// The per-set rest widgets the workout's rest sheet and the routine
/// builder share (roadmap §3.8): one box per "rest after set k" and a
/// "→ Next" box ([RestPlanStrip], [RestBox]), the picker a box opens
/// ([showRestPicker]), the quick picks ([RestPresetChips]) and the
/// one-line summary ([restSummary]).

/// "2:00", or "Off".
String restText(int seconds) => seconds <= RestLimits.off ? tr('Off') : formatDuration(seconds);

/// [restText] as a screen reader says it: "3 minutes", "1 minute 30
/// seconds", "off".
String spokenRest(int seconds) => seconds <= RestLimits.off ? tr('off') : spokenDuration(seconds);

/// The quick picks next to a rest stepper: Off, then [RestLimits.presets]
/// (Off / 1:00 / 1:30 / 2:00 / 3:00 / 5:00).
const restPresets = [RestLimits.off, ...RestLimits.presets];

/// [plan] on one line for an exercise of [sets] working sets: "Rest 2:00",
/// "Rest 2:00 · 2 custom" or "Rest off" (roadmap §3.8, hevy-reference H9).
/// [short] leaves "Rest" out, for large text: "2:00 · 2 custom".
String restSummary(RestPlan plan, int sets, {bool short = false}) {
  final off = plan.defaultSeconds <= RestLimits.off;
  final value = off ? tr('Off') : formatDuration(plan.defaultSeconds);
  // "Rest off" whole, so Arabic can word it (بدون راحة).
  final base = short ? value : (off ? tr('Rest off') : tr('Rest {0}', [value]));
  final custom = plan.customCount(sets);
  return custom == 0 ? base : tr('{0} · {1} custom', [base, custom]);
}

/// Which box of a [RestPlanStrip]: the rest after working set [set], or
/// "→ Next" (the rest after the last working set, and after any extra
/// sets).
@immutable
class RestSlot {
  const RestSlot.after(int this.set) : assert(set >= 1);
  const RestSlot.next() : set = null;

  /// Working set k; null for "→ Next".
  final int? set;

  bool get isNext => set == null;

  @override
  bool operator ==(Object other) => other is RestSlot && other.set == set;

  @override
  int get hashCode => set.hashCode;

  @override
  String toString() => isNext ? 'RestSlot.next' : 'RestSlot.after($set)';
}

/// How a [RestBox] looks (roadmap §3.8).
enum RestBoxStyle {
  /// Box 1, the rest after each set: a solid edge.
  standard,

  /// No value of its own, so it shows the one it falls back to: a dashed
  /// edge and secondary text.
  ghost,

  /// A value of its own: an accent edge and a dot.
  custom,
}

/// One box of a [RestPlanStrip]: what it is for ("after 3", "→ Next") over
/// its value, in a 64 × 48 dp target that grows with the text. Read as one
/// button, e.g. "Rest after set 3, 3 minutes, custom".
class RestBox extends StatelessWidget {
  const RestBox({
    super.key,
    required this.label,
    required this.seconds,
    required this.style,
    required this.semanticLabel,
    required this.onTap,
    this.labelIcon,
    this.highlighted = false,
    this.enabled = true,
  });

  /// The least size: the 48 dp target, wide enough for "5:00".
  static const size = Size(64, 48);

  /// A box's fill: the glass, accent-tinted for [highlighted].
  static Color fillOf(AppPalette p, {bool highlighted = false}) =>
      highlighted ? Color.alphaBlend(p.accent.withValues(alpha: 0.16), p.glassFill) : p.glassFill;

  /// What the box is for, in the primary text colour when [highlighted]:
  /// the accent is the fill's, and accent text on it falls under 4.5:1 in
  /// some palettes (Garage dark: 4.3).
  static Color labelColorOf(AppPalette p, {bool highlighted = false}) =>
      highlighted ? p.textPrimary : p.textSecondary;

  /// The value's colour: a ghost's is secondary.
  static Color valueColorOf(AppPalette p, RestBoxStyle style) =>
      style == RestBoxStyle.ghost ? p.textSecondary : p.textPrimary;

  /// "after 3", "Next", "Every set".
  final String label;

  /// Drawn before [label]: the arrow of "→ Next" (an icon, so it never
  /// depends on the font having the glyph).
  final IconData? labelIcon;
  final int seconds;
  final RestBoxStyle style;
  final String semanticLabel;

  /// Null for a box shown read-only (a Beginner's view of a routine's
  /// custom rest): no button then.
  final VoidCallback? onTap;

  /// The rest the next set will take (a workout's sheet): an accent-tinted
  /// fill and a bolder label, over the box's own edge, so it never reads
  /// as [RestBoxStyle.custom].
  final bool highlighted;

  /// False for the rest after a set already done (a workout's sheet).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.sm);
    final edge = switch (style) {
      RestBoxStyle.custom => p.selectionEdge,
      RestBoxStyle.standard || RestBoxStyle.ghost => p.controlBorder,
    };
    final valueColor = valueColorOf(p, style);
    final labelStyle = TextStyle(
      color: labelColorOf(p, highlighted: highlighted),
      fontSize: 11,
      height: 1.2,
      fontWeight: highlighted ? FontWeight.w800 : FontWeight.w600,
    );
    final icon = labelIcon;
    Widget box = ConstrainedBox(
      constraints: BoxConstraints(minWidth: size.width, minHeight: size.height),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 12, color: labelStyle.color),
                  const SizedBox(width: 2),
                ],
                Text(label, maxLines: 1, style: labelStyle),
              ],
            ),
            const SizedBox(height: 2),
            Text(restText(seconds), maxLines: 1, style: AppType.numeral(18, color: valueColor)),
          ],
        ),
      ),
    );
    final ghost = style == RestBoxStyle.ghost;
    box = DecoratedBox(
      decoration: BoxDecoration(
        color: fillOf(p, highlighted: highlighted),
        borderRadius: br,
        border: ghost ? null : Border.all(color: edge, width: style == RestBoxStyle.custom ? 2 : 1),
      ),
      child: ghost ? CustomPaint(painter: _DashedEdge(color: edge, radius: AppRadii.sm), child: box) : box,
    );
    if (style == RestBoxStyle.custom) {
      box = Stack(
        clipBehavior: Clip.none,
        children: [
          box,
          // The end corner, mirrored in Arabic (F224).
          PositionedDirectional(
            top: 5,
            end: 5,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: p.selectionEdge, shape: BoxShape.circle),
            ),
          ),
        ],
      );
    }
    return Semantics(
      button: onTap != null,
      enabled: onTap == null ? null : enabled,
      selected: highlighted,
      label: semanticLabel,
      onTap: enabled ? onTap : null,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: br,
            child: box,
          ),
        ),
      ),
    );
  }
}

/// A dashed rounded edge: a [RestBoxStyle.ghost] box's.
class _DashedEdge extends CustomPainter {
  _DashedEdge({required this.color, required this.radius});
  final Color color;
  final double radius;

  static const _dash = 4.0;
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(0.5);
    final path = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, math.min(d + _dash, metric.length)), paint);
        d += _dash + _gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedEdge old) => old.color != color || old.radius != radius;
}

/// One exercise's rest after each set as a row of boxes (roadmap §3.8):
/// `[after 1] [after 2] … [after n−1] [→ Next]`, wrapping onto a second
/// line past about six. With one set it is `[Every set] [→ Next]`.
///
/// Box 1 is the rest after each set; editing it changes every box that
/// has no value of its own (ghost boxes show it). Box k ≥ 2 is the rest
/// after working set k only. "→ Next" is the rest after the last working
/// set and any extra sets, before the next exercise.
///
/// In a workout ([done], [showNext]) the boxes of sets already done are
/// off and the one the next set takes is highlighted.
class RestPlanStrip extends StatelessWidget {
  const RestPlanStrip({
    super.key,
    required this.plan,
    required this.sets,
    this.onTap,
    this.nextFallback,
    this.done = 0,
    this.showNext = false,
  });

  final RestPlan plan;

  /// The working sets, n (at least 1 box either way).
  final int sets;

  /// "→ Next" with no value of its own: Settings' rest before the next
  /// exercise; null is "Same as sets" (the default).
  final int? nextFallback;

  /// Working sets done (a workout): their boxes are off.
  final int done;

  /// Whether to highlight the box the next set takes (a workout).
  final bool showNext;

  /// A box was tapped; null shows the boxes read-only.
  final ValueChanged<RestSlot>? onTap;

  /// The boxes, in order.
  static List<RestSlot> slotsFor(int sets) => [
        for (var k = 1; k <= math.max(1, sets - 1); k++) RestSlot.after(k),
        const RestSlot.next(),
      ];

  /// What [slot] of [plan] rests, falling back as the resolver does
  /// (`rest_resolver.dart`, rules 6 and 7). A workout's plan is a copy of
  /// the routine's, so an empty box there follows set 1 or Settings too.
  static int valueOf(RestSlot slot, RestPlan plan, {int? nextFallback}) {
    final k = slot.set;
    if (k == null) return plan.nextSeconds ?? nextFallback ?? plan.defaultSeconds;
    if (k == 1) return plan.defaultSeconds;
    return plan.overrideFor(k) ?? plan.defaultSeconds;
  }

  /// How [slot]'s box looks: box 1 is the default, a box with a value of
  /// its own is custom, any other a ghost.
  static RestBoxStyle styleOf(RestSlot slot, RestPlan plan) {
    final k = slot.set;
    if (k == 1) return RestBoxStyle.standard;
    final own = k == null ? plan.nextSeconds : plan.overrideFor(k);
    return own == null ? RestBoxStyle.ghost : RestBoxStyle.custom;
  }

  /// The box the next set's rest comes from, when [done] working sets of
  /// [sets] are done.
  static RestSlot nextSlot(int sets, int done) =>
      done + 1 < sets ? RestSlot.after(math.max(1, done + 1)) : const RestSlot.next();

  /// "Rest after set 3, 3 minutes, custom".
  static String describe(
    RestSlot slot,
    int seconds,
    RestBoxStyle style, {
    required int sets,
    bool done = false,
    bool next = false,
  }) {
    final k = slot.set;
    final what = switch (k) {
      null => tr('Rest before the next exercise'),
      1 when sets <= 1 => tr('Rest after every set'),
      _ => tr('Rest after set {0}', [k]),
    };
    final kind = switch (style) {
      RestBoxStyle.standard => sets <= 1 ? tr('the default') : tr('the default for every set'),
      RestBoxStyle.ghost => k == null ? tr('from Settings') : tr('same as set 1'),
      RestBoxStyle.custom => tr('custom'),
    };
    return [what, spokenRest(seconds), kind, if (done) tr('done'), if (next) tr('next')].join(listComma);
  }

  @override
  Widget build(BuildContext context) {
    final upNext = showNext ? nextSlot(sets, done) : null;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final slot in slotsFor(sets))
          Builder(builder: (context) {
            final seconds = valueOf(slot, plan, nextFallback: nextFallback);
            final style = styleOf(slot, plan);
            final k = slot.set;
            // Past rests: the set before them is done. With one set, box 1
            // is only the default, never past.
            final past = k != null && k <= done && k < sets;
            final highlighted = slot == upNext;
            return RestBox(
              label: switch (k) {
                null => tr('Next'),
                1 when sets <= 1 => tr('Every set'),
                _ => tr('after {0}', [k]),
              },
              labelIcon: k == null ? Icons.arrow_forward_rounded : null,
              seconds: seconds,
              style: style,
              highlighted: highlighted,
              enabled: !past,
              semanticLabel: describe(slot, seconds, style, sets: sets, done: past, next: highlighted),
              onTap: onTap == null ? null : () => onTap!(slot),
            );
          }),
      ],
    );
  }
}

/// Off / 1:00 / 1:30 / 2:00 / 3:00 / 5:00 as choice chips, [selected] on.
class RestPresetChips extends StatelessWidget {
  const RestPresetChips({super.key, required this.selected, required this.onPick, this.allowOff = true});

  final int? selected;
  final ValueChanged<int> onPick;

  /// Whether Off is one of them.
  final bool allowOff;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: [
        for (final preset in restPresets)
          if (allowOff || preset > RestLimits.off)
            GlassChip(
              label: restText(preset),
              selected: selected == preset,
              onTap: () => onPick(preset),
            ),
      ],
    );
  }
}

/// What [showRestPicker] returns: a value, or back to what the box falls
/// back to.
@immutable
class RestPick {
  const RestPick.seconds(int this.seconds);
  const RestPick.reset() : seconds = null;

  /// The rest picked; null for [RestPick.reset].
  final int? seconds;

  bool get isReset => seconds == null;

  @override
  bool operator ==(Object other) => other is RestPick && other.seconds == seconds;

  @override
  int get hashCode => seconds.hashCode;

  @override
  String toString() => isReset ? 'RestPick.reset' : 'RestPick($seconds)';
}

/// The glass sheet a [RestBox] opens (roadmap §3.8): a stepper (Off below
/// 0:15 when [allowOff]) and Done, the quick picks (one tap picks and
/// closes), and, given [resetLabel] ("Same as set 1 (2:00)", "Use app
/// setting"), a way back to what the box falls back to. Closed any other
/// way (the X, a tap outside, a swipe, back), it keeps what the stepper
/// shows, as the sheets it opens from apply their own stepper as it moves;
/// null when the stepper ended where it started, so nothing is written.
Future<RestPick?> showRestPicker(
  BuildContext context, {
  required String title,
  required int seconds,
  String? subtitle,
  bool allowOff = true,
  String? resetLabel,
}) async {
  final start = allowOff ? RestLimits.clamp(seconds) : seconds;
  var stepped = start;
  final pick = await showGlassSheet<RestPick>(
    context,
    builder: (ctx) => _RestPicker(
      title: title,
      subtitle: subtitle,
      initial: start,
      allowOff: allowOff,
      resetLabel: resetLabel,
      onStep: (v) => stepped = v,
    ),
  );
  if (pick != null) return pick;
  return stepped == start ? null : RestPick.seconds(stepped);
}

class _RestPicker extends StatefulWidget {
  const _RestPicker({
    required this.title,
    required this.subtitle,
    required this.initial,
    required this.allowOff,
    required this.resetLabel,
    required this.onStep,
  });

  final String title;
  final String? subtitle;
  final int initial;
  final bool allowOff;
  final String? resetLabel;

  /// The stepper moved: what closing without a pick keeps.
  final ValueChanged<int> onStep;

  @override
  State<_RestPicker> createState() => _RestPickerState();
}

class _RestPickerState extends State<_RestPicker> {
  late int _seconds = widget.initial;

  @override
  Widget build(BuildContext context) {
    final reset = widget.resetLabel;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          if (widget.subtitle != null) ...[
            const SizedBox(height: 4),
            Text(widget.subtitle!, style: context.secondaryText),
          ],
          const SizedBox(height: AppSpacing.lg),
          Center(
            child: RestStepper(
              seconds: _seconds,
              size: 40,
              allowOff: widget.allowOff,
              onChanged: (v) {
                setState(() => _seconds = v);
                widget.onStep(v);
              },
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          RestPresetChips(
            selected: _seconds,
            allowOff: widget.allowOff,
            onPick: (v) => Navigator.pop(context, RestPick.seconds(v)),
          ),
          if (reset != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: TextButton(
                onPressed: () => Navigator.pop(context, const RestPick.reset()),
                child: Text(reset),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context, RestPick.seconds(_seconds))),
        ],
      ),
    );
  }
}
