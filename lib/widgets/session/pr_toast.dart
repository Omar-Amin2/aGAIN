import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../models/exercise.dart';
import '../../models/set_entry.dart';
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

/// "New best e1RM", "Heaviest weight": what [hit] is a record of, without
/// its value (the toast's line above the number, F265).
String prKindText(PrHit hit) => switch (hit.kind) {
      PrKind.e1rm => tr('New best e1RM'),
      PrKind.weight => tr('Heaviest weight'),
      PrKind.setVolume => tr('Best set volume'),
      PrKind.reps => tr('Most reps'),
      PrKind.distance => tr('Longest distance'),
      PrKind.duration => tr('Longest time'),
      PrKind.repMax => tr('{0}-rep max', [hit.reps]),
    };

/// [hit]'s new best in [unit], "122.5 kg", "12", "5.2 km", "1:30"; with
/// [previous], the best it beat.
String prValueText(PrHit hit, WeightUnit unit, {bool previous = false}) {
  final v = previous ? hit.previous : hit.value;
  return switch (hit.kind) {
    PrKind.reps => '${v.round()}',
    PrKind.distance => formatDistance(v, unit),
    PrKind.duration => formatClock(v.round()),
    _ => unit.format(v),
  };
}

/// What a "+" set did ([PlusSetResult], F252), as the toast and the summary
/// say it. Short of its reps: "Short of 5+: keep this training max next
/// cycle". Else "10 reps on the 5+ set", with last time at the same weight
/// ", 1 rep more than last time", and at another weight both sets, "10 ×
/// 87.5 kg · last time 9 × 85 kg": a rep more at another weight says
/// nothing.
String plusSetText(PlusSetResult r, WeightUnit unit) {
  final plus = ltrIsolate('${r.planned}+');
  final reps = r.done.actualReps;
  if (r.short) {
    return r.trainingMax
        ? tr('Short of {0}: keep this training max next cycle', [plus])
        : tr('{0}, short of {1}', [plural(reps, 'rep'), plus]);
  }
  final onSet = tr('{0} on the {1} set', [plural(reps, 'rep'), plus]);
  final last = r.last;
  if (last == null) return onSet;
  if (r.sameWeight) {
    final more = reps - last.actualReps;
    if (more > 0) return tr('{0}, {1} more than last time', [onSet, plural(more, 'rep')]);
    if (more < 0) return tr('{0}, {1} fewer than last time', [onSet, plural(-more, 'rep')]);
    return tr('{0}, as last time', [onSet]);
  }
  return tr('{0} × {1} · last time {2} × {3}',
      [reps, unit.format(r.done.actualWeight), last.actualReps, unit.format(last.actualWeight)]);
}

/// [plusSetText] as a screen reader says it: the weights in words.
String spokenPlusSet(PlusSetResult r, WeightUnit unit) {
  final last = r.last;
  if (r.short || last == null || r.sameWeight) return withoutBidiMarks(plusSetText(r, unit));
  String load(SetEntry s) => tr('{0} for {1}',
      [spokenWeight(unit.format(s.actualWeight, withUnit: false), unit), plural(s.actualReps, 'rep')]);
  return tr('{0}, last time {1}', [load(r.done), load(last)]);
}

/// [prRecordText] as a screen reader says it: "best estimated one-rep max,
/// 112.4 kilograms".
String spokenRecord(PrHit hit, WeightUnit unit) {
  String load() => spokenWeight(unit.format(hit.value, withUnit: false), unit);
  return switch (hit.kind) {
    PrKind.e1rm => tr('best estimated one-rep max, {0}', [load()]),
    PrKind.weight => tr('heaviest weight, {0}', [load()]),
    PrKind.setVolume => tr('best set volume, {0}', [load()]),
    PrKind.reps => tr('most reps, {0}', [hit.value.round()]),
    PrKind.distance =>
      tr('longest distance, {0} {1}', [formatDistanceValue(hit.value, unit), spokenDistanceUnit(unit)]),
    PrKind.duration => tr('longest time, {0}', [spokenTime(hit.value.round())]),
    PrKind.repMax => tr('{0}-rep max, {1}', [hit.reps, load()]),
  };
}

