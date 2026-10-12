import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

/// A tab: its glyphs and label. No badge: History's "unfinished workout"
/// dot was the one, and the workout-in-progress bar above the tabs says
/// that on every tab now (UX round 2; the lecture's `Badge` is skipped,
/// decisions.md).
class NavItem {
  const NavItem(this.icon, this.activeIcon, this.label);
  final IconData icon;
  final IconData activeIcon;
  final String label;

  Widget iconWidget({required bool selected, double? size, Color? color}) =>
      Icon(selected ? activeIcon : icon, size: size, color: color);
}

/// Floating "liquid glass" tab bar in the style of iOS 26.
///
/// The selection is a glass lens that can be tapped to or dragged. While it
/// moves it swells into a magnifier over the icons, stretches with speed,
/// and springs into place on release; icons tint as the lens passes them.
class GlassNavBar extends StatefulWidget {
  const GlassNavBar({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
  });

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  /// Height of the capsule (without outer margins).
  static const barHeight = 64.0;

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<GlassNavBar>
    with TickerProviderStateMixin {
  static const _pad = 5.0;
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 30,
  );

  /// Lens position in "tab index" units (0 = first tab, fractional mid-move).
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  /// 0 = resting pill, 1 = lifted lens (moving or held).
  late final AnimationController _lift = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 260),
  );

  bool _dragging = false;
  double _itemWidth = 1;

  @override
  void didUpdateWidget(GlassNavBar old) {
    super.didUpdateWidget(old);
    if (!_dragging &&
        widget.index != old.index &&
        (_pos.value - widget.index).abs() > 0.01) {
      _glideTo(widget.index);
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    _lift.dispose();
    super.dispose();
  }

  Future<void> _glideTo(int index, {double velocity = 0}) async {
    _lift.forward();
    await _pos.animateWith(
      SpringSimulation(_spring, _pos.value, index.toDouble(), velocity),
    );
    if (!_dragging && mounted) _lift.reverse();
  }

  void _select(int index, {double velocity = 0}) {
    if (index != widget.index) {
      HapticFeedback.selectionClick();
      widget.onChanged(index);
    }
    _glideTo(index, velocity: velocity);
  }

  /// Right to left (Arabic) the tabs' row runs the other way: slot 0 is
  /// the last tab.
  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  /// A tab index as a slot from the left, and back (the same both ways).
  double _slot(double index) => _rtl ? widget.items.length - 1 - index : index;

  double _indexAt(double dx) =>
      _slot(((dx - _pad) / _itemWidth - 0.5).clamp(0.0, widget.items.length - 1.0));

  void _onDragStart(DragStartDetails d) {
    _dragging = true;
    _pos.stop();
    _lift.forward();
    _pos.value = _indexAt(d.localPosition.dx);
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final before = _pos.value.round();
    _pos.value = _indexAt(d.localPosition.dx);
    if (_pos.value.round() != before) HapticFeedback.selectionClick();
  }

  void _onDragEnd(DragEndDetails d) {
    _dragging = false;
    final v = (_rtl ? -1 : 1) * d.velocity.pixelsPerSecond.dx / _itemWidth;
    // Project a little along the fling so a flick carries to the next tab.
    final target = (_pos.value + v * 0.08).round().clamp(
      0,
      widget.items.length - 1,
    );
    _select(target, velocity: v);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.xs,
          AppSpacing.gutter,
          AppSpacing.xs,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SizedBox(
              height: GlassNavBar.barHeight,
              child: LayoutBuilder(
                builder: (context, c) {
                  _itemWidth = (c.maxWidth - _pad * 2) / widget.items.length;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // A screen-reader tap has no position, so it would always
                    // land on the first tab. Each tab handles its own instead.
                    excludeFromSemantics: true,
                    onTapUp: (d) =>
                        _select(_indexAt(d.localPosition.dx).round()),
                    onHorizontalDragStart: _onDragStart,
                    onHorizontalDragUpdate: _onDragUpdate,
                    onHorizontalDragEnd: _onDragEnd,
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_pos, _lift]),
                      builder: (context, _) => _buildBar(p, c.maxWidth),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBar(AppPalette p, double width) {
    final lift = Curves.easeOut.transform(_lift.value);
    final pos = _pos.value;
    // Stretch along the direction of travel with speed, like liquid.
    final speed = (_pos.velocity.abs() / 12).clamp(0.0, 1.0);
    final lensW = _itemWidth * (1 + 0.12 * lift + 0.28 * speed);
    final lensH =
        (GlassNavBar.barHeight - _pad * 2) * (1 + 0.16 * lift - 0.08 * speed);
    final centerX = _pad + (_slot(pos) + 0.5) * _itemWidth;
    final lensRect = Rect.fromCenter(
      center: Offset(centerX, GlassNavBar.barHeight / 2),
      width: lensW,
      height: lensH,
    );
    final br = BorderRadius.circular(AppRadii.pill);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Capsule: frosted glass with a soft shadow underneath.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: br,
              boxShadow: [
                BoxShadow(
                  color: p.barShadow,
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                  blurStyle: BlurStyle.outer,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: br,
              child: BackdropFilter(
                filter: glassFilter(blur: 26, saturation: 1.9),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: br,
                    color: p.glassFill,
                    border: Border.all(color: p.glassBorder),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Resting pill (fades as the lens lifts).
        Positioned.fromRect(
          rect: lensRect,
          child: Opacity(
            opacity: 1 - lift,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: br,
                color: p.glassFillStrong,
                border: Border.all(color: p.glassBorder),
              ),
            ),
          ),
        ),
        // Tabs, tinted by how close the lens is.
        Positioned.fill(
          left: _pad,
          right: _pad,
          child: Row(
            children: [
              for (var i = 0; i < widget.items.length; i++)
                Expanded(
                  child: _Tab(
                    item: widget.items[i],
                    selected: i == widget.index,
                    nearness: (1 - (pos - i).abs()).clamp(0.0, 1.0),
                    onTap: () => _select(i),
                  ),
                ),
            ],
          ),
        ),
        // The lens: a real magnifier over the tabs while moving.
        if (lift > 0.01)
          Positioned.fromRect(
            rect: lensRect,
            child: Opacity(
              opacity: lift,
              child: RawMagnifier(
                size: lensRect.size,
                magnificationScale: 1 + 0.22 * lift,
                clipBehavior: Clip.antiAlias,
                decoration: MagnifierDecoration(
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.45),
                      width: 1,
                    ),
                  ),
                  shadows: const [
                    BoxShadow(
                      color: Color(0x55000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                // Faint top highlight: light catching the rim of the glass.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: br,
                    color: Colors.white.withValues(alpha: 0.06),
                    border: Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.35),
                        width: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.item,
    required this.selected,
    required this.nearness,
    required this.onTap,
  });

  final NavItem item;
  final bool selected;

  /// 1 when the lens sits on this tab, 0 when it's a full tab away.
  final double nearness;

  /// Selects this tab when a screen reader activates it. Touch goes through
  /// the bar's own gestures (tap, or drag the lens).
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Curves.easeOut.transform(nearness);
    // The icon takes the preset's color; the label stays readable text,
    // since the CTA fill color is too dark for small text on glass.
    final iconColor = Color.lerp(p.textSecondary, p.primary, t)!;
    final labelColor = Color.lerp(p.textSecondary, p.textPrimary, t)!;
    return Semantics(
      container: true,
      selected: selected,
      button: true,
      label: item.label,
      onTap: onTap,
      excludeSemantics: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          item.iconWidget(selected: t > 0.5, size: 24, color: iconColor),
          const SizedBox(height: 2),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.lerp(FontWeight.w500, FontWeight.w700, t),
              color: labelColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Space tab pages leave at the end of their scroll content so the last item
/// can scroll clear of the floating tab bar.
double navClearance(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom + AppSpacing.lg;

/// Tablet navigation (600 dp and up): a [NavigationRail] in the same glass
/// capsule as the phone bar, standing at the left edge under the screen
/// title. Its look (transparent, labels always shown, the selection in
/// highlighted glass) is `navigationRailTheme`. [trailing] follows the tabs,
/// e.g. the avatar that opens the drawer.
///
/// A short window (a resized or split-screen tablet) moves the capsule up
/// to the top margin, and below that its tabs and [trailing] scroll inside
/// it, so the avatar (the way to Settings) is never cut off.
class GlassNavRail extends StatelessWidget {
  const GlassNavRail({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.trailing,
  });

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onChanged;
  final Widget? trailing;

  /// Below this height the capsule leaves the 96 dp inset under the title:
  /// four tabs and the avatar need about 450 dp with it.
  static const double shortHeight = 480;

  void _select(int i) {
    if (i != index) HapticFeedback.selectionClick();
    onChanged(i);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.lg + 8);
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        // Top-aligned under the screen title, like iPadOS/Material rails;
        // at the top when the window is too short for that.
        padding: EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          constraints.maxHeight < shortHeight ? AppSpacing.lg : 96,
          0,
          AppSpacing.lg,
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: br,
              boxShadow: [
                BoxShadow(
                  color: p.barShadow,
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                  blurStyle: BlurStyle.outer,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: br,
              child: BackdropFilter(
                filter: glassFilter(blur: 26, saturation: 1.9),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: br,
                    color: p.glassFill,
                    border: Border.all(color: p.glassBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: AppSpacing.sm,
                    ),
                    // A capsule as tall as its tabs, not the whole window.
                    child: IntrinsicHeight(
                      child: NavigationRail(
                        // Only scrolls when the window can't fit it.
                        scrollable: true,
                        selectedIndex: index,
                        onDestinationSelected: _select,
                        trailing: trailing == null
                            ? null
                            : Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpacing.md,
                                ),
                                child: trailing,
                              ),
                        destinations: [
                          for (final item in items)
                            NavigationRailDestination(
                              icon: item.iconWidget(selected: false),
                              selectedIcon: item.iconWidget(selected: true),
                              label: Text(item.label),
                            ),
                        ],
                      ),
                    ),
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
