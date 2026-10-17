import 'dart:async';

import 'package:flutter/material.dart';
import '../l10n/l10n.dart';

/// How long an Undo snackbar stays up, unless a screen reader is on.
const kUndoDuration = Duration(seconds: 5);

/// Says what was just removed, with Undo (owner feedback, UX round 1: "there
/// should be an undo for removing anything"). The one way the app offers an
/// Undo after a removal, or a move (a routine filed in another folder), so
/// every screen's reads and behaves the same:
///
/// - it replaces whatever snackbar shows, on [messenger] (taken before the
///   caller's route pops, so it shows on the screen underneath);
/// - it stays [kUndoDuration], or until dismissed while a screen reader is
///   on (`MediaQuery.accessibleNavigation`), so there is time to reach it;
/// - a screen reader reads it as it appears: the snackbar is a live region
///   (TalkBack and VoiceOver announce it), and its Undo is a button;
/// - Undo runs [undo]; when that throws, [failed] says so instead of the
///   removal quietly sticking; with [undone] it then says what came back.
///
/// Two ways to make a removal undoable, and a caller picks one:
///
/// - **Put it back exactly.** The removal happens at once and [undo] puts
///   back exactly what went (a snapshot taken by the removal, same ids, same
///   place), so a second removal after it gets its own snackbar and Undo.
/// - **Make it real later.** The removal only hides the thing at once;
///   [commit] makes it real once the snackbar closes without Undo (timed
///   out, swiped away, or replaced by the next snackbar), and [undo] just
///   shows it again. For what can't be put back once gone (a custom
///   exercise's row, a photo's file). If the app is closed first, the thing
///   stays hidden, never lost.
///
/// [margin] lifts it clear of a screen's pinned bottom button (the routine
/// builder's and the program editor's Save sit at the bottom of the body,
/// where a floating snackbar would cover them).
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showUndoSnack(
  ScaffoldMessengerState messenger,
  String message, {
  required FutureOr<void> Function() undo,
  FutureOr<void> Function()? commit,
  String? undone,
  String failed = "Couldn't undo that. Try again.",
  EdgeInsetsGeometry? margin,
}) =>
    _showUndoSnack(messenger, message,
        undo: undo, commit: commit, undone: undone, failed: failed, margin: margin);

/// Where a snackbar is in its life, once it shows: its animation (forward
/// or completed while it is up, reverse while it goes). Null while it waits
/// in the messenger's queue.
class _Seen {
  Animation<double>? animation;
}

/// The snackbar's content, telling [seen] its snackbar's animation once
/// the messenger shows it.
class _SeenContent extends StatelessWidget {
  const _SeenContent({required this.seen, required this.child});
  final _Seen seen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    seen.animation ??= context.findAncestorWidgetOfExactType<SnackBar>()?.animation;
    return child;
  }
}

ScaffoldFeatureController<SnackBar, SnackBarClosedReason> _showUndoSnack(
  ScaffoldMessengerState messenger,
  String message, {
  required FutureOr<void> Function() undo,
  FutureOr<void> Function()? commit,
  String? undone,
  required String failed,
  EdgeInsetsGeometry? margin,
  _Seen? seen,
}) {
  final reader = MediaQuery.maybeAccessibleNavigationOf(messenger.context) ?? false;
  messenger.hideCurrentSnackBar();
  // Undo was tapped: whatever reason the snackbar then closes with (its
  // [undone] line hides it again), nothing is made real.
  var tapped = false;
  final controller = messenger.showSnackBar(
    SnackBar(
      content: seen == null ? Text(message) : _SeenContent(seen: seen, child: Text(message)),
      margin: margin,
      duration: kUndoDuration,
      persist: reader,
      action: SnackBarAction(
        label: tr('Undo'),
        onPressed: () async {
          tapped = true;
          try {
            await undo();
            if (undone != null) {
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(undone), margin: margin));
            }
          } catch (e) {
            debugPrint('Undo failed: $e');
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(failed), margin: margin));
          }
        },
      ),
    ),
  );
  if (commit != null) {
    unawaited(controller.closed.then((reason) async {
      if (tapped || reason == SnackBarClosedReason.action) return;
      try {
        await commit();
      } catch (e) {
        // Still hidden, never lost: the next try is the lifter's.
        debugPrint('Removal not completed: $e');
      }
    }));
  }
  return controller;
}