/// Shows the PR toast (H6) over the workout screen, one at a time. A record
/// of another exercise logged while one shows (a superset round) waits its
/// turn, at most [maxWaiting] of them, and the one on screen holds for
/// [PrToast.shortHold] instead (owner, F268, in place of H6's "a newer
/// record replaces it"): each keeps its picture, name and number. The same
/// exercise's (the other side of a set) is one pill with both. A toast
/// follows its set: once that is no record any more it goes from the
/// screen, or from the wait. The screen owns it, so a toast never outlives
/// the workout.
class PrToaster {
  /// [below] is where the toast goes: the global y of the screen's header's
  /// bottom edge, so it never covers the header's buttons (it did, letting
  /// taps through to them unseen, over H6's place for it). Under the status
  /// bar when null.
  PrToaster({this.below});

  final double? Function()? below;

  OverlayEntry? _entry;
  GlobalKey<_PrToastState>? _key;
  _Toast? _showing;
  ValueNotifier<bool>? _hurry;
  VoidCallback? _unfollow;
  final _waiting = <_Toast>[];
  bool _disposed = false;

  /// The most toasts that wait for the one on screen.
  static const maxWaiting = 2;

  /// Toasts [records] (headline records, the one to name first first) of
  /// [exercise] in the overlay above [context]; [side] is the set's. With
  /// [entryId] of [session], it goes as soon as that set is no record any
  /// more: undone, deleted, corrected, or its save failed, on screen or
  /// while it waits; [note] alone, as soon as that set is gone. [note] is
  /// what a "+" set did ([plusSetText], F252): under the record, or with no
  /// records a lighter pill of its own. [check] asks about a record that
  /// looks like a slip of the keypad (F267), in words worked out when the
  /// toast shows: one that waits its turn can show after a newer set has
  /// taken the dock's Undo. With no records (an exercise's first workout,
  /// F266) it is the lighter pill's. Nothing for none of them.
  void show(
    BuildContext context, {
    required Exercise exercise,
    required List<PrHit> records,
    required WeightUnit unit,
    Side? side,
    String? entryId,
    ActiveSessionController? session,
    String? note,
    String Function()? check,
  }) {
    if (_disposed || (records.isEmpty && note == null && check == null)) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final followed = entryId != null && session != null;
    final toast = _Toast(exercise, records, unit, side,
        entryIds: followed ? {entryId} : null,
        session: followed ? session : null,
        note: note,
        check: check);
    final showing = _showing;
    if (showing == null) return _insert(overlay, toast);
    if (showing.exercise.id == exercise.id) {
      // Already in view: it stays, with both sets' records.
      _remove();
      return _insert(overlay, showing.merge(toast), entering: false);
    }
    final i = _waiting.indexWhere((w) => w.exercise.id == exercise.id);
    if (i >= 0) {
      _waiting[i] = _waiting[i].merge(toast);
    } else {
      if (_waiting.length >= maxWaiting) _waiting.removeAt(0);
      _waiting.add(toast);
    }
    _hurry?.value = true;
  }

