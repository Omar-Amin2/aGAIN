import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../models/exercise.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart' show ExerciseThumb;

/// One exercise as the compact reorder list shows it: a line with its
/// thumbnail, name and [detail] ("3 sets", "1 of 3 sets logged").
class ReorderEntry {
  const ReorderEntry({required this.key, required this.exercise, required this.detail});

  /// The exercise's card's identity, stable while it moves.
  final Key key;
  final Exercise exercise;
  final String detail;
}

/// Moving exercises Hevy's way (owner feedback, UX round 1: "the moving of
/// exercises position could be more smooth and better"), for the routine
/// builder and the workout alike.
///
/// [child] is the screen's list of full cards. A long press on a card's
/// header ([ReorderGrip]), or a drag on its handle ([ReorderHandle]), turns
/// the list into one line per exercise ([CompactReorderList]) with the
/// pressed one already lifted under the finger, in the same gesture: the
/// finger never lets go. The others make way as it passes them, with a tick
/// at each new place; the list scrolls by itself near its top and bottom
/// edges; on release the line settles into its place, the cards come back
/// (fading in), and [onSettled] gets the index it landed at, so the screen
/// can bring that card into view.
///
/// Every card also offers Move up, Move down, Move to the start and Move to
/// the end to a screen reader ([ReorderActions]), and the builder's handle
/// takes Alt+↑ and Alt+↓ from a keyboard, so nothing needs a drag.
///
/// The cards stay built (offstage) while the lines show, with their state
/// and the list's scroll offset: only the lines are drawn while dragging,
/// so a dozen exercises cost what three do.
class ExerciseReorderHost extends StatefulWidget {
  const ExerciseReorderHost({
    super.key,
    required this.entries,
    required this.onMove,
    required this.child,
    this.onSettled,
    this.padding = const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
  });

  /// The exercises in the order the cards show them.
  final List<ReorderEntry> entries;

  /// Moves the exercise at [from] to [to] (its index once moved).
  final void Function(int from, int to) onMove;
  final Widget child;

  /// A drag ended and the cards are back: the index the exercise is at.
  final ValueChanged<int>? onSettled;

  /// The lines' padding in the list. They end above the MediaQuery's
  /// bottom padding (what floats over the list's end), so it isn't in
  /// here.
  final EdgeInsets padding;

  @override
  State<ExerciseReorderHost> createState() => ExerciseReorderHostState();
}

class ExerciseReorderHostState extends State<ExerciseReorderHost> with SingleTickerProviderStateMixin {
  final _list = GlobalKey<CompactReorderListState>();

  /// Where each pointer down inside the host is now. A long press on a
  /// card reports its pointer; the lines take over from where it is.
  final Map<int, Offset> _fingers = {};

  /// The lines show (a drag is starting, under way or settling).
  bool _lines = false;
  ScrollController? _linesScroll;
  EdgeInsets? _linesPadding;