/// A screen's own Undo snackbars, for an Undo that puts something back
/// into that screen (an exercise into the routine being edited, a day into
/// the program): they go with the screen, as nothing is left for them to
/// put back into. The routine builder and the program editor use it; a
/// screen p8ui adds can too. The exercise page's How to uses only [show]
/// and [dismiss], to take its machine photo's Undo away before the next
/// photo change (that Undo outlives the page, so no [disposeLater]).
///
/// - [show] is [showUndoSnack], remembering which snackbar is this
///   screen's (only the newest: an older one closing never clears it);
/// - [dismiss] takes it away now, and only it: another screen's message
///   shown since (it took the Undo's place) stays. Call it in the screen's
///   own ways out (Save, Discard, Delete), before the route pops and before
///   the screen shows a message of its own for the screen underneath: in
///   an event handler, so the messenger can rebuild at once (with a screen
///   reader on, a snackbar hides synchronously);
/// - [disposeLater], from `State.dispose`, covers the screen going any
///   other way: after the frame, as the tree is locked during dispose.
class ScreenUndo {
  ScaffoldMessengerState? _messenger;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _live;
  _Seen? _seen;

  /// This screen's Undo is showing (or queued behind one closing).
  bool get showing => _live != null;

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> show(
    ScaffoldMessengerState messenger,
    String message, {
    required FutureOr<void> Function() undo,
    FutureOr<void> Function()? commit,
    String? undone,
    String failed = "Couldn't undo that. Try again.",
    EdgeInsetsGeometry? margin,
  }) {
    final seen = _Seen();
    final shown = _showUndoSnack(messenger, message,
        undo: undo, commit: commit, undone: undone, failed: failed, margin: margin, seen: seen);
    _messenger = messenger;
    _live = shown;
    _seen = seen;
    shown.closed.then((_) {
      if (identical(_live, shown)) {
        _live = null;
        _seen = null;
      }
    });
    return shown;
  }

  /// This screen's Undo goes now.
  void dismiss() {
    final messenger = _messenger;
    final seen = _seen;
    if (_live == null || messenger == null || seen == null) return;
    _live = null;
    _seen = null;
    if (!messenger.mounted) return;
    switch (seen.animation?.status) {
      // Still queued, behind a snackbar going away: the queue goes.
      case null:
        messenger.clearSnackBars();
      // Up: it is the messenger's current snackbar.
      case AnimationStatus.forward || AnimationStatus.completed:
        messenger.hideCurrentSnackBar();
      // Going already: another message took its place, and stays.
      case AnimationStatus.reverse || AnimationStatus.dismissed:
        break;
    }
  }

  /// [dismiss] after this frame: the screen is being disposed.
  void disposeLater() {
    final live = _live;
    if (live == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_live, live)) dismiss();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// [showUndoSnack]'s line where a snackbar can't be seen: inside a sheet,
/// whose barrier covers the screen's snackbars. The sheet shows it in
/// place of a snackbar for [kUndoDuration] (or until dismissed while a
/// screen reader is on, as the snackbar), says what went, and offers Undo
/// (48 dp). A live region, so a screen reader reads it as it appears.
///
/// The sheet keeps it in its state: shown with [message] and [onUndo],
/// gone after Undo, after the time, or when the next one replaces it
/// (`key: ValueKey(...)` per removal restarts its time), and puts it in an
/// [UndoBannerSlot], at the sheet's bottom edge.
class UndoBanner extends StatefulWidget {
  const UndoBanner({super.key, required this.message, required this.onUndo, required this.onDone});

  final String message;
  final VoidCallback onUndo;

  /// Its time is up (or Undo was tapped): the sheet takes it away.
  final VoidCallback onDone;

  @override
  State<UndoBanner> createState() => _UndoBannerState();
}

class _UndoBannerState extends State<UndoBanner> {
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    final reader = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    _timer = reader ? null : Timer(kUndoDuration, widget.onDone);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snack = theme.snackBarTheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        // Over the sheet's content, as a snackbar over a screen.
        elevation: snack.elevation ?? 6,
        color: snack.backgroundColor ?? theme.colorScheme.inverseSurface,
        shape: snack.shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(widget.message, style: snack.contentTextStyle),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  // As a snackbar's action.
                  foregroundColor: snack.actionTextColor ?? theme.colorScheme.inversePrimary,
                ),
                onPressed: () {
                  _timer?.cancel();
                  widget.onUndo();
                  widget.onDone();
                },
                child: Text(tr('Undo'), style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A sheet's content with its [UndoBanner] at the bottom edge, over the
/// content, as a snackbar sits over a screen: in view however far the sheet
/// is scrolled (a set deleted far down a long workout still shows its
/// Undo), and nothing in the sheet moves under the finger when it comes or
/// goes. [child] is the sheet's content (its scroll view); [banner] the
/// banner showing, or null. p8ui's sheets can wrap their content in it.
class UndoBannerSlot extends StatelessWidget {
  const UndoBannerSlot({super.key, required this.child, this.banner});

  final Widget child;
  final Widget? banner;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          child,
          if (banner case final banner?) PositionedDirectional(start: 0, end: 0, bottom: 0, child: banner),
        ],
      );
}
