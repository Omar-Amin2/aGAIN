import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

class NavItem {
  const NavItem(this.icon, this.activeIcon, this.label);
  final IconData icon;
  final IconData activeIcon;
  final String label;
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

class _GlassNavBarState extends State<GlassNavBar> with TickerProviderStateMixin {
  static const _pad = 5.0;
  static const _spring = SpringDescription(mass: 1, stiffness: 420, damping: 30);

  /// Lens position in "tab index" units (0 = first tab, fractional mid-move).
  late final AnimationController _pos =
      AnimationController.unbounded(vsync: this, value: widget.index.toDouble());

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
    if (!_dragging && widget.index != old.index && (_pos.value - widget.index).abs() > 0.01) {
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

  double _indexAt(double dx) =>
      ((dx - _pad) / _itemWidth - 0.5).clamp(0.0, widget.items.length - 1.0);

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
    final v = d.velocity.pixelsPerSecond.dx / _itemWidth;
    // Project a little along the fling so a flick carries to the next tab.
    final target = (_pos.value + v * 0.08).round().clamp(0, widget.items.length - 1);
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
            AppSpacing.gutter, AppSpacing.xs, AppSpacing.gutter, AppSpacing.xs),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SizedBox(
              height: GlassNavBar.barHeight,
              child: LayoutBuilder(builder: (context, c) {
                _itemWidth = (c.maxWidth - _pad * 2) / widget.items.length;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  // A screen-reader tap has no position, so it would always
                  // land on the first tab. Each tab handles its own instead.
                  excludeFromSemantics: true,
                  onTapUp: (d) => _select(_indexAt(d.localPosition.dx).round()),
                  onHorizontalDragStart: _onDragStart,
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_pos, _lift]),
                    builder: (context, _) => _buildBar(p, c.maxWidth),
                  ),
                );
              }),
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
    final lensH = (GlassNavBar.barHeight - _pad * 2) * (1 + 0.16 * lift - 0.08 * speed);
    final centerX = _pad + (pos + 0.5) * _itemWidth;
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
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 24,
                  offset: Offset(0, 10),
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
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.45), width: 1),
                  ),
                  shadows: const [
                    BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 6)),
                  ],
                ),
                // Faint top highlight: light catching the rim of the glass.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: br,
                    color: Colors.white.withValues(alpha: 0.06),
                    border: Border(
                      top: BorderSide(color: Colors.white.withValues(alpha: 0.35), width: 1),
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
          Icon(t > 0.5 ? item.activeIcon : item.icon, size: 24, color: iconColor),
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

/// Tablet navigation: the same glass capsule, standing vertically at the
/// left edge. The selection pill glides between tabs.
class GlassNavRail extends StatelessWidget {
  const GlassNavRail({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
  });

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  static const _itemHeight = 72.0;
  static const _width = 88.0;
  static const _pad = 6.0;

  void _select(int i) {
    if (i != index) HapticFeedback.selectionClick();
    onChanged(i);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.lg + 8);
    final height = items.length * _itemHeight + _pad * 2;
    return Padding(
      // Top-aligned under the screen title, like iPadOS/Material rails.
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 96, 0, AppSpacing.lg),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: _width,
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: br,
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 24,
                  offset: Offset(0, 10),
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
                  child: Stack(
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOutBack,
                        left: _pad,
                        right: _pad,
                        top: _pad + index * _itemHeight,
                        height: _itemHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadii.lg),
                            color: p.glassFillStrong,
                            border: Border.all(color: p.glassBorder),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(_pad),
                        child: Column(
                          children: [
                            for (var i = 0; i < items.length; i++)
                              SizedBox(
                                height: _itemHeight,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  excludeFromSemantics: true,
                                  onTap: () => _select(i),
                                  child: _Tab(
                                    item: items[i],
                                    selected: i == index,
                                    nearness: i == index ? 1 : 0,
                                    onTap: () => _select(i),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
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
