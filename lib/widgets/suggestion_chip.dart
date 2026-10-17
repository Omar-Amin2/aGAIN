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
import '../models/feature.dart';
import '../models/routine_exercise.dart';
import '../screens/training_settings_screen.dart' show openTrainingSettings;
import '../services/progression_service.dart';
import '../state/active_session_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';
import 'feature_gate.dart';
import '../l10n/l10n.dart';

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

  /// The button's label. An applied plan's is "Not today", the word the
  /// Why? sheet turns it down with: a Beginner's plan was applied for them,
  /// and "Undo" beside it read as undoing the set just logged (F233).
  String? get actionLabel => switch (action) {
        SuggestionAction.use => tr('Use'),
        SuggestionAction.undo => tr('Not today'),
        null => null,
      };

  /// The words for [state], [exercise]'s plan, in [unit], with sets rated
  /// on [scale] (Settings' now: it can change mid-workout).
  static SuggestionCopy of(SuggestionState state,
      {required Exercise exercise, required WeightUnit unit, EffortScale scale = EffortScale.simple}) {
    final s = state.suggestion;
    final plan = state.plan;
    if (s.action == ProgressionAction.start) {
      final calibration = plan.calibration;
      final reason = s.reason;
      if (calibration != null && reason is CalibratingReason) {
        return _calibration(state, reason, exercise: exercise, unit: unit, scale: scale);
      }
      // The reps its rows show ("8–12" under REPS), in every form (F231).
      final (reps, repsMax) = reason is FirstTimeReason ? (reason.reps, reason.repsMax) : (s.reps.first, null);
      final aim = _repsAim(reps, repsMax);
      final weighted = reason is FirstTimeReason ? reason.weighted : true;
      final sentence = progressionReasonText(reason, unit);
      return SuggestionCopy(
        text: sentence,
        short: weighted ? tr('Pick a weight') : tr('Aim for {0}', [aim]),
        // A range alone ("10–12, about 2 left"), as REPS shows it under:
        // "10–12 reps" would leave a 360 dp phone's line no room for it.
        stacked: weighted
            ? tr('Pick a weight for\n{0}, about 2 left.', [_repsAim(reps, repsMax, bare: true)])
            : tr('Aim for {0}\nwith about 2 left.', [aim]),
        spoken: progressionReasonText(reason, unit, spoken: true),
        icon: Icons.lightbulb_outline_rounded,
      );
    }

    final change = _changeText(s, unit);
    final tryText = _tryText(s, unit);
    final same = !s.raisesWeight && s.deltaKg >= -_eps && !_addsWork(s);
    final icon = suggestionIcon(s);
    final why = progressionReasonText(s.reason, unit, assisted: s.assisted);
    // A return from a break eases in on purpose, not for a miss (F236): its
    // words say so where a deload's say only the drop. Each form is about
    // as wide as "Try 80 kg × 8"; on a 360 dp phone beside "1:00" only the
    // cause fits ("Ease in 85 kg" is a few dp too wide), so the short form
    // keeps that, and Use or Why? the number. In reps mode, or floored, it
    // is the same again, and says so too.
    if (s.reason case final LongBreakReason r) {
      if (!plan.applied) {
        return SuggestionCopy(
          text: tr('Ease in {0} ({1} off)', [tryText.plan, plural(r.weeks, 'week')]),
          short: tr('Easing in'),
          compact: tr('Ease in {0}', [tryText.plan]),
          spoken: tr('Suggested: {0}, {1}. {2}', [tryText.plan, _spokenChange(s, unit), why]),
          icon: icon,
          action: state.canToggle ? SuggestionAction.use : null,
          actionSpoken: tr('Use {0} for {1}', [tryText.plan, exercise.displayName]),
        );
      }
      // The rows show the number, so the short form keeps the cause.
      final eased = s.deltaKg.abs() > _eps;
      return SuggestionCopy(
        text: eased ? tr('Easing in {0} · Why?', [change]) : tr('Easing in · Why?'),
        short: tr('Easing in'),
        stacked: eased ? tr('Easing in {0}\nWhy?', [change]) : tr('Easing in\nWhy?'),
        spoken: tr('Today {0}{1}. {2}', [tryText.plan, eased ? ', ${_spokenChange(s, unit)}' : '', why]),
        icon: icon,
        action: state.canToggle ? SuggestionAction.undo : null,
        actionSpoken: tr('Undo: {0} back to last time', [exercise.displayName]),
      );
    }
    // Advanced after a break: the rule as usual (§4.7), with the weeks off
    // in the whole sentence (a tablet's line) and for a screen reader; a
    // phone's shorter forms have no room for it, and Why? has the note.
    final weeksOff = s.breakDays == null ? null : s.breakDays! ~/ 7;
    final off = weeksOff == null ? '' : tr(' · {0} off', [plural(weeksOff, 'week')]);
    final note = weeksOff == null ? '' : ' ${_breakNote(weeksOff)}';
    if (!plan.applied && !same) {
      // Not taken (I/A until Use, a Beginner after Undo): what it would be.
      return SuggestionCopy(
        text: '${tryText.full}$off',
        short: tryText.short,
        compact: tr('Try {0}', [tryText.plan]),
        spoken: '${tr('Suggested: {0}, {1}. {2}', [tryText.plan, _spokenChange(s, unit), why])}$note',
        icon: icon,
        action: state.canToggle ? SuggestionAction.use : null,
        actionSpoken: tr('Use {0} for {1}', [tryText.plan, exercise.displayName]),
      );
    }
    final toggles = plan.applied && state.canToggle;
    // A hold whose rows differ from last time (its short set brought up to
    // the reps) says what they are, so "Not today" beside it says what it
    // would change; with no button, "Same weight" is all there is to say.
    final shown = same && toggles ? tryText.plan : change;
    return SuggestionCopy(
      text: tr('{0} · Why?', ['$shown$off']),
      short: same && toggles ? tryText.plan : _shortChange(s, unit),
      stacked: tr('{0}\nWhy?', [shown]),
      spoken: '${tr('Today {0}{1}. {2}', [tryText.plan, same ? '' : ', ${_spokenChange(s, unit)}', why])}$note',
      icon: icon,
      action: toggles ? SuggestionAction.undo : null,
      actionSpoken: tr('Not today: {0} back to last time\'s numbers', [exercise.displayName]),
    );
  }

  static SuggestionCopy _calibration(
    SuggestionState state,
    CalibratingReason reason, {
    required Exercise exercise,
    required WeightUnit unit,
    required EffortScale scale,
  }) {
    const icon = Icons.tune_rounded;
    final calibration = state.plan.calibration!;
    final last = state.lastWorkKg;
    // Rated on RPE, RIR or not at all since the workout started: nothing
    // moves the weight, so the chip says the lifter's numbers lead rather
    // than promise a next set (F235). Back on Easy / Good / Hard it picks up
    // again, as nothing was changed.
    if (calibrationNeedsFeel(state, scale) case final note?) {
      return SuggestionCopy(
        text: tr('Your numbers from here'),
        short: tr('Your numbers'),
        stacked: tr('Your numbers\nfrom here'),
        spoken: note,
        icon: icon,
      );
    }
    if (state.workDone && last != null) {
      // A step lighter when the last set was hard and short (F238): the
      // words stay as long, the why is in the sheet's rule and spoken.
      final found = state.nextTimeKg ?? last;
      final w = unit.format(found);
      return SuggestionCopy(
        text: tr('Next time starts at {0}', [w]),
        short: tr('Next time: {0}', [w]),
        stacked: tr('Next time starts\nat {0}', [w]),
        spoken: (found - last).abs() > _eps
            ? tr('Your last set was hard and short of the reps: next time starts a step easier, at {0}.', [w])
            : tr('Your weight is found: next time starts at {0}.', [w]),
        icon: icon,
      );
    }
    // Once a working set is logged with none rated (a weight set by hand
    // and logged unrated, F227), the row's weight is the next set's: the
    // start weight is behind it.
    final next = calibration.weightKg ?? (last == null ? null : state.nextSetKg);
    if (next != null) {
      // A weight the lifter set on the row is the next set's (F227).
      final w = unit.format(state.nextSetKg ?? next);
      return SuggestionCopy(
        text: tr('Finding your weight. Next set: {0}.', [w]),
        short: tr('Next set: {0}', [w]),
        stacked: tr('Finding your weight\nNext set: {0}', [w]),
        spoken: tr('Finding your weight. Next set: {0}.', [w]),
        icon: icon,
      );
    }
    // The start weight and, on a stack or cable, the pin are what it asks
    // for: no form leaves them out.
    final machine = _onMachine(exercise);
    final text = progressionReasonText(reason, unit, machine: machine);
    final start = unit.format(reason.startKg);
    final aim = _repsAim(reason.reps, reason.repsMax);
    return SuggestionCopy(
      text: text,
      short: machine ? tr('Pin for {0}', [aim]) : tr('Start with {0}', [start]),
      stacked: machine ? tr('Pick a weight or pin\nfor {0}', [aim]) : tr('Finding your weight\nStart with {0}', [start]),
      spoken: progressionReasonText(reason, unit, machine: machine, spoken: true),
      icon: icon,
    );
  }
}