  /// The cards fade back in as the lines go.
  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );

  /// Whether a drag is starting, under way or settling (for tests).
  bool get reordering => _lines;

  @override
  void dispose() {
    _back.dispose();
    _linesScroll?.dispose();
    super.dispose();
  }

  int _indexOf(Key key) => widget.entries.indexWhere((e) => e.key == key);

  /// A long press on [key]'s card, or a drag on its handle, by the pointer
  /// that went down with [down]: the lines show, scrolled so that card's
  /// line is under the finger where they can be, and the pointer drags it
  /// from the next frame. Nothing happens with fewer than two exercises, or
  /// once the finger is up.
  void startDrag(Key key, PointerDownEvent down) {
    final index = _indexOf(key);
    final box = context.findRenderObject();
    final at = _fingers[down.pointer];
    if (index < 0 || widget.entries.length < 2 || _lines || at == null || box is! RenderBox) return;
    // A keyboard would shrink the list mid-drag.
    FocusManager.instance.primaryFocus?.unfocus();
    final extent = CompactReorderList.extentFor(MediaQuery.textScalerOf(context));
    final pad = widget.padding;
    // The offset that puts the line's middle under the finger. Past either
    // end of the lines, room is made there (for this drag only), so the
    // line still starts under the finger, the others above and below it.
    final y = box.globalToLocal(at).dy;
    final height = box.size.height - MediaQuery.paddingOf(context).bottom;
    final want = pad.top + index * extent + extent / 2 - y;
    final content = pad.vertical + extent * widget.entries.length;
    final top = math.max(0.0, -want);
    final bottom = math.max(0.0, want + height - content);
    _back.value = 0;
    setState(() {
      _lines = true;
      _linesPadding = pad.copyWith(top: pad.top + top, bottom: pad.bottom + bottom);
      _linesScroll = ScrollController(initialScrollOffset: math.max(0.0, want));
    });
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = _fingers[down.pointer];
      final list = _list.currentState;
      final handed = now != null &&
          list != null &&
          list.handoff(
            index,
            PointerDownEvent(
              pointer: down.pointer,
              position: now,
              kind: down.kind,
              device: down.device,
              buttons: down.buttons,
              timeStamp: down.timeStamp,
            ),
          );
      if (!handed) _settled(index);
    });
  }

  /// [key]'s exercise moves by [by] places (−1 up, 1 down), or to the start
  /// or the end: a screen reader's action or a key. Says where it went.
  void moveBy(Key key, int by) {
    final from = _indexOf(key);
    if (from < 0) return;
    final to = (from + by).clamp(0, widget.entries.length - 1);
    if (to == from) return;
    final name = widget.entries[from].exercise.name;
    widget.onMove(from, to);
    HapticFeedback.selectionClick();
    // Its card in view where it went, as after a drag.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSettled?.call(to);
    });
    final view = View.maybeOf(context);
    if (view != null) {
      SemanticsService.sendAnnouncement(
          view, '$name moved to ${to + 1} of ${widget.entries.length}', Directionality.of(context));
    }
  }

  void _settled(int index) {
    if (!mounted || !_lines) return;
    final scroll = _linesScroll;
    setState(() {
      _lines = false;
      _linesScroll = null;
      _linesPadding = null;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _back.value = 1;
    } else {
      _back.forward(from: 0);
    }
    // The lines' list lets go of it as it goes.
    SchedulerBinding.instance.addPostFrameCallback((_) => scroll?.dispose());
    widget.onSettled?.call(index);
  }

  void _down(PointerDownEvent e) => _fingers[e.pointer] = e.position;
  void _move(PointerMoveEvent e) => _fingers[e.pointer] = e.position;
  void _up(PointerEvent e) => _fingers.remove(e.pointer);

  @override
  Widget build(BuildContext context) {
    return _ReorderScope(
      host: this,
      keys: [for (final e in widget.entries) e.key],
      child: Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: _lines,
              child: FadeTransition(
                opacity: _back,
                // The cards get the screen's constraints as they did before
                // the host (loose across), not the Stack's tight ones: with
                // tight ones, a workout's Remove exercise threw in
                // flushSemantics (`_updateSemanticsNodeGeometry`, a null
                // geometry) whenever a screen reader was on. The list is a
                // scroll view, so it still fills the host.
                child: Align(alignment: AlignmentDirectional.topStart, child: widget.child),
              ),
            ),
            // Above whatever floats over the list's end (the workout's set
            // dock, its MediaQuery bottom padding): the lines scroll by
            // themselves where the lifted one meets it.
            if (_lines)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                bottom: MediaQuery.paddingOf(context).bottom,
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: CompactReorderList(
                    key: _list,
                    entries: widget.entries,
                    onMove: widget.onMove,
                    controller: _linesScroll,
                    padding: _linesPadding ?? widget.padding,
                    onSettled: _settled,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What a card under an [ExerciseReorderHost] reads to start or offer a
/// move.
class _ReorderScope extends InheritedWidget {
  const _ReorderScope({required this.host, required this.keys, required super.child});

  final ExerciseReorderHostState host;
  final List<Key> keys;

  static _ReorderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ReorderScope>();

  @override
  bool updateShouldNotify(_ReorderScope old) => !listEquals(old.keys, keys);
}

/// The Move up / Move down / Move to the start / Move to the end actions
/// for [key]'s card, as a reorderable list gives each of its items, for a
/// screen reader (and a switch or keyboard driving one). Empty outside an
/// [ExerciseReorderHost], or with one exercise.
abstract final class ReorderActions {
  static Map<CustomSemanticsAction, VoidCallback> of(BuildContext context, Key key) {
    final scope = _ReorderScope.maybeOf(context);
    if (scope == null) return const {};
    final i = scope.keys.indexOf(key);
    final n = scope.keys.length;
    if (i < 0 || n < 2) return const {};
    final words = WidgetsLocalizations.of(context);
    final host = scope.host;
    // A platform lists a node's actions by their ids, given out on first
    // use: taken here in this order, whichever card is read first, so every
    // card reads start, up, down, end.
    for (final label in [
      words.reorderItemToStart,
      words.reorderItemUp,
      words.reorderItemDown,
      words.reorderItemToEnd,
    ]) {
      CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label));
    }
    return {
      if (i > 0) ...{
        CustomSemanticsAction(label: words.reorderItemToStart): () => host.moveBy(key, -i),
        CustomSemanticsAction(label: words.reorderItemUp): () => host.moveBy(key, -1),
      },
      if (i < n - 1) ...{
        CustomSemanticsAction(label: words.reorderItemDown): () => host.moveBy(key, 1),
        CustomSemanticsAction(label: words.reorderItemToEnd): () => host.moveBy(key, n - 1 - i),
      },
    };
  }
}

/// The part of a card a long press lifts it by (Hevy: its header). Taps
/// inside it work as before; a long press there turns the list into lines
/// and drags this card's line. A plain wrapper outside an
/// [ExerciseReorderHost].
class ReorderGrip extends StatefulWidget {
  const ReorderGrip({super.key, required this.entry, required this.child});

  /// The card's [ReorderEntry.key].
  final Key entry;
  final Widget child;

  @override
  State<ReorderGrip> createState() => _ReorderGripState();
}

class _ReorderGripState extends State<ReorderGrip> {
  PointerDownEvent? _down;

  @override
  Widget build(BuildContext context) {
    final scope = _ReorderScope.maybeOf(context);
    if (scope == null || scope.keys.length < 2) return widget.child;
    return Listener(
      onPointerDown: (e) => _down = e,
      child: GestureDetector(
        // A screen reader moves cards with the Move actions instead: the
        // header's own nodes stay as they are.
        excludeFromSemantics: true,
        onLongPressStart: (_) {
          final down = _down;
          if (down != null) scope.host.startDrag(widget.entry, down);
        },
        child: widget.child,
      ),
    );
  }
}

/// A card's drag handle: a drag on it moves the card at once, without the
/// long press; 48 × 48 dp, as every touch target (ux.md §6; it has no
/// tap; the header's long press is the bigger way in). With a keyboard, Tab reaches it and Alt+↑ /
/// Alt+↓ move the card. Its screen-reader label says what it does, with the
/// move actions ([ReorderActions]).
class ReorderHandle extends StatefulWidget {
  const ReorderHandle({super.key, required this.entry, required this.name});

  final Key entry;

  /// The exercise, for "Drag to move Bench Press".
  final String name;

  /// Its width and height.
  static const size = 48.0;

  @override
  State<ReorderHandle> createState() => _ReorderHandleState();
}

class _ReorderHandleState extends State<ReorderHandle> with AutomaticKeepAliveClientMixin {
  late final _drag = ImmediateMultiDragGestureRecognizer(debugOwner: this);
  bool _focused = false;

  /// Focused, its card stays built when a move takes it off screen, so the
  /// next Alt+↑ / Alt+↓ still reaches it.
  @override
  bool get wantKeepAlive => _focused;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = context.palette;
    final scope = _ReorderScope.maybeOf(context);
    final icon = SizedBox(
      width: ReorderHandle.size,
      height: ReorderHandle.size,
      child: Icon(Icons.drag_indicator_rounded,
          color: _focused ? p.accent : (scope == null || scope.keys.length < 2 ? p.textDisabled : p.textTertiary)),
    );
    if (scope == null || scope.keys.length < 2) return ExcludeSemantics(child: icon);
    final host = scope.host;
    return Semantics(
      container: true,
      label: 'Drag to move ${widget.name}',
      customSemanticsActions: ReorderActions.of(context, widget.entry),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => host.moveBy(widget.entry, -1),
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () => host.moveBy(widget.entry, 1),
        },
        child: Focus(
          onFocusChange: (f) {
            setState(() => _focused = f);
            updateKeepAlive();
          },
          child: Listener(
            onPointerDown: (down) {
              _drag
                ..onStart = (_) {
                  host.startDrag(widget.entry, down);
                  // The lines' list takes the pointer from here.
                  return null;
                }
                ..addPointer(down);
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: _focused ? Border.all(color: p.accent, width: 2) : null,
              ),
              child: icon,
            ),
          ),
        ),
      ),
    );
  }
}

