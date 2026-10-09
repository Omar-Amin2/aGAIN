import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../services/photo_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'barbell.dart';
import 'buttons.dart';
import 'glass.dart';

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
      padding: const EdgeInsets.fromLTRB(AppSpacing.gutter + AppSpacing.cardInset, AppSpacing.md,
          AppSpacing.gutter, AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.headlineMedium),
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
bool isLargeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(1) > 1.3;

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final title = Text(text, style: AppType.title(22, color: context.palette.textPrimary));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.cardInset, AppSpacing.xl, AppSpacing.cardInset, AppSpacing.sm),
      child: trailing != null && isLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, trailing!],
            )
          : Row(
              // A text link (48 dp tall, its text centred) reads on the title's line.
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [Expanded(child: title), ?trailing],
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
    this.plateColor,
  });

  final IconData icon;

  /// Color of the plate glyph; defaults to the theme's primary.
  final Color? plateColor;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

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
          Text(message, style: context.secondaryText, textAlign: TextAlign.center),
          if (actionLabel != null) ...[
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(
                label: actionLabel!, icon: Icons.add, onPressed: onAction),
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

  const GlassChip.action({
    super.key,
    required this.label,
    required this.onTap,
  })  : selected = false,
        _kind = _ChipKind.action;

  final String label;
  final bool selected;

  /// Null greys the chip out (disabled).
  final VoidCallback? onTap;
  final _ChipKind _kind;

  @override
  Widget build(BuildContext context) {
    // The colour comes from the theme, which knows the selected state.
    final text = Text(label,
        style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500));
    final onTap = this.onTap;
    final onSelected = onTap == null ? null : (bool _) => onTap();
    return switch (_kind) {
      _ChipKind.choice => ChoiceChip(label: text, selected: selected, onSelected: onSelected),
      _ChipKind.filter => FilterChip(label: text, selected: selected, onSelected: onSelected),
      _ChipKind.action => ActionChip(label: text, onPressed: onTap),
    };
  }
}

/// Glass segmented control (e.g. Day / Week / Month): a [SegmentedButton]
/// on a glass track, with the chosen segment as an inset pill of
/// highlighted glass. Each segment is a 48 dp target.
class GlassSegmented<T> extends StatelessWidget {
  const GlassSegmented({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.iconOf,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;

  /// Null greys it out: a disabled control, read as such by screen readers.
  final ValueChanged<T>? onChanged;

  /// An icon before each label, when the choice is easier seen than read.
  final IconData Function(T)? iconOf;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final onChanged = this.onChanged;
    return GlassPanel(
      radius: AppRadii.md,
      shadow: false,
      // The segments' own tap padding makes the 4 dp above and below.
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SegmentedButton<T>(
        segments: [
          for (final v in values)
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
        expandedInsets: EdgeInsets.zero,
        // The track and pill are drawn here and by [_SegmentPill], so the
        // segments themselves are bare.
        style: ButtonStyle(
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          overlayColor: WidgetStateProperty.resolveWith((s) =>
              (s.contains(WidgetState.focused) || s.contains(WidgetState.hovered))
                  ? p.glassFill
                  : Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          side: const WidgetStatePropertyAll(BorderSide.none),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.sm))),
        ),
      ),
    );
  }
}

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({required this.label, required this.icon, required this.selected, this.enabled = true});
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
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 40),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: selected ? p.glassFillStrong : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: selected ? p.glassBorder : Colors.transparent),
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
            alignment: Alignment.centerLeft,
            child: Text(value, style: AppType.numeral(30, color: p.textPrimary)),
          ),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.textSecondary, fontSize: 12)),
        ],
      ),
    );
  }
}

/// Machine photo if one is attached, otherwise a muscle-group icon.
class ExerciseThumb extends StatelessWidget {
  const ExerciseThumb({
    super.key,
    required this.exercise,
    this.size = 48,
    this.showCameraBadge = false,
  });

  final Exercise exercise;
  final double size;

