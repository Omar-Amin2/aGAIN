import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/experience_level.dart';
import '../../state/active_session_controller.dart';
import '../../state/log_with_rest.dart';
import '../../state/rest_timer_controller.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../common.dart';
import '../effort_picker.dart';
import '../press_scale.dart';
import '../../theme/app_theme.dart';
import 'set_labels.dart';
import '../../l10n/l10n.dart';

/// The set dock's effort row (P3 item 3; owner, 12 Oct): rates the set
/// about to be logged, like its reps and weight, in the scale chosen in
/// Settings (`settings.effortScale`), labelled "Effort · set 2". Log takes
/// the pick with the set ([ActiveSessionController.ratePending]). After a
/// log it rates that set while the rest the log started counts down, or
/// for the Undo window where no rest runs (rest off, a first side, a
/// superset mid-round), so rating mid-rest still lands on the set just
/// done ([ActiveSessionController.justDone]); once the countdown ends, or
/// the lifter moves to another row, it pre-rates the next set, so rating
/// before Log still rates the set about to be logged. With nothing left to
/// log it rates the set logged last. It keeps one height, so logging never
/// moves the Log button. Hidden with the scale off.
class EffortRow extends StatefulWidget {
  const EffortRow({super.key});

  @override
  State<EffortRow> createState() => _EffortRowState();
}

class _EffortRowState extends State<EffortRow> {
  Timer? _timer;

  /// The sets whose rating was confirmed (workout-ui): the row stays away
  /// for them.
  final _confirmed = <String>{};

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    if (scale == EffortScale.off) return const SizedBox.shrink();
    final c = context.watch<ActiveSessionController>();
    final p = context.palette;
    final focused = c.focusedExercise;
    final row = focused == null ? null : c.currentRowOf(focused);
    // Moves on to the next set when the Undo window closes, unless the
    // rest that log started still counts down.
    _timer?.cancel();
    final until = c.undoExpiresAt;
    if (until != null) {
      _timer = Timer(until.difference(clock.now()) + const Duration(milliseconds: 50), () {
        if (mounted) setState(() {});
      });
    }
    // The rest's countdown, not its overtime: rating once it has run out
    // is rating the set about to be done.
    final done = c.justDone;
    final resting = context.select<RestTimerController, bool>(
      (r) => done != null && r.isRunning && restStartedBy[r] == done.entry.id,
    );
    final justLogged = c.undoable ?? (resting ? done : null);
    final upcoming =
        justLogged == null && focused != null && row != null && !c.workoutComplete && !focused.isLogged(row);
    final last = justLogged ?? c.lastLogged;
    final String caption;
    // The caption with the exercise's name left out, for when it is too
    // long for its one line: the set and its side are never cut.
    String? short;
    final String chipName;
    // Which set the row rates, for Confirm.
    final String id;
    final double? rpe;
    final Effort? effort;
    final bool enabled;
    // A single-side set is rated as one set where the rating reaches both
    // sides (F242): "set 1, both sides".
    String named(SessionExercise e, SetRowKey r, {bool spoken = false}) => c.ratesBothSides(e, r)
        ? tr('{0}, both sides', [spoken ? spokenSetName(e, r.setNumber) : setName(e, r.setNumber)])
        : rowName(e, r, spoken: spoken);
    // What the chips are asks itself (tester feedback, 17 Nov: "RPE needs
    // explaining"): "How hard? RPE · set 2", the ⓘ beside it for the rest.
    final ask = switch (scale) {
      EffortScale.rpe => tr('How hard? RPE'),
      EffortScale.rir => tr('Reps left? RIR'),
      _ => tr('How did it feel?'),
    };
    // A set already done is asked about in the past, naming it in the
    // question (workout-ui): "How hard was set 1? RPE" right above "Log
    // set 2" reads as about set 1, where "RPE · set 1" didn't.
    String asked(String set) => switch (scale) {
      EffortScale.rpe => tr('How hard was {0}? RPE', [set]),
      EffortScale.rir => tr('Reps left after {0}? RIR', [set]),
      _ => tr('How did {0} feel?', [set]),
    };
    if (upcoming) {
      final pick = c.pendingRating(focused, row);
      caption = tr('{0} · {1}', [ask, named(focused, row)]);
      chipName = named(focused, row, spoken: true);
      id = 'next:${identityHashCode(focused)}:${row.setNumber}:${row.side}';
      rpe = pick?.rpe;
      effort = pick?.effort;
      enabled = true;
    } else if (last != null) {
      final logged = (setNumber: last.entry.setNumber, side: last.entry.side);
      final shown = named(last.exercise, logged);
      chipName = named(last.exercise, logged, spoken: true);
      id = last.entry.id;
      // Named by exercise once the focus has moved on to another one.
      caption = identical(last.exercise, focused)
          ? asked(shown)
          : asked(tr('{0}, {1}', [last.exercise.exercise.displayName, shown]));
      if (!identical(last.exercise, focused)) short = asked(shown);
      rpe = last.entry.rpe;
      effort = last.entry.effort;
      enabled = true;
    } else {
      caption = ask;
      chipName = tr('the next set');
      id = '';
      rpe = null;
      effort = null;
      enabled = false;
    }
    // Asked once the set is done, not before (workout-ui): while a set is
    // still to do the dock keeps to its values and Log. A rating picked
    // ahead of time ([ActiveSessionController.pendingRating]) still logs
    // with the set.
    if (!enabled || (upcoming && rpe == null && effort == null) || _confirmed.contains(id)) {
      return const SizedBox.shrink();
    }