  void _insert(OverlayState overlay, _Toast toast, {bool entering = true}) {
    final hurry = _hurry = ValueNotifier(_waiting.isNotEmpty);
    final y = below?.call();
    final box = overlay.context.findRenderObject();
    final top = y == null || box is! RenderBox ? null : box.globalToLocal(Offset(0, y)).dy;
    // A key of its own: a newer toast is a new one, not this one moved.
    final key = _key = GlobalKey<_PrToastState>();
    final check = toast.check?.call();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => PrToast(
        key: key,
        exercise: toast.exercise,
        records: toast.records,
        unit: toast.unit,
        // Named by its side, unless it has both sides' records.
        side: toast.bothSides ? null : toast.side,
        bothSides: toast.bothSides,
        note: toast.note,
        check: check,
        entering: entering,
        hurry: hurry,
        top: top,
        onDone: () {
          if (identical(_entry, entry)) _next(overlay);
        },
      ),
    );
    _entry = entry;
    _showing = toast;
    overlay.insert(entry);
    _follow(overlay, toast.session);
  }

  /// While a toast shows, each change to [session] drops the waiting ones
  /// that are no record any more and sends the one on screen away if it is
  /// not.
  void _follow(OverlayState overlay, ActiveSessionController? session) {
    if (session == null) return;
    void check() {
      _waiting.removeWhere((w) => !w.stillRecord);
      final showing = _showing;
      if (showing == null || showing.stillRecord) return;
      _unfollow?.call();
      _unfollow = null;
      final shown = _key?.currentState;
      if (shown != null) {
        shown.leave();
      } else {
        _next(overlay);
      }
    }

    session.addListener(check);
    _unfollow = () => session.removeListener(check);
  }

  /// The one on screen has gone: the next that is still a record.
  void _next(OverlayState overlay) {
    _remove();
    while (_waiting.isNotEmpty && !_disposed && overlay.mounted) {
      final toast = _waiting.removeAt(0);
      if (toast.stillRecord) return _insert(overlay, toast);
    }
  }

  void _remove() {
    _unfollow?.call();
    _unfollow = null;
    final entry = _entry;
    _entry = null;
    _key = null;
    _showing = null;
    _hurry = null;
    entry
      ?..remove()
      ..dispose();
  }

  void dispose() {
    _disposed = true;
    _waiting.clear();
    _remove();
  }
}

/// One exercise's records waiting for, or on, the toast.
class _Toast {
  const _Toast(this.exercise, this.records, this.unit, this.side,
      {this.entryIds, this.session, this.bothSides = false, this.note, this.check});

  final Exercise exercise;
  final List<PrHit> records;
  final WeightUnit unit;
  final Side? side;

  /// The sets it celebrates, in [session]; null when it follows none.
  final Set<String>? entryIds;
  final ActiveSessionController? session;
  final bool bothSides;
  final String? note;

  /// A record that looks like a slip of the keypad, asked about (F267):
  /// its words as of when it shows.
  final String Function()? check;

  /// Whether one of its sets is still a record (always, following none);
  /// a "+" set's [note] or a first workout's [check] alone, whether its set
  /// is still logged.
  bool get stillRecord {
    final ids = entryIds;
    final s = session;
    if (ids == null || s == null) return true;
    if (records.isEmpty) return s.exercises.any((x) => x.sets.any((e) => ids.contains(e.id)));
    return s.exercises.any((x) => x.prEntryIds.any(ids.contains));
  }

  /// This and [other] (the same exercise's) as one: each kind at its best,
  /// in this one's order, and "Left and right" for the two sides of a set.
  /// It is a record while either's set is.
  _Toast merge(_Toast other) {
    final best = {for (final h in records) h.kind: h};
    for (final h in other.records) {
      final had = best[h.kind];
      if (had == null || h.value > had.value) best[h.kind] = h;
    }
    final sides = side != null && other.side != null && side != other.side;
    final a = entryIds, b = other.entryIds;
    return _Toast(exercise, [...best.values], unit, other.side,
        entryIds: a == null || b == null ? null : {...a, ...b},
        session: session ?? other.session,
        bothSides: bothSides || sides,
        note: other.note ?? note,
        check: other.check ?? check);
  }
}

/// A personal record (H6), or what a "+" set did ([note], F252): a glass
/// pill that slides down under the workout's header ([top]) for [hold],
/// then back up. It takes no layout space, so nothing on the screen moves.
/// A tap or a swipe up sends it away at once, and nothing under it gets the
/// tap. Screen readers hear the record from `logSet`'s announcement instead.
class PrToast extends StatefulWidget {
  const PrToast({
    super.key,
    required this.exercise,
    required this.records,
    required this.unit,
    required this.onDone,
    this.side,
    this.bothSides = false,
    this.entering = true,
    this.hurry,
    this.top,
    this.note,
    this.check,
  });

  final Exercise exercise;

  /// The side of a single-side set that set it (F259): named after the
  /// exercise, as both sides' lines are in view.
  final Side? side;

  /// Headline records, the one to name first first; none for a [note]
  /// alone.
  final List<PrHit> records;

