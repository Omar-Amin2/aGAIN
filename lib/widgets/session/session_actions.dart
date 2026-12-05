import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/rest_limits.dart';
import '../../models/exercise.dart';
import '../../models/feature.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../services/pr_service.dart';
import '../../services/rest_resolver.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/log_with_rest.dart';
import '../../state/rest_timer_controller.dart';
import '../../state/settings_controller.dart';
import '../../utils/units.dart';
import '../common.dart';
import '../feature_gate.dart';
import '../superset_tag.dart';
import '../undo_snack.dart';
import 'pr_toast.dart';
import 'set_keypad.dart';
import 'set_labels.dart';
import 'set_table.dart';
import '../../l10n/l10n.dart';

/// What the set dock's Log button and a row's ✓ share: logs [row] of
/// [item] (its current row when null), starts the rest it calls for
/// ([LogOutcome.decision], timed from the tap), and takes the rest back
/// with a message if the write fails. A set that starts no rest (the first
/// side, the last set, a drop set next) ends the rest under way: the
/// lifter is lifting again.
///
/// A set that breaks a headline record gets a heavy haptic, the PR toast
/// (H6) and an announcement; its SET cell shows the medal. A set plan's
/// "+" set says what it did against last time, in the toast and aloud
/// (F252). Logging while paused resumes the workout, which a screen reader
/// is told.
///
/// With the keypad up, what it holds typed is saved first, so the set is
/// what the keypad shows; out of range, it keeps its message and nothing is
/// logged. A keypad on the row logged then closes (F24).
Future<void> logSet(BuildContext context, SessionExercise item, {SetRowKey? row}) async {
  if (!SetKeypad.commitTyped()) return;
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController>();
  // A row's ✓ on the hold it is timing is the dock's Done: its TIME cell
  // shows the time held, so that is what it logs.
  if (row != null && c.holds.isRunning(item, row)) c.stopHold(item);
  // Null while the previous set is still saving, or for a row already
  // logged: a double tap logs once.
  final outcome = logWithRest(c, rest, item, row: row, unit: context.read<SettingsController>().workoutUnit);
  if (outcome == null) return;
  final entry = outcome.entry;
  final records = outcome.records;
  if (entry != null) {
    SetKeypad.closeOn(item, (setNumber: entry.setNumber, side: entry.side));
    final plus = PlusSetResult.of(item.target, item.slotFor(entry.setNumber, side: entry.side), entry, item.previous);
    if (records.isEmpty && outcome.recordCheck == null) {
      // A set done is the dock's real moment: firmer than a stepper's tick.
      HapticFeedback.mediumImpact();
      if (plus != null) _plusSet(context, item, entry, plus);
    } else {
      celebrateRecords(context, item, entry, records, plus: plus, check: outcome.recordCheck);
    }
    if (outcome.resumed) _announce(context, tr('Workout resumed'));
  }
  final error = await outcome.saved;
  if (error != null && context.mounted) showSnack(context, error);
}

/// A personal record [records] of [entry]: the heavy haptic, the toast and
/// the announcement (roadmap P3 item 5, H6). No banner: the toast is an
/// overlay and takes no room from the set table. The toast goes once
/// [entry] is no record any more (Undo, a swipe, a failed save). [plus] is
/// what a "+" set did, said under the record (F252).
///
/// A record that looks like a slip of the keypad ([check],
/// [ActiveSessionController.recordCheck]) is asked about instead (F267): a
/// light haptic, and the toast and the announcement say how to fix it: the
/// dock's Undo while it can still take the set back, else the set itself
/// (always for a [corrected] set, which Undo would take back whole). In an
/// exercise's first workout there are no [records] (F266), and a slip is
/// asked about alone, in the toast's lighter pill.
///
/// [controller] and [toaster] are for a caller above the workout screen's
/// providers: the screen itself.
void celebrateRecords(BuildContext context, SessionExercise item, SetEntry entry, List<PrHit> records,
    {PlusSetResult? plus,
    String? check,
    bool corrected = false,
    ActiveSessionController? controller,
    PrToaster? toaster}) {
  final c = controller ?? context.read<ActiveSessionController>();
  // Undo only while it takes back this set, asked again when the toast
  // shows: one that waits its turn (F268) can show after a newer set.
  String fixing(String check) {
    final undo = !corrected && c.undoable?.entry.id == entry.id;
    return '$check ${undo ? tr('Undo it if so.') : tr('Tap the set to fix it.')}';
  }

  final fix = check == null ? null : fixing(check);
  fix == null ? HapticFeedback.heavyImpact() : HapticFeedback.lightImpact();
  final unit = context.read<SettingsController>().workoutUnit;
  // A Beginner's lead with what was on the bar, the estimate last (F262).
  final named = PrService.toName(records, estimates: context.featureNow(Feature.strengthCharts));
  (toaster ?? context.read<PrToaster?>())?.show(context,
      exercise: item.exercise,
      records: named,
      unit: unit,
      side: entry.side,
      entryId: entry.id,
      session: c,
      note: plus == null ? null : plusSetText(plus, unit),
      check: check == null ? null : () => fixing(check));
  // A single-side set's record names its side, as the toast does.
  final side = entry.side;
  final what = side == null ? item.exercise.displayName : tr('{0}, {1}', [item.exercise.displayName, side.sideName]);
  final record = named.isEmpty ? what : tr('Personal record, {0}: {1}', [what, spokenRecord(named.first, unit)]);
  _announce(context, [record, if (plus != null) spokenPlusSet(plus, unit), ?fix].join('. '));
}