    Future<void> rate(double? rpe, Effort? effort) async {
      if (upcoming) {
        c.ratePending(focused, row, rpe: rpe, effort: effort);
        return;
      }
      if (last == null) return;
      final error = await c.rateSet(last.exercise, last.entry.id, rpe: rpe, effort: effort);
      if (error != null && context.mounted) showSnack(context, error);
    }

    void guide() => showEffortGuide(context, scale);

    final meaning = effortMeaning(scale, rpe, effort);
    void confirm() {
      HapticFeedback.lightImpact();
      setState(() => _confirmed.add(id));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // The question above the slider (workout-ui), and once picked what
        // the pick means at its end.
        final question = TextStyle(color: p.textSecondary, fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w700);
        final painter = TextPainter(
          text: TextSpan(text: caption, style: DefaultTextStyle.of(context).style.merge(question)),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: math.max(0, constraints.maxWidth - (meaning == null ? 0 : 110)));
        final tooLong = painter.didExceedMaxLines;
        painter.dispose();
        final picked = rpe != null || effort != null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 2, end: 2, bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      short != null && tooLong ? short : caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: question,
                    ),
                  ),
                  if (meaning != null)
                    Text(
                      meaning,
                      maxLines: 1,
                      style: TextStyle(color: p.accentLarge, fontSize: 13, height: 1.2, fontWeight: FontWeight.w800),
                    ),
                ],
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: EffortPicker(
                    scale: scale,
                    rpe: rpe,
                    effort: effort,
                    setName: chipName,
                    enabled: enabled,
                    onChanged: rate,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                // Confirm once a rating is in: it puts the row away for
                // this set. Before that, the guide.
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(animation), child: child),
                  ),
                  child: picked
                      ? PressScale(
                          key: const ValueKey('confirm'),
                          child: FilledButton(
                            onPressed: confirm,
                            style: FilledButton.styleFrom(
                              backgroundColor: p.accent,
                              foregroundColor: p.onAccent,
                              minimumSize: const Size(48, EffortPicker.height),
                              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
                              textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                            child: Text(tr('Confirm')),
                          ),
                        )
                      : IconButton(
                          key: const ValueKey('info'),
                          tooltip: effortInfoTooltip(scale),
                          constraints: const BoxConstraints(minWidth: 48, minHeight: EffortPicker.height),
                          icon: Icon(Icons.info_outline_rounded, size: 20, color: p.textSecondary),
                          onPressed: guide,
                        ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
