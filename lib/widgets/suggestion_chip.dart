/// Progression on the workout's card (roadmap §4.7 "UI", §4.8): the
/// suggestion chip, calibration's line, a first workout's hint, and the
/// "Why?" sheet. Every word about a suggestion is here: the service's
/// reasons are typed (`ProgressionReason`) and worded only in widgets, so
/// the summary's "Next time" list words them with the same functions.
///
/// The chip sits in the card header's second line, where the target was
/// (`exercise_card.dart`): a line of its own would cost a set row on every
/// card (hevy-reference §7.6). So its words come in [ChipForm]s, from the
/// whole sentence with its icon to a word or two, and the card measures
/// which fits ([SuggestionChip.widthOf]). On a 360 dp phone that is mostly
/// [SuggestionCopy.stacked]: the sentence on two short lines, inside the
/// line's 48 dp, so the guidance (the start weight, "a weight or pin", the
/// reps and "about 2 left") stays on the card. A suggestion to try ("Try 95
/// kg × 7") is never split: its numbers stay on one line
/// ([SuggestionCopy.compact]), else it is shortened.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/routine_exercise.dart';
import '../services/progression_service.dart';
import '../state/active_session_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';

/// What the chip's button does.
enum SuggestionAction {
  /// The drafts follow the suggestion (I/A, or a Beginner after Undo).
  use,

  /// The drafts go back to last time's numbers.
  undo,
}

/// How much of the chip's words a line has room for, the most first
/// ([SuggestionChip.widthOf]).
enum ChipForm {
  /// The icon and [SuggestionCopy.text].
  full,

  /// [SuggestionCopy.text] without the icon.
  plain,

  /// [SuggestionCopy.compact]: the plan alone, on one line.
  compact,

  /// [SuggestionCopy.stacked]: two short lines, in the line's 48 dp.
  stacked,

  /// [SuggestionCopy.short].
  short,
}

/// The chip's words for one exercise's plan ([SuggestionCopy.of]).
class SuggestionCopy {
  const SuggestionCopy({
    required this.text,
    required this.short,
    this.compact,
    this.stacked,
    required this.spoken,
    required this.icon,
    this.action,
    this.actionSpoken,
  });

  /// "↑ 2.5 kg · Why?", "Try 62.5 kg × 8 (+2.5)", "Finding your weight.
  /// Start with 8 kg."
  final String text;

  /// [text] for a narrow line: "↑ 2.5 kg", "Try 62.5 kg", "Start with 8
  /// kg".
  final String short;

  /// A suggestion to try without what moved, on one line: "Try 62.5 kg ×
  /// 8" for "Try 62.5 kg × 8 (+2.5)". Its weight and reps are never split
  /// over two lines, so it has no [stacked] form. Null for other words.
  final String? compact;

  /// [text] on two short lines ("Finding your weight\nStart with 8 kg",
  /// "↑ 2.5 kg\nWhy?"), for a phone's line: everything [text] says that
  /// matters, where [short] has to leave some out. Null when [text] has no
  /// such form (a suggestion to try: [compact]).
  final String? stacked;

  /// What a screen reader says for the words ("Today 62.5 kg × 8, 2.5 kg
  /// more than last time. …"); a tap opens "Why?".
  final String spoken;
  final IconData icon;

  /// Use or Undo, when it would change a row still to do.
  final SuggestionAction? action;

  /// What a screen reader says for the button: "Use 62.5 kg × 8".
  final String? actionSpoken;

  /// The button's label.
  String? get actionLabel => switch (action) {
        SuggestionAction.use => 'Use',
        SuggestionAction.undo => 'Undo',
        null => null,
      };