/// A "+" set that broke no record (F252): what it did, in the toast's
/// lighter pill, which takes no room from the table, and aloud. A miss
/// reads as one there, not as a set done.
void _plusSet(BuildContext context, SessionExercise item, SetEntry entry, PlusSetResult plus) {
  final unit = context.read<SettingsController>().workoutUnit;
  context.read<PrToaster?>()?.show(context,
      exercise: item.exercise,
      records: const [],
      unit: unit,
      side: entry.side,
      entryId: entry.id,
      session: context.read<ActiveSessionController>(),
      note: plusSetText(plus, unit));
  _announce(context, tr('{0}: {1}', [item.exercise.displayName, spokenPlusSet(plus, unit)]));
}

/// A logged set corrected on the keypad (F263): its medal appearing is
/// celebrated as a ✓ is ("log first, fix the reps after" is how AMRAP sets
/// are often logged), and one taken away is announced, so a screen reader
/// hears what the medal shows. Only the medal's coming or going counts: a
/// correction that adds a kind to a set already a record is not celebrated
/// again, and other sets whose medal moves with it move silently.
void celebrateCorrection(BuildContext context, SessionExercise item, SetEntry entry, {required bool wasRecord}) {
  final c = context.read<ActiveSessionController>();
  final isRecord = item.prEntryIds.contains(entry.id);
  if (!wasRecord && isRecord) {
    final check = c.recordCheck(item, entry.id, fromKg: entry.actualWeight, fromReps: entry.actualReps);
    celebrateRecords(context, item, entry, c.recordsOf(item, entry.id), check: check, corrected: true);
  } else if (wasRecord && !isRecord) {
    final name = rowName(item, (setNumber: entry.setNumber, side: entry.side), spoken: true);
    _announce(context, tr('{0}: no longer a personal record', [capitalized(name)]));
  } else if (!isRecord) {
    // An exercise's first workout, which has no records (F266): a slip
    // corrected into it is asked about all the same.
    final check = c.recordCheck(item, entry.id, fromKg: entry.actualWeight, fromReps: entry.actualReps);
    if (check != null) celebrateRecords(context, item, entry, const [], check: check, corrected: true);
  }
}

void _announce(BuildContext context, String message) {
  final view = View.maybeOf(context);
  // The app's direction: Arabic is read right to left (F270).
  if (view != null) SemanticsService.sendAnnouncement(view, message, Directionality.of(context));
}

