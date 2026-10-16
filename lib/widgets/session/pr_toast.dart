import 'package:flutter/material.dart';

import '../../models/exercise.dart';
import '../../services/pr_service.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../common.dart';
import '../glass.dart';
import '../../l10n/l10n.dart';

/// "New best e1RM · 112.4 kg": how the toast names [hit].
String prRecordText(PrHit hit, WeightUnit unit) => switch (hit.kind) {
      PrKind.e1rm => tr('New best e1RM · {0}', [unit.format(hit.value)]),
      PrKind.weight => tr('Heaviest weight · {0}', [unit.format(hit.value)]),
      PrKind.setVolume => tr('Best set volume · {0}', [unit.format(hit.value)]),
      PrKind.reps => tr('Most reps · {0}', [hit.value.round()]),
      PrKind.distance => tr('Longest distance · {0}', [formatDistance(hit.value, unit)]),
      PrKind.duration => tr('Longest time · {0}', [formatClock(hit.value.round())]),
      PrKind.repMax => tr('{0}-rep max · {1}', [hit.reps, unit.format(hit.value)]),
    };

/// [prRecordText] as a screen reader says it: "best estimated one-rep max,
/// 112.4 kilograms".
String spokenRecord(PrHit hit, WeightUnit unit) {
  final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
  String load() => '${unit.format(hit.value, withUnit: false)} $unitName';
  return switch (hit.kind) {
    PrKind.e1rm => tr('best estimated one-rep max, {0}', [load()]),
    PrKind.weight => tr('heaviest weight, {0}', [load()]),
    PrKind.setVolume => tr('best set volume, {0}', [load()]),
    PrKind.reps => tr('most reps, {0}', [hit.value.round()]),
    PrKind.distance =>
      tr('longest distance, {0} {1}', [formatDistanceValue(hit.value, unit), unit == WeightUnit.lb ? 'miles' : 'kilometers']),
    PrKind.duration => tr('longest time, {0}', [spokenTime(hit.value.round())]),
    PrKind.repMax => tr('{0}-rep max, {1}', [hit.reps, load()]),
  };
}

/// Shows the PR toast (H6) over the workout screen: one at a time, a newer
/// record replacing the one on screen. The screen owns it, so a toast
/// never outlives the workout.
class PrToaster {
  /// [below] is where the toast goes: the global y of the screen's header's
  /// bottom edge, so it never covers the header's buttons (it did, letting
  /// taps through to them unseen, over H6's place for it). Under the status
  /// bar when null.
  PrToaster({this.below});

  final double? Function()? below;

  OverlayEntry? _entry;
  VoidCallback? _unfollow;
  bool _disposed = false;

