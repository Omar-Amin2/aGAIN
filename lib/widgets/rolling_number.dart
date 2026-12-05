import 'package:flutter/material.dart';

/// A number that rolls to its new value, as an odometer does (workout-ui):
/// going up, the new value comes in from below and the old one leaves
/// upward; going down, the other way. Quick enough (160 ms) that holding
/// or tapping − / + fast never lags behind the finger, and each change
/// starts from where the last one is, so a burst of taps reads as one
/// roll. With Reduce Motion the value simply changes.
class RollingNumber extends StatefulWidget {
  const RollingNumber(this.value, {super.key, required this.style});

  /// The value as shown ("62.5", "8", "1:30").
  final String value;
  final TextStyle style;

  static const duration = Duration(milliseconds: 160);

  @override
  State<RollingNumber> createState() => _RollingNumberState();
}

class _RollingNumberState extends State<RollingNumber> {
  /// 1 when the value went up (rolls up), -1 when it went down.
  double _dir = 1;

  static double? _parse(String s) => double.tryParse(s.replaceAll(RegExp(r'[^0-9.\-]'), ''));

  @override
  void didUpdateWidget(RollingNumber old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    final a = _parse(old.value);
    final b = _parse(widget.value);
    if (a != null && b != null && a != b) _dir = b > a ? 1 : -1;
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(widget.value, key: ValueKey(widget.value), maxLines: 1, style: widget.style);
    if (MediaQuery.disableAnimationsOf(context)) return text;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: RollingNumber.duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, animation) {
          final incoming = child.key == ValueKey(widget.value);
          // Out: the animation runs back from 1 to 0, so 0 is where it ends.
          final offset = Tween<Offset>(
            begin: Offset(0, incoming ? 0.6 * _dir : -0.6 * _dir),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: offset, child: child),
          );
        },
        child: text,
      ),
    );
  }
}
