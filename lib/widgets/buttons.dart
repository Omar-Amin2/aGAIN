import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

/// Solid plate-colored CTA — used for every primary action.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = true,
    this.height = 54,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool expand;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null && !loading;
    final br = BorderRadius.circular(AppRadii.md);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: enabled ? 1 : 0.5,
      child: Container(
        height: height,
        width: expand ? double.infinity : null,
        decoration: BoxDecoration(
          borderRadius: br,
          color: p.primary,
          // Darker lower lip, like the rim of a rubber plate.
          border: Border(
            bottom: BorderSide(
              color: Color.alphaBlend(const Color(0x40000000), p.primary),
              width: 3,
            ),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: br,
            onTap: enabled ? onPressed : null,
            splashColor: p.onPrimary.withValues(alpha: 0.2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (loading)
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2.4,
                          valueColor: AlwaysStoppedAnimation(p.onPrimary)),
                    )
                  else ...[
                    if (icon != null) ...[
                      Icon(icon, color: p.onPrimary, size: 20),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.onPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Secondary action on glass.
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
    final fg = color ?? p.textPrimary;
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: SizedBox(
        height: height,
        width: expand ? double.infinity : null,
        child: GlassPanel(
          radius: AppRadii.md,
          shadow: false,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          onTap: onPressed,
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, color: fg, size: 18),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round glass icon button. The circle is [size]; the touch target is at
/// least 48 dp, taps in the margin around a smaller circle count too.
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
    final circle = SizedBox.square(
      dimension: size,
      child: GlassPanel(
        radius: size / 2,
        padding: EdgeInsets.zero,
        shadow: false,
        onTap: onPressed,
        child: Center(
          child: Icon(icon,
              size: size * 0.45, color: color ?? context.palette.textPrimary),
        ),
      ),
    );
    final btn = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      // The circle's own tap is the one screen readers see.
      excludeFromSemantics: true,
      child: SizedBox.square(
        dimension: size < minTarget ? minTarget : size,
        child: Center(child: circle),
      ),
    );
    // One node for the whole target: the tooltip names it, the circle's
    // tap is its action.
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      child: tooltip == null ? btn : Tooltip(message: tooltip!, child: btn),
    );
  }
}
