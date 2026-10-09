import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/rest_limits.dart';
import '../../models/set_type.dart';
import '../../services/pr_service.dart';
import '../../services/rest_resolver.dart';
import '../../state/active_session_controller.dart';
import '../../state/rest_timer_controller.dart';
import '../../state/settings_controller.dart';
import '../../utils/units.dart';
import '../../utils/validators.dart';
import '../common.dart';
import '../number_entry.dart';
import 'pr_toast.dart';
import 'set_labels.dart';
import 'set_table.dart';

/// The entry whose log started the rest now running, per rest timer, so
/// undoing that log stops its rest and never one started by hand.
final _restStartedBy = Expando<String>('restStartedBy');

/// What the set dock's Log button and a row's ✓ share: logs [row] of
/// [item] (its current row when null), starts the rest it calls for
/// ([LogOutcome.decision], timed from the tap), and takes the rest back
/// with a message if the write fails. A set that starts no rest (the first
/// side, the last set, a drop set next) ends the rest under way: the
/// lifter is lifting again.
///
/// A set that breaks a headline record gets a heavy haptic, the PR toast
/// (H6) and an announcement; its SET cell shows the medal. Logging while
/// paused resumes the workout, which a screen reader is told.
Future<void> logSet(BuildContext context, SessionExercise item, {SetRowKey? row}) async {
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController>();
  // Null while the previous set is still saving, or for a row already
  // logged: a double tap logs once.
  final outcome = row == null ? c.logNext(item) : c.logRow(item, row);
  if (outcome == null) return;
  final entry = outcome.entry;
  final records = outcome.records;
  if (entry != null) {
    if (records.isEmpty) {
      HapticFeedback.lightImpact();
    } else {
      _celebrate(context, item, records);
    }
    if (outcome.resumed) _announce(context, 'Workout resumed');
  }
  final decision = outcome.decision;
  final started = entry != null && decision != null && decision.startsTimer;
  if (started) {
    rest.start(
      decision.seconds,
      // From the tap, not from when the write or this frame got here.
      startedAt: entry.loggedAt,
      title: item.exercise.name,
      next: c.nextUpLabel(context.read<SettingsController>().unit),
      decision: decision,
      subject: item,
    );
    _restStartedBy[rest] = entry.id;
  } else if (entry != null) {
    // Single-side sets go straight to the other side, rest after both.
    rest.skip();
  }
  final error = await outcome.saved;
  if (error != null && context.mounted) {
    if (started && _restStartedBy[rest] == entry.id) rest.skip();
    showSnack(context, error);
  }
}

/// A personal record: the heavy haptic, the toast and the announcement
/// (roadmap P3 item 5, H6). No banner: the toast is an overlay and takes no
/// room from the set table.
void _celebrate(BuildContext context, SessionExercise item, List<PrHit> records) {
  HapticFeedback.heavyImpact();
  final unit = context.read<SettingsController>().unit;
  context.read<PrToaster?>()?.show(context, exercise: item.exercise, records: records, unit: unit);
  _announce(context, 'Personal record, ${item.exercise.name}: ${spokenRecord(records.first, unit)}');
}

void _announce(BuildContext context, String message) {
  final view = View.maybeOf(context);
  if (view != null) SemanticsService.sendAnnouncement(view, message, TextDirection.ltr);
}

/// The header's ⏱: a rest started by hand, which no undo stops. It is
/// [decision]'s when that starts one (`previewRest` of the exercise in
/// focus, H7), else [seconds], else the timer's default, else
/// [RestLimits.fallback]: a tap on the ⏱ always starts a rest, even where
/// the rest that applies is Off.
void startRestByHand(
  RestTimerController rest, {
  RestDecision? decision,
  int? seconds,
  String? exercise,
  String? next,
  Object? subject,
}) {
  _restStartedBy[rest] = null;
  final planned = decision != null && decision.startsTimer;
  final byHand = [seconds, rest.defaultSeconds].whereType<int>().firstWhere((s) => s > RestLimits.off,
      orElse: () => RestLimits.fallback);
  rest.start(
    planned ? decision.seconds : byHand,
    title: exercise,
    next: next,
    decision: planned ? decision : null,
    subject: subject,
  );
}

