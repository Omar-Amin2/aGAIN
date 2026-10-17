import 'package:flutter/material.dart';

import '../data/rpe_guide.dart';
import '../models/experience_level.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// One set's effort rating in [scale]'s terms: RPE chips 6–10 with a ½
/// modifier, RIR chips 0–4+ (stored as RPE 10 − RIR), or Easy/Good/Hard
/// (stored as `effort`, never as RPE). The workout's effort row and the
/// History edit sheet both use it.
///
/// Tapping a chip calls [onChanged] with the new rating; tapping the
/// selected chip clears it. ½ makes the next RPE tap half a point higher.
/// Chips are 48 dp tall and at least [minChipWidth] wide; the row fits a
/// 320 dp phone without [onInfo]'s ⓘ (see [fitsInfo]).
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

  /// The ⓘ in the row: a whole 48 dp target.
  static const infoWidth = 48.0;

  /// Chips in [scale]'s row, the ½ included.
  static int chipCount(EffortScale scale) => switch (scale) {
        EffortScale.rpe => 6,
        EffortScale.rir => 5,
        EffortScale.simple => 3,
        EffortScale.off => 0,
      };

  /// Whether [scale]'s chips at [minChipWidth] and the ⓘ at [infoWidth]
  /// fit [width].
  static bool fitsInfo(EffortScale scale, double width) =>
      width >= chipCount(scale) * minChipWidth + infoWidth;

  @override
  State<EffortPicker> createState() => _EffortPickerState();
}

class _EffortPickerState extends State<EffortPicker> {
  /// ½ is armed: the next RPE chip adds half a point.
  bool _half = false;

  void _pick(double? rpe, Effort? effort) {
    setState(() => _half = false);
    widget.onChanged(rpe, effort);
  }

  @override
  void didUpdateWidget(EffortPicker old) {
    super.didUpdateWidget(old);
    // Another set to rate: ½ starts unarmed.
    if (old.setName != widget.setName) _half = false;
  }

  List<Widget> _chips(BuildContext context) {
    final rpe = widget.rpe;
    switch (widget.scale) {
      case EffortScale.rpe:
        // With ½ on, the chips read what they will rate (6½ to 9½) and 10
        // goes: RPE stops at 10, there is no 10½ (owner, 12 Oct).
        return [
          for (final v in const [6, 7, 8, 9, 10])
            if (_half && v == 10)
              const Expanded(child: SizedBox(height: 48))
            else
              _chip(
                label: _half || (rpe != null && rpe == v + 0.5) ? '$v½' : '$v',
                semantic: tr('RPE for {0}: {1}', [widget.setName, _half || (rpe != null && rpe == v + 0.5) ? '$v.5' : '$v']),
                selected: _half ? rpe == v + 0.5 : rpe != null && (rpe == v || rpe == v + 0.5),
                onTap: () {
                  // The selected chip clears the rating.
                  final selected = _half ? rpe == v + 0.5 : rpe != null && (rpe == v || rpe == v + 0.5);
                  _pick(selected ? null : (_half ? v + 0.5 : v.toDouble()), null);
                },
              ),
          _chip(
            label: '½',
            semantic: tr('Half a point higher'),
            selected: _half,
            toggle: true,
            onTap: () => setState(() => _half = !_half),
          ),
        ];
      case EffortScale.rir:
        return [
          for (final r in const [0, 1, 2, 3, 4])
            _chip(
              label: r == 4 ? '4+' : '$r',
              semantic: tr('Reps in reserve for {0}: {1}', [widget.setName, r == 4 ? tr('4 or more') : '$r']),
              selected: rpe != null && (r == 4 ? 10 - rpe >= 4 : 10 - rpe == r),
              onTap: () {
                final selected = rpe != null && (r == 4 ? 10 - rpe >= 4 : 10 - rpe == r);
                _pick(selected ? null : 10.0 - r, null);
              },
            ),
        ];
      case EffortScale.simple:
        return [
          for (final e in Effort.values)
            _chip(
              label: e.label,
              semantic: tr('Effort for {0}: {1}', [widget.setName, e.label]),
              selected: widget.effort == e,
              onTap: () => _pick(null, widget.effort == e ? null : e),
            ),
        ];
      case EffortScale.off:
        return const [];
    }
  }

  Widget _chip({
    required String label,
    required String semantic,
    required bool selected,
    required VoidCallback onTap,
    bool enabled = true,
    bool toggle = false,
  }) {
    final on = widget.enabled && enabled;
    return Expanded(
      child: _EffortChip(
        label: label,
        semantic: semantic,
        selected: selected,
        toggle: toggle,
        onTap: on ? onTap : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final row = Row(
      children: [
        ..._chips(context),
        if (widget.onInfo != null)
          SizedBox(
            width: EffortPicker.infoWidth,
            child: IconButton(
              tooltip: effortInfoTooltip(widget.scale),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: EffortPicker.infoWidth, minHeight: 48),
              icon: Icon(Icons.info_outline_rounded, size: 20, color: p.textSecondary),
              onPressed: widget.onInfo,
            ),
          ),
      ],
    );
    // Nothing to rate yet: the chips read as off, not as buttons that do
    // nothing (owner, 12 Oct). The ⓘ stays as it is.
    return widget.enabled ? row : Opacity(opacity: 0.5, child: row);
  }
}

/// The ⓘ's tooltip for [scale]: "What is RPE?".
String effortInfoTooltip(EffortScale scale) => switch (scale) {
      EffortScale.rir => tr('What is RIR?'),
      EffortScale.simple => tr('What do the ratings mean?'),
      _ => tr('What is RPE?'),
    };

class _EffortChip extends StatelessWidget {
  const _EffortChip({
    required this.label,
    required this.semantic,
    required this.selected,
    required this.onTap,
    this.toggle = false,
  });

  final String label;
  final String semantic;
  final bool selected;
  final VoidCallback? onTap;

  /// The ½ modifier: a toggle, not a rating.
  final bool toggle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: toggle ? null : selected,
      toggled: toggle ? selected : null,
      label: semantic,
      onTap: onTap,
      excludeSemantics: true,
      // A 48 dp target around a compact pill.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: EffortPicker.minChipWidth),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              constraints: const BoxConstraints(minHeight: 34),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                // ½ when on is filled, so it reads as switched on.
                color: selected
                    ? (toggle ? p.accent : p.accent.withValues(alpha: 0.25))
                    : Colors.transparent,
                border: Border.all(
                  color: selected
                      ? p.selectionEdge
                      : enabled
                          ? p.controlBorder
                          : p.textDisabled,
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: !enabled
                        ? p.textDisabled
                        : selected && toggle
                            ? p.onAccent
                            : selected
                                ? p.textPrimary
                                : p.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
            Expanded(child: Text(meaning, style: TextStyle(color: p.textSecondary, fontSize: 15))),
          ],
        ),
      );
  final title = switch (scale) {
    EffortScale.rir => tr('RIR: how many reps were left?'),
    EffortScale.simple => tr('How did that set feel?'),
    _ => tr('RPE: how hard was that set?'),
  };
  final rows = scale == EffortScale.simple
      ? [
          ...simpleEffortGuide.map(
              (r) => row(tr(r['label']! as String), tr(r['meaning']! as String))),
        ]
      : [
          ...rpeGuide.map((r) => row(
                r[scale == EffortScale.rir ? 'rir' : 'rpe']! as String,
                tr(r['meaning']! as String),
              )),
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