/// Why finding [state]'s weight is on hold while sets are rated on [scale],
/// or null when it isn't: it moves on Easy / Good / Hard ratings only
/// (`ProgressionSettings.calibrates`), and a scale changed mid-workout
/// leaves the plan as it was launched (F235).
String? calibrationNeedsFeel(SuggestionState state, EffortScale scale) {
  final calibration = state.plan.calibration;
  if (calibration == null || state.workDone || scale == EffortScale.simple) return null;
  return switch (scale) {
    EffortScale.rpe => tr('Finding your weight needs Easy / Good / Hard. With RPE, your numbers lead.'),
    EffortScale.rir => tr('Finding your weight needs Easy / Good / Hard. With RIR, your numbers lead.'),
    _ => tr('Finding your weight needs Easy / Good / Hard. With rating off, your numbers lead.'),
  };
}

/// Weights in kilograms below 1 g apart are the same weight.
const _eps = 1e-6;

/// "Pick a weight or pin": stacks and cables are set by a pin.
bool _onMachine(Exercise e) => e.equipmentType == 'Machine' || e.equipmentType == 'Cable';

/// The reps a first time aims for, as its rows show them (F231): "8–12
/// reps" with a range ([RoutineExercise.targetRepsLabel]), else "8 reps";
/// [spoken], "8 to 12 reps"; [bare], the range alone ("8–12").
String _repsAim(int reps, int? max, {bool spoken = false, bool bare = false}) => max == null
    ? plural(reps, 'rep')
    : spoken
        ? tr('{0} to {1} reps', [reps, max])
        : bare
            ? '$reps–$max'
            : tr('{0}–{1} reps', [reps, max]);

