import 'package:flutter/material.dart';

import '../config/app_info.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';

/// The app's name as its icon writes it (owner, 20 Oct): the A in the
/// text colour, GAIN in the 25 kg plate's red. Large display type only: the
/// red keeps 3:1 (large text) on every palette's base and glass.
///
/// With [animate], it comes in once when it first shows (Welcome, on the
/// first launch): the A fades up, then the letters of GAIN rise into place
/// one after another, in under a second. Nothing waits on it, and with
/// Reduce Motion it is simply there.
class AppWordmark extends StatefulWidget {
  const AppWordmark({super.key, required this.size, this.animate = false, this.height});

  final double size;
  final bool animate;

  /// The line height, as [TextStyle.height].
  final double? height;

  static const red = PlateColors.red;

  @override
  State<AppWordmark> createState() => _AppWordmarkState();
}

class _AppWordmarkState extends State<AppWordmark> with SingleTickerProviderStateMixin {
  AnimationController? _intro;

  static const _duration = Duration(milliseconds: 900);

  @override
  void initState() {
    super.initState();
    if (widget.animate) _intro = AnimationController(vsync: this, duration: _duration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final intro = _intro;
    if (intro == null || intro.isAnimating || intro.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      intro.value = 1;
    } else {
      intro.forward();
    }
  }

  @override
  void dispose() {
    _intro?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = AppType.title(widget.size, color: p.textPrimary).copyWith(height: widget.height);
    final name = AppInfo.name;
    final first = name.substring(0, 1);
    final rest = name.substring(1);
    final intro = _intro;
    return Semantics(
      label: name,
      excludeSemantics: true,
      // The name reads left to right in Arabic too, as on the icon.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: intro == null
            ? Text.rich(TextSpan(
                style: style,
                children: [
                  TextSpan(text: first),
                  TextSpan(text: rest, style: const TextStyle(color: AppWordmark.red)),
                ],
              ))
            : AnimatedBuilder(
                animation: intro,
                builder: (context, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    _letter(first, style, intro, 0.0, 0.35),
                    for (var i = 0; i < rest.length; i++)
                      _letter(rest[i], style.copyWith(color: AppWordmark.red), intro, 0.2 + i * 0.12, 0.55 + i * 0.12),
                  ],
                ),
              ),
      ),
    );
  }

  /// One letter, rising a third of its height and fading in between
  /// [from] and [to] of the intro.
  Widget _letter(String text, TextStyle style, Animation<double> intro, double from, double to) {
    final t = Interval(from, to, curve: Curves.easeOutBack).transform(intro.value);
    final fade = Interval(from, to, curve: Curves.easeOut).transform(intro.value);
    return Opacity(
      opacity: fade.clamp(0, 1),
      child: Transform.translate(
        offset: Offset(0, (1 - t) * widget.size * 0.35),
        child: Text(text, style: style),
      ),
    );
  }
}
