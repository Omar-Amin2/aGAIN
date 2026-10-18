import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'barbell.dart';
import 'buttons.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

export 'exercise_thumb.dart';
export 'glass_sheet.dart';

/// A tab's large title, with an optional subtitle and actions. Pushed
/// screens use an [AppBar] instead (`GlassScaffold.appBar`).
class ScreenHeader extends StatelessWidget {
  const ScreenHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.gutter + AppSpacing.cardInset,
        AppSpacing.md,
        AppSpacing.gutter,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.headlineMedium,
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: context.secondaryText),
                ],
              ],
            ),
          ),
          for (final a in actions) ...[const SizedBox(width: AppSpacing.sm), a],
        ],
      ),
    );
  }
}

/// Whether text is set larger than the 130% these layouts were first drawn
/// for (P2's clamp; the app follows the system to 200% since P3). A row
/// that puts an action beside a title or a line then stacks the action
/// under it: on iOS an [AdaptiveTextButton] is a CupertinoButton, which
/// doesn't shrink, and at 200% it took the whole row.
bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.3;

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      text,
      style: AppType.title(22, color: context.palette.textPrimary),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.cardInset,
        AppSpacing.xl,
        AppSpacing.cardInset,
        AppSpacing.sm,
      ),
      child: trailing != null && isLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, trailing!],
            )
          : Row(
              // A text link (48 dp tall, its text centred) reads on the title's line.
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: title),
                ?trailing,
              ],
            ),
    );
  }
}

/// Screen #11: what a list looks like with zero data.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.plateColor,
  });

  final IconData icon;

  /// Color of the plate glyph; defaults to the theme's primary.
  final Color? plateColor;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// The button's icon, for what it does (ux.md's actionIcon): ▶ to start
  /// a workout, the routines icon to go to them. A + ([AppIcons.add]) by
  /// default, for one that adds.
  final IconData? actionIcon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlateGlyph(color: plateColor ?? p.primary, icon: icon),
          const SizedBox(height: AppSpacing.lg),
          Text(title, style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.sm),
          Text(
            message,
            style: context.secondaryText,
            textAlign: TextAlign.center,
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(
              label: actionLabel!,
              icon: actionIcon ?? AppIcons.add,
              onPressed: onAction,
            ),
          ],
        ],
      ),
    );
  }
}

enum _ChipKind { choice, filter, action }

/// A glass pill (`chipTheme`): a [ChoiceChip] for one pick out of a few
/// (an RPE, a rest preset), [GlassChip.filter] a [FilterChip] that narrows
/// a list, and [GlassChip.action] an [ActionChip] that does something once.
/// The visible pill is 36 dp tall; the tap target is 48.
class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  }) : _kind = _ChipKind.choice;

  const GlassChip.filter({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  }) : _kind = _ChipKind.filter;

  const GlassChip.action({super.key, required this.label, required this.onTap})
    : selected = false,
      _kind = _ChipKind.action;

  final String label;
  final bool selected;

  /// Null greys the chip out (disabled).
  final VoidCallback? onTap;
  final _ChipKind _kind;

  @override
  Widget build(BuildContext context) {
    // The colour comes from the theme, which knows the selected state.
    final text = Text(
      label,
      style: TextStyle(
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
    );
    final onTap = this.onTap;
    final onSelected = onTap == null ? null : (bool _) => onTap();
    return switch (_kind) {
      _ChipKind.choice => ChoiceChip(
        label: text,
        selected: selected,
        onSelected: onSelected,
      ),
      _ChipKind.filter => FilterChip(
        label: text,
        selected: selected,
        onSelected: onSelected,
      ),
      _ChipKind.action => ActionChip(label: text, onPressed: onTap),
    };
  }
}