  /// The words for [state], [exercise]'s plan, in [unit].
  static SuggestionCopy of(SuggestionState state, {required Exercise exercise, required WeightUnit unit}) {
    final s = state.suggestion;
    final plan = state.plan;
    if (s.action == ProgressionAction.start) {
      final calibration = plan.calibration;
      final reason = s.reason;
      if (calibration != null && reason is CalibratingReason) {
        return _calibration(state, reason, exercise: exercise, unit: unit);
      }
      final top = reason is FirstTimeReason ? reason.reps : s.reps.first;
      final weighted = reason is FirstTimeReason ? reason.weighted : true;
      final sentence = progressionReasonText(reason, unit);
      return SuggestionCopy(
        text: sentence,
        short: weighted ? 'Pick a weight' : 'Aim for $top reps',
        stacked: weighted ? 'Pick a weight for\n$top reps, about 2 left.' : 'Aim for $top reps\nwith about 2 left.',
        spoken: sentence,
        icon: Icons.lightbulb_outline_rounded,
      );
    }

    final change = _changeText(s, unit);
    final tryText = _tryText(s, unit);
    final same = !s.raisesWeight && s.deltaKg >= -_eps && !_addsWork(s);
    final icon = suggestionIcon(s);
    final why = progressionReasonText(s.reason, unit, assisted: s.assisted);
    if (!plan.applied && !same) {
      // Not taken (I/A until Use, a Beginner after Undo): what it would be.
      return SuggestionCopy(
        text: tryText.full,
        short: tryText.short,
        compact: 'Try ${tryText.plan}',
        spoken: 'Suggested: ${tryText.plan}, ${_spokenChange(s, unit)}. $why',
        icon: icon,
        action: state.canToggle ? SuggestionAction.use : null,
        actionSpoken: 'Use ${tryText.plan} for ${exercise.name}',
      );
    }
    return SuggestionCopy(
      text: '$change · Why?',
      short: _shortChange(s, unit),
      stacked: '$change\nWhy?',
      spoken: 'Today ${tryText.plan}${same ? '' : ', ${_spokenChange(s, unit)}'}. $why',
      icon: icon,
      action: plan.applied && state.canToggle ? SuggestionAction.undo : null,
      actionSpoken: 'Undo: ${exercise.name} back to last time',
    );
  }

  static SuggestionCopy _calibration(
    SuggestionState state,
    CalibratingReason reason, {
    required Exercise exercise,
    required WeightUnit unit,
  }) {
    const icon = Icons.tune_rounded;
    final calibration = state.plan.calibration!;
    final last = state.lastWorkKg;
    if (calibration.stopped) {
      return const SuggestionCopy(
        text: 'Your numbers from here',
        short: 'Your numbers',
        stacked: 'Your numbers\nfrom here',
        spoken: 'Finding your weight: you set it yourself, so your numbers lead.',
        icon: icon,
      );
    }
    if (state.workDone && last != null) {
      final w = unit.format(last);
      return SuggestionCopy(
        text: 'Next time starts at $w',
        short: 'Next time: $w',
        stacked: 'Next time starts\nat $w',
        spoken: 'Your weight is found: next time starts at $w.',
        icon: icon,
      );
    }
    final next = calibration.weightKg;
    if (next != null) {
      final w = unit.format(next);
      return SuggestionCopy(
        text: 'Finding your weight. Next set: $w.',
        short: 'Next set: $w',
        stacked: 'Finding your weight\nNext set: $w',
        spoken: 'Finding your weight. Next set: $w.',
        icon: icon,
      );
    }
    // The start weight and, on a stack or cable, the pin are what it asks
    // for: no form leaves them out.
    final machine = _onMachine(exercise);
    final text = progressionReasonText(reason, unit, machine: machine);
    final start = unit.format(reason.startKg);
    return SuggestionCopy(
      text: text,
      short: machine ? 'Pick a pin for ${reason.reps}' : 'Start with $start',
      stacked: machine
          ? 'Pick a weight or pin\nyou can do ${reason.reps} times.'
          : 'Finding your weight\nStart with $start',
      spoken: text,
      icon: icon,
    );
  }
}

/// Weights in kilograms below 1 g apart are the same weight.
const _eps = 1e-6;

/// "Pick a weight or pin": stacks and cables are set by a pin.
bool _onMachine(Exercise e) => e.equipmentType == 'Machine' || e.equipmentType == 'Cable';

/// Whether [s] adds reps or a set rather than weight.
bool _addsWork(ProgressionSuggestion s) =>
    s.action == ProgressionAction.addReps || s.action == ProgressionAction.addSet;

/// "8", or "10, 9, 9" when the sets differ.
String repsText(List<int> reps) =>
    reps.toSet().length <= 1 ? '${reps.firstOrNull ?? 0}' : reps.join(', ');

/// "3 × 8" when every set has the same reps, else "10, 9, 9".
String setsText(List<int> reps) =>
    reps.toSet().length <= 1 ? '${reps.length} × ${reps.firstOrNull ?? 0}' : reps.join(', ');