/// Whether [s] adds reps or a set rather than weight.
bool _addsWork(ProgressionSuggestion s) =>
    s.action == ProgressionAction.addReps || s.action == ProgressionAction.addSet;

/// "8", or "10, 9, 9" when the sets differ.
String repsText(List<int> reps) =>
    reps.toSet().length <= 1 ? '${reps.firstOrNull ?? 0}' : reps.join(listComma);

/// "3 × 8" when every set has the same reps, else "10, 9, 9".
String setsText(List<int> reps) =>
    reps.toSet().length <= 1 ? '${reps.length} × ${reps.firstOrNull ?? 0}' : reps.join(listComma);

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
    ProgressionAction.addReps => s.reason is AddRepsReason ? tr('+1 rep a set') : tr('+1 rep'),
    ProgressionAction.addSet => tr('+1 set'),
    ProgressionAction.harderVariant => tr('Try the harder version'),
    _ => _weighted(s) ? tr('Same weight') : tr('Same reps'),
  };
}

/// [_changeText] in a word or two, for a 360 dp phone's line: "↑ 2.5 kg",
/// "+1 rep", "Harder version".
String _shortChange(ProgressionSuggestion s, WeightUnit unit) => switch (s.action) {
      _ when s.raisesWeight || s.deltaKg < -_eps => _changeText(s, unit),
      ProgressionAction.addReps => tr('+1 rep'),
      ProgressionAction.harderVariant => tr('Harder version'),
      _ => _changeText(s, unit),
    };

