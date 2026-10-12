import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../models/exercise.dart';
import '../services/supersets.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart' show ExerciseThumb;
import 'superset_tag.dart';
import '../l10n/l10n.dart';

/// One exercise as the compact reorder list shows it: a line with its
/// thumbnail, name and [detail] ("3 sets", "1 of 3 sets logged"), and its
/// superset's rail and letter when it is in one, so a group is seen
/// together while a card moves (a member moved away from the others leaves
/// it, `Supersets.move`).
class ReorderEntry {
  const ReorderEntry({required this.key, required this.exercise, required this.detail, this.superset});

  /// The exercise's card's identity, stable while it moves.
  final Key key;
  final Exercise exercise;
  final String detail;
  final SupersetTag? superset;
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

  /// The lines show (a drag is starting, under way or settling), for the
  /// card [_lifted].
  bool _lines = false;
  Key? _lifted;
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
      _lifted = key;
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
  /// or the end: a screen reader's action or a key. Says where it went: the
  /// place it is at once moved, which a superset can make another than the
  /// one asked for (a card isn't put between two members: it goes past
  /// their group, `Supersets.move`).
  void moveBy(Key key, int by) {
    final from = _indexOf(key);
    if (from < 0) return;
    final to = (from + by).clamp(0, widget.entries.length - 1);
    if (to == from) return;
    final name = widget.entries[from].exercise.displayName;
    widget.onMove(from, to);
    HapticFeedback.selectionClick();
    // Once the cards are rebuilt in their new order: its card in view where
    // it went, as after a drag, and where that is said.
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        final landed = _indexOf(key);
        if (landed < 0) return;
        widget.onSettled?.call(landed);
        final view = View.maybeOf(context);
        if (view != null) {
          SemanticsService.sendAnnouncement(
              view, tr('{0} moved to {1} of {2}', [name, landed + 1, widget.entries.length]), Directionality.of(context));
        }
      })
      ..ensureVisualUpdate();
  }

  void _settled(int index) {
    if (!mounted || !_lines) return;
    final scroll = _linesScroll;
    setState(() {
      _lines = false;
      _lifted = null;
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
                    lifted: _lifted,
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
      label: tr('Drag to move {0}', [widget.name]),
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
/// A superset stays together while a line moves (logging.md §15.2, the
/// brief's "members stay contiguous while dragging"): another group's
/// lines make way as one item, so the gap the lifted line opens is before
/// or after the group, never inside it, and it drops where `Supersets.move`
/// keeps it. Being taller than the line, the group makes way once the line
/// has passed it going down, and once it is halfway into it going up
/// ([SliverReorderableList]'s rule; the ticks follow it). Its own group's
/// lines move one by one: a member moved within its group stays in it, and
/// one moved away from the others leaves it.
///
/// Inside an [ExerciseReorderHost] it shows only while a card is dragged
/// ([lifted]), and the drag comes from the card ([handoff]). With
/// [interactive] (the workout's Reorder exercises sheet) each line's handle
/// drags it at once and a long press anywhere on it does too, and Alt+↑ /
/// Alt+↓ move the focused line.
class CompactReorderList extends StatefulWidget {
  const CompactReorderList({
    super.key,
    required this.entries,
    required this.onMove,
    this.controller,
    this.padding = EdgeInsets.zero,
    this.shrinkWrap = false,
    this.interactive = false,
    this.lifted,
    this.onSettled,
  });

  final List<ReorderEntry> entries;

  /// Moves the exercise at [from] to [to] (its index once moved).
  final void Function(int from, int to) onMove;
  final ScrollController? controller;
  final EdgeInsets padding;
  final bool shrinkWrap;
  final bool interactive;

  /// The entry ([ReorderEntry.key]) about to be dragged when the list is
  /// built for it ([ExerciseReorderHost]): the others are laid out for its
  /// drag from the first frame.
  final Key? lifted;

  /// A drag ended and its line is in place: the index it landed at (where
  /// the exercise is once the move is made).
  final ValueChanged<int>? onSettled;

  /// The gap under each line.
  static const gap = 6.0;

  /// One line's height with its [gap]: 56 dp at least, more at large
  /// text, so the name keeps to one line.
  static double extentFor(TextScaler scaler) =>
      math.max(56.0, (scaler.scale(15) * 1.4 + 24).ceilToDouble()) + gap;

  /// The list's items while [lifted] moves, as runs of [entries] (first
  /// and last index): each line on its own, but another superset's
  /// members together, one item. Every line on its own with none lifted.
  static List<({int start, int end})> blocksFor(List<ReorderEntry> entries, Key? lifted) {
    final at = lifted == null ? -1 : entries.indexWhere((e) => e.key == lifted);
    final own = at < 0 ? null : entries[at].superset?.index;
    final out = <({int start, int end})>[];
    var i = 0;
    while (i < entries.length) {
      final g = entries[i].superset?.index;
      var end = i;
      if (at >= 0 && g != null && g != own) {
        while (end + 1 < entries.length && entries[end + 1].superset?.index == g) {
          end++;
        }
      }
      out.add((start: i, end: end));
      i = end + 1;
    }
    return out;
  }

  @override
  State<CompactReorderList> createState() => CompactReorderListState();
}

class CompactReorderListState extends State<CompactReorderList> {
  final _listKey = GlobalKey<SliverReorderableListState>();
  final _viewKey = GlobalKey();
  ScrollController? _own;
  ScrollController get _scroll => widget.controller ?? (_own ??= ScrollController());

  /// The entry being dragged, from the moment its drag is asked for until
  /// it has settled: the list is laid out for it
  /// ([CompactReorderList.blocksFor]).
  late Key? _lifting = widget.lifted;

  /// The runs the list is built of now.
  List<({int start, int end})> _blocks = const [];

  /// The drag under way: the item it started at, where the finger holds
  /// it, the item it would go before now ([SliverReorderableList]'s own
  /// terms, the lifted one still counted), and the exercise it moves (its
  /// entry's key, and its index when the drag began).
  int? _from;
  double _grab = 0;
  double _finger = 0;
  int _insert = 0;
  Key? _dragged;
  int _draggedAt = 0;

  /// Where each pointer down on the list is now (the sheet's lines hand
  /// their drag over from there).
  final Map<int, Offset> _fingers = {};

  /// The sheet's lines ([CompactReorderList.interactive]): a drag on a
  /// handle, and a long press on a line.
  late final _handleDrag = ImmediateMultiDragGestureRecognizer(debugOwner: this);
  late final _pressDrag = DelayedMultiDragGestureRecognizer(debugOwner: this);

  double get _extent => CompactReorderList.extentFor(MediaQuery.textScalerOf(context));

  @override
  void dispose() {
    _scroll.removeListener(_check);
    _own?.dispose();
    _handleDrag.dispose();
    _pressDrag.dispose();
    super.dispose();
  }

  /// Takes over a pointer that went down elsewhere (a card's long press or
  /// handle, or a line of the sheet) and is still down: the drag of the
  /// exercise at [index] starts at once. [event] is a down event for that
  /// pointer where it is now. False when its line isn't built.
  bool handoff(int index, PointerDownEvent event) {
    final list = _listKey.currentState;
    final item = _blocks.indexWhere((b) => b.start == index && b.end == index);
    if (list == null || item < 0) return false;
    try {
      list.startItemDragReorder(index: item, event: event, recognizer: _Immediate(this, item));
    } catch (e) {
      debugPrint('Reorder: $e');
      return false;
    }
    // Its own pointer-down closed that pointer's arena long ago; this one
    // has the drag as its only member, so it wins as it closes.
    GestureBinding.instance.gestureArena.close(event.pointer);
    return true;
  }

  /// A line of the sheet is pressed long, or dragged by its handle: the
  /// list is laid out for its drag, which takes the pointer over from the
  /// next frame ([handoff]), as a card's does.
  void _lift(Key key, PointerDownEvent down) {
    if (_from != null || _lifting != null) return;
    setState(() => _lifting = key);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = widget.entries.indexWhere((e) => e.key == key);
      final now = _fingers[down.pointer];
      final handed = index >= 0 &&
          now != null &&
          handoff(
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
      if (!handed && _from == null) setState(() => _lifting = null);
    });
  }

  void _startOwn(Key key, PointerDownEvent down, {required bool delayed}) {
    final recognizer = delayed ? _pressDrag : _handleDrag;
    recognizer
      ..onStart = (_) {
        _lift(key, down);
        // The list's own drag takes the pointer from here.
        return null;
      }
      ..addPointer(down);
  }

  /// The global y where the first line's top is now.
  double _contentTop() {
    final box = _viewKey.currentContext?.findRenderObject();
    final top = box is RenderBox && box.attached ? box.localToGlobal(Offset.zero).dy : 0.0;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    return top + widget.padding.top - offset;
  }

  int _size(({int start, int end}) b) => b.end - b.start + 1;

  Drag _began(int item, Offset at, Drag drag) {
    _from = item;
    _insert = item;
    _draggedAt = _blocks[item].start;
    _dragged = widget.entries[_draggedAt].key;
    _finger = at.dy;
    _grab = at.dy - (_contentTop() + _blocks[item].start * _extent);
    HapticFeedback.mediumImpact();
    _scroll.addListener(_check);
    return _TrackedDrag(drag, this);
  }

  void _followed(Offset at) {
    _finger = at.dy;
    _check();
  }

  /// A tick each time the lifted line reaches a new place, as the others
  /// make way for it: the list's own rule, worked out the way
  /// [SliverReorderableList] does (a superset, one item as tall as its
  /// lines, makes way once the line has passed it), so the tick comes with
  /// the gap.
  void _check() {
    final from = _from;
    if (from == null || !mounted) return;
    int place(int insert) => insert > from ? insert - 1 : insert;
    final insert = _insertAt(_finger - _grab - _contentTop(), from);
    final moved = place(insert) != place(_insert);
    _insert = insert;
    if (moved) HapticFeedback.selectionClick();
  }

  /// The item the lifted line (item [from], its top at [proxyStart] from
  /// the first line's) goes before, as [SliverReorderableList] finds it:
  /// each item where it sits now (those between the line's place and the
  /// gap shifted by the line's height), the gap before the first item whose
  /// first half the line's top is in, or after the one whose second half
  /// its bottom is in.
  int _insertAt(double proxyStart, int from) {
    final extent = _extent;
    final proxyEnd = proxyStart + extent;
    final gap = _insert;
    var insert = gap;
    var top = 0.0;
    for (var b = 0; b < _blocks.length; b++) {
      final height = _size(_blocks[b]) * extent;
      var start = top;
      top += height;
      if (gap < from && b < from && b >= gap) {
        start += extent;
      } else if (gap > from && b > from && b < gap) {
        start -= extent;
      }
      final end = start + height;
      final middle = start + height / 2;
      if (b == from) {
        if (middle <= proxyEnd && proxyEnd <= end) insert = from;
      } else if (start <= proxyStart && proxyStart <= middle) {
        return b;
      } else if (middle <= proxyEnd && proxyEnd <= end) {
        return b + 1;
      } else if (end < proxyStart && insert < b + 1) {
        insert = b + 1;
      } else if (proxyEnd < start && insert > b) {
        insert = b;
      }
    }
    return insert;
  }

  void _released() => HapticFeedback.lightImpact();

  /// The drop: item [from] at item place [to] (once moved), as the
  /// exercises' indexes.
  void _reordered(int from, int to) {
    final rest = [..._blocks]..removeAt(from);
    final at = rest.take(to).fold(0, (n, b) => n + _size(b));
    widget.onMove(_blocks[from].start, at);
  }

  /// The lifted line is gone (dropped and settled, or cancelled): the drag
  /// is over. Once the move is made, where its exercise is.
  void _proxyGone() {
    if (_from == null) return;
    final (lifted, began) = (_dragged, _draggedAt);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_from == null) return;
      _from = null;
      _scroll.removeListener(_check);
      final landed = widget.entries.indexWhere((e) => e.key == lifted);
      if (mounted) setState(() => _lifting = null);
      widget.onSettled?.call(landed < 0 ? began : landed);
    });
  }

  Widget _proxy(Widget child, int item, Animation<double> animation) => _LiftedLine(
      animation: animation,
      onGone: _proxyGone,
      entry: widget.entries.where((e) => e.key == _dragged).firstOrNull ?? widget.entries[_blocks[item].start]);

  @override
  Widget build(BuildContext context) {
    final extent = _extent;
    final entries = widget.entries;
    final blocks = _blocks = CompactReorderList.blocksFor(entries, _lifting);
    Widget line(int i, {bool alone = true}) {
      final e = entries[i];
      final own = alone && widget.interactive;
      return _Line(
        key: e.key,
        entry: e,
        onHandle: own ? (down) => _startOwn(e.key, down, delayed: false) : null,
        onPress: own ? (down) => _startOwn(e.key, down, delayed: true) : null,
        onMove: own ? (by) => _keyMove(i, by) : null,
      );
    }

    // No drag boundary: the list scrolls by itself only while the lifted
    // line reaches past its edge.
    return Listener(
      onPointerDown: (e) => _fingers[e.pointer] = e.position,
      onPointerMove: (e) => _fingers[e.pointer] = e.position,
      onPointerUp: (e) => _fingers.remove(e.pointer),
      onPointerCancel: (e) => _fingers.remove(e.pointer),
      child: CustomScrollView(
        key: _viewKey,
        controller: _scroll,
        shrinkWrap: widget.shrinkWrap,
        slivers: [
          SliverPadding(
            padding: widget.padding,
            sliver: SliverReorderableList(
              key: _listKey,
              itemCount: blocks.length,
              itemExtentBuilder: (i, _) => i < blocks.length ? _size(blocks[i]) * extent : null,
              onReorderItem: _reordered,
              proxyDecorator: _proxy,
              itemBuilder: (context, b) {
                final block = blocks[b];
                if (block.start == block.end) return line(block.start);
                // Another superset, while a line moves: its lines as one.
                return Column(
                  key: ValueKey(('superset', entries[block.start].key)),
                  children: [
                    for (var i = block.start; i <= block.end; i++)
                      SizedBox(height: extent, child: line(i, alone: false)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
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
    final superset = entry.superset;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.cardSurface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: lifted ? p.accent.withValues(alpha: 0.6) : p.glassBorder),
      ),
      child: SupersetRail(
        tag: superset,
        inset: 8,
        child: Row(
          children: [
            const SizedBox(width: AppSpacing.md),
            ExerciseThumb(exercise: entry.exercise, size: 32, excludeFromSemantics: true),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Semantics(
                label: [entry.exercise.displayName, ?superset?.spoken, entry.detail].join(listComma),
                excludeSemantics: true,
                child: Text(
                  entry.exercise.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (superset != null) ...[
              ExcludeSemantics(child: SupersetPill(tag: superset, short: true)),
              const SizedBox(width: AppSpacing.sm),
            ],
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
    _owner._followed(details.globalPosition);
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