/// Whether [s] puts weight on the bar (or stack): not reps mode.
bool _weighted(ProgressionSuggestion s) => s.stepKg != null || s.weightKg > _eps;

/// Whether [s] makes the work easier by weight: less of it, or for
/// assisted work more help.
bool _eases(ProgressionSuggestion s) => s.assisted ? s.deltaKg > _eps : s.deltaKg < -_eps;

/// " help" after an assisted exercise's weight change: its weight is the
/// assistance (schema v6's tracking), so "↓ 5 kg help" is progress.
String _help(ProgressionSuggestion s) => s.assisted ? ' help' : '';

/// "↑ 2.5 kg", "↓ 5 kg", "↓ 5 kg help" (assisted work), "+1 rep", "+1
/// set", "Same weight" ("Same reps" in reps mode).
String _changeText(ProgressionSuggestion s, WeightUnit unit) {
  if (s.raisesWeight) return '↑ ${unit.format(s.deltaKg)}${_help(s)}';
  if (s.deltaKg < -_eps) return '↓ ${unit.format(-s.deltaKg)}${_help(s)}';
  return switch (s.action) {
    ProgressionAction.addReps => s.reason is AddRepsReason ? '+1 rep a set' : '+1 rep',
    ProgressionAction.addSet => '+1 set',
    ProgressionAction.harderVariant => 'Try the harder version',
    _ => _weighted(s) ? 'Same weight' : 'Same reps',
  };
}

/// [_changeText] in a word or two, for a 360 dp phone's line: "↑ 2.5 kg",
/// "+1 rep", "Harder version".
String _shortChange(ProgressionSuggestion s, WeightUnit unit) => switch (s.action) {
      _ when s.raisesWeight || s.deltaKg < -_eps => _changeText(s, unit),
      ProgressionAction.addReps => '+1 rep',
      ProgressionAction.harderVariant => 'Harder version',
      _ => _changeText(s, unit),
    };

/// [_changeText] for a screen reader: "2.5 kg more than last time" ("5 kg
/// less help than last time").
String _spokenChange(ProgressionSuggestion s, WeightUnit unit) {
  if (s.raisesWeight) return '${unit.format(s.deltaKg)} more${_help(s)} than last time';
  if (s.deltaKg < -_eps) return '${unit.format(-s.deltaKg)} less${_help(s)} than last time';
  return switch (s.action) {
    ProgressionAction.addReps => s.reason is AddRepsReason ? 'one more rep a set' : 'one more rep',
    ProgressionAction.addSet => 'one more set',
    ProgressionAction.harderVariant => 'time for the harder version',
    _ => _weighted(s) ? 'the same weight' : 'the same reps',
  };
}

/// The arrow for [s]: up for harder (more weight, or less help), down for
/// easier, a plus for more reps or a set, flat for the same again.
IconData suggestionIcon(ProgressionSuggestion s) => s.progresses
    ? Icons.trending_up_rounded
    : _eases(s)
        ? Icons.trending_down_rounded
        : _addsWork(s)
            ? Icons.add_rounded
            : Icons.trending_flat_rounded;

/// What [s] plans, "62.5 kg × 8" ("3 × 12" in reps mode): the summary's
/// "Next time" line.
String suggestionPlanText(ProgressionSuggestion s, WeightUnit unit) => _tryText(s, unit).plan;

/// What [s] changes, "↑ 2.5 kg", "+1 rep a set", "Same weight".
String suggestionChangeText(ProgressionSuggestion s, WeightUnit unit) => _changeText(s, unit);

/// [suggestionChangeText] for a screen reader: "2.5 kg more than last
/// time".
String suggestionSpokenChange(ProgressionSuggestion s, WeightUnit unit) => _spokenChange(s, unit);

/// "Try 62.5 kg × 8 (+2.5)", short "Try 62.5 kg", and the plan alone
/// ("62.5 kg × 8").
({String full, String short, String plan}) _tryText(ProgressionSuggestion s, WeightUnit unit) {
  final weighted = _weighted(s);
  final reps = repsText(s.reps);
  final plan = weighted ? '${unit.format(s.weightKg)} × $reps' : '${s.sets} × $reps';
  final String delta;
  if (s.raisesWeight) {
    delta = '+${formatNumber(unit.fromKg(s.deltaKg))}${_help(s)}';
  } else if (s.deltaKg < -_eps) {
    delta = '−${formatNumber(unit.fromKg(-s.deltaKg))}${_help(s)}';
  } else {
    delta = _changeText(s, unit);
  }
  final short = s.raisesWeight || s.deltaKg < -_eps
      ? 'Try ${unit.format(s.weightKg)}'
      : 'Try ${_shortChange(s, unit)}';
  return (full: 'Try $plan ($delta)', short: short, plan: plan);
}