/// [_changeText] for a screen reader: "2.5 kg more than last time" ("5 kg
/// less help than last time").
String _spokenChange(ProgressionSuggestion s, WeightUnit unit) {
  if (s.raisesWeight) return tr('{0} more{1} than last time', [unit.format(s.deltaKg), _help(s)]);
  if (s.deltaKg < -_eps) return tr('{0} less{1} than last time', [unit.format(-s.deltaKg), _help(s)]);
  return switch (s.action) {
    ProgressionAction.addReps => s.reason is AddRepsReason ? tr('one more rep a set') : tr('one more rep'),
    ProgressionAction.addSet => tr('one more set'),
    ProgressionAction.harderVariant => tr('time for the harder version'),
    _ => _weighted(s) ? tr('the same weight') : tr('the same reps'),
  };
}

/// "It's been 6 weeks since you last did it. Ease in if you need to.": an
/// Advanced lifter's note after a break (their rule moves as usual).
String _breakNote(int weeks) =>
    tr('It\'s been {0} since you last did it. Ease in if you need to.', [plural(weeks, 'week')]);

/// The arrow for [s]: up for harder (more weight, or less help), down for
/// easier, a plus for more reps or a set, flat for the same again; a
/// return from a break its own, as it eases in on purpose (F236).
IconData suggestionIcon(ProgressionSuggestion s) => s.reason is LongBreakReason
    ? Icons.history_rounded
    : s.progresses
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
/// ("62.5 kg × 8"; a top set and its back-off sets, "100 kg × 5, then 90
/// kg × 8").
({String full, String short, String plan}) _tryText(ProgressionSuggestion s, WeightUnit unit) {
  final weighted = _weighted(s);
  final reps = repsText(s.reps);
  final backOff = s.backOffKg;
  final plan = backOff != null && weighted && s.sets > 1
      ? tr('{0} × {1}, then {2} × {3}',
          [unit.format(s.weightKg), s.reps.first, unit.format(backOff), repsText(s.reps.skip(1).toList())])
      : weighted
          ? '${unit.format(s.weightKg)} × $reps'
          : '${s.sets} × $reps';
  final String delta;
  if (s.raisesWeight) {
    delta = '+${formatNumber(unit.fromKg(s.deltaKg))}${_help(s)}';
  } else if (s.deltaKg < -_eps) {
    delta = '−${formatNumber(unit.fromKg(-s.deltaKg))}${_help(s)}';
  } else {
    delta = _changeText(s, unit);
  }
  final short = s.raisesWeight || s.deltaKg < -_eps
      ? tr('Try {0}', [unit.format(s.weightKg)])
      : tr('Try {0}', [_shortChange(s, unit)]);
  return (full: tr('Try {0} ({1})', [plan, delta]), short: short, plan: plan);
}