/// The header's ⏱: a rest started by hand, which no undo stops. It is
/// [decision]'s when that starts one (`previewRest` of the exercise in
/// focus, H7), else [seconds], else the timer's default, else
/// [RestLimits.fallback]: a tap on the ⏱ always starts a rest, even where
/// the rest that applies is Off. [completable] is whether [next] can be
/// logged as it shows (the lock screen's Complete set).
void startRestByHand(
  RestTimerController rest, {
  RestDecision? decision,
  int? seconds,
  String? exercise,
  String? next,
  bool completable = true,
  Object? subject,
}) {
  restStartedBy[rest] = null;
  final planned = decision != null && decision.startsTimer;
  final byHand = [seconds, rest.defaultSeconds].whereType<int>().firstWhere((s) => s > RestLimits.off,
      orElse: () => RestLimits.fallback);
  rest.start(
    planned ? decision.seconds : byHand,
    title: exercise,
    next: next,
    completable: completable,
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
  // A rest skipped by hand goes too: its Undo would bring back this set's.
  if ((rest.isActive || rest.canResumeSkipped) && restStartedBy[rest] == undone.entry.id) {
    restStartedBy[rest] = null;
    rest.skip();
  }
  final view = View.maybeOf(context);
  if (view != null && name != null) {
    SemanticsService.sendAnnouncement(
        view, tr('Undone. {0} of {1} is to do again', [capitalized(name), undone.exercise.exercise.displayName]),
        Directionality.of(context));
  }
  final error = await undone.saved;
  if (error != null && context.mounted) showSnack(context, error);
}

/// A tap on a done set's ✓ (owner, Dec 2026): takes that set back
/// ([ActiveSessionController.unlog]); its row is to do again with what it
/// was logged with, and Undo in a snackbar logs it again. A rest it started
/// goes with it.
Future<void> unlogSet(BuildContext context, SessionExercise item, String entryId) async {
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController>();
  final messenger = ScaffoldMessenger.of(context);
  final entry = item.sets.where((s) => s.id == entryId).firstOrNull;
  if (entry == null) return;
  final row = (setNumber: entry.setNumber, side: entry.side);
  final name = capitalized(rowName(item, row));
  final undone = c.unlog(item, entryId);
  if (undone == null) return;
  HapticFeedback.selectionClick();
  if ((rest.isActive || rest.canResumeSkipped) && restStartedBy[rest] == entryId) {
    restStartedBy[rest] = null;
    rest.skip();
  }
  showUndoSnack(
    messenger,
    tr('{0} not done', [name]),
    undo: () async {
      await undone.saved;
      if (!item.isLogged(row)) c.focusRow(item, row);
      if (context.mounted && !item.isLogged(row)) await logSet(context, item, row: row);
    },
  );
  final error = await undone.saved;
  if (error != null && context.mounted) showSnack(context, error);
}

/// Takes set [setNumber] out of [item]'s table, with an Undo snackbar
/// ([showUndoSnack]) that puts it back where it was, logged or not.
void removeSetWithUndo(BuildContext context, SessionExercise item, int setNumber) {
  final c = context.read<ActiveSessionController>();
  final messenger = ScaffoldMessenger.of(context);
  final name = capitalized(setName(item, setNumber));
  final removed = c.removeSet(item, setNumber);
  if (removed == null) return;
  showUndoSnack(
    messenger,
    removed.wasLogged ? tr('{0} deleted', [name]) : tr('{0} removed', [name]),
    undo: () async {
      final error = await c.restoreSet(removed);
      if (error != null) _say(messenger, error);
    },
  );
  removed.saved.then((error) {
    if (error != null) _say(messenger, error);
  });
}

/// Takes [item] out of the workout (its ⋮ menu's Remove exercise), its
/// logged sets too, with Undo rather than a question first. The removal is
/// made real later: the exercise leaves the list at once and its sets are
/// deleted only once the snackbar closes without Undo (or at the finish),
/// so Undo puts it back exactly, at its place with its table and its sets,
/// with nothing to write.
void removeExerciseWithUndo(BuildContext context, SessionExercise item) {
  final c = context.read<ActiveSessionController>();
  final messenger = ScaffoldMessenger.of(context);
  final name = item.exercise.displayName;
  final removed = c.takeOutExercise(item);
  if (removed == null) return;
  final logged = removed.loggedSets;
  HapticFeedback.selectionClick();
  showUndoSnack(
    messenger,
    logged == 0 ? tr('Removed {0}', [name]) : tr('Removed {0} and its {1}', [name, plural(logged, 'logged set')]),
    undo: () async {
      final error = await c.restoreExercise(removed);
      if (error != null) _say(messenger, error);
    },
    commit: () async {
      final error = await c.commitRemoval(removed);
      if (error != null) _say(messenger, error);
    },
  );
}

/// "1 of 3 sets logged", or "3 sets" before the first: a card as the
/// superset sheet and the moving lines describe it.
String setsDetail(SessionExercise e) =>
    e.groups.isEmpty ? plural(e.rowCount, 'set') : tr('{0} of {1} logged', [e.groups.length, plural(e.rowCount, 'set')]);

/// The ⋮ menu's "Add to superset" (hevy-reference §2.11, logging.md §15.3):
/// "Superset Bench Press with…" lists the other exercises, those in a
/// superset with its pill (picking one makes a circuit); on a member, "Add
/// to Superset A" lists those in none. The pick and [item] become one group,
/// the one joining moved next to the other
/// ([ActiveSessionController.pairSuperset]), which a screen reader is told.
Future<void> addToSuperset(BuildContext context, SessionExercise item) async {
  final c = context.read<ActiveSessionController>();
  final candidates = c.supersetCandidates(item);
  if (candidates.isEmpty) return;
  final own = c.supersetOf(item);
  final others = [
    for (final x in c.membersOf(item))
      if (!identical(x, item)) x.exercise.displayName,
  ];
  final picked = await showSupersetSheet(
    context,
    title: own == null ? tr('Superset {0} with…', [item.exercise.displayName]) : tr('Add to {0}', [own.label]),
    message: own != null
        ? tr('Done in turn with {0}, a set of each, then rest.', [listAnd([item.exercise.displayName, ...others])])
        : candidates.any((x) => x.supersetGroup != null)
            ? tr('Done in turn, a set of each, then rest. Pick one in a superset to make a circuit.')
            : tr('Done in turn, a set of each, then rest.'),
    options: [
      for (final x in candidates) SupersetOption(exercise: x.exercise, detail: setsDetail(x), tag: c.supersetOf(x)),
    ],
  );
  if (picked == null || !context.mounted) return;
  final error = c.pairSuperset(item, candidates[picked]);
  if (error != null) {
    showSnack(context, error);
    return;
  }
  HapticFeedback.selectionClick();
  final tag = c.supersetOf(item);
  if (tag == null) return;
  _announce(context, tr('{0} are {1}', [listAnd([for (final x in c.membersOf(item)) x.exercise.displayName]), tag.label]));
}

/// The ⋮ menu's "Remove from superset": [item] leaves its group at once
/// ([ActiveSessionController.leaveSuperset]), with Undo.
void leaveSupersetWithUndo(BuildContext context, SessionExercise item) {
  final c = context.read<ActiveSessionController>();
  final change = c.leaveSuperset(item);
  if (change == null) return;
  HapticFeedback.selectionClick();
  offerSupersetUndo(ScaffoldMessenger.of(context), c, change);
}

/// "Bench Press left Superset A." with Undo, which puts the order and the
/// groups back ([ActiveSessionController.restoreSupersets]): after Remove
/// from superset, or a card dragged away from its group.
void offerSupersetUndo(ScaffoldMessengerState messenger, ActiveSessionController c, SupersetChange change) {
  showUndoSnack(
    messenger,
    change.message,
    undo: () {
      final error = c.restoreSupersets(change);
      if (error != null) _say(messenger, error);
    },
  );
}

void _say(ScaffoldMessengerState messenger, String message) {
  if (!messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Types a value into [row]: the current row's draft, or a correction to a
/// logged set, on the workout's keypad ([showSetKeypad]).
Future<void> editRowValue(
  BuildContext context,
  SessionExercise item,
  SetRowData row,
  SetField field,
) =>
    showSetKeypad(context, item: item, row: row.key, field: field);

/// This exercise's weights in the other unit (the KG header, the ⋮ menu;
/// hevy-reference §2.3): its own unit, or back to Settings' ([settings])
/// when that is the one picked. Weights stay stored in kg.
///
/// From the header ([offerUndo]), a small target a stray tap can reach, it
/// says so with Undo, which puts the exercise's unit back as it was; the
/// menu's labelled row, a screen reader's way, is only announced.
Future<void> toggleExerciseUnit(BuildContext context, Exercise exercise, WeightUnit settings,
    {bool offerUndo = false}) async {
  final now = exercise.unitOverride ?? settings;
  final next = now == WeightUnit.kg ? WeightUnit.lb : WeightUnit.kg;
  final messenger = ScaffoldMessenger.of(context);
  final store = context.read<LibraryStore>();
  final previous = exercise.unitOverride;
  final name = exercise.displayName;
  HapticFeedback.selectionClick();
  try {
    await store.setUnitOverride(exercise.id, next == settings ? null : next);
  } catch (_) {
    if (context.mounted) showSnack(context, tr('Couldn\'t change the unit. Please try again.'));
    return;
  }
  if (offerUndo) {
    showUndoSnack(
      messenger,
      next == WeightUnit.kg ? tr('{0} now in kg', [name]) : tr('{0} now in lb', [name]),
      undo: () => store.setUnitOverride(exercise.id, previous),
    );
    return;
  }
  if (context.mounted) {
    _announce(context, next == WeightUnit.kg ? tr('{0} in kilograms', [name]) : tr('{0} in pounds', [name]));
  }
}
