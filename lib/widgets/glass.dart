import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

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
/// It is a [Card] (transparent, no elevation) inside the backdrop blur, and
/// a tappable panel is an [InkWell] on it that reads as one button.
///
/// Blurs share one backdrop read when placed under a [BackdropGroup]
/// (each screen body provides one), which keeps long lists smooth. With
/// [blur] off, or when the system asks for more contrast, the panel is
/// solid: its fill blended onto the base, no blur and no shadow.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.radius = AppRadii.lg,
    this.onTap,
    this.onLongPress,
    this.strong = false,
    this.blur = true,
    this.borderColor,
    this.borderWidth = 1,
    this.contentMaxWidth,
    this.checked,
    this.customSemanticsActions,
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

  /// False for surfaces that repaint often, where a blur costs frames.
  final bool blur;
  final Color? borderColor;

  /// The edge's width: 1, or 2 for what is chosen (the Pro screen's plan).
  final double borderWidth;

  /// For a tappable panel that picks something (a row in a pick list): its
  /// state, read with the panel's text as one checkbox.
  final bool? checked;

  /// A screen reader's extra actions on a tappable panel ("Delete entry"
  /// for a swipe), on the panel's own node: the one that takes focus.
  final Map<CustomSemanticsAction, VoidCallback>? customSemanticsActions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(radius);
    final shape = RoundedRectangleBorder(
      borderRadius: br,
      side: BorderSide(color: borderColor ?? p.glassBorder, width: borderWidth),
    );
    final solid = !blur || MediaQuery.highContrastOf(context);
    final fill = strong ? p.glassFillStrong : p.glassFill;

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
      // One node that reads the panel's text, with the button role.
      content = Semantics(
        container: true,
        button: onTap != null && checked == null,
        checked: checked,
        customSemanticsActions: customSemanticsActions,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          customBorder: shape,
          splashColor: p.glassFillStrong,
          highlightColor: p.glassFill,
          child: content,
        ),
      );
    }

    // Depth from light, not a shadow (owner, 13 Oct: the soft shadow read as
    // a second, dimmer box under every card): a faint sheen along the top,
    // light catching the rim of the glass, as the tab bar's bubble has.
    content = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: const Alignment(0, -0.35),
          colors: [p.sheen, p.sheen.withValues(alpha: 0)],
        ),
      ),
      child: content,
    );

    final Widget card = Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: shape,
      // The blur's ClipRRect already rounds a glass panel's content.
      clipBehavior: solid ? Clip.antiAlias : Clip.none,
      color: solid ? Color.alphaBlend(fill, p.base) : fill,
      // A panel groups content; it isn't one node to a screen reader.
      semanticContainer: false,
      child: content,
    );
    if (solid) return card;

    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter.grouped(filter: glassFilter(), child: card),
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
///
/// The other slots are the [Scaffold]'s own. The backdrop runs behind a
/// transparent [appBar]. The [endDrawer] opens from code only: a swipe from
/// the right edge is Android's back gesture.
class GlassScaffold extends StatelessWidget {
  const GlassScaffold({
    super.key,
    required this.body,
    this.bottom,
    this.navigationBar,
    this.sideRail,
    this.appBar,
    this.floatingActionButton,
    this.floatingActionButtonLocation = FloatingActionButtonLocation.endFloat,
    this.drawer,
    this.endDrawer,
    this.endDrawerEnableOpenDragGesture = false,
    this.maxWidth,
  });

  final Widget body;
  final Widget? bottom;
  final Widget? navigationBar;
  final Widget? sideRail;
  final PreferredSizeWidget? appBar;
  final Widget? floatingActionButton;
  final FloatingActionButtonLocation floatingActionButtonLocation;
  final Widget? drawer;
  final Widget? endDrawer;
  final bool endDrawerEnableOpenDragGesture;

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
    // One tree shape with a rail or without: a window crossing 600 dp (a
    // foldable unfolding, iPad Split View, a resized Android window) swaps
    // the bottom bar for the rail, and a body moved into a new parent would
    // be built anew, every tab's state and scroll position lost.
    content = Row(children: [
      // Clear of the bottom bar's slot and the system inset under it,
      // as the body's own safe area would be without one.
      SafeArea(top: false, left: false, right: false, child: sideRail ?? const SizedBox.shrink()),
      Expanded(child: content),
    ]);
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      appBar: appBar,
      extendBodyBehindAppBar: appBar != null,
      extendBody: navigationBar != null,
      floatingActionButton: floatingActionButton,
      floatingActionButtonLocation: floatingActionButtonLocation,
      drawer: drawer,
      endDrawer: endDrawer,
      endDrawerEnableOpenDragGesture: endDrawerEnableOpenDragGesture,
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