/// [reason] in words, with its numbers in [unit] (roadmap §4.7: reasons are
/// typed and worded here). [nameOf] names an exercise by id (the harder
/// version); [machine] words calibration for a stack or cable. With
/// [today] (the summary's "Next time", read right after the workout) the
/// workout it read is "Today", not "Last time". [assisted] words the
/// weights as help (`ProgressionSuggestion.assisted`): a deload adds it.
String progressionReasonText(
  ProgressionReason reason,
  WeightUnit unit, {
  String Function(String exerciseId)? nameOf,
  bool machine = false,
  bool today = false,
  bool assisted = false,
}) {
  final last = today ? 'Today' : 'Last time';
  String kg(double v) => assisted ? '${unit.format(v)} of help' : unit.format(v);
  String times(int n) => n == 1 ? 'once' : n == 2 ? 'twice' : '$n times';
  // "Same weight, 60 kg, to …", or "The same again, to …" in reps mode.
  String same(double w, String why) => w > _eps ? 'Same weight, ${kg(w)}, $why' : 'The same again, $why';
  return switch (reason) {
    FirstTimeReason(:final reps, :final weighted) => weighted
        ? 'Pick a weight you could lift for $reps reps with about 2 left.'
        : 'Aim for $reps reps, stopping with about 2 left.',
    CalibratingReason(:final startKg, :final reps) => machine
        ? 'Pick a weight or pin you can do $reps times.'
        : 'Finding your weight. Start with ${kg(startKg)}.',
    CalibratedReason(:final weightKg) => 'Your first workout found ${kg(weightKg)}: you start from there.',
    LongBreakReason(:final weeks, :final factor, :final toKg) =>
      "It's been ${weeks == 1 ? 'a week' : '$weeks weeks'}. Easing in "
          "${assisted ? 'with more help' : 'at ${(factor * 100).round()}%'}: ${kg(toKg)}.",
    IncompleteReason(:final done, :final target, :final weightKg) =>
      '$last was $done of $target sets. ${same(weightKg, 'to finish all $target.')}',
    HitTargetReason(:final reps, :final fromKg, :final toKg) =>
      '$last ${setsText(reps)} at ${kg(fromKg)}: every rep. Next is ${kg(toKg)}.',
    TopOfRangeReason(:final reps, :final fromKg, :final toKg) =>
      '$last every set reached $reps at ${kg(fromKg)}. Top of the range, so next is ${kg(toKg)}.',
    HardHoldReason(:final weightKg) =>
      'Every rep, but it felt hard. ${kg(weightKg)} once more, then ${assisted ? 'less help' : 'up'}.',
    TooHardReason(:final rpe, :final limit, :final weightKg) =>
      'Top of the range, but at RPE ${formatNumber(rpe)}. ${kg(weightKg)} again until it feels RPE ${formatNumber(limit)} or easier.',
    AddRepsReason(:final from, :final to, :final weightKg) =>
      '$last ${setsText(from)} at ${kg(weightKg)}. One more rep a set: ${setsText(to)}.',
    MissedReason(:final misses, :final weightKg) => misses <= 1
        ? '$last was short of the reps. ${same(weightKg, 'to try again.')}'
        : 'Short of the reps ${times(misses)} in a row. ${same(weightKg, 'to try again.')}',
    final DeloadReason r when r.floored =>
      'Short of the reps ${times(r.misses)} in a row, already at the lightest. Same weight.',
    DeloadReason(:final misses, :final toKg) =>
      'Short of the reps ${times(misses)} in a row. ${assisted ? 'Up' : 'Down'} to ${kg(toKg)} to build back up.',
    EffortReason(:final topRpe, :final targetRpe, :final steps, :final toKg) => switch (steps) {
        > 0 => 'Your hardest set was RPE ${formatNumber(topRpe)}, against a target of ${formatNumber(targetRpe)}. '
            '${assisted ? 'Down' : 'Up'} to ${kg(toKg)}.',
        0 => 'Your hardest set was RPE ${formatNumber(topRpe)}. Same weight, ${kg(toKg)}.',
        _ => 'Your hardest set was RPE 10. ${assisted ? 'Up' : 'Down'} to ${kg(toKg)}.',
      },
    MoreRepsReason(:final from, :final to) => '$last ${setsText(from)}. One more rep: ${setsText(to)}.',
    AddSetReason(:final sets, :final reps) => 'Every set reached $reps reps. One more set: $sets in all.',
    HarderVariantReason(:final exerciseId, :final reps) =>
      'Every set reached $reps reps. Ready for the harder version: ${nameOf?.call(exerciseId) ?? 'the next move'}.',
    MaxedOutReason(:final sets, :final reps, :final weightKg) => weightKg > _eps
        ? '$sets × $reps at ${kg(weightKg)}: as far as reps go here. More weight keeps it progressing.'
        : '$sets × $reps: as far as reps go here. Hold a weight to keep progressing.',
  };
}