/// The exercises one line each, dragged into a new order: the lifted line
/// has a shadow and grows a little; the others make way, animated, with a
/// selection tick at each new place; near the list's edges it scrolls; the
/// drop eases the line into its place. Screen readers get the list's Move
/// actions on every line.
///
/// Inside an [ExerciseReorderHost] it shows only while a card is dragged,
/// and the drag comes from the card ([handoff]). With [interactive] (the
/// workout's Reorder exercises sheet) each line's handle drags it at once
/// and a long press anywhere on it does too, and Alt+↑ / Alt+↓ move the
/// focused line.
class CompactReorderList extends StatefulWidget {
  const CompactReorderList({
    super.key,
    required this.entries,
    required this.onMove,
    this.controller,
    this.padding = EdgeInsets.zero,
    this.shrinkWrap = false,
    this.interactive = false,
    this.onSettled,
  });

  final List<ReorderEntry> entries;

  /// Moves the exercise at [from] to [to] (its index once moved).
  final void Function(int from, int to) onMove;
  final ScrollController? controller;
  final EdgeInsets padding;
  final bool shrinkWrap;
  final bool interactive;

  /// A drag ended and its line is in place: the index it landed at.
  final ValueChanged<int>? onSettled;

  /// The gap under each line.
  static const gap = 6.0;