  /// Small camera badge hinting that tapping attaches a machine photo.
  final bool showCameraBadge;

  static IconData iconFor(String muscleGroup) => switch (muscleGroup) {
        MuscleGroups.chest => Icons.fitness_center_rounded,
        MuscleGroups.back => Icons.rowing_rounded,
        MuscleGroups.legs => Icons.directions_run_rounded,
        MuscleGroups.shoulders => Icons.accessibility_new_rounded,
        MuscleGroups.arms => Icons.sports_gymnastics_rounded,
        MuscleGroups.core => Icons.self_improvement_rounded,
        _ => Icons.fitness_center_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final file = context.read<PhotoService>().resolve(exercise.machinePhotoUrl);
    final br = BorderRadius.circular(AppRadii.sm);
    final thumb = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: br,
        color: p.glassFillStrong,
        // Rounded borders must be uniform, so the plate color rings it.
        border: Border.all(
          color: p.muscle(exercise.muscleGroup).withValues(alpha: 0.85),
          width: 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: file != null
          ? Image.file(file,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) =>
                  Icon(iconFor(exercise.muscleGroup), color: p.textSecondary))
          : Icon(iconFor(exercise.muscleGroup),
              size: size * 0.5, color: p.textSecondary),
    );
    if (!showCameraBadge) return thumb;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        thumb,
        Positioned(
          right: -4,
          bottom: -4,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: p.primary,
              border: Border.all(color: p.base, width: 1.5),
            ),
            child: Icon(
              file != null ? Icons.photo_rounded : Icons.photo_camera_rounded,
              size: 11,
              color: p.onPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

/// Modal bottom sheet rendered as a glass panel.
Future<T?> showGlassSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (ctx) {
      final p = ctx.palette;
      return Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kFormMaxWidth),
            child: Container(
              decoration: BoxDecoration(
                color: Color.alphaBlend(p.glassFill, p.base).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(AppRadii.lg),
                border: Border.all(color: p.glassBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: BackdropFilter(
                filter: glassFilter(),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            margin: const EdgeInsets.only(bottom: 16),
                            decoration: BoxDecoration(
                              color: p.textTertiary,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Flexible(child: builder(ctx)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Yes/no confirmation that looks native: a Cupertino alert on iOS,
/// a Material dialog elsewhere, with [AdaptiveTextButton] actions.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool destructive = true,
}) async {
  List<Widget> actions(BuildContext ctx) => [
        AdaptiveTextButton.dialogAction(
          label: 'Cancel',
          onPressed: () => Navigator.pop(ctx, false),
        ),
        AdaptiveTextButton.dialogAction(
          label: confirmLabel,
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

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// An error shown in place, for sheets: a snackbar would sit behind the
/// sheet, under its barrier. Screen readers announce it when it appears.
class InlineError extends StatelessWidget {
  const InlineError(this.message, {super.key, this.textAlign = TextAlign.start});
  final String message;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        textAlign: textAlign,
        style: TextStyle(color: context.palette.dangerText, fontWeight: FontWeight.w600),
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
        btn(Icons.remove_rounded, -RestLimits.step, _forSubject('Shorter rest')),
        SizedBox(
          width: size * 2.2,
          child: Text(off ? 'Off' : formatDuration(seconds),
              textAlign: TextAlign.center, style: AppType.numeral(size, color: p.textPrimary)),
        ),
        btn(Icons.add_rounded, RestLimits.step, _forSubject('Longer rest')),
      ],
    );
  }

  String _forSubject(String action) => subject == null ? action : '$action for $subject';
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
                          ? 'Single side: do both sides each set'
                          : 'Single side: start with your ${side.label.toLowerCase()} (weaker) side',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            if (notes != null && notes.isNotEmpty) ...[
              if (exercise.isUnilateral) const SizedBox(height: 6),
              Text(notes, style: TextStyle(color: p.textSecondary, height: 1.35)),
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
            : Text(initials, style: AppType.numeral(size * 0.45, color: p.onPrimary)),
      ),
    );
  }
}