/// How [s]'s rule moves [item], in plain words (the "Why?" sheet's "How it
/// moves"). [level] picks the double rule's effort gate.
String progressionRuleText(
  ProgressionSuggestion s,
  RoutineExercise item,
  WeightUnit unit, {
  required ExperienceLevel level,
  bool calibrating = false,
}) {
  final step = s.stepKg == null ? null : unit.format(s.stepKg!);
  if (calibrating) {
    final by = step ?? 'a step';
    if (s.assisted) {
      return 'Rate each set as you go. Easy: the next set has $by less help. Good: it stays. '
          'Hard: it stays, or gets $by more help if you fell short of ${item.targetReps} reps. '
          'Your last set is where next time starts.';
    }
    return 'Rate each set as you go. Easy: the next set goes up $by. Good: it stays. '
        'Hard: it stays, or comes down $by if you fell short of ${item.targetReps} reps. '
        'Your last set is where next time starts.';
  }
  if (s.stepKg == null) {
    final top = item.targetRepsMax ?? ProgressionService.repsModeCap;
    return 'One more rep each workout, up to $top a set; then one more set, up to '
        '${ProgressionService.maxSets}.';
  }
  final r = item.targetReps;
  final fallback = s.rule == ProgressionRule.rpe && s.applied != ProgressionRule.rpe
      ? ' No RPE was logged last time, so it went by reps.'
      : '';
  // Assisted work moves by its help: less of it is the step up.
  final up = s.assisted ? '$step of help comes off' : 'the weight goes up $step';
  return switch (s.applied) {
    ProgressionRule.linear => 'Each workout you get every rep of ${item.targetSets} × $r, $up. '
        'Short of the reps three workouts in a row, and '
        '${s.assisted ? 'you get $step more help' : 'it comes down about 10%'}.',
    ProgressionRule.rpe || ProgressionRule.topSet =>
      'The ${s.assisted ? 'help' : 'weight'} follows how hard your hardest set felt, against a target of RPE '
          '${formatNumber(item.targetRpe ?? ProgressionService.defaultTargetRpe)}: easier '
          '${s.assisted ? 'takes help off' : 'adds weight'}, harder holds it, RPE 10 '
          '${s.assisted ? 'adds $step of help' : 'takes $step off'}.',
    _ => () {
        final top = item.targetRepsMax ?? r + 2;
        final gate = level == ExperienceLevel.beginner
            ? ''
            : ' (if it felt RPE ${formatNumber((item.targetRpe ?? ProgressionService.doubleGateRpe) + ProgressionService.gateMargin)} or easier)';
        return 'Add reps within $r–$top. When every set reaches $top$gate, $up '
                'and the reps start again at $r.$fallback';
      }(),
  };
}

/// The cap in words, or null when [s] adds no weight.
String? progressionCapText(ProgressionSuggestion s, WeightUnit unit) {
  final step = s.stepKg;
  if (step == null) return null;
  final cap = s.capKg;
  if (cap != null && cap > step + _eps) {
    return 'Never more than ${unit.format(cap)} at a time.';
  }
  return 'Never more than one step (${unit.format(step)}) at a time.';
}

/// The chip in the card header's second line: the words (a tap opens
/// "Why?") and, when it would change a row still to do, Use or Undo. Both
/// are 48 dp targets, the line's height.
class SuggestionChip extends StatelessWidget {
  const SuggestionChip({
    super.key,
    required this.copy,
    this.form = ChipForm.full,
    required this.onWhy,
    this.onAction,
  });

