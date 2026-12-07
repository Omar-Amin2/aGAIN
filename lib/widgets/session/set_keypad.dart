import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/training_limits.dart';
import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/set_entry.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../../utils/validators.dart';
import '../barbell.dart';
import '../common.dart';
import '../effort_picker.dart';
import 'session_actions.dart';
import 'set_labels.dart';
import 'set_table.dart';
import '../../l10n/l10n.dart';

/// The workout's keypad (roadmap P8, hevy-reference §2.19: Strong's custom
/// keypad beats Hevy's system one): digits, ".", ⌫, −/+ the field's step,
/// Next (weight → reps → the next row) and Hide, with the plates of a
/// barbell weight above the keys, and an RPE key on a logged set or the
/// current one. A hardware keyboard types into it too (a tablet's).
///
/// It opens on [field] of [row] of [item] and edits rows in place: a row
/// not logged yet keeps the values as its draft
/// ([ActiveSessionController.updateDraft]); a logged one is corrected
/// ([ActiveSessionController.correctSet]). The first key typed replaces
/// the value (55, then 6 0, gives 60, never 5560); a value out of range
/// stays with a message, and Next and Hide keep the last good one. The
/// dock's Log and a row's ✓ save what it holds typed before they log
/// ([SetKeypad.commitTyped]), and close it once its row is logged.
Future<void> showSetKeypad(
  BuildContext context, {
  required SessionExercise item,
  required SetRowKey row,
  required SetField field,
}) {
  final c = context.read<ActiveSessionController>();
  Widget keypad(BuildContext _, {VoidCallback? close}) => ChangeNotifierProvider.value(
        value: c,
        child: SetKeypad(key: ValueKey((item, row, field)), item: item, row: row, field: field, close: close),
      );
  // In the workout it sits over the screen without blocking it (owner, 12
  // Oct): the list still scrolls, and a tap on another value moves the
  // keypad there. Where there is no Scaffold (tests of the keypad alone) it
  // is a sheet. On a tablet it is as wide as the dock under it.
  if (Scaffold.maybeOf(context) != null) {
    // Built after this returns, so the keypad's close finds its controller.
    late final PersistentBottomSheetController sheet;
    sheet = showBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      constraints: const BoxConstraints(maxWidth: kDockMaxWidth),
      builder: (context) => keypad(context, close: () => sheet.close()),
    );
    return sheet.closed;
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // The row stays readable above it: the sheet dims nothing.
    barrierColor: Colors.black.withValues(alpha: 0.08),
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: kDockMaxWidth),
    builder: keypad,
  );
}

/// The keypad's body ([showSetKeypad]), public for tests.
class SetKeypad extends StatefulWidget {
  const SetKeypad({super.key, required this.item, required this.row, required this.field, this.close});

  final SessionExercise item;
  final SetRowKey row;
  final SetField field;

  /// Closes the workout's sheet it is in ([showSetKeypad]). A pop would
  /// close whatever is on top of the workout instead, such as a question
  /// opened while it saved. Null in a modal sheet.
  final VoidCallback? close;

  /// Each key's height: a 48 dp target with room to spare. Fixed, as the
  /// phone's own number pads are, so large text never makes the keypad
  /// taller than the screen (F278); the label shrinks to fit instead.
  static const keyHeight = 52.0;

  /// The largest text in it: 1.5×, not the app's 2.0, like the big
  /// numerals elsewhere (the summary's hero numbers don't scale at all).
  static const maxTextScale = 1.5;

  /// Whether a keypad is up. Counted, since the next keypad opens before the
  /// one it replaces is gone.
  static bool get isOpen => _open > 0;
  static int _open = 0;

  /// The newest keypad: the one Log and ✓ save and close ([commitTyped],
  /// [closeOn]). A keypad being replaced lives on while it closes.
  static _SetKeypadState? _newest;

  /// Tells the workout around the keypad when it opens or closes, moves to
  /// another row, takes its height, or starts or stops holding typed
  /// digits ([isOpen], [cover], [editing], [typingInto]): the bar folds the
  /// dock under it and the list makes room above it (F24). Told after the
  /// frame when a frame is being built or torn down.
  static final Listenable changes = _changes;
  static final _changes = _Changes();

  static void _tell() {
    final binding = SchedulerBinding.instance;
    switch (binding.schedulerPhase) {
      case SchedulerPhase.idle || SchedulerPhase.postFrameCallbacks:
        _changes.notify();
      case _:
        binding.addPostFrameCallback((_) => _changes.notify());
    }
  }

  /// How tall the keypad up now is, over the workout's bottom bar: room the
  /// list leaves at its end ([SetKeypadRoom]); 0 with none.
  static double get cover => _newest?._height ?? 0;

