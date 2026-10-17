import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../l10n/l10n.dart';

void dismissKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

/// App-wide keyboard handling:
/// * tapping anywhere outside a text field closes the keyboard;
/// * on iOS, a "Done" bar sits on top of the keyboard, because the number
///   pad (weights, reps, height) has no return key to close it. While a
///   field registers a [doneAction] ([bindKeyboardDone]: a number dialog's
///   "Set", the measurement sheet's "Save"), the bar shows its label and
///   runs it instead, as Android's done key does.
///
/// The bar's height is added to the keyboard inset seen by the app, so
/// screens resize and fields scroll clear of it. A field with its own key
/// to close the keyboard (a search's Search key) leaves it out
/// ([barless]): there it only takes room from the results.
class KeyboardDismissScope extends StatefulWidget {
  const KeyboardDismissScope({super.key, required this.child});
  final Widget child;

  static const barHeight = 44.0;

  /// What the iOS bar's button says and does for the focused field; null
  /// closes the keyboard. Fields set it while focused and clear it when they
  /// lose focus ([bindKeyboardDone]).
  static final doneAction = ValueNotifier<KeyboardDoneAction?>(null);

  /// The focused field's node when it wants no bar: fields set it as they
  /// take focus and clear it as they go. Number pads and notes keep the
  /// bar, having no key of their own to close.
  static final barless = ValueNotifier<FocusNode?>(null);

  @override
  State<KeyboardDismissScope> createState() => _KeyboardDismissScopeState();
}

class _KeyboardDismissScopeState extends State<KeyboardDismissScope> {
  /// Whether the bar is left out. Kept as the keyboard closes (the field
  /// lost focus, the inset still shrinking) until it is down or another
  /// field takes focus: the bar would otherwise flash back, 44 dp of
  /// relayout during the close.
  bool _hide = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
    KeyboardDismissScope.barless.addListener(_focusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    KeyboardDismissScope.barless.removeListener(_focusChanged);
    super.dispose();
  }

  void _focusChanged() {
    final primary = FocusManager.instance.primaryFocus;
    final bool hide;
    if (primary != null && primary == KeyboardDismissScope.barless.value) {
      hide = true;
    } else if (primary?.context?.findAncestorStateOfType<EditableTextState>() != null) {
      hide = false;
    } else {
      return;
    }
    if (hide != _hide && mounted) setState(() => _hide = hide);
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    // Down, with no barless field waiting for it to come up: the next
    // keyboard decides afresh.
    if (keyboard == 0 && FocusManager.instance.primaryFocus != KeyboardDismissScope.barless.value) _hide = false;
    final showBar = keyboard > 0 && !_hide && Theme.of(context).platform == TargetPlatform.iOS;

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
            viewInsets: mq.viewInsets.copyWith(bottom: keyboard + KeyboardDismissScope.barHeight),
          ),
          child: content,
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: keyboard,
          height: KeyboardDismissScope.barHeight,
          child: const _DoneBar(),
        ),
      ],
    );
  }
}

/// What the iOS bar's button says ([label], short enough for the bar at
/// large text) and does ([run]) while a field that registered it is focused.
class KeyboardDoneAction {
  const KeyboardDoneAction(this.label, this.run);
  final String label;
  final VoidCallback run;
}

/// While any of [nodes] has focus, the iOS bar shows [action]. Returns the
/// disposer, for the field's `dispose` (before the nodes are disposed).
VoidCallback bindKeyboardDone(List<FocusNode> nodes, KeyboardDoneAction action) {
  final done = KeyboardDismissScope.doneAction;
  void listen() {
    if (nodes.any((n) => n.hasFocus)) {
      done.value = action;
    } else if (identical(done.value, action)) {
      done.value = null;
    }
  }

  for (final n in nodes) {
    n.addListener(listen);
  }
  return () {
    for (final n in nodes) {
      n.removeListener(listen);
    }
    if (identical(done.value, action)) {
      // The tree is locked while the field's route unmounts, so the bar
      // can't rebuild yet.
      scheduleMicrotask(() {
        if (identical(done.value, action)) done.value = null;
      });
    }
  };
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
                onPressed: action?.run ?? dismissKeyboard,
                style: TextButton.styleFrom(
                  foregroundColor: p.accentText,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                child: Text(action?.label ?? tr('Done')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
