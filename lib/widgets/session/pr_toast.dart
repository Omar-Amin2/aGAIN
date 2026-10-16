import 'package:flutter/material.dart';

import '../../models/exercise.dart';
import '../../services/pr_service.dart';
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
  OverlayEntry? _entry;
  bool _disposed = false;

  /// Toasts [records] (headline records, the one to name first first) of
  /// [exercise] in the overlay above [context], set on [side] of a
  /// single-side set. Nothing for no records. [check] asks about a record
  /// that looks like a slip of the keypad (F267).
  void show(
    BuildContext context, {
    required Exercise exercise,
    required List<PrHit> records,
    required WeightUnit unit,
    Side? side,
    String? check,
  }) {
    if (_disposed || records.isEmpty) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _remove();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => PrToast(
        exercise: exercise,
        records: records,
        unit: unit,
        side: side,
        check: check,
        onDone: () {
          if (identical(_entry, entry)) _remove();
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }

  void _remove() {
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

/// A personal record (H6): a glass pill that slides down under the status
/// bar for [hold], then back up. It takes no layout space, so nothing on
/// the screen moves, and it lets taps through to the header beneath it.
/// Screen readers hear the record from `logSet`'s announcement instead.
class PrToast extends StatefulWidget {
  const PrToast({
    super.key,
    required this.exercise,
    required this.records,
    required this.unit,
    required this.onDone,
    this.side,
    this.check,
  });

  final Exercise exercise;

  /// The side of a single-side set that set it (F259): named after the
  /// exercise, as both sides' lines are in view.
  final Side? side;

  /// Headline records, the one to name first first.
  final List<PrHit> records;

  /// "Typo? Your best was 100 kg. Undo it if so.": a record that looks like
  /// a slip of the keypad is asked about under it (F267).
  final String? check;
  final WeightUnit unit;

  /// Called once it has gone.
  final VoidCallback onDone;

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
            padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 16, 8),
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
                      Text(
                          switch (widget.side) {
                            null => widget.exercise.displayName,
                            final side => '${widget.exercise.displayName} · ${side.label}',
                          },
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
                      if (widget.check case final check?)
                        Text(check,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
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
      top: MediaQuery.paddingOf(context).top + AppSpacing.sm,
      left: AppSpacing.gutter,
      right: AppSpacing.gutter,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Material(
                type: MaterialType.transparency,
                // Reduced motion: it appears and goes, without sliding.
                child: still ? pill : SlideTransition(position: _offset, child: pill),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