  /// One line's height with its [gap]: 56 dp at least, more at large
  /// text, so the name keeps to one line.
  static double extentFor(TextScaler scaler) =>
      math.max(56.0, (scaler.scale(15) * 1.4 + 24).ceilToDouble()) + gap;

  @override
  State<CompactReorderList> createState() => CompactReorderListState();
}

class CompactReorderListState extends State<CompactReorderList> {
  final _listKey = GlobalKey<SliverReorderableListState>();
  final _viewKey = GlobalKey();
  ScrollController? _own;
  ScrollController get _scroll => widget.controller ?? (_own ??= ScrollController());

  /// The drag under way: the line it started at, where the finger holds it,
  /// the place it would drop at now, and the place it was dropped at.
  int? _from;
  double _grab = 0;
  double _finger = 0;
  int _slot = 0;
  int _landed = 0;

  double get _extent => CompactReorderList.extentFor(MediaQuery.textScalerOf(context));

  @override
  void dispose() {
    _scroll.removeListener(_check);
    _own?.dispose();
    super.dispose();
  }

  /// Takes over a pointer that went down elsewhere (a card's long press or
  /// handle) and is still down: the drag of line [index] starts at once.
  /// [event] is a down event for that pointer where it is now. False when
  /// that line isn't built.
  bool handoff(int index, PointerDownEvent event) {
    final list = _listKey.currentState;
    if (list == null) return false;
    try {
      list.startItemDragReorder(index: index, event: event, recognizer: _Immediate(this, index));
    } catch (e) {
      debugPrint('Reorder: $e');
      return false;
    }
    // Its own pointer-down closed that pointer's arena long ago; this one
    // has the drag as its only member, so it wins as it closes.
    GestureBinding.instance.gestureArena.close(event.pointer);
    return true;
  }