/// [reason] in words, with its numbers in [unit] (roadmap §4.7: reasons are
/// typed and worded here). [nameOf] names an exercise by id (the harder
/// version); [machine] words calibration for a stack or cable. With
/// [today] (the summary's "Next time", read right after the workout) the
/// workout it read is "Today", not "Last time". [assisted] words the
/// weights as help (`ProgressionSuggestion.assisted`): a deload adds it.
/// [spoken] reads a first time's rep range for a screen reader.
String progressionReasonText(
  ProgressionReason reason,
  WeightUnit unit, {
  String Function(String exerciseId)? nameOf,
  bool machine = false,
  bool today = false,
  bool assisted = false,
  bool spoken = false,
}) {
  final last = today ? tr('Today') : tr('Last time');
  String kg(double v) => assisted ? tr('{0} of help', [unit.format(v)]) : unit.format(v);
  String times(int n) => n == 1 ? tr('once') : n == 2 ? tr('twice') : plural(n, 'time');
  // "Same weight, 60 kg, to …", or "The same again, to …" in reps mode.
  String same(double w, String why) => w > _eps ? tr('Same weight, {0}, {1}', [kg(w), why]) : tr('The same again, {0}', [why]);
  return switch (reason) {
    FirstTimeReason(:final reps, :final repsMax, :final weighted) => weighted
        ? tr('Pick a weight you could lift for {0} with about 2 left.', [_repsAim(reps, repsMax, spoken: spoken)])
        : tr('Aim for {0}, stopping with about 2 left.', [_repsAim(reps, repsMax, spoken: spoken)]),
    CalibratingReason(:final startKg, :final reps, :final repsMax) => machine
        ? tr('Pick a weight or pin for {0}.', [_repsAim(reps, repsMax, spoken: spoken)])
        : tr('Finding your weight. Start with {0}.', [kg(startKg)]),
    CalibratedReason(:final weightKg, :final fromKg?, :final reps?, :final targetReps?) => today
        ? tr('Today {0} × {1} was hard and short of {2} reps, so next time starts a step easier: {3}.',
            [kg(fromKg), reps, targetReps, kg(weightKg)])
        : tr('Your first workout found {0}: its last set, {1} × {2}, was hard and short of {3} reps, so you start a step easier.',
            [kg(weightKg), kg(fromKg), reps, targetReps]),
    CalibratedReason(:final weightKg) => tr('Your first workout found {0}: you start from there.', [kg(weightKg)]),
    LongBreakReason(:final weeks, :final factor, :final toKg) => tr('It\'s been {0}. Easing in {1}: {2}.',
        [plural(weeks, 'week'), assisted ? tr('with more help') : tr('at {0}%', [(factor * 100).round()]), kg(toKg)]),
    IncompleteReason(:final done, :final target, :final weightKg) =>
      tr('{0} was {1} of {2} sets. {3}', [last, done, target, same(weightKg, tr('to finish all {0}.', [target]))]),
    HitTargetReason(:final reps, :final fromKg, :final toKg) =>
      tr('{0} {1} at {2}: every rep. Next is {3}.', [last, setsText(reps), kg(fromKg), kg(toKg)]),
    TopOfRangeReason(:final reps, :final fromKg, :final toKg) =>
      tr('{0} every set reached {1} at {2}. Top of the range, so next is {3}.', [last, reps, kg(fromKg), kg(toKg)]),
    HardHoldReason(:final weightKg) =>
      tr('Every rep, but it felt hard. {0} once more, then {1}.',
          [kg(weightKg), assisted ? tr('less help') : tr('up')]),
    TooHardReason(:final rpe, :final limit, :final weightKg) =>
      tr('Top of the range, but at RPE {0}. {1} again until it feels RPE {2} or easier.', [formatNumber(rpe), kg(weightKg), formatNumber(limit)]),
    AddRepsReason(:final from, :final to, :final weightKg) =>
      tr('{0} {1} at {2}. One more rep a set: {3}.', [last, setsText(from), kg(weightKg), setsText(to)]),
    MissedReason(:final misses, :final weightKg) => misses <= 1
        ? tr('{0} was short of the reps. {1}', [last, same(weightKg, tr('to try again.'))])
        : tr('Short of the reps {0} in a row. {1}', [times(misses), same(weightKg, tr('to try again.'))]),
    final DeloadReason r when r.floored =>
      tr('Short of the reps {0} in a row, already at the lightest. Same weight.', [times(r.misses)]),
    DeloadReason(:final misses, :final toKg) =>
      tr('Short of the reps {0} in a row. {1} to {2} to build back up.', [times(misses), assisted ? tr('Up') : tr('Down'), kg(toKg)]),
    EffortReason(:final topRpe, :final targetRpe, :final steps, :final toKg) => switch (steps) {
        > 0 => tr('Your hardest set was RPE {0}, against a target of {1}. {2} to {3}.', [formatNumber(topRpe), formatNumber(targetRpe), assisted ? tr('Down') : tr('Up'), kg(toKg)]),
        0 => tr('Your hardest set was RPE {0}. Same weight, {1}.', [formatNumber(topRpe), kg(toKg)]),
        _ => tr('Your hardest set was RPE 10. {0} to {1}.', [assisted ? tr('Up') : tr('Down'), kg(toKg)]),
      },
    MoreRepsReason(:final from, :final to) => tr('{0} {1}. One more rep: {2}.', [last, setsText(from), setsText(to)]),
    AddSetReason(:final sets, :final reps) => tr('Every set reached {0} reps. One more set: {1} in all.', [reps, sets]),
    HarderVariantReason(:final exerciseId, :final reps) =>
      tr('Every set reached {0} reps. Ready for the harder version: {1}.', [reps, nameOf?.call(exerciseId) ?? tr('the next move')]),
    MaxedOutReason(:final sets, :final reps, :final weightKg) => weightKg > _eps
        ? tr('{0} × {1} at {2}: as far as reps go here. More weight keeps it progressing.', [sets, reps, kg(weightKg)])
        : tr('{0} × {1}: as far as reps go here. Hold a weight to keep progressing.', [sets, reps]),
    // The top set moved by itself; its own words where the rule's say
    // "every set" or "your hardest set".
    TopSetReason(:final reason, :final backOffKg) => [
        switch (reason) {
          // Assisted work moves by its help: less of it is the step up.
          EffortReason(:final topRpe, :final targetRpe, :final steps, :final toKg) => switch (steps) {
              > 0 when assisted => tr('Your top set was RPE {0}, against a target of {1}. Down to {2}.', [formatNumber(topRpe), formatNumber(targetRpe), kg(toKg)]),
              > 0 => tr('Your top set was RPE {0}, against a target of {1}. Up to {2}.', [formatNumber(topRpe), formatNumber(targetRpe), kg(toKg)]),
              0 => tr('Your top set was RPE {0}. Same weight, {1}.', [formatNumber(topRpe), kg(toKg)]),
              _ when assisted => tr('Your top set was RPE 10. Up to {0}.', [kg(toKg)]),
              _ => tr('Your top set was RPE 10. Down to {0}.', [kg(toKg)]),
            },
          TopOfRangeReason(:final reps, :final fromKg, :final toKg) =>
            tr('{0} your top set reached {1} at {2}. Top of the range, so next is {3}.', [last, reps, kg(fromKg), kg(toKg)]),
          AddRepsReason(:final from, :final to, :final weightKg) =>
            tr('{0} your top set was {1} at {2}. One more rep on it: {3}.', [last, from.first, kg(weightKg), to.first]),
          _ => progressionReasonText(reason, unit,
              nameOf: nameOf, machine: machine, today: today, assisted: assisted, spoken: spoken),
        },
        if (backOffKg != null) tr('Back-off sets at {0}.', [kg(backOffKg)]),
      ].join(' '),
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
    final by = step ?? tr('a step');
    if (s.assisted) {
      return tr('Rate each set as you go. Easy: the next set has {0} less help. Good: it stays. Hard: it stays, or gets {1} more help if you fell short of {2} reps. Your last set is where next time starts, with more help if it was hard and short.', [by, by, item.targetReps]);
    }
    return tr('Rate each set as you go. Easy: the next set goes up {0}. Good: it stays. Hard: it stays, or comes down {1} if you fell short of {2} reps. Your last set is where next time starts, a step lighter if it was hard and short.', [by, by, item.targetReps]);
  }
  if (s.stepKg == null) {
    final top = item.targetRepsMax ?? ProgressionService.repsModeCap;
    return tr('One more rep each workout, up to {0} a set; then one more set, up to {1}.', [top, ProgressionService.maxSets]);
  }
  final r = item.targetReps;
  // Pro's top set: set 1 moves by itself, the back-off sets after it follow.
  if (s.rule == ProgressionRule.topSet && !s.assisted) {
    final moves = s.applied == ProgressionRule.doubleProgression
        ? tr('Your first set is the top set. No RPE was logged on it last time, so it went by its reps: once it reaches {0}, {1}.', [item.targetRepsMax ?? r, tr('the weight goes up {0}', [step])])
        : tr('Your first set is the top set: its weight follows how hard it felt, against a target of RPE {0}. Easier adds weight, harder holds it, RPE 10 takes {1} off.', [formatNumber(item.targetRpe ?? ProgressionService.defaultTargetRpe), step]);
    final backOff = s.backOffKg;
    if (backOff == null || s.weightKg <= _eps) return moves;
    return '$moves ${tr('The sets after it are back-off sets, about {0}% of it.', [(backOff / s.weightKg * 100).round()])}';
  }
  final fallback = s.rule == ProgressionRule.rpe && s.applied != ProgressionRule.rpe
      ? tr(' No RPE was logged last time, so it went by reps.')
      : '';
  // Assisted work moves by its help: less of it is the step up.
  final up = s.assisted ? tr('{0} of help comes off', [step]) : tr('the weight goes up {0}', [step]);
  return switch (s.applied) {
    ProgressionRule.linear => tr('Each workout you get every rep of {0} × {1}, {2}. Short of the reps three workouts in a row, and {3}.', [item.targetSets, r, up, s.assisted ? tr('you get {0} more help', [step]) : tr('it comes down about 10%')]),
    ProgressionRule.rpe || ProgressionRule.topSet =>
      tr('The {0} follows how hard your hardest set felt, against a target of RPE {1}: easier {2}, harder holds it, RPE 10 {3}.', [s.assisted ? tr('help') : tr('weight'), formatNumber(item.targetRpe ?? ProgressionService.defaultTargetRpe), s.assisted ? tr('takes help off') : tr('adds weight'), s.assisted ? tr('adds {0} of help', [step]) : tr('takes {0} off', [step])]),
    _ => () {
        final top = item.targetRepsMax ?? r + 2;
        final gate = level == ExperienceLevel.beginner
            ? ''
            : tr(' (if it felt RPE {0} or easier)', [formatNumber((item.targetRpe ?? ProgressionService.doubleGateRpe) + ProgressionService.gateMargin)]);
        return tr('Add reps within {0}–{1}. When every set reaches {2}{3}, {4} and the reps start again at {5}.{6}', [r, top, top, gate, up, r, fallback]);
      }(),
  };
}

