import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../l10n/l10n.dart';

void dismissKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

/// App-wide keyboard handling:
/// * tapping anywhere outside a text field closes the keyboard;
/// * on iOS, a "Done" bar sits on top of the keyboard, because the number
///   pad (weights, reps, height) has no return key to close it. While a
///   field registers a [doneAction] (a number dialog's submit), the bar
///   shows "Set" and runs it instead.
///
/// The bar's height is added to the keyboard inset seen by the app, so
/// screens resize and fields scroll clear of it.
class KeyboardDismissScope extends StatelessWidget {
  const KeyboardDismissScope({super.key, required this.child});
  final Widget child;

  static const barHeight = 44.0;

  /// What the iOS bar's button does for the focused field; null closes the
  /// keyboard. Fields set it while focused and clear it when they lose focus.
  static final doneAction = ValueNotifier<VoidCallback?>(null);

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    final showBar = keyboard > 0 && Theme.of(context).platform == TargetPlatform.iOS;

    Widget content = GestureDetector(
      // Only background taps reach here; fields and buttons win their own.
      behavior: HitTestBehavior.opaque,
      // Not an action for screen readers: it would make the whole screen
      // one unlabelled button.
      excludeFromSemantics: true,
      onTap: dismissKeyboard,
      child: child,
    );
    if (!showBar) return content;

    return Stack(
      children: [
        MediaQuery(
          data: mq.copyWith(
            viewInsets: mq.viewInsets.copyWith(bottom: keyboard + barHeight),
          ),
          child: content,
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: keyboard,
          height: barHeight,
          child: const _DoneBar(),
        ),
      ],
    );
  }
}

class _DoneBar extends StatelessWidget {
  const _DoneBar();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: Color.alphaBlend(p.glassFillStrong, p.base),
      child: DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: p.glassBorder))),
        child: Row(
          children: [
            const Spacer(),
            ValueListenableBuilder(
              valueListenable: KeyboardDismissScope.doneAction,
              builder: (context, action, _) => TextButton(
                onPressed: action ?? dismissKeyboard,
                style: TextButton.styleFrom(
                  foregroundColor: p.accentText,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                child: Text(action == null ? tr('Done') : tr('Set')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