/// Glass segmented control (e.g. Day / Week / Month): a [SegmentedButton]
/// on a glass track, with the chosen segment as an inset pill of
/// highlighted glass. Each segment is a 48 dp target.
///
/// A label is never cut short ("Begi…" at large text was the one way it
/// read): each is measured, in the segments' own style at the text size,
/// against its equal share of the width. When one doesn't fit, the
/// [shortLabelOf] labels are tried ("Sat", "kg"), and when those don't
/// either, the segments stack, one full-width row each: the same control,
/// read as one choice of several. By measurement, not a text size, so
/// "Intermediate" at 115% on a small phone stacks too.
class GlassSegmented<T> extends StatelessWidget {
  const GlassSegmented({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.iconOf,
    this.shortLabelOf,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;

  /// Shorter labels, for when [labelOf]'s don't fit their segments.
  final String Function(T)? shortLabelOf;

  /// Null greys it out: a disabled control, read as such by screen readers.
  final ValueChanged<T>? onChanged;

  /// An icon before each label, when the choice is easier seen than read.
  final IconData Function(T)? iconOf;

  /// Whether each of [label]'s labels fits its segment of a control [width]
  /// wide: the track's 4 dp a side, the pill's 4 dp and 1 px border a side,
  /// and the icon (18 dp and its 6 dp gap) when there is one.
  bool _fits(BuildContext context, double width, String Function(T) label) {
    if (!width.isFinite) return true;
    final style =
        (Theme.of(
                  context,
                ).segmentedButtonTheme.style?.textStyle?.resolve(const {}) ??
                DefaultTextStyle.of(context).style)
            .merge(const TextStyle(fontWeight: FontWeight.w600));
    final room = (width - 8) / values.length - 10 - (iconOf == null ? 0 : 24);
    for (final v in values) {
      final painter = TextPainter(
        text: TextSpan(text: label(v), style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final fits = painter.width <= room;
      painter.dispose();
      if (!fits) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => _AtWidth(
    builder: (context, width) {
      final short = shortLabelOf;
      final full = _fits(context, width, labelOf);
      final useShort = !full && short != null && _fits(context, width, short);
      return _build(
        context,
        useShort ? short : labelOf,
        stacked: !full && !useShort,
      );
    },
  );

  Widget _build(
    BuildContext context,
    String Function(T) labelOf, {
    required bool stacked,
  }) {
    final p = context.palette;
    final onChanged = this.onChanged;
    // SegmentedButton lays its segments out from the last one in
    // right-to-left text, stacked too, which turns a stack upside down in
    // Arabic: there they go in reversed, so the first still reads at the top.
    final ordered = stacked && Directionality.of(context) == TextDirection.rtl
        ? values.reversed
        : values;
    final button = SegmentedButton<T>(
      segments: [
        for (final v in ordered)
          ButtonSegment<T>(
            value: v,
            label: _SegmentPill(
              label: labelOf(v),
              icon: iconOf?.call(v),
              selected: v == selected,
              enabled: onChanged != null,
            ),
          ),
      ],
      selected: {selected},
      onSelectionChanged: onChanged == null ? null : (s) => onChanged(s.single),
      showSelectedIcon: false,
      direction: stacked ? Axis.vertical : Axis.horizontal,
      expandedInsets: EdgeInsets.zero,
      // The track and pill are drawn here and by [_SegmentPill], so the
      // segments themselves are bare.
      style: ButtonStyle(
        backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
        overlayColor: WidgetStateProperty.resolveWith(
          (s) =>
              (s.contains(WidgetState.focused) ||
                  s.contains(WidgetState.hovered))
              ? p.glassFill
              : Colors.transparent,
        ),
        splashFactory: NoSplash.splashFactory,
        side: const WidgetStatePropertyAll(BorderSide.none),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
        ),
      ),
    );
    return GlassPanel(
      radius: AppRadii.md,
      // The segments' own tap padding makes the 4 dp above and below.
      padding: const EdgeInsets.symmetric(horizontal: 4),
      // Stacked, expanded shares out the height: a 48 dp row each.
      child: stacked
          ? SizedBox(height: 48.0 * values.length, child: button)
          : button,
    );
  }
}

/// Builds [builder] for the width it is laid out at: the width of its last
/// layout, or until the first one a full-width card's on this screen (its
/// usual place), corrected a frame later when that differs. Not a
/// [LayoutBuilder], which can't be measured: Trends' paired cards
/// ([IntrinsicHeight]) hold segmented controls.
class _AtWidth extends StatefulWidget {
  const _AtWidth({required this.builder});

  final Widget Function(BuildContext context, double width) builder;

  @override
  State<_AtWidth> createState() => _AtWidthState();
}

class _AtWidthState extends State<_AtWidth> {
  double? _width;

  void _laidOut(double width) {
    if (mounted && width != _width) setState(() => _width = width);
  }

  @override
  Widget build(BuildContext context) {
    // The page's gutters and the card's padding, 16 dp each a side.
    final width =
        _width ?? MediaQuery.sizeOf(context).width - 4 * AppSpacing.lg;
    return _ReportWidth(
      onWidth: _laidOut,
      child: widget.builder(context, width),
    );
  }
}

class _ReportWidth extends SingleChildRenderObjectWidget {
  const _ReportWidth({required this.onWidth, super.child});

  final ValueChanged<double> onWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportWidth(onWidth);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReportWidth renderObject,
  ) => renderObject.onWidth = onWidth;
}

/// Says the width it was given once it changes, after the frame (a layout
/// can't rebuild).
class _RenderReportWidth extends RenderProxyBox {
  _RenderReportWidth(this.onWidth);

  ValueChanged<double> onWidth;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final width = constraints.maxWidth;
    if (width == _reported) return;
    _reported = width;
    SchedulerBinding.instance.addPostFrameCallback((_) => onWidth(width));
  }
}

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({
    required this.label,
    required this.icon,
    required this.selected,
    this.enabled = true,
  });
  final String label;
  final IconData? icon;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = !enabled
        ? p.textDisabled
        : selected
        ? p.textPrimary
        : p.textSecondary;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: color, fontWeight: FontWeight.w600),
    );
    // Inset 4 dp top and bottom inside the 48 dp segment: filling it, the
    // track cut off the pill's top and bottom edge, leaving only its sides
    // drawn (owner, 19 Oct).
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 40),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? p.glassFillStrong : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          // The text colour's own edge, not the glass border (owner, 19 Oct:
          // on the light palettes the chosen segment barely showed, its fill
          // and border almost the track's). 1.5 dp either way, so choosing
          // one doesn't nudge the labels.
          border: Border.all(
            width: 1.5,
            color: selected
                ? p.textPrimary.withValues(alpha: 0.45)
                : Colors.transparent,
          ),
        ),
        child: icon == null
            ? text
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 6),
                  Flexible(child: text),
                ],
              ),
      ),
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      radius: AppRadii.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.textTertiary),
          const SizedBox(height: AppSpacing.sm),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              style: AppType.numeral(30, color: p.textPrimary),
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Yes/no confirmation that looks native: a Cupertino alert on iOS,
/// a Material dialog elsewhere, with [AdaptiveTextButton] actions.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
  bool destructive = true,
}) async {
  List<Widget> actions(BuildContext ctx) => [
    AdaptiveTextButton.dialogAction(
      label: tr('Cancel'),
      onPressed: () => Navigator.pop(ctx, false),
    ),
    AdaptiveTextButton.dialogAction(
      label: confirmLabel ?? tr('Delete'),
      isDefaultAction: !destructive,
      isDestructiveAction: destructive,
      onPressed: () => Navigator.pop(ctx, true),
    ),
  ];

  final bool? ok;
  if (AppPlatform.isIOS) {
    ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: actions(ctx),
      ),
    );
  } else {
    ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: actions(ctx),
      ),
    );
  }
  return ok ?? false;
}