  void _startOwn(int index, PointerDownEvent event, {required bool delayed}) {
    _listKey.currentState?.startItemDragReorder(
      index: index,
      event: event,
      recognizer: delayed ? _Delayed(this, index) : _Immediate(this, index),
    );
  }

  /// The global y where the first line's top is now.
  double _contentTop() {
    final box = _viewKey.currentContext?.findRenderObject();
    final top = box is RenderBox && box.attached ? box.localToGlobal(Offset.zero).dy : 0.0;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    return top + widget.padding.top - offset;
  }

  Drag _began(int index, Offset at, Drag drag) {
    _from = index;
    _slot = index;
    _landed = index;
    _finger = at.dy;
    _grab = at.dy - (_contentTop() + index * _extent);
    HapticFeedback.mediumImpact();
    _scroll.addListener(_check);
    return _TrackedDrag(drag, this);
  }

  void _moved(Offset at) {
    _finger = at.dy;
    _check();
  }

  /// A tick each time the lifted line reaches a new place, as the others
  /// make way for it (by the same halfway rule).
  void _check() {
    if (_from == null || !mounted) return;
    final n = widget.entries.length;
    final slot = ((_finger - _grab - _contentTop()) / _extent).round().clamp(0, n - 1);
    if (slot == _slot) return;
    _slot = slot;
    HapticFeedback.selectionClick();
  }

  void _released() => HapticFeedback.lightImpact();

  void _reordered(int from, int to) {
    _landed = to;
    widget.onMove(from, to);
  }

  /// The lifted line is gone (dropped and settled, or cancelled): the drag
  /// is over.
  void _proxyGone() {
    if (_from == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_from == null) return;
      _from = null;
      _scroll.removeListener(_check);
      widget.onSettled?.call(_landed);
    });
  }

  Widget _proxy(Widget child, int index, Animation<double> animation) =>
      _LiftedLine(animation: animation, onGone: _proxyGone, entry: widget.entries[index]);

  @override
  Widget build(BuildContext context) {
    final extent = _extent;
    // No drag boundary: the list scrolls by itself only while the lifted
    // line reaches past its edge.
    return CustomScrollView(
        key: _viewKey,
        controller: _scroll,
        shrinkWrap: widget.shrinkWrap,
        slivers: [
          SliverPadding(
            padding: widget.padding,
            sliver: SliverReorderableList(
              key: _listKey,
              itemCount: widget.entries.length,
              itemExtent: extent,
              onReorderItem: _reordered,
              proxyDecorator: _proxy,
              itemBuilder: (context, i) {
                final e = widget.entries[i];
                return _Line(
                  key: e.key,
                  entry: e,
                  onHandle: widget.interactive ? (down) => _startOwn(i, down, delayed: false) : null,
                  onPress: widget.interactive ? (down) => _startOwn(i, down, delayed: true) : null,
                  onMove: widget.interactive ? (by) => _keyMove(i, by) : null,
                );
              },
            ),
          ),
        ],
    );
  }

  void _keyMove(int from, int by) {
    final to = (from + by).clamp(0, widget.entries.length - 1);
    if (to == from) return;
    widget.onMove(from, to);
    HapticFeedback.selectionClick();
  }
}

/// One line: the thumbnail, the name, the detail and the handle, with the
/// gap under it.
class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.entry,
    this.onHandle,
    this.onPress,
    this.onMove,
  });

  final ReorderEntry entry;
  final ValueChanged<PointerDownEvent>? onHandle;
  final ValueChanged<PointerDownEvent>? onPress;
  final ValueChanged<int>? onMove;

  @override
  Widget build(BuildContext context) {
    final press = onPress;
    final move = onMove;
    Widget line = Padding(
      padding: const EdgeInsets.only(bottom: CompactReorderList.gap),
      child: _LineBody(entry: entry, onHandle: onHandle),
    );
    if (press != null) line = Listener(onPointerDown: press, child: line);
    if (move != null) {
      line = CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () => move(1),
        },
        child: Focus(child: line),
      );
    }
    return line;
  }
}

class _LineBody extends StatelessWidget {
  const _LineBody({required this.entry, this.onHandle, this.lifted = false});
  final ReorderEntry entry;
  final ValueChanged<PointerDownEvent>? onHandle;

