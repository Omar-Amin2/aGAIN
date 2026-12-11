import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// Shrinks [child] to [scale] the moment a finger lands on it and springs
/// it back when the finger lifts (workout-ui: "a noticeable effect" on the
/// dock's buttons). Feedback on pointer-down, not on release, so the press
/// registers before the tap does; the way back is a critically damped
/// spring, so a quick tap still shows the whole dip. With reduced motion
/// nothing moves: the buttons' own highlight is the feedback.
///
/// It only listens: [child] keeps its own gestures and semantics.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.scale = 0.92, this.enabled = true});

  final Widget child;

  /// How small it gets while held.
  final double scale;

  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> with SingleTickerProviderStateMixin {
  // 1 is at rest, 0 is fully pressed; unbounded so the spring can settle
  // from any point of a press.
  late final AnimationController _c = AnimationController.unbounded(vsync: this, value: 1);

  static const _spring = SpringDescription(mass: 1, stiffness: 520, damping: 2 * 22.8);

  void _down(PointerDownEvent _) {
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) return;
    _c.animateTo(0, duration: const Duration(milliseconds: 70), curve: Curves.easeOut);
  }

  void _up(PointerEvent _) {
    if (_c.value == 1 && !_c.isAnimating) return;
    _c.animateWith(SpringSimulation(_spring, _c.value, 1, _c.velocity));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: AnimatedBuilder(
        animation: _c,
        // Always the same Transform, at rest too (scale 1): adding or taking
        // it away would move [child] in the tree, rebuilding it from scratch
        // under the finger and losing the tap.
        builder: (context, child) =>
            Transform.scale(scale: widget.scale + (1 - widget.scale) * _c.value, child: child),
        child: widget.child,
      ),
    );
  }
}
