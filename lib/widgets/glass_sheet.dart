import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import 'glass.dart';

/// Modal bottom sheet rendered as a glass panel ([GlassSheet]): the
/// grabber, a close (X) at the top trailing corner, and [builder]'s
/// content. It drags down to close, and a tap on the dimmed screen above
/// closes it too.
///
/// Every bottom sheet in the app opens through here (owner feedback, UX
/// round 1: "there should be an x to close any bottom sheet"), so each one
/// gets the same close; [showClose] false is for a sheet that must not be
/// left without its own answer (none so far).
Future<T?> showGlassSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool showClose = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (ctx) => GlassSheet(showClose: showClose, child: builder(ctx)),
  );
}

/// The panel [showGlassSheet] puts its content in: rounded glass, inset
/// from the screen's edges, at most [kFormMaxWidth] wide, clear of the
/// keyboard and the home indicator, with the grabber on top and
/// [SheetCloseButton] at the top trailing corner.
///
/// The close sits on the grabber's line, in a band of its own: the content
/// starts under the button's 48 dp ([contentTop]), so the X never takes a
/// tap meant for a control at the end of a sheet's first row (the details
/// sheet's ★ and ⋯). A sheet of its own (a route or overlay that isn't a
/// modal bottom sheet) can use it too.
class GlassSheet extends StatelessWidget {
  const GlassSheet({super.key, required this.child, this.showClose = true});

  final Widget child;
  final bool showClose;

  /// Where the content starts under the top edge: below the grabber's
  /// line and the X's 48 dp target.
  static const contentTop = SheetCloseButton.target;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kFormMaxWidth),
          child: Container(
            decoration: BoxDecoration(
              color: Color.alphaBlend(p.glassFill, p.base).withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: p.glassBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: BackdropFilter(
              filter: glassFilter(),
              child: SafeArea(
                top: false,
                child: Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The grabber: the sheet drags down to close.
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              margin: const EdgeInsets.only(bottom: contentTop - 12 - 4),
                              decoration: BoxDecoration(
                                color: p.textTertiary,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          Flexible(child: child),
                        ],
                      ),
                    ),
                    if (showClose)
                      const PositionedDirectional(top: 0, end: 4, child: SheetCloseButton()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sheet's X: a 48 dp target with a 32 dp disc, read "Close", that
/// pops the sheet as Back would ([Navigator.maybePop], so a sheet that asks
/// before closing still asks).
class SheetCloseButton extends StatelessWidget {
  const SheetCloseButton({super.key});

  static const label = 'Close';

  /// The button's width and height.
  static const target = 48.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return IconButton(
      tooltip: label,
      constraints: const BoxConstraints.tightFor(width: target, height: target),
      padding: EdgeInsets.zero,
      onPressed: () => Navigator.maybePop(context),
      icon: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(color: p.glassFillStrong, shape: BoxShape.circle),
        child: Icon(Icons.close_rounded, size: 20, color: p.textSecondary),
      ),
    );
  }
}