  /// Whether the newest keypad is on [row] of the set [token] names
  /// ([SessionExercise.rowToken]), for the set table's outline: the row
  /// being typed into need not be the current one (Next never makes a row
  /// current, F163).
  static bool editing(Object token, Side? side) {
    final k = _newest;
    return k != null && k._row.side == side && identical(k.widget.item.rowToken(k._row.setNumber), token);
  }

  /// Whether the newest keypad holds digits typed into [row] of [item]
  /// that are not saved yet: the folded dock's Log leaves out the values it
  /// would log, which would read otherwise until they are.
  static bool typingInto(SessionExercise item, SetRowKey row) {
    final k = _newest;
    return k != null && k._typed != null && identical(k.widget.item, item) && k._row == row;
  }

  /// Saves what the newest keypad holds typed, before the dock's Log, a
  /// row's ✓ or Start hold goes on (F24): what they log is what the keypad
  /// shows. False, with the keypad's message, when the value is out of
  /// range; then nothing is to be logged. The write is made at once (a
  /// row's draft, or a logged set's correction in memory), so the log
  /// right after reads it.
  static bool commitTyped() {
    final k = _newest;
    return k == null || !k.mounted || k._commitNow();
  }

  /// Closes the newest keypad if it is on [row] of [item], just logged: the
  /// dock opens again with Undo and the effort row on the set just done
  /// ("log, then rate", owner, 12 Oct). It never moves on to the next row,
  /// which would close the Undo window (`focusRow`).
  static void closeOn(SessionExercise item, SetRowKey row) {
    final k = _newest;
    if (k != null && k.mounted && identical(k.widget.item, item) && k._row == row) k._close();
  }

  /// Puts the newest keypad away as its Hide key does: the dock's ⌃ under it,
  /// and Finish, which waits for it before it asks anything. Done once what it
  /// held typed is saved and it has started to go; false when that is out of
  /// range: it stays up with its message.
  static Future<bool> hide() async {
    final k = _newest;
    if (k == null || !k.mounted) return true;
    return k._hide();
  }

  @override
  State<SetKeypad> createState() => _SetKeypadState();
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Room at the end of the workout's list for the keypad up over it
/// ([SetKeypad.cover]): the last card's rows still scroll up above it.
/// Nothing while no keypad is up.
class SetKeypadRoom extends StatelessWidget {
  const SetKeypadRoom({super.key});

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: SetKeypad.changes, builder: (_, _) => SizedBox(height: SetKeypad.cover));
}

class _SetKeypadState extends State<SetKeypad> {
  late SetRowKey _row = widget.row;
  late SetField _field = widget.field;

  /// What has been typed into [_field]; null shows the stored value.
  String? _typed;
  String? _error;

  // Held from the tree so a sheet closing can still save (dispose).
  late ActiveSessionController _c;
  late LibraryStore _library;
  late SettingsController _settings;

  /// Takes a hardware keyboard's keys (F285): focused when it opens, and
  /// again after a tap on its background or the list's, which let go of it.
  final _focus = FocusNode(debugLabel: 'SetKeypad');

  /// Its height once laid out ([SetKeypad.cover]): the one it replaces',
  /// until then, so the list's end doesn't jump as the keypad moves.
  double _height = 0;

  /// What [SetKeypad.changes] last told: its height, row and whether it
  /// held typed digits.
  (double, SetRowKey, bool)? _told;

  /// Its row is to be brought into view above it, once the screen has
  /// made room ([_reveal]).
  bool _revealPending = true;