  final SuggestionCopy copy;

  /// Which of [copy]'s forms it shows: what fits beside the rest row
  /// ([widthOf]). The icon only with [ChipForm.full].
  final ChipForm form;
  final VoidCallback onWhy;

  /// Use or Undo ([SuggestionCopy.action]).
  final VoidCallback? onAction;

  static const _iconSize = 15.0;
  static const _gap = 4.0;
  static const _padding = 6.0;
  static const _buttonPadding = 10.0;

  /// The line's height, and so the most [ChipForm.stacked]'s two lines may
  /// take.
  static const lineHeight = 48.0;

  /// The height of a line of [ChipForm.stacked], to its font size.
  static const stackedLineHeight = 1.15;

  /// [form]'s words, or null when [copy] has no such form.
  static String? wordsOf(SuggestionCopy copy, ChipForm form) => switch (form) {
        ChipForm.full || ChipForm.plain => copy.text,
        ChipForm.compact => copy.compact,
        ChipForm.stacked => copy.stacked,
        ChipForm.short => copy.short,
      };

  static TextStyle _wordsStyle(BuildContext context, ChipForm form) =>
      form == ChipForm.stacked ? textStyle(context).copyWith(height: stackedLineHeight) : textStyle(context);

  static TextStyle textStyle(BuildContext context) => TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 13,
        color: context.palette.accentText,
      );

  static TextStyle _buttonStyle(BuildContext context) => TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 13,
        color: context.palette.accentText,
      );

  /// How wide it is in [form], at the screen's text scale: its words on
  /// one line (two for [ChipForm.stacked], each as wide as its longer
  /// line). Null when [copy] has no such form, or its two lines would be
  /// taller than the line ([lineHeight]: large text).
  static double? widthOf(BuildContext context, SuggestionCopy copy, ChipForm form) {
    final text = wordsOf(copy, form);
    if (text == null) return null;
    final words = _measure(context, text, _wordsStyle(context, form));
    if (form == ChipForm.stacked && words.height > lineHeight) return null;
    final icon = form == ChipForm.full ? _iconSize + _gap : 0.0;
    final label = copy.actionLabel;
    final button = label == null ? 0.0 : _buttonWidth(_measure(context, label, _buttonStyle(context)).width);
    // The words' target is at least 48 dp wide too.
    return math.max(48.0, _padding + icon + words.width + _padding) + button;
  }

  static double _buttonWidth(double text) => (text + 2 * _buttonPadding).clamp(48, double.infinity);

  /// [text]'s longest line and its height (its lines are the ones it has:
  /// no wrapping).
  static Size _measure(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = _wordsStyle(context, form);
    final label = copy.actionLabel;
    final text = wordsOf(copy, form) ?? copy.short;
    final stacked = form == ChipForm.stacked && copy.stacked != null;
    final words = Semantics(
      button: true,
      label: copy.spoken,
      onTapHint: 'see why',
      onTap: onWhy,
      excludeSemantics: true,
      child: InkWell(
        onTap: onWhy,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _padding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (form == ChipForm.full) ...[
                  Icon(copy.icon, size: _iconSize, color: p.accent),
                  const SizedBox(width: _gap),
                ],
                Flexible(
                  child: Text(
                    text,
                    maxLines: stacked ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    textWidthBasis: TextWidthBasis.longestLine,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: words),
        if (label != null)
          Semantics(
            button: true,
            label: copy.actionSpoken ?? label,
            onTap: onAction,
            excludeSemantics: true,
            child: InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _buttonPadding),
                  child: Center(
                    widthFactor: 1,
                    child: Text(label, maxLines: 1, style: _buttonStyle(context)),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The "Why?" sheet (roadmap §4.7 "Guards"): the reason, the last two
/// workouts it read, the rule in plain words and the cap, with the chip's
/// Use or Undo. Glass, as the workout's other sheets.
Future<void> showSuggestionSheet(
  BuildContext context, {
  required SuggestionState state,
  required Exercise exercise,
  required WeightUnit unit,
  required ExperienceLevel level,
  String Function(String exerciseId)? nameOf,
  VoidCallback? onUse,
  VoidCallback? onUndo,
}) {
  final copy = SuggestionCopy.of(state, exercise: exercise, unit: unit);
  final s = state.suggestion;
  final plan = state.plan;
  final calibrating = plan.calibration != null;
  final start = s.action == ProgressionAction.start;
  final weighted = _weighted(s);
  final String title;
  if (calibrating) {
    title = 'Finding your weight';
  } else if (start) {
    title = 'Your first time';
  } else {
    title = 'Why ${weighted ? unit.format(s.weightKg) : '${s.sets} × ${repsText(s.reps)}'}?';
  }
  final reason = progressionReasonText(s.reason, unit,
      nameOf: nameOf, machine: _onMachine(exercise), assisted: s.assisted);
  final stoppedNote = plan.calibration?.stopped ?? false
      ? 'You set a weight yourself, so your numbers lead from here.'
      : null;
  final breakNote = s.breakDays != null && s.reason is! LongBreakReason
      ? "It's been ${s.breakDays! ~/ 7} weeks since you last did it. Ease in if you need to."
      : null;
  final rule = progressionRuleText(s, plan.item, unit, level: level, calibrating: calibrating);
  final cap = calibrating ? null : progressionCapText(s, unit);
  final action = copy.action;

  return showGlassSheet<void>(
    context,
    builder: (ctx) {
      final p = ctx.palette;
      final body = TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4);
      Widget heading(String text) => Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.xs),
            child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          );
      void act(VoidCallback? f) {
        Navigator.pop(ctx);
        f?.call();
      }

      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(exercise.name, style: TextStyle(color: p.textSecondary, fontSize: 13)),
            const SizedBox(height: AppSpacing.sm),
            Text(reason, style: body.copyWith(color: p.textPrimary)),
            if (stoppedNote != null) ...[const SizedBox(height: AppSpacing.xs), Text(stoppedNote, style: body)],
            if (breakNote != null) ...[const SizedBox(height: AppSpacing.xs), Text(breakNote, style: body)],
            if (s.basis.isNotEmpty) ...[
              heading(s.basis.length == 1 ? 'Last time' : 'Last 2 workouts'),
              for (final session in s.basis.take(2)) _BasisRow(session: session, unit: unit),
            ],
            heading('How it moves'),
            Text(rule, style: body),
            if (cap != null) ...[const SizedBox(height: AppSpacing.xs), Text(cap, style: body)],
            const SizedBox(height: AppSpacing.lg),
            if (action == SuggestionAction.use) ...[
              PrimaryButton(label: 'Use ${_tryText(s, unit).plan}', onPressed: () => act(onUse)),
              const SizedBox(height: AppSpacing.sm),
              GlassButton(label: 'Not today', expand: true, onPressed: () => Navigator.pop(ctx)),
            ] else if (action == SuggestionAction.undo) ...[
              PrimaryButton(label: 'Got it', onPressed: () => Navigator.pop(ctx)),
              const SizedBox(height: AppSpacing.sm),
              GlassButton(label: 'Undo: back to last time', expand: true, onPressed: () => act(onUndo)),
            ] else
              PrimaryButton(label: 'Got it', onPressed: () => Navigator.pop(ctx)),
          ],
        ),
      );
    },
  );
}