  /// Toasts [records] (headline records, the one to name first first) of
  /// [exercise] in the overlay above [context]. Nothing for no records.
  /// With [entryId] of [session], it goes as soon as that set is no record
  /// any more: undone, deleted, corrected, or its save failed.
  void show(
    BuildContext context, {
    required Exercise exercise,
    required List<PrHit> records,
    required WeightUnit unit,
    String? entryId,
    ActiveSessionController? session,
  }) {
    if (_disposed || records.isEmpty) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _remove();
    final y = below?.call();
    final box = overlay.context.findRenderObject();
    final top = y == null || box is! RenderBox ? null : box.globalToLocal(Offset(0, y)).dy;
    // A key of its own: a newer toast is a new one, not this one moved.
    final toast = GlobalKey<_PrToastState>();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => PrToast(
        key: toast,
        exercise: exercise,
        records: records,
        unit: unit,
        top: top,
        onDone: () {
          if (identical(_entry, entry)) _remove();
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    if (entryId != null && session != null) {
      void follow() {
        if (session.exercises.any((x) => x.prEntryIds.contains(entryId))) return;
        _unfollow?.call();
        _unfollow = null;
        final shown = toast.currentState;
        if (shown != null) {
          shown.leave();
        } else if (identical(_entry, entry)) {
          _remove();
        }
      }

      session.addListener(follow);
      _unfollow = () => session.removeListener(follow);
    }
  }

  void _remove() {
    _unfollow?.call();
    _unfollow = null;
    final entry = _entry;
    _entry = null;
    entry
      ?..remove()
      ..dispose();
  }

  void dispose() {
    _disposed = true;
    _remove();
  }
}

/// A personal record (H6): a glass pill that slides down under the
/// workout's header ([top]) for [hold], then back up. It takes no layout
/// space, so nothing on the screen moves. A tap or a swipe up sends it
/// away at once, and nothing under it gets the tap. Screen readers hear the
/// record from `logSet`'s announcement instead.
class PrToast extends StatefulWidget {
  const PrToast({
    super.key,
    required this.exercise,
    required this.records,
    required this.unit,
    required this.onDone,
    this.top,
  });

  final Exercise exercise;

  /// Headline records, the one to name first first.
  final List<PrHit> records;
  final WeightUnit unit;

  /// Called once it has gone.
  final VoidCallback onDone;

  /// Where its top is in the overlay; under the status bar when null.
  final double? top;

  static const slide = Duration(milliseconds: 250);
  static const hold = Duration(milliseconds: 2500);

  @override
  State<PrToast> createState() => _PrToastState();
}

class _PrToastState extends State<PrToast> with SingleTickerProviderStateMixin {
  static final _total = PrToast.slide * 2 + PrToast.hold;

  /// In, hold and out as one animation, so no timer outlives the toast.
  late final _controller = AnimationController(vsync: this, duration: _total)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    })
    ..forward();

  static double get _edge => PrToast.slide.inMilliseconds / _total.inMilliseconds;

  /// Slides out now, from wherever it is: in, it turns back; held, it
  /// leaves. With reduced motion it just goes.
  void leave() {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onDone();
      return;
    }
    final v = _controller.value;
    if (v < _edge) {
      _controller.value = 1 - v;
    } else if (v < 1 - _edge) {
      _controller.value = 1 - _edge;
    }
    _controller.forward();
  }

  late final Animation<Offset> _offset = TweenSequence<Offset>([
    TweenSequenceItem(
      tween: Tween(begin: const Offset(0, -1.5), end: Offset.zero).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: _edge,
    ),
    TweenSequenceItem(tween: ConstantTween(Offset.zero), weight: 1 - 2 * _edge),
    TweenSequenceItem(
      tween: Tween(begin: Offset.zero, end: const Offset(0, -1.5)).chain(CurveTween(curve: Curves.easeInCubic)),
      weight: _edge,
    ),
  ]).animate(_controller);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top = widget.records.first;
    final more = widget.records.length - 1;
    final still = MediaQuery.disableAnimationsOf(context);
    final pill = ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.pill),
      child: BackdropFilter(
        filter: glassFilter(),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.cardSurface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(color: p.recordText.withValues(alpha: 0.7)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
            child: Row(
              children: [
                ClipOval(
                    child: ExerciseThumb(
                        exercise: widget.exercise, size: 36, excludeFromSemantics: true)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.exercise.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 14)),
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(text: prRecordText(top, widget.unit)),
                          if (more > 0)
                            TextSpan(
                              text: tr('  +{0} more', [more]),
                              style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600),
                            ),
                        ]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: p.recordText, fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.military_tech_rounded, color: p.recordText, size: 26),
              ],
            ),
          ),
        ),
      ),
    );
    return Positioned(
      top: (widget.top ?? MediaQuery.paddingOf(context).top) + AppSpacing.sm,
      left: AppSpacing.gutter,
      right: AppSpacing.gutter,
      child: ExcludeSemantics(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Material(
              type: MaterialType.transparency,
              // Reduced motion: it appears and goes, without sliding.
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: leave,
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) < 0) leave();
                },
                child: still ? pill : SlideTransition(position: _offset, child: pill),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