  /// Hide or a log closed it: in a modal sheet a second pop would close the
  /// workout.
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    SetKeypad._open++;
    _height = SetKeypad._newest?._height ?? 0;
    SetKeypad._newest = this;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c = context.read<ActiveSessionController>();
    _library = context.read<LibraryStore>();
    _settings = context.read<SettingsController>();
  }

  /// A keypad swiped down or closed by a tap elsewhere keeps what was typed,
  /// as Next and Hide do (owner, 12 Oct: "writing weights doesn't save
  /// automatically"). A value out of range is dropped, as Hide would refuse it.
  @override
  void dispose() {
    final t = _typed;
    if (t != null) {
      final (value, problem) = _parse(t);
      final field = _field;
      // After this frame: the controller notifies, and the tree is locked now.
      if (value != null && problem == null) Future.microtask(() => _write(field, value));
    }
    SetKeypad._open--;
    if (identical(SetKeypad._newest, this)) SetKeypad._newest = null;
    SetKeypad._tell();
    _focus.dispose();
    super.dispose();
  }

  Exercise get _exercise => _library.find(widget.item.exercise.id) ?? widget.item.exercise;

  WeightUnit get _unit => _exercise.unitOverride ?? _settings.workoutUnit;

  SetEntry? get _entry => widget.item.entryFor(_row);

  /// The fields of a row of this exercise, in Next's order.
  List<SetField> get _fields {
    final ex = _exercise;
    final columns = SetTable.columnsFor(ex.tracking, _unit, (weight: 64, reps: 52),
        showWeight: !ex.tracking.weightIsOptional || widget.item.addedWeightShown || _values.weightKg > 0);
    return [for (final col in columns) col.field];
  }

  RowValues get _values {
    final e = _entry;
    if (e != null) {
      return (
        reps: e.actualReps,
        weightKg: e.actualWeight,
        seconds: e.durationSeconds ?? 0,
        metres: e.distanceM ?? 0,
      );
    }
    final seed = _c.rowValues(widget.item, _row, exercise: _exercise);
    return (reps: seed.reps, weightKg: seed.weightKg, seconds: seed.seconds, metres: seed.metres);
  }

  // ---- Values as typed text ----

  String _shown(SetField f) {
    final v = _values;
    return switch (f) {
      SetField.weight => formatNumber(_unit.fromKg(v.weightKg)),
      SetField.reps => '${v.reps}',
      SetField.time => formatClock(v.seconds),
      SetField.distance => formatDistanceValue(v.metres, _unit),
    };
  }

  /// [_typed] as [_field] reads it; for a time, digits fill the clock from
  /// the right ("130" is 1:30).
  String get _display {
    final t = _typed;
    if (t == null) return _shown(_field);
    if (_field != SetField.time) return t.isEmpty ? '0' : t;
    return formatClock(_secondsOf(t));
  }

  static int _secondsOf(String digits) {
    if (digits.isEmpty) return 0;
    final d = digits.padLeft(6, '0');
    final h = int.parse(d.substring(0, d.length - 4));
    final m = int.parse(d.substring(d.length - 4, d.length - 2));
    final s = int.parse(d.substring(d.length - 2));
    return h * 3600 + m * 60 + s;
  }

  bool get _decimal => _field == SetField.weight || _field == SetField.distance;

  int get _maxHold => _exercise.tracking == ExerciseTracking.cardio
      ? ExerciseTracking.maxDurationSeconds
      : ActiveSessionController.maxHoldSeconds;

  void _key(String k) {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      var t = _typed ?? '';
      if (k == '.') {
        if (!_decimal || t.contains('.')) return;
        t = t.isEmpty ? '0.' : '$t.';
      } else if (_field == SetField.time) {
        if (t.length >= 6 || (t.isEmpty && k == '0')) {
          _typed = t;
          return;
        }
        t = '$t$k';
      } else {
        final limit = _field == SetField.reps ? 3 : 7;
        if (t.replaceAll('.', '').length >= limit) return;
        final dot = t.indexOf('.');
        if (dot >= 0 && t.length - dot > 2) return;
        t = t == '0' ? k : '$t$k';
      }
      _typed = t;
    });
  }

  void _backspace() {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      final t = _typed ?? _rawOf(_field);
      _typed = t.isEmpty ? '' : t.substring(0, t.length - 1);
    });
  }

  /// The stored value as keys would have typed it, for ⌫ on it.
  String _rawOf(SetField f) {
    if (f != SetField.time) return _shown(f);
    final s = _values.seconds;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    final text = '${h > 0 ? '$h' : ''}${h > 0 ? m.toString().padLeft(2, '0') : (m > 0 ? '$m' : '')}'
        '${sec.toString().padLeft(m > 0 || h > 0 ? 2 : 1, '0')}';
    return text == '0' ? '' : text;
  }

  /// The field's −/+ step: the weight's, as the dock's
  /// ([TrainingLimits.nudge]: a 2 kg rack, a 5 kg pin, a bar's 2.5 kg), a
  /// rep, 5 s for a hold and a minute for a run, 0.1 km or mi. From what is
  /// typed when it is a value (62.5, then +, is 65), else from the value
  /// stored.
  void _step(int direction) {
    HapticFeedback.selectionClick();
    final v = _values;
    final t = _typed;
    final (num? typed, String? problem) = t == null ? (null, null) : _parse(t);
    num from(num stored) => problem == null ? typed ?? stored : stored;
    final num next = switch (_field) {
      SetField.weight => _unit.fromKg(TrainingLimits.nudge(
          _exercise, _unit, _unit.toKg(from(_unit.fromKg(v.weightKg)).toDouble()), direction,
          prefs: context.read<TrainingProfile>().steps)),
      SetField.reps => math.max(1, from(v.reps) + direction),
      SetField.time => math.max(
          1, from(v.seconds) + direction * (_exercise.tracking == ExerciseTracking.cardio ? 60 : 5)),
      SetField.distance =>
        math.max(0.0, ((from(distanceIn(v.metres, _unit)) + direction * 0.1) * 10).round() / 10),
    };
    setState(() {
      _typed = null;
      _error = null;
    });
    _write(_field, next);
  }

  /// Saves what was typed in [_field]; false (with a message) when it is
  /// out of range.
  Future<bool> _commit() async {
    final t = _typed;
    if (t == null) return true;
    final (value, problem) = _parse(t);
    if (problem != null) {
      setState(() => _error = problem);
      SemanticsService.sendAnnouncement(View.of(context), problem, Directionality.of(context));
      return false;
    }
    setState(() => _typed = null);
    // Nothing typed keeps the old value.
    return value == null ? true : _write(_field, value);
  }

  /// [_commit] for a log that goes on at once ([SetKeypad.commitTyped]):
  /// whether the value typed is in range. Its writes are made before its
  /// first await.
  bool _commitNow() {
    final t = _typed;
    final ok = t == null || _parse(t).$2 == null;
    _commit().ignore();
    return ok;
  }

  /// [t] typed into [_field]: its value (null when nothing was typed) or
  /// why it is out of range.
  (num?, String?) _parse(String t) {
    if (t.isEmpty || t == '.') return (null, null);
    final num value;
    String? problem;
    switch (_field) {
      case SetField.weight:
        value = Validators.parseDouble(t) ?? -1;
        if (value < 0) problem = tr('Enter a number');
        if (value > Validators.maxWeight) problem = tr('Too large');
      case SetField.reps:
        value = int.tryParse(t) ?? 0;
        if (value < 1) problem = tr('At least 1 rep');
        if (value > Validators.maxCount) problem = tr('At most {0} reps', [Validators.maxCount]);
      case SetField.time:
        value = _secondsOf(t);
        if (value < 1) problem = tr('At least 1 second');
        if (value > _maxHold) problem = _maxHold > 10800 ? tr('At most 24 hours') : tr('At most 3 hours');
      case SetField.distance:
        value = Validators.parseDouble(t) ?? -1;
        if (value < 0) problem = tr('Enter a number');
        if (metersFrom(value.toDouble(), _unit) > ExerciseTracking.maxDistanceM) problem = tr('At most 1,000 km');
    }
    return (value, problem);
  }

  /// Writes [value] (in the field's display unit) to the row.
  Future<bool> _write(SetField f, num value) async {
    final item = widget.item;
    final unit = _unit;
    final double? kg = f == SetField.weight ? unit.toKg(value.toDouble()) : null;
    // The value as stored, untouched, comes back as it was: converting it
    // would drift in lb.
    if (f == SetField.weight && value == unit.fromKg(_values.weightKg)) return true;
    final reps = f == SetField.reps ? value.toInt() : null;
    final seconds = f == SetField.time ? value.toInt() : null;
    final metres = f == SetField.distance ? metersFrom(value.toDouble(), unit) : null;
    final entry = _entry;
    if (entry == null) {
      _c.updateDraft(item,
          reps: reps, weight: kg, seconds: seconds, metres: metres, exercise: _exercise, row: _row);
      return true;
    }
    final wasRecord = item.prEntryIds.contains(entry.id);
    final error = await _c.correctSet(item, entry.id, reps: reps, weightKg: kg, seconds: seconds, metres: metres);
    if (!mounted) return error == null;
    if (error != null) {
      setState(() => _error = error);
      return false;
    }
    celebrateCorrection(context, item, entry, wasRecord: wasRecord);
    setState(() {});
    return true;
  }

  /// Next: the row's next field, else the first field of the card's next
  /// row, else Hide. On the first side of a set still to do it is Done
  /// ([_beforeOtherSide]). The next row is not made current (F163): the
  /// dock's Log keeps the set it showed, so a Next tapped from habit never
  /// changes the set Log saves, and a row typed ahead keeps its values as its
  /// draft.
  Future<void> _next() async {
    if (!await _commit() || !mounted) return;
    final fields = _fields;
    final i = fields.indexOf(_field);
    if (i >= 0 && i < fields.length - 1) {
      setState(() => _field = fields[i + 1]);
      return;
    }
    final ex = _exercise;
    final rows = widget.item.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    if (_beforeOtherSide(rows)) {
      _hide();
      return;
    }
    final at = rows.indexOf(_row);
    final after = at < 0 ? const <SetRowKey>[] : rows.skip(at + 1);
    final nextRow = after.where((r) => !widget.item.isLogged(r)).firstOrNull ?? after.firstOrNull;
    if (nextRow == null) {
      _hide();
      return;
    }
    setState(() {
      _row = nextRow;
      _field = _fields.first;
      _revealPending = true;
    });
  }

  /// [_row] is the first side of its set, still to do, with the other side
  /// next in [rows]. Next would make that side current, still showing its
  /// own numbers, and the dock's Log would log it in place of the side just
  /// typed (F243). So the last field's key is Done there: the dock stays on
  /// the side typed, and the other side copies it once it is logged.
  bool _beforeOtherSide(List<SetRowKey> rows) {
    if (_row.side == null || widget.item.isLogged(_row)) return false;
    final i = rows.indexOf(_row);
    if (i < 0 || i + 1 >= rows.length) return false;
    final next = rows[i + 1];
    return next.setNumber == _row.setNumber && next.side != _row.side && !widget.item.isLogged(next);
  }

  Future<bool> _hide() async {
    if (!await _commit()) return false;
    if (mounted) _close();
    return true;
  }

  /// Closes its own sheet, never what is on top of it. In the workout that is
  /// the sheet's controller: closing a sheet already going (swiped down, or
  /// replaced by the next keypad) does nothing. In a modal sheet it pops only
  /// while that sheet is the top route.
  void _close() {
    if (_closing || !mounted) return;
    final close = widget.close;
    if (close != null) {
      _closing = true;
      close();
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  /// What the RPE key rates: [_row]'s set once logged. On the current row
  /// still to do, the pick its Log takes, as the dock's effort row does (for
  /// the Undo window after a log, that set: "log, then rate" never lands on
  /// the next set). Null on any other row still to do: the controller keeps
  /// one pick per exercise, for the row Log will log.
  ({SessionExercise item, String? entryId, SetRowKey? pending, String name})? get _rateTarget {
    final item = widget.item;
    final entry = _entry;
    if (entry != null) return (item: item, entryId: entry.id, pending: null, name: rowName(item, _row));
    if (!identical(_c.focusedExercise, item) || _c.currentRowOf(item, exercise: _exercise) != _row) return null;
    final last = _c.undoable;
    if (last != null) {
      final name = rowName(last.exercise, (setNumber: last.entry.setNumber, side: last.entry.side));
      return (
        item: last.exercise,
        entryId: last.entry.id,
        pending: null,
        name: identical(last.exercise, item) ? name : tr('{0} of {1}', [name, last.exercise.exercise.displayName]),
      );
    }
    return (item: item, entryId: null, pending: _row, name: rowName(item, _row));
  }

  Future<void> _rate() async {
    final target = _rateTarget;
    if (target == null) return;
    final scale = _settings.effortScale;
    final c = _c;
    await showGlassSheet<void>(
      context,
      builder: (ctx) => _RateSheet(
          controller: c,
          item: target.item,
          entryId: target.entryId,
          pending: target.pending,
          scale: scale,
          setName: target.name),
    );
    if (mounted) setState(() {});
  }

  /// A hardware keyboard's keys (F285), while the keypad itself has the
  /// focus: a key of its own that a keyboard's Tab reached keeps Enter and
  /// Space. Shortcuts with Ctrl, Cmd or Alt go on to the app and the system,
  /// but Cmd+. hides it (an iPad's keyboard has no Esc). Shift+Tab leaves it.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_focus.hasPrimaryFocus || event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final character = event.character;
    void Function()? action;
    if (keyboard.isMetaPressed && key == LogicalKeyboardKey.period) {
      action = _hide;
    } else if (keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.escape) {
      action = _hide;
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        (key == LogicalKeyboardKey.tab && !keyboard.isShiftPressed)) {
      action = _next;
    } else if (key == LogicalKeyboardKey.backspace) {
      action = _backspace;
    } else if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.numpadAdd || character == '+') {
      action = () => _step(1);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.numpadSubtract ||
        key == LogicalKeyboardKey.minus ||
        character == '-') {
      action = () => _step(-1);
    } else if (key == LogicalKeyboardKey.period ||
        key == LogicalKeyboardKey.comma ||
        key == LogicalKeyboardKey.numpadDecimal ||
        character == '٫') {
      action = () => _key('.');
    } else if (_digitOf(key, character) case final digit?) {
      action = () => _key(digit);
    }
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  static const _digitKeys = [
    LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
  ];
  static const _numpadKeys = [
    LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3,
    LogicalKeyboardKey.numpad4, LogicalKeyboardKey.numpad5, LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7,
    LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
  ];

  /// The digit a key types: by the character it gives, Arabic-Indic too
  /// (an Arabic layout on iOS may send ٣ rather than digit3), else by the
  /// key when it gives none.
  static String? _digitOf(LogicalKeyboardKey key, String? character) {
    if (character != null && character.isNotEmpty) {
      if (character.length != 1) return null;
      final u = character.codeUnitAt(0);
      if (u >= 0x30 && u <= 0x39) return character;
      if (u >= 0x660 && u <= 0x669) return '${u - 0x660}';
      if (u >= 0x6F0 && u <= 0x6F9) return '${u - 0x6F0}';
      return null;
    }
    final d = _digitKeys.indexOf(key);
    if (d >= 0) return '$d';
    final n = _numpadKeys.indexOf(key);
    return n >= 0 ? '$n' : null;
  }

  /// A tap on the list's background lets go of the focus (the app's
  /// KeyboardDismissScope): the keypad takes it back after the frame, so a
  /// keyboard keeps typing into it. Not from a text field, nor while a sheet
  /// over the workout has it.
  void _focusChanged(bool focused) {
    if (focused) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || _focus.hasFocus) return;
      if (FocusManager.instance.primaryFocus is FocusScopeNode && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _focus.requestFocus();
      }
    });
  }

  /// After each layout: tells the screen when the keypad's height, row or
  /// typing changed ([SetKeypad.changes]); once that has settled (the dock
  /// folded, the list's end grown), brings its row into view above it.
  void _afterLayout(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject();
    final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
    final told = (height, _row, _typed != null);
    if (told != _told) {
      _told = told;
      _height = height;
      if (identical(SetKeypad._newest, this)) SetKeypad._tell();
      // The bar and the list change in the frame this asks for.
      WidgetsBinding.instance.addPostFrameCallback(_afterLayout);
      return;
    }
    if (_revealPending) {
      _revealPending = false;
      _reveal();
    }
  }

  /// Scrolls the workout's list so the set being typed into shows between
  /// its top and the keypad, when it is out of view or under the keypad
  /// (F24); nothing moves when it shows already. The card is the list's
  /// own `GlobalObjectKey(item)`, its set's lines the table's
  /// `ObjectKey(rowToken)`.
  void _reveal() {
    final item = widget.item;
    final card = GlobalObjectKey(item).currentContext;
    if (card == null || !identical(SetKeypad._newest, this)) return;
    final token = ObjectKey(item.rowToken(_row.setNumber));
    RenderBox? set;
    void visit(Element el) {
      if (set != null) return;
      if (el.widget.key == token) {
        final r = el.findRenderObject();
        if (r is RenderBox && r.attached && r.hasSize) set = r;
        return;
      }
      el.visitChildren(visit);
    }

    (card as Element).visitChildren(visit);
    final box = set;
    final viewport = box == null ? null : RenderAbstractViewport.maybeOf(box);
    final scrollable = Scrollable.maybeOf(card);
    if (box == null || viewport == null || scrollable == null) return;
    final position = scrollable.position;
    // The bar's height is the list's own bottom padding; the keypad is on it.
    final visible = position.viewportDimension - MediaQuery.paddingOf(card).bottom - SetKeypad.cover;
    final top = viewport.getOffsetToReveal(box, 0).offset;
    final bottom = top + box.size.height;
    double target;
    if (bottom > position.pixels + visible) {
      target = bottom + AppSpacing.sm - visible;
    } else if (top < position.pixels) {
      target = top - AppSpacing.sm;
    } else {
      return;
    }
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - position.pixels).abs() < 1) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  Future<void> _select(SetField f) async {
    if (f == _field) return;
    if (!await _commit() || !mounted) return;
    setState(() => _field = f);
  }

  /// The natural heights of the keypad's parts, inside its padding: the
  /// caption with Hide, the field chips, the plate line, and the keys.
  static const _captionHeight = 48.0;
  static const _chipHeight = _FieldChip.height;
  static const _lineHeight = 22.0;
  static const _keysHeight = 4 * (SetKeypad.keyHeight + 6);

  /// What the keypad leaves the screen above it at least, before it gives
  /// up its caption (Hide goes beside the chips) and then its plate line:
  /// the workout's header and three set rows, on a small phone (F24).
  static const _roomAbove = 240.0;

  @override
  Widget build(BuildContext context) {
    // Rebuild with the row's values as they change.
    context.watch<ActiveSessionController>();
    WidgetsBinding.instance.addPostFrameCallback(_afterLayout);
    final p = context.palette;
    return Focus(
      focusNode: _focus,
      includeSemantics: false,
      onKeyEvent: _onKey,
      onFocusChange: _focusChanged,
      // A tap on its background keeps the keyboard typing into it, and never
      // reaches the app's KeyboardDismissScope behind it.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _focus.requestFocus,
        child: Container(
          decoration: BoxDecoration(
            color: Color.alphaBlend(p.glassFillStrong, p.base),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadii.lg)),
            border: Border(top: BorderSide(color: p.glassBorder)),
          ),
          padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md,
              AppSpacing.sm + MediaQuery.viewPaddingOf(context).bottom),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: SetKeypad.maxTextScale,
            child: LayoutBuilder(builder: _body),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, BoxConstraints constraints) {
    final p = context.palette;
    final ex = _exercise;
    final unit = _unit;
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final name = capitalized(rowName(widget.item, _row));
    final barbell = ex.equipmentType == 'Barbell' && _field == SetField.weight && ex.tracking.usesWeight;
    final typedKg = _field == SetField.weight && _typed != null
        ? unit.toKg(Validators.parseDouble(_typed!) ?? 0)
        : _values.weightKg;
    final fields = _fields;
    final last = fields.indexOf(_field) == fields.length - 1;
    final rows = widget.item.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    final lastRow = rows.isEmpty || rows.last == _row || _beforeOtherSide(rows);
    // A small phone, a rest running, large text in the bar, a window in
    // landscape: the caption goes first (Hide beside the chips, the set's
    // name on the plate line), then the plate line unless it has a message,
    // and only then do the keys scroll (F278), Hide always in view.
    final room = constraints.maxHeight;
    const full = _captionHeight + _chipHeight + _lineHeight + _keysHeight;
    final compact = room - full < _roomAbove;
    final line = !compact || _error != null || room >= full - _captionHeight;

    String label(SetField f) => switch (f) {
          SetField.weight => switch (ex.tracking) {
              ExerciseTracking.assisted => tr('Assistance ({0})', [unit.label]),
              ExerciseTracking.weightReps => tr('Weight ({0})', [unit.label]),
              _ => tr('Added ({0})', [unit.label]),
            },
          SetField.reps => tr('Reps'),
          SetField.time => tr('Time'),
          SetField.distance => tr('Distance ({0})', [distanceUnitLabel(unit)]),
        };

    Widget key(String text, {VoidCallback? onTap, String? semantic, IconData? icon, bool accent = false}) {
      final enabled = onTap != null;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Semantics(
            button: true,
            enabled: enabled,
            label: semantic ?? text,
            excludeSemantics: true,
            onTap: onTap,
            child: Material(
              color: accent ? p.primary : p.glassFill,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                onTap: onTap,
                child: SizedBox(
                  height: SetKeypad.keyHeight,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: icon != null
                          // The ⌫ points left in Arabic too: the number it
                          // edits reads left to right.
                          ? Icon(icon,
                              textDirection: TextDirection.ltr,
                              color: accent ? p.onPrimary : (enabled ? p.textPrimary : p.textDisabled))
                          : Text(
                              text,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: accent ? p.onPrimary : (enabled ? p.textPrimary : p.textDisabled),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final steps = context.select<TrainingProfile, StepPrefs>((t) => t.steps);
    final stepName = switch (_field) {
      SetField.weight => '${formatNumber(TrainingLimits.workoutStep(ex, unit, prefs: steps))} ${unit.label}',
      SetField.reps => tr('1 rep'),
      SetField.time => ex.tracking == ExerciseTracking.cardio ? tr('1 minute') : tr('5 seconds'),
      SetField.distance => '0.1 ${distanceUnitLabel(unit)}',
    };
    final rate = scale == EffortScale.off ? null : _rateTarget;

    final hide = Semantics(
      button: true,
      label: tr('Hide keypad'),
      excludeSemantics: true,
      onTap: _hide,
      child: InkResponse(
        onTap: _hide,
        radius: 26,
        child: SizedBox(
          width: 48,
          height: compact ? _chipHeight : _captionHeight,
          child: Icon(Icons.keyboard_hide_rounded, color: p.textPrimary),
        ),
      ),
    );
    final chips = Row(
      children: [
        for (final f in fields)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _FieldChip(
                label: label(f),
                value: f == _field ? _display : _shown(f),
                active: f == _field,
                typing: f == _field && _typed != null,
                onTap: () => _select(f),
              ),
            ),
          ),
        if (compact) hide,
      ],
    );
    final caption = '$name · ${ex.displayName}';
    // Phone and calculator keypads keep 1 2 3 from the left in Arabic, as
    // digits in a number do (money.md §4.1, "Do not mirror"): the key rows
    // are laid out left to right, and the text in each key keeps the app's
    // direction.
    Widget keys(List<Widget> children) => Row(textDirection: TextDirection.ltr, children: children);
    final keypad = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (line)
          SizedBox(
            height: _lineHeight,
            child: Center(
              child: Text(
                _error ?? (barbell ? plateSummary(typedKg, unit) : (compact ? caption : '')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _error != null ? p.dangerText : p.textSecondary,
                  fontSize: 13,
                  fontWeight: _error != null ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
        keys([
          key('1', onTap: () => _key('1')),
          key('2', onTap: () => _key('2')),
          key('3', onTap: () => _key('3')),
          key('−', onTap: () => _step(-1), semantic: tr('Minus {0}', [stepName]), icon: Icons.remove_rounded),
        ]),
        keys([
          key('4', onTap: () => _key('4')),
          key('5', onTap: () => _key('5')),
          key('6', onTap: () => _key('6')),
          key('+', onTap: () => _step(1), semantic: tr('Plus {0}', [stepName]), icon: Icons.add_rounded),
        ]),
        keys([
          key('7', onTap: () => _key('7')),
          key('8', onTap: () => _key('8')),
          key('9', onTap: () => _key('9')),
          // Named for the scale it rates in: Easy / Good / Hard is "Effort",
          // as the dock's effort row says.
          key(
              switch (scale) {
                EffortScale.rir => tr('RIR'),
                EffortScale.simple => tr('Effort'),
                _ => tr('RPE'),
              },
              onTap: rate == null ? null : _rate,
              semantic: tr('Rate {0}', [rate?.name ?? rowName(widget.item, _row)])),
        ]),
        keys([
          key('.', onTap: _decimal ? () => _key('.') : null, semantic: tr('Decimal point')),
          key('0', onTap: () => _key('0')),
          key('⌫', onTap: _backspace, semantic: tr('Delete'), icon: Icons.backspace_outlined),
          key(last && lastRow ? tr('Done') : tr('Next'), onTap: _next, accent: true),
        ]),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact)
          Row(
            children: [
              Expanded(
                child: Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600),
                ),
              ),
              hide,
            ],
          ),
        chips,
        // A backstop, from the bottom up: Next and 0 stay in view. It takes
        // a drag only when it scrolls, so the sheet still swipes down.
        Flexible(
          child: SingleChildScrollView(reverse: true, physics: const ClampingScrollPhysics(), child: keypad),
        ),
      ],
    );
  }
}

/// One field of the row in the keypad: its name and value, the one being
/// typed into ringed.
class _FieldChip extends StatelessWidget {
  const _FieldChip({
    required this.label,
    required this.value,
    required this.active,
    required this.typing,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool active;
  final bool typing;
  final VoidCallback onTap;

  /// Fixed, as the keys are: its words and value shrink to fit instead.
  static const height = 56.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      value: value,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        onTap: onTap,
        child: Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: active ? p.glassFillStrong : p.glassFill,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(color: active ? p.selectionEdge : p.controlBorder, width: active ? 2 : 1),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    maxLines: 1,
                    style: TextStyle(color: p.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
                Text(
                  typing ? '$value▏' : value,
                  maxLines: 1,
                  style: AppType.numeral(24, color: p.textPrimary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The RPE key's sheet: the effort picker for a logged set ([entryId]), or
/// for the current set still to do ([pending]), the pick its Log takes
/// ([ActiveSessionController.ratePending]).
class _RateSheet extends StatefulWidget {
  const _RateSheet({
    required this.controller,
    required this.item,
    required this.entryId,
    this.pending,
    required this.scale,
    required this.setName,
  }) : assert((entryId == null) != (pending == null));

  final ActiveSessionController controller;
  final SessionExercise item;
  final String? entryId;
  final SetRowKey? pending;
  final EffortScale scale;
  final String setName;

  @override
  State<_RateSheet> createState() => _RateSheetState();
}

class _RateSheetState extends State<_RateSheet> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.controller, builder: _build);

  Widget _build(BuildContext context, Widget? _) {
    final c = widget.controller;
    final pending = widget.pending;
    final entry = widget.item.sets.where((s) => s.id == widget.entryId).firstOrNull;
    final pick = pending == null ? null : c.pendingRating(widget.item, pending);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Rate {0}', [widget.setName]), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: AppSpacing.md),
        EffortPicker(
          scale: widget.scale,
          rpe: pending == null ? entry?.rpe : pick?.rpe,
          effort: pending == null ? entry?.effort : pick?.effort,
          setName: widget.setName,
          onChanged: (rpe, effort) async {
            if (pending != null) {
              c.ratePending(widget.item, pending, rpe: rpe, effort: effort);
              return;
            }
            final error = await c.rateEntry(widget.item, widget.entryId!, rpe: rpe, effort: effort);
            if (error != null && context.mounted) showSnack(context, error);
          },
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