/// One workout the suggestion read: its date, its working sets and how the
/// last rated one felt.
class _BasisRow extends StatelessWidget {
  const _BasisRow({required this.session, required this.unit});
  final ProgressionSession session;
  final WeightUnit unit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final date = session.date;
    final groups = session.groups;
    final sameWeight = groups.every((g) => (g.weightKg - groups.first.weightKg).abs() < _eps);
    final weighted = groups.any((g) => g.weightKg > _eps);
    final String sets;
    if (!weighted) {
      sets = '${repsText([for (final g in groups) g.reps])} reps';
    } else if (sameWeight) {
      sets = '${unit.format(groups.first.weightKg)} × ${groups.map((g) => g.reps).join(', ')}';
    } else {
      sets = '${groups.map((g) => '${unit.format(g.weightKg, withUnit: false)} × ${g.reps}').join(', ')} ${unit.label}';
    }
    final rated = session.lastRated;
    final feel = rated == null
        ? null
        : rated.effort != null
            ? rated.effort!.label
            : 'RPE ${formatNumber(rated.rpe!)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              date == null ? 'Earlier' : DateFormat('EEE d MMM').format(date),
              style: TextStyle(color: p.textSecondary, fontSize: 14),
            ),
          ),
          Expanded(
            child: Text(
              feel == null ? sets : '$sets · $feel',
              style: const TextStyle(fontSize: 14, fontFeatures: [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }
}