/// The set-type sheet's choice: changes set [setNumber] of [item] to
/// [type]. Making the current row a drop set skips the rest under way, as
/// drop sets are done straight after their parent set.
Future<void> changeSetType(BuildContext context, SessionExercise item, int setNumber, SetType type) async {
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController>();
  if (rest.isActive && c.typeChangeSkipsRest(item, setNumber, type)) rest.skip();
  final error = await c.setSetType(item, setNumber, type);
  if (error != null && context.mounted) showSnack(context, error);
}

/// The set dock's Undo: takes back the set just logged
/// ([ActiveSessionController.undoLastLog]) and the rest its log started,
/// and tells a screen reader which set is to do again.
Future<void> undoLastLog(BuildContext context) async {
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController>();
  final last = c.undoable;
  // Named before it goes: the label follows the row's type.
  final name = last == null
      ? null
      : rowName(last.exercise, (setNumber: last.entry.setNumber, side: last.entry.side), spoken: true);
  final undone = c.undoLastLog();
  if (undone == null) return;
  HapticFeedback.selectionClick();
  if (rest.isActive && _restStartedBy[rest] == undone.entry.id) {
    _restStartedBy[rest] = null;
    rest.skip();
  }
  final view = View.maybeOf(context);
  if (view != null && name != null) {
    SemanticsService.sendAnnouncement(
        view, 'Undone. ${capitalized(name)} of ${undone.exercise.exercise.name} is to do again', TextDirection.ltr);
  }
  final error = await undone.saved;
  if (error != null && context.mounted) showSnack(context, error);
}

/// Takes set [setNumber] out of [item]'s table, with an Undo snackbar.
void removeSetWithUndo(BuildContext context, SessionExercise item, int setNumber) {
  final c = context.read<ActiveSessionController>();
  final messenger = ScaffoldMessenger.of(context);
  final name = capitalized(setName(item, setNumber));
  final removed = c.removeSet(item, setNumber);
  if (removed == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(removed.wasLogged ? '$name deleted' : '$name removed'),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          final error = await c.restoreSet(removed);
          if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
        },
      ),
    ));
  removed.saved.then((error) {
    if (error == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error)));
  });
}

/// Types a value into [row]: the current row's draft, or a correction to a
/// logged set.
Future<void> editRowValue(
  BuildContext context,
  SessionExercise item,
  SetRowData row,
  SetField field,
  WeightUnit unit,
) async {
  final c = context.read<ActiveSessionController>();
  final entry = row.entry;
  final String? error;
  if (field == SetField.weight) {
    final initial = unit.fromKg(row.values.weightKg);
    final value = await showNumberEntry(
      context,
      title: entry == null ? 'Weight' : 'Weight, ${row.name}',
      initial: initial,
      kind: NumberKind.decimal,
      min: 0,
      max: Validators.maxWeight,
      suffix: unit.label,
    );
    // The untouched value comes back as is; converting it would drift in lb.
    if (value == null || value == initial) return;
    final kg = unit.toKg(value.toDouble());
    if (entry == null) {
      c.updateDraft(item, weight: kg, row: row.key);
      return;
    }
    error = await c.correctSet(item, entry.id, weightKg: kg);
  } else {
    final value = await showNumberEntry(
      context,
      title: entry == null ? 'Reps' : 'Reps, ${row.name}',
      initial: row.values.reps,
      kind: NumberKind.integer,
      min: 1,
      max: Validators.maxCount,
    );
    if (value == null || value == row.values.reps) return;
    if (entry == null) {
      c.updateDraft(item, reps: value.toInt(), row: row.key);
      return;
    }
    error = await c.correctSet(item, entry.id, reps: value.toInt());
  }
  if (error != null && context.mounted) showSnack(context, error);
}
