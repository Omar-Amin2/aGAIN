import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/backdrop.dart';
import '../theme/layout.dart';

/// Saturation color matrix (1.0 = unchanged).
List<double> _saturation(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  final i = 1 - s;
  return [
    i * r + s, i * g, i * b, 0, 0, //
    i * r, i * g + s, i * b, 0, 0,
    i * r, i * g, i * b + s, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Backdrop filter used by all glass surfaces: blur + saturation boost,
/// the Flutter equivalent of `backdrop-filter: blur(24px) saturate(180%)`.
ImageFilter glassFilter({double blur = 24, double saturation = 1.8}) =>
    ImageFilter.compose(
      outer: ColorFilter.matrix(_saturation(saturation)),
      inner: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
    );

/// A frosted glass panel: translucent fill, blurred + saturated backdrop,
/// 1px translucent border, soft outer shadow, rounded corners.
///
/// Blurs share one backdrop read when placed under a [BackdropGroup]
/// (each screen body provides one), which keeps long lists smooth.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.radius = AppRadii.lg,
    this.onTap,
    this.onLongPress,
    this.strong = false,
    this.shadow = true,
    this.borderColor,
    this.contentMaxWidth,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Keeps [child] at most this wide, at the start, while the panel spans
  /// the column: `kFormMaxWidth` for a card of form fields on a tablet.
  final double? contentMaxWidth;
  final double radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Brighter fill, for highlighted/selected surfaces.
  final bool strong;
  final bool shadow;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(radius);
    Widget content = Padding(
      padding: padding,
      child: contentMaxWidth == null
          ? child
          : Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentMaxWidth!),
                child: child,
              ),
            ),
    );
    if (onTap != null || onLongPress != null) {
      content = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: br,
          splashColor: p.glassFillStrong,
          highlightColor: p.glassFill,
          child: content,
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: br,
        boxShadow: shadow
            ? const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 30,
                  offset: Offset(0, 10),
                  blurStyle: BlurStyle.outer,
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: br,
        child: BackdropFilter.grouped(
          filter: glassFilter(),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: br,
              border: Border.all(color: borderColor ?? p.glassBorder),
              color: strong ? p.glassFillStrong : p.glassFill,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Screen scaffold: themed backdrop, safe area, a [BackdropGroup] for the
/// glass panels inside, and a readable content width that grows with the
/// window (see `layout.dart`).
///
/// [bottom] is laid out below the body (e.g. a pinned Save button);
/// [navigationBar] floats over the bottom of the body, which scrolls behind
/// it (tab pages end their scroll content with `navClearance`); [sideRail]
/// sits to the left of the content (tablet navigation).
class GlassScaffold extends StatelessWidget {
  const GlassScaffold({
    super.key,
    required this.body,
    this.bottom,
    this.navigationBar,
    this.sideRail,
    this.maxWidth,
  });

  final Widget body;
  final Widget? bottom;
  final Widget? navigationBar;
  final Widget? sideRail;

  /// A narrower column than the screen's usual one, e.g. `kFormMaxWidth`
  /// for a form screen on a tablet.
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    // Screens pad themselves by the phone gutter; add the rest on big screens.
    final extraPadding = context.pagePadding - AppSpacing.gutter;
    final width = maxWidth == null
        ? context.contentMaxWidth
        : math.min(context.contentMaxWidth, maxWidth! + extraPadding * 2);
    Widget content = Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: extraPadding),
          child: Column(
            children: [
              Expanded(child: body),
              ?bottom,
            ],
          ),
        ),
      ),
    );
    if (sideRail != null) {
      content = Row(children: [sideRail!, Expanded(child: content)]);
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      extendBody: navigationBar != null,
      body: Backdrop(
        child: SafeArea(
          // The floating nav bar handles the bottom inset itself.
          bottom: navigationBar == null,
          child: BackdropGroup(child: content),
        ),
      ),
      bottomNavigationBar: navigationBar,
    );
  }
}