/// Back to the top of [controller]'s list (a re-tap of the tab it is on):
/// animated, or at once with reduced motion. Only the controller's own
/// jumpTo and animateTo, which a controller several pages share (Trends'
/// three) allows.
void scrollListToTop(BuildContext context, ScrollController controller) {
  if (!controller.hasClients) return;
  if (MediaQuery.disableAnimationsOf(context)) {
    controller.jumpTo(0);
  } else {
    controller.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// An error shown in place, for sheets: a snackbar would sit behind the
/// sheet, under its barrier. Screen readers announce it when it appears.
class InlineError extends StatelessWidget {
  const InlineError(
    this.message, {
    super.key,
    this.textAlign = TextAlign.start,
  });
  final String message;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        textAlign: textAlign,
        style: TextStyle(
          color: context.palette.dangerText,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// −/+ in [RestLimits.step]s between [RestLimits.min] and [RestLimits.max].
/// With [allowOff], stepping below 0:15 gives Off (0), shown as "Off", and
/// + from Off gives 0:15 (roadmap §3.5).
class RestStepper extends StatelessWidget {
  const RestStepper({
    super.key,
    required this.seconds,
    required this.onChanged,
    this.size = 26,
    this.subject,
    this.allowOff = false,
  });
  final int seconds;
  final ValueChanged<int> onChanged;
  final double size;

  /// What the rest is for, when several steppers share a screen: the
  /// buttons then say "Longer rest for big lifts".
  final String? subject;

  /// Whether Off is one step below [RestLimits.min].
  final bool allowOff;

  /// The value after one step by [delta] from [seconds], or null when that
  /// step goes out of range.
  static int? step(int seconds, int delta, {bool allowOff = false}) {
    if (allowOff && seconds <= RestLimits.off) {
      return delta > 0 ? RestLimits.min : null;
    }
    final next = seconds + delta;
    if (allowOff && delta < 0 && next < RestLimits.min) {
      return seconds > RestLimits.off ? RestLimits.off : null;
    }
    return next >= RestLimits.min && next <= RestLimits.max ? next : null;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget btn(IconData icon, int delta, String label) {
      final next = step(seconds, delta, allowOff: allowOff);
      final enabled = next != null;
      return IconButton(
        tooltip: label,
        onPressed: enabled ? () => onChanged(next) : null,
        icon: Icon(icon, color: enabled ? p.textPrimary : p.textDisabled),
      );
    }

    final off = allowOff && seconds <= RestLimits.off;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        btn(
          Icons.remove_rounded,
          -RestLimits.step,
          _forSubject(tr('Shorter rest')),
        ),
        SizedBox(
          width: size * 2.2,
          child: Text(
            off ? tr('Off') : formatDuration(seconds),
            textAlign: TextAlign.center,
            style: AppType.numeral(size, color: p.textPrimary),
          ),
        ),
        btn(Icons.add_rounded, RestLimits.step, _forSubject(tr('Longer rest'))),
      ],
    );
  }

  String _forSubject(String action) =>
      subject == null ? action : tr('{0} for {1}', [action, subject]);
}

/// Compact read-only view of an exercise's single-side setup and notes.
class ExerciseNotesSummary extends StatelessWidget {
  const ExerciseNotesSummary({super.key, required this.exercise, this.onTap});
  final Exercise exercise;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final side = exercise.weakerSide;
    final notes = exercise.notes?.trim();
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadii.sm),
          border: Border.all(color: p.accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (exercise.isUnilateral)
              Row(
                children: [
                  Icon(Icons.swap_horiz_rounded, size: 18, color: p.accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      side == null
                          ? tr('Single side: do both sides each set')
                          : side == Side.left
                          ? tr(
                              'Single side: start with your left (weaker) side',
                            )
                          : tr(
                              'Single side: start with your right (weaker) side',
                            ),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            if (notes != null && notes.isNotEmpty) ...[
              if (exercise.isUnilateral) const SizedBox(height: 6),
              Text(
                notes,
                style: TextStyle(color: p.textSecondary, height: 1.35),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Initials in a plate-coloured [CircleAvatar]: the lifter on Home, on the
/// tablet rail, in the drawer and in Settings.
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.name, this.size = 44});
  final String name;
  final double size;

  static String initialsOf(String name) => name
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .take(2)
      .map((w) => w[0].toUpperCase())
      .join();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final initials = initialsOf(name);
    // The ring is the outer circle; the plate colour sits inside it.
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: p.glassBorder,
      child: CircleAvatar(
        radius: size / 2 - 1.5,
        backgroundColor: p.primary,
        foregroundColor: p.onPrimary,
        // No name yet (the app needs none): a person instead of initials.
        child: initials.isEmpty
            ? Icon(Icons.person_rounded, size: size * 0.55, color: p.onPrimary)
            : Text(
                initials,
                style: AppType.numeral(size * 0.45, color: p.onPrimary),
              ),
      ),
    );
  }
}
