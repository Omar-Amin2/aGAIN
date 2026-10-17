import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

/// Solid plate-colored CTA, used for every primary action: an
/// [ElevatedButton] in the theme's plate style (`elevatedButtonTheme`,
/// lower lip included).
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
    this.height = 54,
    this.wrap = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool expand;
  final double height;

  /// A long label goes onto a second line at large text, the button growing
  /// with it ([height] its least), instead of being cut off.
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null && !loading;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      // The whole plate dims when it can't be used, so it keeps its
      // enabled colours (below) instead of the theme's disabled ones.
      opacity: enabled ? 1 : 0.5,
      child: SizedBox(
        height: wrap ? null : height,
        width: expand ? double.infinity : null,
        child: ElevatedButton(
          onPressed: enabled ? onPressed : null,
          style: ElevatedButton.styleFrom(
            disabledBackgroundColor: p.primary,
            disabledForegroundColor: p.onPrimary,
            // Wrapping, [height] is its least and a second line adds to it.
            minimumSize: wrap ? Size(64, height) : null,
            padding: wrap ? const EdgeInsets.symmetric(horizontal: 20, vertical: 8) : null,
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (loading)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2.4, valueColor: AlwaysStoppedAnimation(p.onPrimary)),
                )
              else ...[
                if (icon != null) ...[
                  Icon(icon),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: wrap
                      ? Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis)
                      : Text(label, overflow: TextOverflow.ellipsis),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Secondary action on glass: an [OutlinedButton] (`outlinedButtonTheme`)
/// over the backdrop blur.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = false,
    this.color,
    this.height = 48,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: SizedBox(
        height: height,
        width: expand ? double.infinity : null,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: BackdropFilter.grouped(
            filter: glassFilter(),
            child: OutlinedButton(
              onPressed: onPressed,
              // Dimmed as a whole by the opacity above.
              style: OutlinedButton.styleFrom(
                foregroundColor: color ?? p.textPrimary,
                disabledForegroundColor: color ?? p.textPrimary,
              ),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon),
                    const SizedBox(width: 8),
                  ],
                  Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round glass icon button: an [IconButton] whose circle is [size], with a
/// touch target of at least 48 dp (taps in the margin around a smaller
/// circle count too). The [tooltip] names the whole target.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 44,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final Color? color;

  static const double minTarget = 48;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final button = IconButton(
      onPressed: onPressed,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        fixedSize: Size.square(size),
        minimumSize: Size.square(size),
        padding: EdgeInsets.zero,
        iconSize: size * 0.45,
        foregroundColor: color ?? p.textPrimary,
        disabledForegroundColor: p.textDisabled,
        backgroundColor: p.glassFill,
        disabledBackgroundColor: p.glassFill,
        highlightColor: p.glassFillStrong,
        side: BorderSide(color: p.glassBorder),
        shape: const CircleBorder(),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
    // The blur sits behind the circle; the button paints its fill, edge
    // and ink on top, and keeps the whole target for its taps.
    final glass = Stack(
      alignment: Alignment.center,
      children: [
        IgnorePointer(
          child: ClipOval(
            child: SizedBox.square(
              dimension: size,
              child: BackdropFilter.grouped(
                filter: glassFilter(),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        button,
      ],
    );
    // One node for the whole target: the tooltip names it, the button
    // gives it its role and tap.
    return MergeSemantics(
      child: tooltip == null ? glass : Tooltip(message: tooltip!, child: glass),
    );
  }
}