  /// What a "+" set did (F252): under the record, or alone in a lighter
  /// pill, with no medal.
  final String? note;

  /// "Typo? Your best was 100 kg. Undo it if so.": a record that looks like
  /// a slip of the keypad is asked about under it (F267).
  final String? check;
  final WeightUnit unit;

  /// The records of both sides of a single-side set: "Left and right".
  final bool bothSides;

  /// Slides in; false when it takes the place of one already in view.
  final bool entering;

  /// True once another toast waits: it holds for [shortHold] at most.
  final ValueListenable<bool>? hurry;

  /// Called once it has gone.
  final VoidCallback onDone;

  /// Where its top is in the overlay; under the status bar when null.
  final double? top;

  static const slide = Duration(milliseconds: 250);
  static const hold = Duration(milliseconds: 2500);

  /// The hold while another toast waits (F268).
  static const shortHold = Duration(milliseconds: 1500);

  /// Above this text scale the picture goes: the record's words and number
  /// get its width (F265), as the paused banner trims above 150%.
  static const pictureUpTo = 1.5;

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
    ..addListener(_hurryUp)
    ..forward(from: widget.entering ? 0 : _edge);

  static double get _edge => PrToast.slide.inMilliseconds / _total.inMilliseconds;

  bool _hurried = false;

  @override
  void initState() {
    super.initState();
    widget.hurry?.addListener(_hurryUp);
  }

  /// Another toast waits: the hold ends [PrToast.shortHold] in. Moving
  /// through the hold changes nothing on screen, so it just skips ahead;
  /// while still sliding in, it waits for the hold.
  void _hurryUp() {
    if (_hurried || !(widget.hurry?.value ?? false)) return;
    final v = _controller.value;
    final holdEnd = 1 - _edge;
    if (v < _edge) return;
    _hurried = true;
    if (v >= holdEnd) return;
    final skip = (PrToast.hold - PrToast.shortHold).inMilliseconds / _total.inMilliseconds;
    _controller.forward(from: math.min(v + skip, holdEnd));
  }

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
    widget.hurry?.removeListener(_hurryUp);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top = widget.records.firstOrNull;
    final more = widget.records.length - 1;
    final note = widget.note;
    final still = MediaQuery.disableAnimationsOf(context);
    final picture = MediaQuery.textScalerOf(context).scale(1) <= PrToast.pictureUpTo;
    final recordStyle = TextStyle(color: p.recordText, fontWeight: FontWeight.w700, fontSize: 13.5);
    final quietStyle = TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600, fontSize: 13.5);
    final pill = ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.pill),
      child: BackdropFilter(
        filter: glassFilter(),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.cardSurface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(color: top == null ? p.glassBorder : p.recordText.withValues(alpha: 0.7)),
          ),
          child: Padding(
            // Its picture at the start, in either direction.
            padding: EdgeInsetsDirectional.fromSTEB(picture ? 8 : 16, 8, 16, 8),
            child: Row(
              children: [
                if (picture) ...[
                  ClipOval(
                      child: ExerciseThumb(
                          exercise: widget.exercise, size: 36, excludeFromSemantics: true)),
                  const SizedBox(width: 10),
                ],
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
                      // What the record is, then its number, never cut
                      // (F265): "+2 more" wraps under the number rather
                      // than into it, and in RTL "+2" is no "kg +2".
                      if (top != null) ...[
                        Text(
                          widget.bothSides ? tr('{0}, left and right', [prKindText(top)]) : prKindText(top),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: recordStyle,
                        ),
                        Wrap(
                          spacing: AppSpacing.sm,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(prValueText(top, widget.unit),
                                style: recordStyle.copyWith(fontWeight: FontWeight.w800, fontSize: 15)),
                            if (more > 0)
                              Text(tr('+{0} more', [more]), style: quietStyle),
                          ],
                        ),
                      ],
                      if (note != null)
                        Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: quietStyle),
                      if (widget.check case final check?)
                        Text(check,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                    ],
                  ),
                ),
                if (top != null) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.military_tech_rounded, color: p.recordText, size: 26),
                ],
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