/// The cap in words, or null when [s] adds no weight.
String? progressionCapText(ProgressionSuggestion s, WeightUnit unit) {
  final step = s.stepKg;
  if (step == null) return null;
  final cap = s.capKg;
  if (cap != null && cap > step + _eps) {
    return tr('Never more than {0} at a time.', [unit.format(cap)]);
  }
  return tr('Never more than one step ({0}) at a time.', [unit.format(step)]);
}

/// The chip in the card header's second line: the words (a tap opens
/// "Why?") and, when it would change a row still to do, Use or Undo. Both
/// are 48 dp targets, the line's height. The button is a pill inside its
/// target, so it reads as one beside the words and the rest row's text
/// (F232): Use filled with the accent's tint, Undo outlined.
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
  static const _buttonPadding = 12.0;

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

  static TextStyle _buttonStyle(BuildContext context, {SuggestionAction? action}) => TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 13,
        color: action == SuggestionAction.use ? context.palette.textPrimary : context.palette.accentText,
      );

  /// Use's pill: the accent's 16% tint on the glass, as a rest box marks
  /// the next set (`RestBox.fillOf`). Its label is the primary text, as
  /// there: accent text on it falls under 4.5:1 in some palettes (Garage
  /// dark: 4.2).
  static Color useFillOf(AppPalette p) => Color.alphaBlend(p.accent.withValues(alpha: 0.16), p.glassFill);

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
    // A suggestion to try ("Try 95 kg × 7") opens Why?, Use takes it: a
    // dotted underline marks the words as an explanation, adding no width.
    final style = copy.action == SuggestionAction.use
        ? _wordsStyle(context, form).copyWith(
            decoration: TextDecoration.underline,
            decorationStyle: TextDecorationStyle.dotted,
            decorationColor: p.accentText.withValues(alpha: 0.6))
        : _wordsStyle(context, form);
    final label = copy.actionLabel;
    final text = wordsOf(copy, form) ?? copy.short;
    final stacked = form == ChipForm.stacked && copy.stacked != null;
    final words = Semantics(
      button: true,
      label: copy.spoken,
      onTapHint: tr('see why'),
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
              customBorder: const StadiumBorder(),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                child: Center(
                  widthFactor: 1,
                  // Ink, so the ripple paints over the fill; at least 32 dp
                  // tall, so large text and Arabic grow it, never clip it.
                  child: Ink(
                    padding: const EdgeInsets.symmetric(horizontal: _buttonPadding),
                    decoration: copy.action == SuggestionAction.use
                        ? ShapeDecoration(shape: const StadiumBorder(), color: useFillOf(p))
                        : ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: p.selectionEdge))),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 32),
                      child: Center(
                        widthFactor: 1,
                        child: Text(label, maxLines: 1, style: _buttonStyle(context, action: copy.action)),
                      ),
                    ),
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
  EffortScale scale = EffortScale.simple,
  String Function(String exerciseId)? nameOf,
  VoidCallback? onUse,
  VoidCallback? onUndo,
}) {
  final copy = SuggestionCopy.of(state, exercise: exercise, unit: unit, scale: scale);
  // Its rule needs Easy / Good / Hard, which sets aren't rated on now.
  final onHold = calibrationNeedsFeel(state, scale);
  final s = state.suggestion;
  final plan = state.plan;
  final calibrating = plan.calibration != null;
  final start = s.action == ProgressionAction.start;
  final planText = _tryText(s, unit).plan;
  final String title;
  if (calibrating) {
    title = tr('Finding your weight');
  } else if (start) {
    title = tr('Your first time');
  } else {
    // The plan, as the chip and Use name it: an add-reps week changes the
    // reps, not the weight (F237).
    title = tr('Why {0}?', [planText]);
  }
  // Calibration's line as the card has it now ("Next set: 45 kg"), not
  // the start weight it began with (F229).
  final reason = calibrating
      ? copy.text
      : progressionReasonText(s.reason, unit, nameOf: nameOf, machine: _onMachine(exercise), assisted: s.assisted);
  final breakNote = s.breakDays != null && s.reason is! LongBreakReason ? _breakNote(s.breakDays! ~/ 7) : null;
  final rule = onHold ?? progressionRuleText(s, plan.item, unit, level: level, calibrating: calibrating);
  final cap = calibrating ? null : progressionCapText(s, unit);
  final action = copy.action;
  // Where Use by itself is (F234): only while it is off. A Beginner after
  // Undo has it on already.
  final automatic = action == SuggestionAction.use && !context.featureNow(Feature.autoApplyProgression);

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
            Text(exercise.displayName, style: TextStyle(color: p.textSecondary, fontSize: 13)),
            const SizedBox(height: AppSpacing.sm),
            Text(reason, style: body.copyWith(color: p.textPrimary)),
            if (breakNote != null) ...[const SizedBox(height: AppSpacing.xs), Text(breakNote, style: body)],
            if (s.basis.isNotEmpty) ...[
              heading(s.basis.length == 1 ? tr('Last time') : tr('Last 2 workouts')),
              for (final session in s.basis.take(2)) _BasisRow(session: session, unit: unit),
            ],
            heading(tr('How it moves')),
            Text(rule, style: body),
            if (cap != null) ...[const SizedBox(height: AppSpacing.xs), Text(cap, style: body)],
            const SizedBox(height: AppSpacing.lg),
            if (action == SuggestionAction.use) ...[
              PrimaryButton(label: tr('Use {0}', [planText]), onPressed: () => act(onUse)),
              const SizedBox(height: AppSpacing.sm),
              GlassButton(label: tr('Not today'), expand: true, onPressed: () => Navigator.pop(ctx)),
              if (automatic) ...[
                const SizedBox(height: AppSpacing.xs),
                // 48 dp tall on iOS too, which shrink-wraps a TextButton.
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    if (context.mounted) openTrainingSettings(context, focus: Feature.autoApplyProgression);
                  },
                  child: Text(tr('Use suggestions automatically')),
                ),
              ],
            ] else if (action == SuggestionAction.undo) ...[
              PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
              const SizedBox(height: AppSpacing.sm),
              GlassButton(label: tr('Undo: back to last time'), expand: true, onPressed: () => act(onUndo)),
            ] else
              PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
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
      final reps = [for (final g in groups) g.reps];
      sets = reps.toSet().length <= 1 ? plural(reps.firstOrNull ?? 0, 'rep') : tr('{0} reps', [repsText(reps)]);
    } else if (sameWeight) {
      sets = '${unit.format(groups.first.weightKg)} × ${groups.map((g) => g.reps).join(listComma)}';
    } else {
      sets = '${groups.map((g) => '${unit.format(g.weightKg, withUnit: false)} × ${g.reps}').join(listComma)} ${unit.label}';
    }
    final rated = session.lastRated;
    final feel = rated == null
        ? null
        : rated.effort != null
            ? rated.effort!.label
            : tr('RPE {0}', [formatNumber(rated.rpe!)]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              date == null ? tr('Earlier') : DateFormat.MMMEd().format(date),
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