  /// The line being dragged: drawn on its shadow's surface, so no border.
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final handle = onHandle;
    // At the end, where iOS lists keep theirs.
    Widget handleIcon = SizedBox(
      width: 48,
      child: Icon(Icons.drag_handle_rounded, color: lifted ? p.accent : p.textSecondary),
    );
    if (handle != null) {
      handleIcon = Listener(onPointerDown: handle, behavior: HitTestBehavior.opaque, child: handleIcon);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.cardSurface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: lifted ? p.accent.withValues(alpha: 0.6) : p.glassBorder),
      ),
      child: Row(
        children: [
          const SizedBox(width: AppSpacing.md),
          ExerciseThumb(exercise: entry.exercise, size: 32, excludeFromSemantics: true),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Semantics(
              label: '${entry.exercise.name}, ${entry.detail}',
              excludeSemantics: true,
              child: Text(
                entry.exercise.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          // As wide as it needs, up to a third of the screen: the name has
          // the rest.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width / 3),
            child: ExcludeSemantics(
              child: Text(
                entry.detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(color: p.textSecondary, fontSize: 12.5),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          ExcludeSemantics(child: handleIcon),
        ],
      ),
    );
  }
}

/// The lifted line: up to 8 dp of shadow and 3% larger as it rises, back as
/// it drops. Tells [onGone] when the drag's overlay lets it go.
class _LiftedLine extends StatefulWidget {
  const _LiftedLine({required this.animation, required this.onGone, required this.entry});
  final Animation<double> animation;
  final VoidCallback onGone;
  final ReorderEntry entry;

  @override
  State<_LiftedLine> createState() => _LiftedLineState();
}

class _LiftedLineState extends State<_LiftedLine> {
  @override
  void dispose() {
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: CompactReorderList.gap),
      child: AnimatedBuilder(
        animation: widget.animation,
        builder: (context, child) {
          final t = Curves.easeOut.transform(widget.animation.value);
          return Transform.scale(
            scale: still ? 1 : 1 + 0.03 * t,
            child: Material(
              elevation: 8 * t,
              color: p.cardSurface,
              shadowColor: Colors.black,
              borderRadius: BorderRadius.circular(AppRadii.md),
              child: child,
            ),
          );
        },
        child: _LineBody(entry: widget.entry, lifted: true),
      ),
    );
  }
}

/// What a drag in a [CompactReorderList] passes through, so the list hears
/// each move (its ticks) and the release.
class _TrackedDrag extends Drag {
  _TrackedDrag(this._inner, this._owner);
  final Drag _inner;
  final CompactReorderListState _owner;

  @override
  void update(DragUpdateDetails details) {
    _inner.update(details);
    _owner._moved(details.globalPosition);
  }

  @override
  void end(DragEndDetails details) {
    _inner.end(details);
    _owner._released();
  }

  @override
  void cancel() {
    _inner.cancel();
    _owner._proxyGone();
  }
}

/// The list's own recognizers, wrapped so the drag they start is a
/// [_TrackedDrag]: the list sets [onStart] to its own start, and gets back
/// what that returns, passed through.
mixin _Tracks on MultiDragGestureRecognizer {
  late final CompactReorderListState _owner;
  late final int _index;
  GestureMultiDragStartCallback? _start;

  @override
  GestureMultiDragStartCallback? get onStart => _start == null ? null : _begin;

  @override
  set onStart(GestureMultiDragStartCallback? value) => _start = value;

  Drag? _begin(Offset position) {
    final drag = _start?.call(position);
    if (drag == null || !_owner.mounted) return drag;
    return _owner._began(_index, position, drag);
  }
}

class _Immediate extends ImmediateMultiDragGestureRecognizer with _Tracks {
  _Immediate(CompactReorderListState owner, int index) : super(debugOwner: owner) {
    _owner = owner;
    _index = index;
  }
}

class _Delayed extends DelayedMultiDragGestureRecognizer with _Tracks {
  _Delayed(CompactReorderListState owner, int index) : super(debugOwner: owner) {
    _owner = owner;
    _index = index;
  }
}
